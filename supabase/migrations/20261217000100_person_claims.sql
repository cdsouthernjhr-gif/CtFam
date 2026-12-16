-- =============================================================================
-- FamilySync — Migration 20261217000100: "Is this you?" — claiming a record
--
-- A new member who finds themselves in the family tree asks to be linked to
-- that record instead of creating a duplicate. An owner/admin of the
-- record's family approves (the account is then linked) or rejects.
-- Admins claiming a record of their own family are linked at once.
-- =============================================================================

create table public.person_claims (
  id           uuid primary key default gen_random_uuid(),
  person_id    uuid not null references public.family_persons (id) on delete cascade,
  family_id    uuid not null references public.families (id) on delete cascade,
  user_id      uuid not null references public.profiles (id) on delete cascade,
  status       text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  reviewed_by  uuid references public.profiles (id) on delete set null,
  reviewed_at  timestamptz,
  created_at   timestamptz not null default now()
);
create unique index person_claims_one_pending_uq on public.person_claims (person_id, user_id) where status = 'pending';
create index person_claims_family_idx on public.person_claims (family_id, status);
create index person_claims_user_idx on public.person_claims (user_id);
create index person_claims_reviewed_by_idx on public.person_claims (reviewed_by);

alter table public.person_claims enable row level security;
create policy "person_claims: claimer or family admins"
  on public.person_claims for select to authenticated
  using (user_id = (select auth.uid())
         or (select private.has_family_role(family_id, array['owner', 'admin']::public.family_role[])));
revoke all on public.person_claims from anon, authenticated;
grant select on public.person_claims to authenticated;

-- Ask to be linked to p_person_id. Returns the claim (status 'approved' when
-- the caller administers the family and was linked at once).
create or replace function public.claim_person(p_person_id uuid)
returns public.person_claims
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_p public.family_persons%rowtype;
  v_c public.person_claims%rowtype;
  v_name text;
begin
  select * into v_p from public.family_persons where id = p_person_id and deleted_at is null for update;
  if v_p.id is null or not private.is_family_member(v_p.family_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if v_p.user_id is not distinct from v_uid then
    raise exception 'invalid_input' using errcode = '22023';  -- already you
  end if;
  if v_p.user_id is not null then
    raise exception 'already_linked' using errcode = '22023';
  end if;
  if exists (select 1 from public.family_persons x
             where x.family_id = v_p.family_id and x.user_id = v_uid and x.deleted_at is null) then
    raise exception 'already_linked' using errcode = '22023';  -- you already have a record here
  end if;

  select * into v_c from public.person_claims
   where person_id = p_person_id and user_id = v_uid and status = 'pending';
  if v_c.id is not null then
    return v_c;  -- idempotent
  end if;
  perform private.enforce_rate_limit('claim_person', 10, interval '1 day');

  if private.is_family_admin(v_p.family_id) then
    update public.family_persons set user_id = v_uid, updated_by = v_uid, revision = revision + 1 where id = v_p.id;
    insert into public.person_claims (person_id, family_id, user_id, status, reviewed_by, reviewed_at)
    values (v_p.id, v_p.family_id, v_uid, 'approved', v_uid, now())
    returning * into v_c;
    return v_c;
  end if;

  insert into public.person_claims (person_id, family_id, user_id)
  values (v_p.id, v_p.family_id, v_uid)
  returning * into v_c;

  select coalesce(display_name, '?') into v_name from public.profiles where id = v_uid;
  perform private.notify(
    array(select m.user_id from public.family_members m
          where m.family_id = v_p.family_id and m.status = 'active' and m.role in ('owner', 'admin')),
    v_p.family_id, 'family_request', 'person-claim:' || v_c.id,
    jsonb_build_object(
      'ms', jsonb_build_object('title', 'Salasilah: "Ini saya"',
                               'body', v_name || ' minta dipautkan ke rekod ' || v_p.full_name),
      'en', jsonb_build_object('title', 'Family tree: "This is me"',
                               'body', v_name || ' asks to be linked to ' || v_p.full_name)),
    jsonb_build_object('route', '/family-tree'), v_uid);
  return v_c;
end;
$$;

-- Owner/admin of the record's family approves (links) or rejects.
create or replace function public.review_person_claim(p_id uuid, p_approve boolean)
returns public.person_claims
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_c public.person_claims%rowtype;
  v_p public.family_persons%rowtype;
begin
  select * into v_c from public.person_claims where id = p_id for update;
  if v_c.id is null or not private.is_family_admin(v_c.family_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if v_c.status <> 'pending' then
    if v_c.status = (case when p_approve then 'approved' else 'rejected' end) then
      return v_c;  -- replay
    end if;
    raise exception 'not_pending' using errcode = '22023';
  end if;
  if p_approve then
    select * into v_p from public.family_persons where id = v_c.person_id and deleted_at is null for update;
    if v_p.id is null or v_p.family_id <> v_c.family_id then
      raise exception 'invalid_input' using errcode = '22023';
    end if;
    if v_p.user_id is not null
       or exists (select 1 from public.family_persons x
                  where x.family_id = v_p.family_id and x.user_id = v_c.user_id and x.deleted_at is null) then
      raise exception 'already_linked' using errcode = '22023';
    end if;
    if private.family_role_of(v_p.family_id, v_c.user_id) is null then
      raise exception 'not_family_member' using errcode = '22023';
    end if;
    update public.family_persons set user_id = v_c.user_id, updated_by = v_uid, revision = revision + 1
     where id = v_p.id;
    -- other pending claims for this record are now moot
    update public.person_claims set status = 'rejected', reviewed_by = v_uid, reviewed_at = now()
     where person_id = v_c.person_id and status = 'pending' and id <> v_c.id;
  end if;
  update public.person_claims
     set status = case when p_approve then 'approved' else 'rejected' end, reviewed_by = v_uid, reviewed_at = now()
   where id = p_id
  returning * into v_c;
  perform private.notify(
    array[v_c.user_id], v_c.family_id, 'family_request', 'person-claim-review:' || v_c.id,
    jsonb_build_object(
      'ms', jsonb_build_object('title', 'Salasilah',
            'body', case when p_approve then 'Akaun anda telah dipautkan ke rekod anda ✅'
                         else 'Permintaan "Ini saya" anda tidak diluluskan' end),
      'en', jsonb_build_object('title', 'Family tree',
            'body', case when p_approve then 'Your account is now linked to your record ✅'
                         else 'Your "This is me" request was not approved' end)),
    jsonb_build_object('route', '/family-tree'), v_uid);
  return v_c;
end;
$$;

revoke all on function public.claim_person(uuid) from public, anon;
revoke all on function public.review_person_claim(uuid, boolean) from public, anon;
grant execute on function public.claim_person(uuid) to authenticated;
grant execute on function public.review_person_claim(uuid, boolean) to authenticated;
