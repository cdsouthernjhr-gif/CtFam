-- =============================================================================
-- FamilySync — Migration 20261216000300: richer profiles and profile themes
--
-- Owner decisions: all eight profile additions (6: all) and profile themes (8a).
--
--   * profiles (readable by the family, as before): cover photo, status
--     (emoji + short text) and profile theme (background pattern).
--   * profile_details (private table; only the owner reads it directly):
--     birth date, city/state, job/school, emergency info, and a privacy
--     setting per field: 'family' (everyone in a shared family), 'admins'
--     (owners/admins of a shared family) or 'me' (nobody else).
--   * profile_card(user): what the caller may see of someone's profile,
--     filtered by those settings, plus a small summary. The birth date falls
--     back to the person's record in the family tree.
-- =============================================================================

alter table public.profiles
  add column if not exists cover_path text,
  add column if not exists status_emoji text,
  add column if not exists status_text text,
  add column if not exists profile_theme text not null default 'none';
alter table public.profiles
  add constraint profiles_cover_path_check
    check (cover_path is null or (char_length(cover_path) <= 512 and cover_path like id::text || '/%')),
  add constraint profiles_status_emoji_check check (status_emoji is null or char_length(status_emoji) <= 16),
  add constraint profiles_status_text_check check (status_text is null or char_length(status_text) <= 80),
  add constraint profiles_profile_theme_check check (profile_theme in
    ('none', 'songket', 'batik', 'bunga', 'senja', 'pantai', 'emerald', 'violet', 'ocean'));
grant update (cover_path, status_emoji, status_text, profile_theme) on public.profiles to authenticated;

-- -----------------------------------------------------------------------------
-- Private details
-- -----------------------------------------------------------------------------
create or replace function private.valid_profile_privacy(p jsonb)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select jsonb_typeof(p) = 'object'
     and not exists (
       select 1 from jsonb_each(p) e
       where e.key not in ('birth_date', 'location', 'occupation', 'emergency')
          or jsonb_typeof(e.value) <> 'string'
          or (e.value #>> '{}') not in ('family', 'admins', 'me'));
$$;

create table public.profile_details (
  user_id          uuid primary key references public.profiles (id) on delete cascade,
  birth_date       date check (birth_date is null or birth_date between date '1900-01-01' and current_date),
  city             text check (city is null or char_length(btrim(city)) between 1 and 60),
  state            text check (state is null or char_length(btrim(state)) between 1 and 40),
  occupation       text check (occupation is null or char_length(btrim(occupation)) between 1 and 80),
  blood_type       text check (blood_type is null or blood_type in ('A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-')),
  allergies        text check (allergies is null or char_length(btrim(allergies)) between 1 and 200),
  emergency_name   text check (emergency_name is null or char_length(btrim(emergency_name)) between 1 and 60),
  emergency_phone  text check (emergency_phone is null or emergency_phone ~ '^\+?[0-9 ()-]{6,20}$'),
  privacy          jsonb not null default '{}'::jsonb check (private.valid_profile_privacy(privacy)),
  updated_at       timestamptz not null default now()
);
create trigger profile_details_set_updated_at before update on public.profile_details
  for each row execute function private.set_updated_at();

alter table public.profile_details enable row level security;
create policy "profile_details: own row (read)"
  on public.profile_details for select to authenticated
  using (user_id = (select auth.uid()));
create policy "profile_details: own row (insert)"
  on public.profile_details for insert to authenticated
  with check (user_id = (select auth.uid()));
create policy "profile_details: own row (update)"
  on public.profile_details for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));
revoke all on public.profile_details from anon, authenticated;
grant select, insert, update on public.profile_details to authenticated;

-- -----------------------------------------------------------------------------
-- What the caller may see of p_user_id's profile
-- -----------------------------------------------------------------------------
create or replace function public.profile_card(p_user_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_self boolean := v_uid = p_user_id;
  v_admin boolean;
  v_d public.profile_details%rowtype;
  v_created timestamptz;
  v_birth date;
  v_from_tree boolean := false;
  v_out jsonb;
  -- default privacy per field
  v_default constant jsonb := '{"birth_date":"family","location":"family","occupation":"family","emergency":"admins"}';
begin
  if not v_self and not private.shares_family_with(p_user_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  -- owner/admin of a family the target is in
  v_admin := v_self or exists (
    select 1 from public.family_members me
    join public.family_members other on other.family_id = me.family_id and other.user_id = p_user_id
                                    and other.status in ('active', 'pending')
    join public.families f on f.id = me.family_id and f.deleted_at is null
    where me.user_id = v_uid and me.status = 'active' and me.role in ('owner', 'admin'));

  select * into v_d from public.profile_details where user_id = p_user_id;
  select created_at into v_created from public.profiles where id = p_user_id;

  v_birth := v_d.birth_date;
  if v_birth is null then
    select p.birth_date into v_birth from public.family_persons p
     where p.user_id = p_user_id and p.deleted_at is null
       and (v_self or p.family_id in (select private.my_clan_family_ids()))
     order by p.created_at limit 1;
    v_from_tree := v_birth is not null;
  end if;

  v_out := jsonb_build_object(
    'member_since', v_created,
    'families', (select count(*) from public.family_members m
                 join public.families f on f.id = m.family_id and f.deleted_at is null
                 where m.user_id = p_user_id and m.status = 'active'
                   and (v_self or private.is_family_member(m.family_id))),
    'tasks_done', (select count(*) from public.todo_items t
                   where t.completed_by = p_user_id and t.deleted_at is null
                     and (v_self or private.is_family_member(t.family_id))));
  if v_self then
    v_out := v_out || jsonb_build_object('privacy', v_default || coalesce(v_d.privacy, '{}'));
  end if;

  -- each group of fields, if its privacy setting allows the caller
  if v_self or coalesce(v_d.privacy ->> 'birth_date', v_default ->> 'birth_date') = 'family'
     or (v_admin and coalesce(v_d.privacy ->> 'birth_date', v_default ->> 'birth_date') = 'admins') then
    v_out := v_out || jsonb_build_object('birth_date', v_birth, 'birth_date_from_tree', v_from_tree);
  end if;
  if v_self or coalesce(v_d.privacy ->> 'location', v_default ->> 'location') = 'family'
     or (v_admin and coalesce(v_d.privacy ->> 'location', v_default ->> 'location') = 'admins') then
    v_out := v_out || jsonb_build_object('city', v_d.city, 'state', v_d.state);
  end if;
  if v_self or coalesce(v_d.privacy ->> 'occupation', v_default ->> 'occupation') = 'family'
     or (v_admin and coalesce(v_d.privacy ->> 'occupation', v_default ->> 'occupation') = 'admins') then
    v_out := v_out || jsonb_build_object('occupation', v_d.occupation);
  end if;
  if v_self or coalesce(v_d.privacy ->> 'emergency', v_default ->> 'emergency') = 'family'
     or (v_admin and coalesce(v_d.privacy ->> 'emergency', v_default ->> 'emergency') = 'admins') then
    v_out := v_out || jsonb_build_object('blood_type', v_d.blood_type, 'allergies', v_d.allergies,
                                         'emergency_name', v_d.emergency_name, 'emergency_phone', v_d.emergency_phone);
  end if;
  return v_out;
end;
$$;
revoke all on function public.profile_card(uuid) from public, anon;
grant execute on function public.profile_card(uuid) to authenticated;
revoke all on function private.valid_profile_privacy(jsonb) from public;
grant execute on function private.valid_profile_privacy(jsonb) to authenticated;  -- used by a check constraint
