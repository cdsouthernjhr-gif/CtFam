-- =============================================================================
-- FamilySync — Migration 20261216000200: chat media, deleting and group photos
--
-- Owner decisions: "delete chat" is for me only and the chat comes back with
-- new messages (1a); videos up to 50 MB (2a); attachments can be deleted by
-- their sender or a group admin/moderator (3a); no automatic expiry (4a).
--
--   * Videos (mp4, 3gp, mov, webm) up to 50 MB; other files stay at 10 MB.
--   * clear_conversation_for_me: hides the chat and its history for the
--     caller only; it reappears when a newer message arrives.
--   * delete_messages: delete several messages at once.
--   * delete_message_attachments: remove attachments (keep the text); the
--     message shows "attachment deleted". Storage files are removed by the
--     client right after (Storage does not allow deleting files from SQL);
--     the storage policy lets the sender or a moderator delete files that no
--     message uses any more.
--   * set_group_photo: add / change / remove a group's photo (admins and
--     moderators); members can read it.
-- =============================================================================

-- ---------------------------------------------------------------- videos
update storage.buckets
   set file_size_limit = 50 * 1024 * 1024,
       allowed_mime_types = array[
         'image/jpeg', 'image/png', 'image/webp', 'image/gif', 'application/pdf', 'text/plain',
         'application/msword', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
         'application/vnd.ms-excel', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
         'application/vnd.ms-powerpoint', 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
         'video/mp4', 'video/3gpp', 'video/quicktime', 'video/webm']
 where id = 'chat-attachments';

alter table public.message_attachments drop constraint if exists message_attachments_size_bytes_check;
alter table public.message_attachments
  add constraint message_attachments_size_bytes_check check (
    size_bytes between 1 and (case when mime_type like 'video/%' then 52428800 else 10485760 end));

create or replace function private.allowed_attachment_mime(p_mime text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select p_mime = any (array[
    'image/jpeg', 'image/png', 'image/webp', 'image/gif',
    'application/pdf', 'text/plain',
    'application/msword', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'application/vnd.ms-excel', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'application/vnd.ms-powerpoint', 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'video/mp4', 'video/3gpp', 'video/quicktime', 'video/webm']);
$$;

create or replace function private.max_attachment_bytes(p_mime text)
returns bigint
language sql
immutable
set search_path = ''
as $$ select case when p_mime like 'video/%' then 52428800::bigint else 10485760::bigint end; $$;

create or replace function public.send_message(
  p_id uuid,
  p_conversation_id uuid,
  p_body text default null,
  p_reply_to_id uuid default null,
  p_attachments jsonb default '[]'::jsonb)
returns public.messages
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_msg public.messages%rowtype;
  v_conv public.conversations%rowtype;
  v_body text := nullif(btrim(coalesce(p_body, '')), '');
  v_att jsonb := coalesce(p_attachments, '[]'::jsonb);
  v_count int;
  v_kind public.message_kind := 'text';
  v_preview text;
  a jsonb;
begin
  if p_id is null then
    raise exception 'invalid_input' using errcode = '22023';
  end if;
  select * into v_msg from public.messages where id = p_id;
  if v_msg.id is not null then
    if v_msg.sender_id = v_uid and v_msg.conversation_id = p_conversation_id then
      return v_msg;  -- idempotent retry: already stored
    end if;
    raise exception 'forbidden' using errcode = '42501';
  end if;

  if not private.is_conversation_member(p_conversation_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if jsonb_typeof(v_att) <> 'array' or jsonb_array_length(v_att) > 10 then
    raise exception 'invalid_input' using errcode = '22023';
  end if;
  v_count := jsonb_array_length(v_att);
  if v_body is null and v_count = 0 then
    raise exception 'invalid_input' using errcode = '22023';
  end if;
  if v_body is not null and char_length(v_body) > 4000 then
    raise exception 'invalid_input' using errcode = '22023';
  end if;
  if p_reply_to_id is not null and not exists (
       select 1 from public.messages where id = p_reply_to_id and conversation_id = p_conversation_id) then
    raise exception 'invalid_input' using errcode = '22023';
  end if;

  for a in select * from jsonb_array_elements(v_att) loop
    if (a ->> 'path') is null
       or (a ->> 'path') not like (p_conversation_id::text || '/' || p_id::text || '/%')
       or not private.allowed_attachment_mime(a ->> 'mime_type')
       or coalesce((a ->> 'size_bytes')::bigint, 0) not between 1 and private.max_attachment_bytes(a ->> 'mime_type')
       or coalesce(btrim(a ->> 'file_name'), '') = ''
       or not exists (select 1 from storage.objects o
                      where o.bucket_id = 'chat-attachments' and o.name = (a ->> 'path')) then
      raise exception 'invalid_attachment' using errcode = '22023';
    end if;
  end loop;

  perform private.enforce_rate_limit('send_message', 60, interval '1 minute');

  if v_count > 0 then
    v_kind := case when not exists (select 1 from jsonb_array_elements(v_att) x
                                    where (x ->> 'mime_type') not like 'image/%')
                   then 'image' else 'file' end;
  end if;

  select * into v_conv from public.conversations where id = p_conversation_id for update;

  insert into public.messages (id, conversation_id, family_id, sender_id, kind, body, reply_to_id)
  values (p_id, p_conversation_id, v_conv.family_id, v_uid, v_kind, v_body, p_reply_to_id)
  returning * into v_msg;

  insert into public.message_attachments (message_id, conversation_id, family_id, storage_path, mime_type,
                                          size_bytes, file_name, width, height)
  select p_id, p_conversation_id, v_conv.family_id, x ->> 'path', x ->> 'mime_type', (x ->> 'size_bytes')::int,
         left(btrim(x ->> 'file_name'), 200), nullif(x ->> 'width', '')::int, nullif(x ->> 'height', '')::int
  from jsonb_array_elements(v_att) x;

  v_preview := case
    when v_body is not null then left(regexp_replace(v_body, '\s+', ' ', 'g'), 140)
    when v_kind = 'image' and (v_att -> 0 ->> 'mime_type') = 'image/gif' then '🎞️ GIF'
    when v_kind = 'image' then '📷'
    when (v_att -> 0 ->> 'mime_type') like 'video/%' then '🎬 Video'
    else '📎 ' || left(v_att -> 0 ->> 'file_name', 120)
  end;
  update public.conversations
     set last_message_at = v_msg.created_at, last_message_preview = v_preview,
         last_message_sender_id = v_uid, revision = revision + 1
   where id = p_conversation_id;

  insert into public.message_receipts (conversation_id, user_id, family_id, last_delivered_at, last_read_at)
  values (p_conversation_id, v_uid, v_conv.family_id, v_msg.created_at, v_msg.created_at)
  on conflict (conversation_id, user_id) do update
    set last_delivered_at = greatest(public.message_receipts.last_delivered_at, excluded.last_delivered_at),
        last_read_at = greatest(public.message_receipts.last_read_at, excluded.last_read_at);
  return v_msg;
end;
$$;

-- ---------------------------------------------------------------- delete for me
alter table public.conversation_members add column if not exists cleared_at timestamptz;

create or replace function public.clear_conversation_for_me(p_id uuid)
returns timestamptz
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_at timestamptz := clock_timestamp();
begin
  if not private.is_conversation_member(p_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  update public.conversation_members set cleared_at = v_at, pinned_at = null
   where conversation_id = p_id and user_id = v_uid;
  delete from public.notifications
   where user_id = v_uid and type in ('private_message', 'group_message') and data ->> 'tag' = 'chat:' || p_id;
  return v_at;
end;
$$;

-- Chat list: hidden while cleared and nothing newer arrived; unread counts
-- start after the clear point. (Return type changed: cleared_at added.)
drop function public.conversation_summaries(uuid);
create function public.conversation_summaries(p_family_id uuid)
returns table (
  id uuid, kind public.conversation_kind, name text, description text, image_path text,
  last_message_at timestamptz, last_message_preview text, last_message_sender_id uuid,
  created_at timestamptz, my_role text, muted_until timestamptz, pinned_at timestamptz,
  other_user_id uuid, member_count int, unread_count int, cleared_at timestamptz)
language sql
stable
security invoker
set search_path = ''
as $$
  select c.id, c.kind, c.name, c.description, c.image_path,
         c.last_message_at, c.last_message_preview, c.last_message_sender_id, c.created_at,
         me.role, me.muted_until, me.pinned_at,
         (select o.user_id from public.conversation_members o
           where o.conversation_id = c.id and o.user_id <> me.user_id and c.kind = 'direct' limit 1),
         (select count(*)::int from public.conversation_members m where m.conversation_id = c.id and m.left_at is null),
         (select count(*)::int from (
            select 1 from public.messages msg
             where msg.conversation_id = c.id and msg.deleted_at is null and msg.kind <> 'system'
               and msg.sender_id is distinct from me.user_id
               and msg.created_at > greatest(coalesce(r.last_read_at, me.joined_at - interval '1 second'),
                                             coalesce(me.cleared_at, '-infinity'))
             limit 100) u),
         me.cleared_at
  from public.conversations c
  join public.conversation_members me on me.conversation_id = c.id and me.user_id = auth.uid() and me.left_at is null
  left join public.message_receipts r on r.conversation_id = c.id and r.user_id = me.user_id
  where c.family_id = p_family_id and c.deleted_at is null
    and (me.cleared_at is null or coalesce(c.last_message_at, c.created_at) > me.cleared_at)
  order by me.pinned_at desc nulls last, coalesce(c.last_message_at, c.created_at) desc;
$$;

-- ---------------------------------------------------------------- deleting
-- Several messages at once (each: sender or moderator). Returns how many
-- were deleted now.
create or replace function public.delete_messages(p_ids uuid[])
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_n int := 0;
  v_was timestamptz;
begin
  perform private.require_uid();
  if p_ids is null or cardinality(p_ids) > 200 then
    raise exception 'invalid_input' using errcode = '22023';
  end if;
  foreach v_id in array p_ids loop
    select deleted_at into v_was from public.messages where id = v_id;
    perform public.delete_message(v_id);
    if v_was is null then
      v_n := v_n + 1;
    end if;
  end loop;
  return v_n;
end;
$$;

-- Removes attachments (the message text stays). Allowed for the message's
-- sender or a moderator of the conversation. Returns the storage paths, which
-- the client then deletes from Storage.
create or replace function public.delete_message_attachments(p_ids uuid[])
returns text[]
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  r record;
  v_paths text[] := '{}';
begin
  if p_ids is null or cardinality(p_ids) > 200 then
    raise exception 'invalid_input' using errcode = '22023';
  end if;
  for r in
    select a.id, a.storage_path, a.message_id, m.sender_id, m.conversation_id, m.body
    from public.message_attachments a
    join public.messages m on m.id = a.message_id
    where a.id = any (p_ids)
    for update of a
  loop
    if not private.is_conversation_member(r.conversation_id)
       or not (r.sender_id is not distinct from v_uid or private.can_moderate_conversation(r.conversation_id)) then
      raise exception 'forbidden' using errcode = '42501';
    end if;
    delete from public.message_attachments where id = r.id;
    v_paths := v_paths || r.storage_path;
    perform private.release_chat_files(array[r.storage_path]);
    update public.messages
       set meta = coalesce(meta, '{}'::jsonb)
                  || jsonb_build_object('attachments_removed', coalesce((meta ->> 'attachments_removed')::int, 0) + 1)
     where id = r.message_id;
  end loop;
  return v_paths;
end;
$$;

-- ---------------------------------------------------------------- group photo
create or replace function public.set_group_photo(p_id uuid, p_path text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_conv public.conversations%rowtype;
  v_old text;
begin
  perform private.require_uid();
  select * into v_conv from public.conversations where id = p_id and deleted_at is null for update;
  if v_conv.id is null or v_conv.kind <> 'group' or not private.can_moderate_conversation(p_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_path is not null and (
       p_path not like p_id || '/group/%' or split_part(p_path, '/', 4) <> ''
       or not exists (select 1 from storage.objects o where o.bucket_id = 'chat-attachments' and o.name = p_path)) then
    raise exception 'invalid_input' using errcode = '22023';
  end if;
  v_old := v_conv.image_path;
  if v_old is not distinct from p_path then
    return null;
  end if;
  update public.conversations set image_path = p_path, revision = revision + 1 where id = p_id;
  perform private.release_chat_files(array[v_old]);
  return v_old;
end;
$$;

-- ---------------------------------------------------------------- storage policies
-- Files released by a delete (message, attachment, old group photo) may be
-- read and removed from Storage by the person who deleted them, so the app
-- can free the space right away. Nobody else gains access.
create table public.chat_file_releases (
  storage_path  text primary key,
  released_to   uuid not null references public.profiles (id) on delete cascade,
  released_at   timestamptz not null default now()
);
create index chat_file_releases_user_idx on public.chat_file_releases (released_to);
alter table public.chat_file_releases enable row level security;
create policy "chat_file_releases: own"
  on public.chat_file_releases for select to authenticated
  using (released_to = (select auth.uid()));
revoke all on public.chat_file_releases from anon, authenticated;
grant select on public.chat_file_releases to authenticated;

create or replace function private.release_chat_files(p_paths text[])
returns void
language sql
security definer
set search_path = ''
as $$
  insert into public.chat_file_releases (storage_path, released_to)
  select p, (select auth.uid()) from unnest(p_paths) p where p is not null
  on conflict (storage_path) do update set released_to = excluded.released_to, released_at = now();
$$;
revoke all on function private.release_chat_files(text[]) from public;

create or replace function private.chat_file_released_to_me(p_name text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.chat_file_releases r
                 where r.storage_path = p_name and r.released_to = (select auth.uid()));
$$;
revoke all on function private.chat_file_released_to_me(text) from public;
grant execute on function private.chat_file_released_to_me(text) to authenticated;

create or replace function private.chat_file_in_use(p_name text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.message_attachments a where a.storage_path = p_name)
      or exists (select 1 from public.conversations c where c.image_path = p_name);
$$;
revoke all on function private.chat_file_in_use(text) from public;
grant execute on function private.chat_file_in_use(text) to authenticated;

-- Read: members; files in use (attachments, the group photo), the uploader's
-- own uploads, and files just released to the caller.
alter policy "chat-attachments: members read" on storage.objects
  using (
    bucket_id = 'chat-attachments'
    and (select private.is_conversation_member(private.path_uuid(objects.name)))
    and (objects.owner = (select auth.uid())
         or (select private.chat_file_in_use(objects.name))
         or (select private.chat_file_released_to_me(objects.name)))
  );

-- Delete: never a file in use; the uploader's unsent uploads, or files
-- released to the caller by a delete.
drop policy if exists "chat-attachments: uploader deletes unsent" on storage.objects;
create policy "chat-attachments: delete unused"
  on storage.objects for delete to authenticated
  using (
    bucket_id = 'chat-attachments'
    and not (select private.chat_file_in_use(objects.name))
    and (objects.owner = (select auth.uid()) or (select private.chat_file_released_to_me(objects.name)))
  );

-- delete_message also releases the files of the message it deletes.
create or replace function public.delete_message(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_msg public.messages%rowtype;
begin
  select * into v_msg from public.messages where id = p_id for update;
  if v_msg.id is null or not private.is_conversation_member(v_msg.conversation_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if v_msg.deleted_at is not null then
    return;  -- idempotent
  end if;
  if not (v_msg.sender_id is not distinct from v_uid or private.can_moderate_conversation(v_msg.conversation_id))
     or v_msg.kind = 'system' then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  update public.messages
     set body = null, meta = null, deleted_at = now(), deleted_by = v_uid, pinned_at = null, pinned_by = null
   where id = p_id;
  perform private.release_chat_files(array(select a.storage_path from public.message_attachments a
                                           where a.message_id = p_id));
  -- Attachment rows go away, which also revokes Storage read access to them.
  delete from public.message_attachments where message_id = p_id;
  update public.conversations set last_message_preview = null, revision = revision + 1
   where id = v_msg.conversation_id and last_message_at = v_msg.created_at;
end;
$$;

do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure as sig from pg_proc p
    where p.pronamespace = 'public'::regnamespace
      and p.proname in ('send_message', 'clear_conversation_for_me', 'conversation_summaries', 'delete_messages',
                        'delete_message_attachments', 'set_group_photo', 'delete_message')
  loop
    execute format('revoke all on function %s from public, anon', r.sig);
    execute format('grant execute on function %s to authenticated', r.sig);
  end loop;
end;
$$;
revoke all on function private.max_attachment_bytes(text) from public;
