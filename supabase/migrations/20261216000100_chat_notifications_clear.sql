-- =============================================================================
-- FamilySync — Migration 20261216000100: chat notifications leave the inbox
-- once read
--
-- Opening a conversation (mark_conversation_read) now also removes that
-- conversation's chat notifications for the reader, up to the read point,
-- together with any push still queued for them. Owner decision 5a.
-- =============================================================================

create index if not exists notifications_user_tag_idx
  on public.notifications (user_id, (data ->> 'tag'))
  where type in ('private_message', 'group_message');

create or replace function public.mark_conversation_read(p_conversation_id uuid, p_up_to timestamptz default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  -- clock_timestamp(), not now(): the cursor must cover messages committed
  -- earlier in the same transaction too.
  v_at timestamptz := least(coalesce(p_up_to, clock_timestamp()), clock_timestamp());
begin
  if not private.is_conversation_member(p_conversation_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  insert into public.message_receipts (conversation_id, user_id, family_id, last_delivered_at, last_read_at)
  select p_conversation_id, v_uid, c.family_id, v_at, v_at from public.conversations c where c.id = p_conversation_id
  on conflict (conversation_id, user_id) do update
    set last_read_at = greatest(coalesce(public.message_receipts.last_read_at, '-infinity'), excluded.last_read_at),
        last_delivered_at = greatest(coalesce(public.message_receipts.last_delivered_at, '-infinity'), excluded.last_delivered_at)
    where public.message_receipts.last_read_at is null or public.message_receipts.last_read_at < excluded.last_read_at;

  -- The messages are read: their notifications are no longer news.
  -- (A small margin covers notifications created just after the message.)
  delete from public.notifications n
   where n.user_id = v_uid
     and n.type in ('private_message', 'group_message')
     and n.data ->> 'tag' = 'chat:' || p_conversation_id
     and n.created_at <= v_at + interval '5 seconds';
end;
$$;
revoke all on function public.mark_conversation_read(uuid, timestamptz) from public, anon;
grant execute on function public.mark_conversation_read(uuid, timestamptz) to authenticated;
