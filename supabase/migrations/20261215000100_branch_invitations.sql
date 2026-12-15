-- =============================================================================
-- FamilySync — Migration 20261215000100: branch invitations (salasilah)
--
-- Owner decisions: the branch's records move to the branch family (1a); branch
-- members still see the whole clan, opening on "our branch" (2a); a branch
-- invitation from an admin links the new family at once (3a); if the branch
-- is unlinked, the moved records return to the main family (4a); only the
-- in-married spouse comes along, not their relatives (5a).
--
--   * An owner/admin creates a branch invitation for a person of their
--     family (single use, code shown once, stored hashed like family
--     invitations but with its own prefix).
--   * Redeeming it creates the new family (the user becomes its owner),
--     links it under the main family (active at once), links the user's
--     account to that person, and moves the branch's records there:
--     the person, their spouses, all their descendants and the
--     descendants' spouses (only records of the main family).
--   * For a branch that is already linked, an admin of the main family can
--     hand over a person's branch the same way (transfer_branch).
--   * branch_transfers remembers what moved, so unlinking (or deleting the
--     branch family) moves those records back.
--   * Relations keep their meaning; their family columns follow the people.
--   * Tree photos stay where they were uploaded and stay readable/replaceable
--     by whoever now manages the person.
-- =============================================================================

create table public.branch_invitations (
  id                uuid primary key default gen_random_uuid(),
  family_id         uuid not null references public.families (id) on delete cascade,
  person_id         uuid not null references public.family_persons (id) on delete cascade,
  token_hash        bytea not null unique check (octet_length(token_hash) = 32),
  token_hint        text not null check (char_length(token_hint) = 4),
  created_by        uuid references public.profiles (id) on delete set null,
  expires_at        timestamptz not null,
  used_at           timestamptz,
  used_by           uuid references public.profiles (id) on delete set null,
  branch_family_id  uuid references public.families (id) on delete set null,
  revoked_at        timestamptz,
  created_at        timestamptz not null default now(),
  check (expires_at > created_at)
);
create index branch_invitations_family_idx on public.branch_invitations (family_id, created_at desc);
create index branch_invitations_person_idx on public.branch_invitations (person_id);
create index branch_invitations_created_by_idx on public.branch_invitations (created_by);
create index branch_invitations_used_by_idx on public.branch_invitations (used_by);
create index branch_invitations_branch_idx on public.branch_invitations (branch_family_id);

create table public.branch_transfers (
  person_id       uuid not null references public.family_persons (id) on delete cascade,
  from_family_id  uuid not null references public.families (id) on delete cascade,
  to_family_id    uuid not null references public.families (id) on delete cascade,
  transferred_by  uuid references public.profiles (id) on delete set null,
  transferred_at  timestamptz not null default now(),
  primary key (person_id, to_family_id)
);
create index branch_transfers_from_to_idx on public.branch_transfers (from_family_id, to_family_id);
create index branch_transfers_to_idx on public.branch_transfers (to_family_id);
create index branch_transfers_by_idx on public.branch_transfers (transferred_by);

alter table public.branch_invitations enable row level security;
alter table public.branch_transfers enable row level security;
create policy "branch_invitations: admins of the family"
  on public.branch_invitations for select to authenticated
  using ((select private.has_family_role(family_id, array['owner', 'admin']::public.family_role[])));
create policy "branch_transfers: both families"
  on public.branch_transfers for select to authenticated
  using ((select private.is_family_member(from_family_id)) or (select private.is_family_member(to_family_id)));
revoke all on public.branch_invitations, public.branch_transfers from anon, authenticated;
grant select on public.branch_invitations, public.branch_transfers to authenticated;

create index if not exists family_persons_photo_path_idx on public.family_persons (photo_path) where photo_path is not null;

-- -----------------------------------------------------------------------------
-- Helpers
-- -----------------------------------------------------------------------------
create or replace function private.hash_branch_code(p_code text)
returns bytea
language sql
immutable
set search_path = ''
as $$
  select sha256(convert_to('familysync:branch:' || private.normalize_invite_code(p_code), 'UTF8'));
$$;
revoke all on function private.hash_branch_code(text) from public;

-- The branch of p_root: the person, their spouses, all descendants and the
-- descendants' spouses (confirmed relations), limited to records of
-- p_family. In-married spouses come alone (their own relatives stay).
create or replace function private.branch_people(p_root uuid, p_family uuid)
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  with recursive line(id, path) as (
    select p_root, array[p_root]
    union all
    select r.person_b, line.path || r.person_b
    from line
    join public.family_relations r
      on r.person_a = line.id and r.kind = 'parent' and r.status = 'confirmed' and r.deleted_at is null
    where not (r.person_b = any (line.path)) and cardinality(line.path) < 60
  ),
  blood as (select distinct id from line),
  everyone as (
    select id from blood
    union
    select case when r.person_a = b.id then r.person_b else r.person_a end
    from blood b
    join public.family_relations r
      on (r.person_a = b.id or r.person_b = b.id) and r.kind = 'spouse' and r.status = 'confirmed'
     and r.deleted_at is null
  )
  select p.id from everyone e
  join public.family_persons p on p.id = e.id
  where p.family_id = p_family and p.deleted_at is null;
$$;
revoke all on function private.branch_people(uuid, uuid) from public;

-- Relations follow their people: family_id = person A's family,
-- other_family_id = person B's family when different.
create or replace function private.rehome_relations(p_people uuid[])
returns void
language sql
security definer
set search_path = ''
as $$
  update public.family_relations r
     set family_id = fa.family_id,
         other_family_id = nullif(fb.family_id, fa.family_id),
         other_ok = case when fb.family_id = fa.family_id then true else r.other_ok end
    from public.family_persons fa, public.family_persons fb
   where fa.id = r.person_a and fb.id = r.person_b
     and (r.person_a = any (p_people) or r.person_b = any (p_people));
$$;
revoke all on function private.rehome_relations(uuid[]) from public;

-- Moves p_root's branch from p_from to p_to. Returns how many records moved.
create or replace function private.transfer_branch(p_root uuid, p_from uuid, p_to uuid, p_actor uuid)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ids uuid[];
begin
  select array_agg(x) into v_ids from private.branch_people(p_root, p_from) x;
  if v_ids is null then
    return 0;
  end if;
  -- one record per account per family
  if exists (select 1 from public.family_persons a
             join public.family_persons b on b.user_id = a.user_id and b.family_id = p_to and b.deleted_at is null
             where a.id = any (v_ids) and not (b.id = any (v_ids))) then
    raise exception 'account_conflict' using errcode = '22023';
  end if;
  insert into public.branch_transfers (person_id, from_family_id, to_family_id, transferred_by)
  select unnest(v_ids), p_from, p_to, p_actor
  on conflict (person_id, to_family_id) do update
    set from_family_id = excluded.from_family_id, transferred_by = excluded.transferred_by, transferred_at = now();
  update public.family_persons
     set family_id = p_to, updated_by = p_actor, revision = revision + 1
   where id = any (v_ids);
  perform private.rehome_relations(v_ids);
  perform private.audit(p_from, 'tree.branch_transferred', 'family', p_to,
    jsonb_build_object('root', p_root, 'people', cardinality(v_ids)), 'admins');
  perform private.audit(p_to, 'tree.branch_received', 'family', p_from,
    jsonb_build_object('root', p_root, 'people', cardinality(v_ids)), 'admins');
  return cardinality(v_ids);
end;
$$;
revoke all on function private.transfer_branch(uuid, uuid, uuid, uuid) from public;

-- Moves back what p_parent handed to p_child (unlinking / deleting a branch).
create or replace function private.revert_branch_transfers(p_parent uuid, p_child uuid)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ids uuid[];
begin
  select array_agg(t.person_id) into v_ids
  from public.branch_transfers t
  join public.family_persons p on p.id = t.person_id
  where t.from_family_id = p_parent and t.to_family_id = p_child and p.family_id = p_child;
  delete from public.branch_transfers where from_family_id = p_parent and to_family_id = p_child;
  if v_ids is null then
    return 0;
  end if;
  -- an account already recorded in the main family keeps that record
  update public.family_persons a set user_id = null
   where a.id = any (v_ids) and a.user_id is not null
     and exists (select 1 from public.family_persons b
                 where b.family_id = p_parent and b.user_id = a.user_id and b.deleted_at is null);
  update public.family_persons set family_id = p_parent, revision = revision + 1 where id = any (v_ids);
  perform private.rehome_relations(v_ids);
  return cardinality(v_ids);
end;
$$;
revoke all on function private.revert_branch_transfers(uuid, uuid) from public;

-- -----------------------------------------------------------------------------
-- Tree photos follow the person: readable across the clan of the family that
-- now holds the person, replaceable by that family's admins.
-- -----------------------------------------------------------------------------
create or replace function private.can_edit_tree_photo(p_name text)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_family uuid := private.path_uuid(p_name);
  v_second text := split_part(p_name, '/', 2);
begin
  -- the current photo of a person whose family the caller administers
  -- (e.g. uploaded before the person moved to a branch)
  if exists (select 1 from public.family_persons p
             where p.photo_path = p_name and p.deleted_at is null and private.is_family_admin(p.family_id)) then
    return true;
  end if;
  if v_family is null or split_part(p_name, '/', 3) = '' or split_part(p_name, '/', 4) <> '' then
    return false;  -- exactly {family}/{folder}/{file}
  end if;
  if private.is_family_admin(v_family) then
    return v_second = 'cover' or exists (
      select 1 from public.family_persons p
      where p.family_id = v_family and p.id::text = v_second and p.deleted_at is null);
  end if;
  return private.is_family_member(v_family) and exists (
    select 1 from public.family_persons p
    where p.family_id = v_family and p.id::text = v_second and p.deleted_at is null
      and p.user_id = (select auth.uid()));
end;
$$;

create or replace function private.can_read_tree_photo(p_name text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.path_uuid(p_name) in (select private.my_clan_family_ids())
      or exists (select 1 from public.family_persons p
                 where p.photo_path = p_name and p.deleted_at is null
                   and p.family_id in (select private.my_clan_family_ids()));
$$;
revoke all on function private.can_read_tree_photo(text) from public;
grant execute on function private.can_read_tree_photo(text) to authenticated;

alter policy "tree-photos: read members" on storage.objects
  using (bucket_id = 'tree-photos' and (select private.can_read_tree_photo(name)));

-- -----------------------------------------------------------------------------
-- RPCs
-- -----------------------------------------------------------------------------

-- Owner/admin: single-use invitation for p_person to start a branch.
-- The plaintext code is returned once and never stored.
create or replace function public.create_branch_invitation(p_person_id uuid, p_expires_in_hours int default 168)
returns table (invitation_id uuid, code text, expires_at timestamptz)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_p public.family_persons%rowtype;
  v_code text := private.generate_invite_code();
  v_inv public.branch_invitations%rowtype;
begin
  select * into v_p from public.family_persons where id = p_person_id and deleted_at is null;
  if v_p.id is null or not private.is_family_admin(v_p.family_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_expires_in_hours is null or p_expires_in_hours not between 1 and 720 then
    raise exception 'invalid_input' using errcode = '22023';
  end if;
  perform private.enforce_rate_limit('create_branch_invitation', 30, interval '1 day');
  insert into public.branch_invitations (family_id, person_id, token_hash, token_hint, created_by, expires_at)
  values (v_p.family_id, v_p.id, private.hash_branch_code(v_code), right(v_code, 4), v_uid,
          now() + make_interval(hours => p_expires_in_hours))
  returning * into v_inv;
  perform private.audit(v_p.family_id, 'tree.branch_invited', 'person', v_p.id, '{}'::jsonb, 'admins');
  return query select v_inv.id, v_code, v_inv.expires_at;
end;
$$;

create or replace function public.revoke_branch_invitation(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_inv public.branch_invitations%rowtype;
begin
  perform private.require_uid();
  select * into v_inv from public.branch_invitations where id = p_id for update;
  if v_inv.id is null then
    return;
  end if;
  if not private.is_family_admin(v_inv.family_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  update public.branch_invitations set revoked_at = coalesce(revoked_at, now()) where id = p_id;
end;
$$;

-- What a branch code would do; no rows when it is not usable.
create or replace function public.preview_branch_invitation(p_code text)
returns table (family_name text, person_name text, person_gender text, birth_year int, people_count int,
               expires_at timestamptz)
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.require_uid();
  perform private.enforce_rate_limit('preview_invitation', 20, interval '15 minutes');
  return query
    select f.name, p.full_name, p.gender, extract(year from p.birth_date)::int,
           (select count(*)::int from private.branch_people(p.id, i.family_id)),
           i.expires_at
    from public.branch_invitations i
    join public.families f on f.id = i.family_id and f.deleted_at is null
    join public.family_persons p on p.id = i.person_id and p.family_id = i.family_id and p.deleted_at is null
    where i.token_hash = private.hash_branch_code(p_code)
      and i.revoked_at is null and i.used_at is null and i.expires_at > now();
end;
$$;

-- Redeems a branch code: creates the branch family (caller = owner), links it
-- under the main family, links the caller to the person and moves the branch
-- there. Returns {status, family_id, people}. Status: joined | invalid |
-- expired | used | revoked | already_in_tree | rate_limited.
create or replace function public.redeem_branch_invitation(p_code text, p_family_name text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_inv public.branch_invitations%rowtype;
  v_p public.family_persons%rowtype;
  v_branch uuid;
  v_moved int;
  v_failures int;
begin
  select count(*) into v_failures
  from private.invitation_attempts
  where user_id = v_uid and not success and created_at > now() - interval '15 minutes';
  if v_failures >= 10 then
    return jsonb_build_object('status', 'rate_limited');
  end if;
  if p_family_name is null or char_length(btrim(p_family_name)) not between 1 and 80 then
    raise exception 'invalid_input' using errcode = '22023';
  end if;

  select * into v_inv from public.branch_invitations
   where token_hash = private.hash_branch_code(p_code) for update;
  if v_inv.id is null then
    insert into private.invitation_attempts (user_id, success) values (v_uid, false);
    return jsonb_build_object('status', 'invalid');
  end if;
  if v_inv.used_at is not null then
    if v_inv.used_by = v_uid then
      return jsonb_build_object('status', 'joined', 'family_id', v_inv.branch_family_id);  -- replay
    end if;
    return jsonb_build_object('status', 'used');
  end if;
  if v_inv.revoked_at is not null then
    return jsonb_build_object('status', 'revoked');
  end if;
  if v_inv.expires_at <= now() then
    return jsonb_build_object('status', 'expired');
  end if;
  select * into v_p from public.family_persons
   where id = v_inv.person_id and family_id = v_inv.family_id and deleted_at is null for update;
  if v_p.id is null or not exists (select 1 from public.families where id = v_inv.family_id and deleted_at is null) then
    return jsonb_build_object('status', 'invalid');  -- moved, deleted, or the family is gone
  end if;
  if v_p.user_id is not null and v_p.user_id <> v_uid then
    return jsonb_build_object('status', 'already_in_tree');
  end if;
  if exists (select 1 from public.family_persons x
             where x.user_id = v_uid and x.id <> v_p.id and x.deleted_at is null
               and x.family_id in (select c.family_id from private.family_clan(v_inv.family_id) c)) then
    return jsonb_build_object('status', 'already_in_tree');
  end if;

  v_branch := public.create_family(btrim(p_family_name));
  insert into public.family_links (parent_family_id, child_family_id, status, requested_by, requested_side,
                                   approved_by, approved_at)
  values (v_inv.family_id, v_branch, 'active', v_inv.created_by, 'parent', v_uid, now());
  update public.family_persons set user_id = v_uid, updated_by = v_uid, revision = revision + 1 where id = v_p.id;
  v_moved := private.transfer_branch(v_p.id, v_inv.family_id, v_branch, v_uid);
  update public.branch_invitations set used_at = now(), used_by = v_uid, branch_family_id = v_branch
   where id = v_inv.id;
  update public.user_preferences set active_family_id = v_branch where user_id = v_uid;
  insert into private.invitation_attempts (user_id, success) values (v_uid, true);
  perform private.audit(v_inv.family_id, 'family.linked', 'family', v_branch, '{}'::jsonb, 'members');
  perform private.audit(v_branch, 'family.linked', 'family', v_inv.family_id, '{}'::jsonb, 'members');
  perform private.notify(
    array(select m.user_id from public.family_members m
          where m.family_id = v_inv.family_id and m.status = 'active' and m.role in ('owner', 'admin')),
    v_inv.family_id, 'member_joined', 'branch-joined:' || v_inv.id,
    jsonb_build_object(
      'ms', jsonb_build_object('title', 'Cabang baharu: ' || btrim(p_family_name),
                               'body', v_p.full_name || ' kini mengurus cabangnya (' || v_moved || ' orang)'),
      'en', jsonb_build_object('title', 'New branch: ' || btrim(p_family_name),
                               'body', v_p.full_name || ' now manages their branch (' || v_moved || ' people)')),
    jsonb_build_object('route', '/family-tree'), v_uid);
  return jsonb_build_object('status', 'joined', 'family_id', v_branch, 'people', v_moved);
end;
$$;

-- Admin of p_person's family: hand the person's branch to a family already
-- linked directly under it. Returns how many records moved.
create or replace function public.transfer_branch(p_person_id uuid, p_child_family_id uuid)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_p public.family_persons%rowtype;
begin
  select * into v_p from public.family_persons where id = p_person_id and deleted_at is null for update;
  if v_p.id is null or not private.is_family_admin(v_p.family_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if not exists (select 1 from public.family_links l
                 join public.families f on f.id = l.child_family_id and f.deleted_at is null
                 where l.parent_family_id = v_p.family_id and l.child_family_id = p_child_family_id
                   and l.status = 'active') then
    raise exception 'not_a_branch' using errcode = '22023';
  end if;
  return private.transfer_branch(v_p.id, v_p.family_id, p_child_family_id, v_uid);
end;
$$;

-- Unlinking moves the handed-over records back to the main family (4a).
create or replace function public.remove_family_link(p_link_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_link public.family_links%rowtype;
begin
  perform private.require_uid();
  select * into v_link from public.family_links where id = p_link_id for update;
  if v_link.id is null then
    return;  -- idempotent
  end if;
  if not (private.has_family_role(v_link.parent_family_id, array['owner', 'admin']::public.family_role[])
          or private.has_family_role(v_link.child_family_id, array['owner', 'admin']::public.family_role[])) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if v_link.status = 'active' then
    perform private.revert_branch_transfers(v_link.parent_family_id, v_link.child_family_id);
  end if;
  delete from public.family_links where id = p_link_id;
  if v_link.status = 'active' then
    perform private.audit(v_link.child_family_id, 'family.unlinked', 'family', v_link.parent_family_id, '{}'::jsonb, 'members');
    perform private.audit(v_link.parent_family_id, 'family.unlinked', 'family', v_link.child_family_id, '{}'::jsonb, 'members');
  end if;
end;
$$;

-- Deleting a branch family also gives its handed-over records back.
create or replace function public.delete_family(p_family_id uuid, p_confirm_name text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_name text;
  v_parent uuid;
begin
  if not private.has_family_role(p_family_id, array['owner']::public.family_role[]) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select name into v_name from public.families where id = p_family_id for update;
  if v_name is distinct from btrim(p_confirm_name) then
    raise exception 'confirmation_mismatch' using errcode = '22023';
  end if;
  select parent_family_id into v_parent from public.family_links
   where child_family_id = p_family_id and status = 'active';
  if v_parent is not null then
    perform private.revert_branch_transfers(v_parent, p_family_id);
  end if;
  update public.families set deleted_at = now() where id = p_family_id;
  update public.invitations set revoked_at = now(), revoked_by = v_uid
    where family_id = p_family_id and revoked_at is null;
  update public.branch_invitations set revoked_at = now()
    where family_id = p_family_id and revoked_at is null and used_at is null;
  update public.user_preferences set active_family_id = null where active_family_id = p_family_id;
  perform private.audit(p_family_id, 'family.deleted', 'family', p_family_id, '{}'::jsonb, 'admins');
end;
$$;

do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure as sig from pg_proc p
    where p.pronamespace = 'public'::regnamespace
      and p.proname in ('create_branch_invitation', 'revoke_branch_invitation', 'preview_branch_invitation',
                        'redeem_branch_invitation', 'transfer_branch', 'remove_family_link', 'delete_family')
  loop
    execute format('revoke all on function %s from public, anon', r.sig);
    execute format('grant execute on function %s to authenticated', r.sig);
  end loop;
end;
$$;
