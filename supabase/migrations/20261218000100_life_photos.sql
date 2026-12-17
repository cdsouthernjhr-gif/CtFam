-- =============================================================================
-- FamilySync — Migration 20261218000100: photos by year (life photos)
--
-- Owner decisions: on the family-tree record (1a); a year, "around the
-- 1980s", or an exact date (2a); one photo can tag several people (3a);
-- a member adds photos of themself, owners/admins add photos of anyone (4a);
-- shared like the family tree, i.e. across the clan (6a).
--
--   * life_photos: one photo (private bucket life-photos,
--     {family_id}/{file}) with its year, precision, optional date and caption.
--     family_id is the family that owns the photo (the uploader's family).
--   * life_photo_people: who is in the photo (records of the owning family's
--     clan). A photo shows on the timeline of everyone tagged.
--   * Reading: the clan of the owning family, plus the clan of every tagged
--     person's family.
--   * Writing only through RPCs: add_life_photo, update_life_photo,
--     untag_life_photo, delete_life_photo. The client removes the storage file
--     after delete_life_photo (Storage does not allow deleting files from
--     SQL); the storage policy allows that only once no photo uses the file.
--   * Merging records moves the tags to the kept record.
--   * Daily memories: photos with an exact date taken on this day in an
--     earlier year notify the owning family (one notification per family).
-- =============================================================================

-- ---------------------------------------------------------------- tables
create table public.life_photos (
  id             uuid primary key,
  family_id      uuid not null references public.families (id) on delete cascade,
  storage_path   text not null unique check (char_length(storage_path) <= 300),
  year           smallint not null check (year between 1800 and 2100),
  date_precision text not null default 'year' check (date_precision in ('decade', 'year', 'day')),
  taken_on       date,
  caption        text check (caption is null or char_length(caption) <= 300),
  width          int check (width is null or width between 1 and 20000),
  height         int check (height is null or height between 1 and 20000),
  uploaded_by    uuid references public.profiles (id) on delete set null,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  revision       int not null default 1,
  check ((date_precision = 'day') = (taken_on is not null)),
  check (taken_on is null or extract(year from taken_on)::int = year),
  check (date_precision <> 'decade' or year % 10 = 0)
);
create index life_photos_family_idx on public.life_photos (family_id, year);

create table public.life_photo_people (
  photo_id   uuid not null references public.life_photos (id) on delete cascade,
  person_id  uuid not null references public.family_persons (id) on delete cascade,
  added_by   uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  primary key (photo_id, person_id)
);
create index life_photo_people_person_idx on public.life_photo_people (person_id);

alter table public.life_photos enable row level security;
alter table public.life_photo_people enable row level security;
revoke all on public.life_photos, public.life_photo_people from anon, authenticated;
grant select on public.life_photos, public.life_photo_people to authenticated;

-- Photos the caller may see (security definer: avoids policy recursion).
create or replace function private.visible_life_photo_ids()
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  select ph.id from public.life_photos ph
   where ph.family_id in (select private.my_clan_family_ids())
  union
  select t.photo_id from public.life_photo_people t
    join public.family_persons p on p.id = t.person_id and p.deleted_at is null
   where p.family_id in (select private.my_clan_family_ids());
$$;
revoke all on function private.visible_life_photo_ids() from public;
grant execute on function private.visible_life_photo_ids() to authenticated;

create policy life_photos_select on public.life_photos for select to authenticated
  using (id in (select private.visible_life_photo_ids()));
create policy life_photo_people_select on public.life_photo_people for select to authenticated
  using (photo_id in (select private.visible_life_photo_ids()));

-- ---------------------------------------------------------------- storage
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('life-photos', 'life-photos', false, 5 * 1024 * 1024, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- Exactly {family_id}/{file}.
create or replace function private.life_photo_path_ok(p_name text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select private.path_uuid(p_name) is not null
     and split_part(p_name, '/', 2) <> '' and split_part(p_name, '/', 3) = '';
$$;
revoke all on function private.life_photo_path_ok(text) from public;
grant execute on function private.life_photo_path_ok(text) to authenticated;

create or replace function private.can_read_life_file(p_name text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.is_family_member(private.path_uuid(p_name))
      or exists (select 1 from public.life_photos ph
                  where ph.storage_path = p_name and ph.id in (select private.visible_life_photo_ids()));
$$;
revoke all on function private.can_read_life_file(text) from public;
grant execute on function private.can_read_life_file(text) to authenticated;

-- A file no photo uses any more: its uploader or the family's owner/admin.
create or replace function private.can_delete_life_file(p_name text, p_owner uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select not exists (select 1 from public.life_photos ph where ph.storage_path = p_name)
     and (p_owner = (select auth.uid()) or private.is_family_admin(private.path_uuid(p_name)));
$$;
revoke all on function private.can_delete_life_file(text, uuid) from public;
grant execute on function private.can_delete_life_file(text, uuid) to authenticated;

create policy "life-photos: read"
  on storage.objects for select to authenticated
  using (bucket_id = 'life-photos' and (select private.can_read_life_file(name)));

create policy "life-photos: upload members"
  on storage.objects for insert to authenticated
  with check (bucket_id = 'life-photos' and private.life_photo_path_ok(name)
              and (select private.is_family_member(private.path_uuid(name))));

create policy "life-photos: delete unused"
  on storage.objects for delete to authenticated
  using (bucket_id = 'life-photos' and (select private.can_delete_life_file(name, owner)));

-- ---------------------------------------------------------------- helpers
-- Checks the tag list and the caller's right to publish it (4a). Returns the
-- distinct person ids.
create or replace function private.check_life_photo_people(p_family_id uuid, p_person_ids uuid[], p_uid uuid)
returns uuid[]
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_ids uuid[];
begin
  select coalesce(array_agg(distinct x), '{}') into v_ids from unnest(coalesce(p_person_ids, '{}')) x where x is not null;
  if cardinality(v_ids) not between 1 and 30 then
    raise exception 'invalid_input' using errcode = '22023';
  end if;
  if exists (select 1 from unnest(v_ids) x
             where not exists (select 1 from public.family_persons p
                               where p.id = x and p.deleted_at is null
                                 and p.family_id in (select c.family_id from private.family_clan(p_family_id) c))) then
    raise exception 'member_not_found' using errcode = 'P0002';
  end if;
  if not private.has_family_role(p_family_id, array['owner', 'admin']::public.family_role[])
     and not exists (select 1 from public.family_persons p
                     where p.id = any (v_ids) and p.user_id = p_uid and p.deleted_at is null) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return v_ids;
end;
$$;
revoke all on function private.check_life_photo_people(uuid, uuid[], uuid) from public;

-- Normalises (year, precision, date): a date sets the year; a decade rounds down.
create or replace function private.life_photo_year(p_year int, p_precision text, p_taken_on date)
returns int
language plpgsql
immutable
set search_path = ''
as $$
begin
  if p_precision = 'day' then
    if p_taken_on is null then
      raise exception 'invalid_input' using errcode = '22023';
    end if;
    return extract(year from p_taken_on)::int;
  elsif p_precision = 'decade' then
    return p_year - (p_year % 10);
  elsif p_precision = 'year' then
    return p_year;
  end if;
  raise exception 'invalid_input' using errcode = '22023';
end;
$$;
revoke all on function private.life_photo_year(int, text, date) from public;

-- Tells the tagged people (with an account) that they were tagged.
create or replace function private.notify_life_photo_tags(p_photo public.life_photos, p_person_ids uuid[], p_uid uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
  v_when text := case p_photo.date_precision when 'decade' then p_photo.year || '-an' else p_photo.year::text end;
  v_when_en text := case p_photo.date_precision when 'decade' then p_photo.year || 's' else p_photo.year::text end;
begin
  for r in select p.id, p.user_id from public.family_persons p
            where p.id = any (p_person_ids) and p.user_id is not null and p.user_id <> p_uid and p.deleted_at is null
  loop
    perform private.notify(
      array[r.user_id], p_photo.family_id, 'family_event', 'lifephoto:' || p_photo.id || ':' || r.id,
      jsonb_build_object(
        'ms', jsonb_build_object('title', 'Gambar ikut tahun 📷',
                                 'body', private.display_name(p_uid) || ' menandakan anda dalam gambar ' || v_when),
        'en', jsonb_build_object('title', 'Photos by year 📷',
                                 'body', private.display_name(p_uid) || ' tagged you in a photo from ' || v_when_en)),
      jsonb_build_object('route', '/family-tree/' || r.id, 'tag', 'lifephoto:' || r.id, 'channel', 'family'),
      p_uid);
  end loop;
end;
$$;
revoke all on function private.notify_life_photo_tags(public.life_photos, uuid[], uuid) from public;

-- ---------------------------------------------------------------- RPCs
create or replace function public.add_life_photo(
  p_id uuid,
  p_family_id uuid,
  p_path text,
  p_year int,
  p_precision text,
  p_taken_on date,
  p_caption text,
  p_person_ids uuid[],
  p_width int default null,
  p_height int default null)
returns public.life_photos
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_ph public.life_photos%rowtype;
  v_ids uuid[];
  v_year int;
begin
  select * into v_ph from public.life_photos where id = p_id;
  if v_ph.id is not null then
    if v_ph.uploaded_by is distinct from v_uid then
      raise exception 'forbidden' using errcode = '42501';
    end if;
    return v_ph;  -- retry of the same request
  end if;
  if not private.is_family_member(p_family_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_path is null or not private.life_photo_path_ok(p_path) or private.path_uuid(p_path) <> p_family_id
     or not exists (select 1 from storage.objects o where o.bucket_id = 'life-photos' and o.name = p_path) then
    raise exception 'invalid_input' using errcode = '22023';
  end if;
  v_ids := private.check_life_photo_people(p_family_id, p_person_ids, v_uid);
  v_year := private.life_photo_year(p_year, p_precision, p_taken_on);
  if v_year > extract(year from now())::int then
    raise exception 'invalid_input' using errcode = '22023';
  end if;
  if exists (select 1 from public.life_photo_people t where t.person_id = any (v_ids)
             group by t.person_id having count(*) >= 300) then
    raise exception 'limit_reached' using errcode = '22023';
  end if;
  insert into public.life_photos (id, family_id, storage_path, year, date_precision, taken_on, caption, width, height, uploaded_by)
  values (p_id, p_family_id, p_path, v_year, p_precision, case when p_precision = 'day' then p_taken_on end,
          nullif(btrim(coalesce(p_caption, '')), ''), p_width, p_height, v_uid)
  returning * into v_ph;
  insert into public.life_photo_people (photo_id, person_id, added_by)
  select p_id, x, v_uid from unnest(v_ids) x;
  perform private.notify_life_photo_tags(v_ph, v_ids, v_uid);
  return v_ph;
end;
$$;

-- The uploader or an owner/admin of the owning family edits the date,
-- caption and tags. A member who is not an admin keeps their own tag (4a).
create or replace function public.update_life_photo(
  p_id uuid,
  p_year int,
  p_precision text,
  p_taken_on date,
  p_caption text,
  p_person_ids uuid[])
returns public.life_photos
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_ph public.life_photos%rowtype;
  v_ids uuid[];
  v_new uuid[];
  v_year int;
begin
  select * into v_ph from public.life_photos where id = p_id for update;
  if v_ph.id is null or not private.is_family_member(v_ph.family_id)
     or not (v_ph.uploaded_by is not distinct from v_uid
             or private.has_family_role(v_ph.family_id, array['owner', 'admin']::public.family_role[])) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  v_ids := private.check_life_photo_people(v_ph.family_id, p_person_ids, v_uid);
  v_year := private.life_photo_year(p_year, p_precision, p_taken_on);
  if v_year > extract(year from now())::int then
    raise exception 'invalid_input' using errcode = '22023';
  end if;
  select coalesce(array_agg(x), '{}') into v_new from unnest(v_ids) x
   where not exists (select 1 from public.life_photo_people t where t.photo_id = p_id and t.person_id = x);
  delete from public.life_photo_people where photo_id = p_id and not (person_id = any (v_ids));
  insert into public.life_photo_people (photo_id, person_id, added_by)
  select p_id, x, v_uid from unnest(v_new) x;
  update public.life_photos
     set year = v_year, date_precision = p_precision,
         taken_on = case when p_precision = 'day' then p_taken_on end,
         caption = nullif(btrim(coalesce(p_caption, '')), ''),
         updated_at = now(), revision = revision + 1
   where id = p_id
  returning * into v_ph;
  perform private.notify_life_photo_tags(v_ph, v_new, v_uid);
  return v_ph;
end;
$$;

-- Removes one person from a photo: that person's own account, an owner/admin
-- of the person's family, or the uploader / an owner/admin of the photo's
-- family. The last tag cannot be removed this way (delete the photo).
create or replace function public.untag_life_photo(p_photo_id uuid, p_person_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_ph public.life_photos%rowtype;
  v_p public.family_persons%rowtype;
begin
  select * into v_ph from public.life_photos where id = p_photo_id for update;
  select * into v_p from public.family_persons where id = p_person_id;
  if v_ph.id is null or v_p.id is null
     or not exists (select 1 from public.life_photo_people where photo_id = p_photo_id and person_id = p_person_id) then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if not (v_p.user_id is not distinct from v_uid
          or private.has_family_role(v_p.family_id, array['owner', 'admin']::public.family_role[])
          or (private.is_family_member(v_ph.family_id) and v_ph.uploaded_by is not distinct from v_uid)
          or private.has_family_role(v_ph.family_id, array['owner', 'admin']::public.family_role[])) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if (select count(*) from public.life_photo_people where photo_id = p_photo_id) <= 1 then
    raise exception 'last_tag' using errcode = '22023';
  end if;
  delete from public.life_photo_people where photo_id = p_photo_id and person_id = p_person_id;
  update public.life_photos set updated_at = now(), revision = revision + 1 where id = p_photo_id;
end;
$$;

-- Deletes a photo (uploader or owner/admin of the owning family). Returns the
-- storage path so the client can remove the file.
create or replace function public.delete_life_photo(p_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_ph public.life_photos%rowtype;
begin
  select * into v_ph from public.life_photos where id = p_id for update;
  if v_ph.id is null then
    return null;
  end if;
  if not private.is_family_member(v_ph.family_id)
     or not (v_ph.uploaded_by is not distinct from v_uid
             or private.has_family_role(v_ph.family_id, array['owner', 'admin']::public.family_role[])) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  delete from public.life_photos where id = p_id;
  return v_ph.storage_path;
end;
$$;

revoke all on function public.add_life_photo(uuid, uuid, text, int, text, date, text, uuid[], int, int) from public, anon;
revoke all on function public.update_life_photo(uuid, int, text, date, text, uuid[]) from public, anon;
revoke all on function public.untag_life_photo(uuid, uuid) from public, anon;
revoke all on function public.delete_life_photo(uuid) from public, anon;
grant execute on function public.add_life_photo(uuid, uuid, text, int, text, date, text, uuid[], int, int) to authenticated;
grant execute on function public.update_life_photo(uuid, int, text, date, text, uuid[]) to authenticated;
grant execute on function public.untag_life_photo(uuid, uuid) to authenticated;
grant execute on function public.delete_life_photo(uuid) to authenticated;

-- ---------------------------------------------------------------- merges
-- Same as before, plus: the duplicate's photo tags move to the kept record.
create or replace function private.apply_person_merge(p_keep uuid, p_remove uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_keep public.family_persons%rowtype;
  v_rm public.family_persons%rowtype;
  r record;
  v_a uuid;
  v_b uuid;
begin
  select * into v_keep from public.family_persons where id = p_keep for update;
  select * into v_rm from public.family_persons where id = p_remove for update;
  for r in select * from public.family_relations where (person_a = p_remove or person_b = p_remove) and deleted_at is null loop
    v_a := case when r.person_a = p_remove then p_keep else r.person_a end;
    v_b := case when r.person_b = p_remove then p_keep else r.person_b end;
    if r.kind = 'spouse' then
      select least(v_a, v_b), greatest(v_a, v_b) into v_a, v_b;
    end if;
    if v_a = v_b or exists (
         select 1 from public.family_relations x
         where x.kind = r.kind and x.person_a = v_a and x.person_b = v_b and x.deleted_at is null
           and x.status <> 'rejected' and x.id <> r.id) then
      update public.family_relations set deleted_at = now() where id = r.id;
    else
      update public.family_relations
         set person_a = v_a, person_b = v_b,
             family_id = (select family_id from public.family_persons where id = v_a),
             other_family_id = nullif((select family_id from public.family_persons where id = v_b),
                                      (select family_id from public.family_persons where id = v_a))
       where id = r.id;
    end if;
  end loop;
  insert into public.life_photo_people (photo_id, person_id, added_by)
  select t.photo_id, p_keep, t.added_by from public.life_photo_people t where t.person_id = p_remove
  on conflict do nothing;
  delete from public.life_photo_people where person_id = p_remove;
  -- retire the duplicate first (frees its account link), then fill gaps on the kept record
  update public.family_persons set deleted_at = now(), user_id = null, revision = revision + 1 where id = p_remove;
  update public.family_persons
     set user_id = coalesce(v_keep.user_id,
                            case when v_rm.user_id is not null and not exists (
                                   select 1 from public.family_persons x
                                   where x.family_id = v_keep.family_id and x.user_id = v_rm.user_id
                                     and x.deleted_at is null and x.id <> p_keep)
                                 then v_rm.user_id end),
         photo_path = coalesce(v_keep.photo_path, v_rm.photo_path),
         notes = coalesce(v_keep.notes, v_rm.notes),
         revision = revision + 1
   where id = p_keep;
end;
$$;
revoke all on function private.apply_person_merge(uuid, uuid) from public;

-- ---------------------------------------------------------------- memories
-- Photos with an exact date taken on this day in an earlier year: one
-- notification per owning family (active members).
create or replace function private.dispatch_life_memories(
  p_today date default (now() at time zone 'Asia/Kuala_Lumpur')::date)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
  v_members uuid[];
  v_count int := 0;
  v_year int := extract(year from p_today)::int;
begin
  for r in
    select ph.family_id, count(*) as n, min(ph.year) as oldest
      from public.life_photos ph
      join public.families f on f.id = ph.family_id and f.deleted_at is null
     where ph.taken_on is not null and ph.year < v_year
       and extract(month from ph.taken_on) = extract(month from p_today)
       and extract(day from ph.taken_on) = extract(day from p_today)
     group by ph.family_id
  loop
    select array_agg(user_id) into v_members from public.family_members
     where family_id = r.family_id and status = 'active';
    v_count := v_count + private.notify(
      v_members, r.family_id, 'family_event', 'memories:' || r.family_id || ':' || p_today,
      jsonb_build_object(
        'ms', jsonb_build_object('title', 'Kenangan hari ini 📷',
                                 'body', case when r.n = 1 then 'Gambar ' || (v_year - r.oldest) || ' tahun lalu pada hari ini'
                                              else r.n || ' gambar pada hari ini dari tahun-tahun lalu' end),
        'en', jsonb_build_object('title', 'Memories today 📷',
                                 'body', case when r.n = 1 then 'A photo from ' || (v_year - r.oldest) || ' years ago today'
                                              else r.n || ' photos from this day in earlier years' end)),
      jsonb_build_object('route', '/family-tree/memories', 'tag', 'memories', 'channel', 'family'),
      null);
  end loop;
  return v_count;
end;
$$;
revoke all on function private.dispatch_life_memories(date) from public;

do $$
begin
  perform cron.schedule('familysync-memories', '15 0 * * *', 'select private.dispatch_life_memories()');
exception when others then
  raise notice 'pg_cron not available: %', sqlerrm;
end;
$$;

