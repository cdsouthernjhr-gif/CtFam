-- =============================================================================
-- FamilySync — Migration 20261219000100: family expenses (Belanja Keluarga)
--
-- Owner decisions: an expense is either shared with the family or personal
-- (only its recorder sees it) (1c); built-in categories plus the family's own
-- (2a); a monthly budget per category with alerts at 80% and 100% (3a);
-- splitting a family expense between members, with balances and settling up
-- (4a); receipts (up to 3), recurring expenses, charts, export and the
-- collection (kutipan) link (5, the last three in the app); the recorder or an
-- owner/admin edits and deletes (6a).
--
-- The app only RECORDS money; it does not move it.
--
--   * expense_categories  the family's own categories (built-ins are fixed
--                         keys, see private.expense_builtin_categories()).
--   * expenses            one expense: family or personal.
--   * expense_shares      how a family expense is split (sum = amount);
--                         every share of someone other than the payer is
--                         owed to the payer.
--   * expense_settlements "I paid you back" records between two members.
--   * expense_budgets     monthly budget per category (family expenses).
--   * expense_recurring   templates recorded automatically (daily job).
--
-- Receipts: private bucket expense-receipts, {family_id}/{expense_id}/{file}.
-- Writing only through RPCs.
-- =============================================================================

-- ---------------------------------------------------------------- tables
create or replace function private.expense_builtin_categories()
returns text[]
language sql
immutable
set search_path = ''
as $$ select array['food', 'bills', 'education', 'health', 'transport', 'charity', 'other']; $$;
revoke all on function private.expense_builtin_categories() from public;

create table public.expense_categories (
  id          uuid primary key,
  family_id   uuid not null references public.families (id) on delete cascade,
  name        text not null check (char_length(btrim(name)) between 1 and 40),
  icon        text not null default 'label' check (icon ~ '^[a-z_]{1,30}$'),
  created_by  uuid references public.profiles (id) on delete set null,
  created_at  timestamptz not null default now(),
  deleted_at  timestamptz
);
create unique index expense_categories_name_idx on public.expense_categories (family_id, lower(btrim(name)))
  where deleted_at is null;
create index expense_categories_created_by_idx on public.expense_categories (created_by);

create table public.expense_recurring (
  id           uuid primary key,
  family_id    uuid not null references public.families (id) on delete cascade,
  scope        text not null check (scope in ('family', 'personal')),
  amount       numeric(12, 2) not null check (amount > 0 and amount <= 10000000),
  category     text check (category is null or category = any (private.expense_builtin_categories())),
  category_id  uuid references public.expense_categories (id),
  description  text not null check (char_length(btrim(description)) between 1 and 120),
  frequency    text not null check (frequency in ('weekly', 'monthly', 'yearly')),
  anchor_day   smallint not null check (anchor_day between 1 and 31),
  next_on      date not null,
  active       boolean not null default true,
  created_by   uuid references public.profiles (id) on delete cascade,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  revision     int not null default 1,
  check ((category is null) <> (category_id is null))
);
create index expense_recurring_family_idx on public.expense_recurring (family_id);
create index expense_recurring_due_idx on public.expense_recurring (next_on) where active;
create index expense_recurring_created_by_idx on public.expense_recurring (created_by);
create index expense_recurring_category_idx on public.expense_recurring (category_id);
create trigger expense_recurring_set_updated_at before update on public.expense_recurring
  for each row execute function private.set_updated_at();

create table public.expenses (
  id             uuid primary key,  -- client-generated for idempotent recording
  family_id      uuid not null references public.families (id) on delete cascade,
  scope          text not null check (scope in ('family', 'personal')),
  amount         numeric(12, 2) not null check (amount > 0 and amount <= 10000000),
  spent_on       date not null,
  category       text check (category is null or category = any (private.expense_builtin_categories())),
  category_id    uuid references public.expense_categories (id),
  description    text not null check (char_length(btrim(description)) between 1 and 120),
  note           text check (note is null or char_length(note) <= 300),
  paid_by        uuid references public.profiles (id) on delete set null,
  receipt_paths  text[] not null default '{}' check (cardinality(receipt_paths) <= 3),
  recurring_id   uuid references public.expense_recurring (id) on delete set null,
  created_by     uuid references public.profiles (id) on delete set null,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  revision       int not null default 1,
  check ((category is null) <> (category_id is null)),
  check (scope = 'family' or paid_by is null)
);
create index expenses_family_idx on public.expenses (family_id, spent_on desc);
create index expenses_created_by_idx on public.expenses (created_by);
create index expenses_paid_by_idx on public.expenses (paid_by);
create index expenses_category_idx on public.expenses (category_id);
create index expenses_recurring_idx on public.expenses (recurring_id);
create trigger expenses_set_updated_at before update on public.expenses
  for each row execute function private.set_updated_at();

create table public.expense_shares (
  expense_id  uuid not null references public.expenses (id) on delete cascade,
  user_id     uuid not null references public.profiles (id) on delete cascade,
  amount      numeric(12, 2) not null check (amount > 0 and amount <= 10000000),
  primary key (expense_id, user_id)
);
create index expense_shares_user_idx on public.expense_shares (user_id);

create table public.expense_settlements (
  id          uuid primary key,
  family_id   uuid not null references public.families (id) on delete cascade,
  from_user   uuid not null references public.profiles (id) on delete cascade,
  to_user     uuid not null references public.profiles (id) on delete cascade,
  amount      numeric(12, 2) not null check (amount > 0 and amount <= 10000000),
  settled_on  date not null,
  note        text check (note is null or char_length(note) <= 300),
  created_by  uuid references public.profiles (id) on delete set null,
  created_at  timestamptz not null default now(),
  check (from_user <> to_user)
);
create index expense_settlements_family_idx on public.expense_settlements (family_id, settled_on desc);
create index expense_settlements_from_idx on public.expense_settlements (from_user);
create index expense_settlements_to_idx on public.expense_settlements (to_user);
create index expense_settlements_created_by_idx on public.expense_settlements (created_by);

create table public.expense_budgets (
  id           uuid primary key default gen_random_uuid(),
  family_id    uuid not null references public.families (id) on delete cascade,
  category     text check (category is null or category = any (private.expense_builtin_categories())),
  category_id  uuid references public.expense_categories (id) on delete cascade,
  amount       numeric(12, 2) not null check (amount > 0 and amount <= 10000000),
  updated_by   uuid references public.profiles (id) on delete set null,
  updated_at   timestamptz not null default now(),
  check ((category is null) <> (category_id is null))
);
create unique index expense_budgets_category_idx
  on public.expense_budgets (family_id, coalesce(category, category_id::text));
create index expense_budgets_category_id_idx on public.expense_budgets (category_id);
create index expense_budgets_updated_by_idx on public.expense_budgets (updated_by);

-- ---------------------------------------------------------------- RLS
alter table public.expense_categories enable row level security;
alter table public.expense_recurring enable row level security;
alter table public.expenses enable row level security;
alter table public.expense_shares enable row level security;
alter table public.expense_settlements enable row level security;
alter table public.expense_budgets enable row level security;

revoke all on public.expense_categories, public.expense_recurring, public.expenses, public.expense_shares,
  public.expense_settlements, public.expense_budgets from anon, authenticated;
grant select on public.expense_categories, public.expense_recurring, public.expenses, public.expense_shares,
  public.expense_settlements, public.expense_budgets to authenticated;

-- Expenses the caller may see: family ones of their families, and their
-- own personal ones (security definer: one evaluation per query).
create or replace function private.visible_expense_ids()
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  select e.id from public.expenses e
   where e.family_id in (select private.my_family_ids())
     and (e.scope = 'family' or e.created_by = (select auth.uid()));
$$;
revoke all on function private.visible_expense_ids() from public;
grant execute on function private.visible_expense_ids() to authenticated;

create policy "expenses: read" on public.expenses for select to authenticated
  using (family_id in (select private.my_family_ids())
         and (scope = 'family' or created_by = (select auth.uid())));
create policy "expense_shares: read with the expense" on public.expense_shares for select to authenticated
  using (expense_id in (select private.visible_expense_ids()));
create policy "expense_categories: read" on public.expense_categories for select to authenticated
  using (family_id in (select private.my_family_ids()));
create policy "expense_budgets: read" on public.expense_budgets for select to authenticated
  using (family_id in (select private.my_family_ids()));
create policy "expense_settlements: read" on public.expense_settlements for select to authenticated
  using (family_id in (select private.my_family_ids()));
create policy "expense_recurring: read" on public.expense_recurring for select to authenticated
  using (family_id in (select private.my_family_ids())
         and (scope = 'family' or created_by = (select auth.uid())));

-- ---------------------------------------------------------------- receipts storage
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('expense-receipts', 'expense-receipts', false, 5 * 1024 * 1024, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- May the caller change this expense? Family: recorder or owner/admin;
-- personal: the recorder only.
create or replace function private.can_edit_expense(p_e public.expenses)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.is_family_member(p_e.family_id)
     and (p_e.created_by is not distinct from (select auth.uid())
          or (p_e.scope = 'family' and private.has_family_role(p_e.family_id, array['owner', 'admin']::public.family_role[])));
$$;
revoke all on function private.can_edit_expense(public.expenses) from public;

-- {family}/{expense}/{file}: readable when the expense is visible and lists
-- the file (the uploader also reads their own file before it is attached).
create or replace function private.can_read_expense_file(p_name text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.expenses e
                  where e.id = private.path_part_uuid(p_name, 2)
                    and e.family_id = private.path_part_uuid(p_name, 1)
                    and p_name = any (e.receipt_paths)
                    and e.id in (select private.visible_expense_ids()));
$$;
revoke all on function private.can_read_expense_file(text) from public;
grant execute on function private.can_read_expense_file(text) to authenticated;

-- Upload: a member of the family, into a new expense or one they may edit.
create or replace function private.can_upload_expense_file(p_name text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.path_part_uuid(p_name, 1) is not null
     and private.path_part_uuid(p_name, 2) is not null
     and split_part(p_name, '/', 3) <> '' and split_part(p_name, '/', 4) = ''
     and private.is_family_member(private.path_part_uuid(p_name, 1))
     and not exists (select 1 from public.expenses e
                      where e.id = private.path_part_uuid(p_name, 2)
                        and (e.family_id <> private.path_part_uuid(p_name, 1) or not private.can_edit_expense(e)));
$$;
revoke all on function private.can_upload_expense_file(text) from public;
grant execute on function private.can_upload_expense_file(text) to authenticated;

-- Delete: a file no expense lists any more, by its uploader or someone who
-- may edit the expense.
create or replace function private.can_delete_expense_file(p_name text, p_owner uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select not exists (select 1 from public.expenses e
                      where e.id = private.path_part_uuid(p_name, 2) and p_name = any (e.receipt_paths))
     and (p_owner = (select auth.uid())
          or exists (select 1 from public.expenses e
                      where e.id = private.path_part_uuid(p_name, 2)
                        and e.family_id = private.path_part_uuid(p_name, 1)
                        and private.can_edit_expense(e)));
$$;
revoke all on function private.can_delete_expense_file(text, uuid) from public;
grant execute on function private.can_delete_expense_file(text, uuid) to authenticated;

create policy "expense-receipts: read"
  on storage.objects for select to authenticated
  using (bucket_id = 'expense-receipts'
         and (owner = (select auth.uid()) or (select private.can_read_expense_file(name))));
create policy "expense-receipts: upload"
  on storage.objects for insert to authenticated
  with check (bucket_id = 'expense-receipts' and (select private.can_upload_expense_file(name)));
create policy "expense-receipts: delete"
  on storage.objects for delete to authenticated
  using (bucket_id = 'expense-receipts' and (select private.can_delete_expense_file(name, owner)));

-- ---------------------------------------------------------------- notifications
alter table public.notifications drop constraint notifications_type_check;
alter table public.notifications add constraint notifications_type_check check (type in (
  'private_message', 'group_message', 'task_created', 'task_assigned', 'task_completed',
  'family_request', 'member_joined', 'family_event', 'announcement', 'collection', 'expense'));

-- ---------------------------------------------------------------- helpers
-- Checks a category: a built-in key, or one of the family's own.
create or replace function private.check_expense_category(p_family_id uuid, p_category text, p_category_id uuid)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if (p_category is null) = (p_category_id is null)
     or (p_category is not null and not (p_category = any (private.expense_builtin_categories())))
     or (p_category_id is not null and not exists (
           select 1 from public.expense_categories c
            where c.id = p_category_id and c.family_id = p_family_id and c.deleted_at is null)) then
    raise exception 'invalid_input' using errcode = '22023';
  end if;
end;
$$;
revoke all on function private.check_expense_category(uuid, text, uuid) from public;

create or replace function private.expense_category_name(p_category text, p_category_id uuid, p_lang text)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select c.name from public.expense_categories c where c.id = p_category_id),
    case p_lang
      when 'en' then case p_category
        when 'food' then 'Groceries & food' when 'bills' then 'Bills & utilities'
        when 'education' then 'Education' when 'health' then 'Health'
        when 'transport' then 'Vehicle & transport' when 'charity' then 'Charity & zakat'
        else 'Other' end
      else case p_category
        when 'food' then 'Dapur & makanan' when 'bills' then 'Bil & utiliti'
        when 'education' then 'Pendidikan' when 'health' then 'Kesihatan'
        when 'transport' then 'Kenderaan & pengangkutan' when 'charity' then 'Sedekah & zakat'
        else 'Lain-lain' end
    end);
$$;
revoke all on function private.expense_category_name(text, uuid, text) from public;

-- Budget alert when a category's family spending this month first reaches
-- 80% or 100% of its budget (one notification per level per month).
create or replace function private.check_expense_budget(
  p_family_id uuid, p_category text, p_category_id uuid, p_month date, p_actor uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_budget numeric;
  v_total numeric;
  v_level int;
  v_members uuid[];
  v_start date := date_trunc('month', p_month)::date;
  v_key text;
begin
  select b.amount into v_budget from public.expense_budgets b
   where b.family_id = p_family_id
     and (b.category = p_category or b.category_id = p_category_id);
  if v_budget is null then
    return;
  end if;
  select coalesce(sum(e.amount), 0) into v_total from public.expenses e
   where e.family_id = p_family_id and e.scope = 'family'
     and (e.category = p_category or e.category_id = p_category_id)
     and e.spent_on >= v_start and e.spent_on < (v_start + interval '1 month')::date;
  v_level := case when v_total >= v_budget then 100 when v_total >= v_budget * 0.8 then 80 else 0 end;
  if v_level = 0 then
    return;
  end if;
  v_key := 'budget:' || p_family_id || ':' || coalesce(p_category, p_category_id::text) || ':'
           || to_char(v_start, 'YYYY-MM') || ':' || v_level;
  select array_agg(user_id) into v_members from public.family_members
   where family_id = p_family_id and status = 'active';
  perform private.notify(
    v_members, p_family_id, 'expense', v_key,
    jsonb_build_object(
      'ms', jsonb_build_object(
        'title', case when v_level = 100 then 'Bajet melebihi had: ' else 'Bajet hampir habis: ' end
                 || private.expense_category_name(p_category, p_category_id, 'ms'),
        'body', private.money(v_total) || ' daripada ' || private.money(v_budget) || ' bulan ini ('
                || round(v_total * 100 / v_budget) || '%)'),
      'en', jsonb_build_object(
        'title', case when v_level = 100 then 'Over budget: ' else 'Budget almost used: ' end
                 || private.expense_category_name(p_category, p_category_id, 'en'),
        'body', private.money(v_total) || ' of ' || private.money(v_budget) || ' this month ('
                || round(v_total * 100 / v_budget) || '%)')),
    jsonb_build_object('route', '/expenses', 'tag', 'budget', 'channel', 'family'),
    null);
end;
$$;
revoke all on function private.check_expense_budget(uuid, text, uuid, date, uuid) from public;

-- Next date of a recurring expense. Monthly and yearly keep the anchor day
-- (31 → the last day of shorter months).
create or replace function private.next_recurring_date(p_date date, p_frequency text, p_anchor int)
returns date
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_month date;
begin
  if p_frequency = 'weekly' then
    return p_date + 7;
  end if;
  v_month := (date_trunc('month', p_date) + case p_frequency when 'yearly' then interval '1 year' else interval '1 month' end)::date;
  return v_month + (least(p_anchor, extract(day from (v_month + interval '1 month' - interval '1 day'))::int) - 1);
end;
$$;
revoke all on function private.next_recurring_date(date, text, int) from public;

-- Records what is due for one recurring expense (at most 24 at a time).
create or replace function private.run_recurring_expense(p_id uuid, p_today date)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  r public.expense_recurring%rowtype;
  v_n int := 0;
  v_last date;
begin
  select * into r from public.expense_recurring where id = p_id for update;
  if r.id is null or not r.active or r.created_by is null
     or private.family_role_of(r.family_id, r.created_by) is null then
    return 0;
  end if;
  while r.next_on <= p_today and v_n < 24 loop
    insert into public.expenses (id, family_id, scope, amount, spent_on, category, category_id, description,
                                 paid_by, recurring_id, created_by)
    values (gen_random_uuid(), r.family_id, r.scope, r.amount, r.next_on, r.category, r.category_id, r.description,
            case when r.scope = 'family' then r.created_by end, r.id, r.created_by);
    v_last := r.next_on;
    r.next_on := private.next_recurring_date(r.next_on, r.frequency, r.anchor_day);
    v_n := v_n + 1;
  end loop;
  if v_n = 0 then
    return 0;
  end if;
  update public.expense_recurring set next_on = r.next_on where id = p_id;
  perform private.notify(
    array[r.created_by], r.family_id, 'expense', 'recurring:' || r.id || ':' || v_last,
    jsonb_build_object(
      'ms', jsonb_build_object('title', 'Perbelanjaan berulang direkodkan',
                               'body', r.description || ' ' || private.money(r.amount)
                                       || case when v_n > 1 then ' ×' || v_n else '' end),
      'en', jsonb_build_object('title', 'Recurring expense recorded',
                               'body', r.description || ' ' || private.money(r.amount)
                                       || case when v_n > 1 then ' ×' || v_n else '' end)),
    jsonb_build_object('route', '/expenses', 'tag', 'recurring', 'channel', 'family'),
    null);
  if r.scope = 'family' then
    perform private.check_expense_budget(r.family_id, r.category, r.category_id, v_last, null);
  end if;
  return v_n;
end;
$$;
revoke all on function private.run_recurring_expense(uuid, date) from public;

create or replace function private.dispatch_recurring_expenses(
  p_today date default (now() at time zone 'Asia/Kuala_Lumpur')::date)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
  v_count int := 0;
begin
  for r in select id from public.expense_recurring where active and next_on <= p_today loop
    v_count := v_count + private.run_recurring_expense(r.id, p_today);
  end loop;
  return v_count;
end;
$$;
revoke all on function private.dispatch_recurring_expenses(date) from public;

-- ---------------------------------------------------------------- RPCs: expenses
-- Create (client id) or edit. p_shares: [{"user_id": uuid, "amount": n}] for
-- a split family expense (sum = amount); null or [] = not split. On edit the
-- scope cannot change; p_expected_revision guards against lost updates.
create or replace function public.save_expense(
  p_id uuid,
  p_family_id uuid,
  p_scope text,
  p_amount numeric,
  p_spent_on date,
  p_category text,
  p_category_id uuid,
  p_description text,
  p_note text default null,
  p_receipt_paths text[] default '{}',
  p_paid_by uuid default null,
  p_shares jsonb default null,
  p_expected_revision int default null)
returns public.expenses
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_e public.expenses%rowtype;
  v_new boolean;
  v_paid_by uuid;
  v_paths text[] := coalesce(p_receipt_paths, '{}');
  v_old_shares jsonb;
  v_sum numeric := 0;
  r record;
begin
  if p_id is null or p_amount is null or p_amount <= 0 or p_amount > 10000000 or p_spent_on is null
     or p_scope not in ('family', 'personal') or p_spent_on > (now() at time zone 'Asia/Kuala_Lumpur')::date + 1 then
    raise exception 'invalid_input' using errcode = '22023';
  end if;
  select * into v_e from public.expenses where id = p_id for update;
  v_new := v_e.id is null;
  if v_new then
    if not private.is_family_member(p_family_id) then
      raise exception 'forbidden' using errcode = '42501';
    end if;
  else
    if not private.can_edit_expense(v_e) then
      raise exception 'forbidden' using errcode = '42501';
    end if;
    if v_e.family_id <> p_family_id or v_e.scope <> p_scope then
      raise exception 'invalid_input' using errcode = '22023';
    end if;
    if p_expected_revision is not null and p_expected_revision <> v_e.revision then
      raise exception 'revision_conflict' using errcode = 'P0409';
    end if;
  end if;
  perform private.check_expense_category(p_family_id, p_category, p_category_id);

  -- receipts: {family}/{expense}/{file}, uploaded, at most 3
  if cardinality(v_paths) > 3 or exists (
       select 1 from unnest(v_paths) x
        where x is null or x not like p_family_id || '/' || p_id || '/%' or split_part(x, '/', 4) <> ''
           or not exists (select 1 from storage.objects o where o.bucket_id = 'expense-receipts' and o.name = x))
     or (select count(distinct x) from unnest(v_paths) x) <> cardinality(v_paths) then
    raise exception 'invalid_input' using errcode = '22023';
  end if;

  -- payer and split (family only)
  if p_scope = 'personal' then
    if p_paid_by is not null or jsonb_array_length(coalesce(p_shares, '[]'::jsonb)) > 0 then
      raise exception 'invalid_input' using errcode = '22023';
    end if;
  else
    v_paid_by := coalesce(p_paid_by, case when v_new then v_uid else v_e.paid_by end, v_uid);
    if private.family_role_of(p_family_id, v_paid_by) is null then
      raise exception 'member_not_found' using errcode = 'P0002';
    end if;
    if p_shares is not null and jsonb_typeof(p_shares) <> 'array' then
      raise exception 'invalid_input' using errcode = '22023';
    end if;
    if jsonb_array_length(coalesce(p_shares, '[]'::jsonb)) > 0 then
      if jsonb_array_length(p_shares) > 30 then
        raise exception 'invalid_input' using errcode = '22023';
      end if;
      for r in select (x ->> 'user_id')::uuid as user_id, (x ->> 'amount')::numeric as amount
                 from jsonb_array_elements(p_shares) x loop
        if r.user_id is null or r.amount is null or r.amount <= 0 or r.amount <> round(r.amount, 2) then
          raise exception 'invalid_input' using errcode = '22023';
        end if;
        if private.family_role_of(p_family_id, r.user_id) is null then
          raise exception 'member_not_found' using errcode = 'P0002';
        end if;
        v_sum := v_sum + r.amount;
      end loop;
      if v_sum <> p_amount or (select count(distinct x ->> 'user_id') from jsonb_array_elements(p_shares) x)
                              <> jsonb_array_length(p_shares) then
        raise exception 'invalid_input' using errcode = '22023';
      end if;
    end if;
  end if;

  if v_new then
    insert into public.expenses (id, family_id, scope, amount, spent_on, category, category_id, description, note,
                                 paid_by, receipt_paths, created_by)
    values (p_id, p_family_id, p_scope, p_amount, p_spent_on, p_category, p_category_id, btrim(p_description),
            nullif(btrim(coalesce(p_note, '')), ''), v_paid_by, v_paths, v_uid)
    returning * into v_e;
  else
    select coalesce(jsonb_object_agg(s.user_id, s.amount), '{}') into v_old_shares
      from public.expense_shares s where s.expense_id = p_id;
    update public.expenses
       set amount = p_amount, spent_on = p_spent_on, category = p_category, category_id = p_category_id,
           description = btrim(p_description), note = nullif(btrim(coalesce(p_note, '')), ''),
           paid_by = v_paid_by, receipt_paths = v_paths, revision = revision + 1
     where id = p_id
    returning * into v_e;
    delete from public.expense_shares where expense_id = p_id;
  end if;

  if p_scope = 'family' and jsonb_array_length(coalesce(p_shares, '[]'::jsonb)) > 0 then
    insert into public.expense_shares (expense_id, user_id, amount)
    select p_id, (x ->> 'user_id')::uuid, (x ->> 'amount')::numeric from jsonb_array_elements(p_shares) x;
    -- tell everyone (except the payer) whose part is new or changed
    for r in select s.user_id, s.amount from public.expense_shares s
              where s.expense_id = p_id and s.user_id <> v_paid_by
                and (v_old_shares is null or (v_old_shares ->> s.user_id::text) is distinct from s.amount::text) loop
      perform private.notify(
        array[r.user_id], p_family_id, 'expense', 'expshare:' || p_id || ':' || r.user_id || ':' || v_e.revision,
        jsonb_build_object(
          'ms', jsonb_build_object('title', 'Bahagian belanja: ' || v_e.description,
                                   'body', 'Bahagian anda ' || private.money(r.amount) || ', dibayar dahulu oleh '
                                           || private.display_name(v_paid_by)),
          'en', jsonb_build_object('title', 'Expense share: ' || v_e.description,
                                   'body', 'Your share is ' || private.money(r.amount) || ', paid first by '
                                           || private.display_name(v_paid_by))),
        jsonb_build_object('route', '/expenses/balances', 'tag', 'expshare', 'channel', 'family'),
        v_uid);
    end loop;
  end if;

  if p_scope = 'family' then
    perform private.check_expense_budget(p_family_id, p_category, p_category_id, p_spent_on, v_uid);
  end if;
  return v_e;
end;
$$;

-- Deletes an expense; returns its receipt paths so the client removes them.
create or replace function public.delete_expense(p_id uuid)
returns text[]
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_e public.expenses%rowtype;
begin
  perform private.require_uid();
  select * into v_e from public.expenses where id = p_id for update;
  if v_e.id is null then
    return '{}';
  end if;
  if not private.can_edit_expense(v_e) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  delete from public.expenses where id = p_id;
  return v_e.receipt_paths;
end;
$$;

-- ---------------------------------------------------------------- RPCs: categories and budgets
create or replace function public.save_expense_category(p_id uuid, p_family_id uuid, p_name text, p_icon text default 'label')
returns public.expense_categories
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_c public.expense_categories%rowtype;
begin
  if not private.has_family_role(p_family_id, array['owner', 'admin']::public.family_role[]) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_id is null or char_length(btrim(coalesce(p_name, ''))) not between 1 and 40
     or coalesce(p_icon, '') !~ '^[a-z_]{1,30}$' then
    raise exception 'invalid_input' using errcode = '22023';
  end if;
  if (select count(*) from public.expense_categories where family_id = p_family_id and deleted_at is null
        and id <> p_id) >= 30 then
    raise exception 'limit_reached' using errcode = '22023';
  end if;
  select * into v_c from public.expense_categories where id = p_id for update;
  if v_c.id is null then
    insert into public.expense_categories (id, family_id, name, icon, created_by)
    values (p_id, p_family_id, btrim(p_name), p_icon, v_uid)
    returning * into v_c;
  else
    if v_c.family_id <> p_family_id or v_c.deleted_at is not null then
      raise exception 'forbidden' using errcode = '42501';
    end if;
    update public.expense_categories set name = btrim(p_name), icon = p_icon where id = p_id
    returning * into v_c;
  end if;
  return v_c;
end;
$$;

-- Hides a category (its expenses keep it); its budget is removed and its
-- recurring expenses stop.
create or replace function public.delete_expense_category(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_c public.expense_categories%rowtype;
begin
  perform private.require_uid();
  select * into v_c from public.expense_categories where id = p_id for update;
  if v_c.id is null or not private.has_family_role(v_c.family_id, array['owner', 'admin']::public.family_role[]) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  update public.expense_categories set deleted_at = coalesce(deleted_at, now()) where id = p_id;
  delete from public.expense_budgets where category_id = p_id;
  update public.expense_recurring set active = false where category_id = p_id and active;
end;
$$;

-- Sets (amount) or removes (null) a monthly budget.
create or replace function public.set_expense_budget(p_family_id uuid, p_category text, p_category_id uuid, p_amount numeric)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
begin
  if not private.has_family_role(p_family_id, array['owner', 'admin']::public.family_role[]) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  perform private.check_expense_category(p_family_id, p_category, p_category_id);
  if p_amount is null then
    delete from public.expense_budgets
     where family_id = p_family_id and (category = p_category or category_id = p_category_id);
    return;
  end if;
  if p_amount <= 0 or p_amount > 10000000 then
    raise exception 'invalid_input' using errcode = '22023';
  end if;
  insert into public.expense_budgets (family_id, category, category_id, amount, updated_by)
  values (p_family_id, p_category, p_category_id, p_amount, v_uid)
  on conflict (family_id, coalesce(category, category_id::text))
  do update set amount = excluded.amount, updated_by = excluded.updated_by, updated_at = now();
end;
$$;

-- ---------------------------------------------------------------- RPCs: settling up
-- p_from paid p_to back. Recorded by either of them or an owner/admin.
create or replace function public.record_expense_settlement(
  p_id uuid, p_family_id uuid, p_from uuid, p_to uuid, p_amount numeric,
  p_settled_on date default null, p_note text default null)
returns public.expense_settlements
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_s public.expense_settlements%rowtype;
  v_other uuid;
begin
  select * into v_s from public.expense_settlements where id = p_id;
  if v_s.id is not null then
    if v_s.created_by is distinct from v_uid then
      raise exception 'forbidden' using errcode = '42501';
    end if;
    return v_s;
  end if;
  if not private.is_family_member(p_family_id)
     or not (v_uid in (p_from, p_to) or private.has_family_role(p_family_id, array['owner', 'admin']::public.family_role[])) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_id is null or p_from is null or p_to is null or p_from = p_to or p_amount is null or p_amount <= 0
     or p_amount > 10000000 or (p_note is not null and char_length(p_note) > 300) then
    raise exception 'invalid_input' using errcode = '22023';
  end if;
  if private.family_role_of(p_family_id, p_from) is null or private.family_role_of(p_family_id, p_to) is null then
    raise exception 'member_not_found' using errcode = 'P0002';
  end if;
  insert into public.expense_settlements (id, family_id, from_user, to_user, amount, settled_on, note, created_by)
  values (p_id, p_family_id, p_from, p_to, p_amount,
          coalesce(p_settled_on, (now() at time zone 'Asia/Kuala_Lumpur')::date),
          nullif(btrim(coalesce(p_note, '')), ''), v_uid)
  returning * into v_s;
  for v_other in select u from unnest(array[p_from, p_to]) u where u <> v_uid loop
    perform private.notify(
      array[v_other], p_family_id, 'expense', 'settle:' || p_id || ':' || v_other,
      jsonb_build_object(
        'ms', jsonb_build_object('title', 'Hutang belanja dilunaskan',
                                 'body', private.display_name(p_from) || ' membayar ' || private.money(p_amount)
                                         || ' kepada ' || private.display_name(p_to)),
        'en', jsonb_build_object('title', 'Expense debt settled',
                                 'body', private.display_name(p_from) || ' paid ' || private.money(p_amount)
                                         || ' to ' || private.display_name(p_to))),
      jsonb_build_object('route', '/expenses/balances', 'tag', 'settle', 'channel', 'family'),
      v_uid);
  end loop;
  return v_s;
end;
$$;

create or replace function public.delete_expense_settlement(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_s public.expense_settlements%rowtype;
begin
  select * into v_s from public.expense_settlements where id = p_id for update;
  if v_s.id is null then
    return;
  end if;
  if not private.is_family_member(v_s.family_id)
     or not (v_s.created_by is not distinct from v_uid
             or private.has_family_role(v_s.family_id, array['owner', 'admin']::public.family_role[])) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  delete from public.expense_settlements where id = p_id;
end;
$$;

-- Who owes whom in a family, after settlements (one row per pair, the
-- debtor first). SECURITY INVOKER: RLS applies.
create or replace function public.expense_balances(p_family_id uuid)
returns table (from_user uuid, to_user uuid, amount numeric)
language sql
stable
security invoker
set search_path = ''
as $$
  with d as (
    select s.user_id as a, e.paid_by as b, s.amount as amt
      from public.expense_shares s
      join public.expenses e on e.id = s.expense_id
     where e.family_id = p_family_id and e.scope = 'family' and e.paid_by is not null and s.user_id <> e.paid_by
    union all
    select t.from_user, t.to_user, -t.amount
      from public.expense_settlements t
     where t.family_id = p_family_id
  ), n as (
    select least(a, b) as x, greatest(a, b) as y, sum(case when a < b then amt else -amt end) as v
      from d group by 1, 2
  )
  select case when v > 0 then x else y end, case when v > 0 then y else x end, abs(v)
    from n where v <> 0
   order by 3 desc;
$$;

-- ---------------------------------------------------------------- RPCs: recurring
create or replace function public.save_recurring_expense(
  p_id uuid,
  p_family_id uuid,
  p_scope text,
  p_amount numeric,
  p_category text,
  p_category_id uuid,
  p_description text,
  p_frequency text,
  p_next_on date,
  p_active boolean default true)
returns public.expense_recurring
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_r public.expense_recurring%rowtype;
  v_today date := (now() at time zone 'Asia/Kuala_Lumpur')::date;
begin
  if p_id is null or p_amount is null or p_amount <= 0 or p_amount > 10000000 or p_next_on is null
     or p_scope not in ('family', 'personal') or p_frequency not in ('weekly', 'monthly', 'yearly')
     or char_length(btrim(coalesce(p_description, ''))) not between 1 and 120
     or p_next_on < v_today - 31 then
    raise exception 'invalid_input' using errcode = '22023';
  end if;
  select * into v_r from public.expense_recurring where id = p_id for update;
  if v_r.id is null then
    if not private.is_family_member(p_family_id) then
      raise exception 'forbidden' using errcode = '42501';
    end if;
    if (select count(*) from public.expense_recurring where family_id = p_family_id and created_by = v_uid) >= 50 then
      raise exception 'limit_reached' using errcode = '22023';
    end if;
  elsif not private.is_family_member(v_r.family_id)
        or not (v_r.created_by is not distinct from v_uid
                or (v_r.scope = 'family'
                    and private.has_family_role(v_r.family_id, array['owner', 'admin']::public.family_role[])))
        or v_r.family_id <> p_family_id or v_r.scope <> p_scope then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  perform private.check_expense_category(p_family_id, p_category, p_category_id);
  if v_r.id is null then
    insert into public.expense_recurring (id, family_id, scope, amount, category, category_id, description, frequency,
                                          anchor_day, next_on, active, created_by)
    values (p_id, p_family_id, p_scope, p_amount, p_category, p_category_id, btrim(p_description), p_frequency,
            extract(day from p_next_on)::int, p_next_on, coalesce(p_active, true), v_uid)
    returning * into v_r;
  else
    update public.expense_recurring
       set amount = p_amount, category = p_category, category_id = p_category_id, description = btrim(p_description),
           frequency = p_frequency, anchor_day = extract(day from p_next_on)::int, next_on = p_next_on,
           active = coalesce(p_active, true), revision = revision + 1
     where id = p_id
    returning * into v_r;
  end if;
  -- due today (or earlier): record now rather than waiting for the daily job
  if v_r.active and v_r.next_on <= v_today then
    perform private.run_recurring_expense(p_id, v_today);
    select * into v_r from public.expense_recurring where id = p_id;
  end if;
  return v_r;
end;
$$;

-- Removes the template; expenses it already recorded stay.
create or replace function public.delete_recurring_expense(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_uid();
  v_r public.expense_recurring%rowtype;
begin
  select * into v_r from public.expense_recurring where id = p_id for update;
  if v_r.id is null then
    return;
  end if;
  if not private.is_family_member(v_r.family_id)
     or not (v_r.created_by is not distinct from v_uid
             or (v_r.scope = 'family'
                 and private.has_family_role(v_r.family_id, array['owner', 'admin']::public.family_role[]))) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  delete from public.expense_recurring where id = p_id;
end;
$$;

do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure as sig from pg_proc p
    where p.pronamespace = 'public'::regnamespace
      and p.proname in ('save_expense', 'delete_expense', 'save_expense_category', 'delete_expense_category',
                        'set_expense_budget', 'record_expense_settlement', 'delete_expense_settlement',
                        'expense_balances', 'save_recurring_expense', 'delete_recurring_expense')
  loop
    execute format('revoke all on function %s from public, anon', r.sig);
    execute format('grant execute on function %s to authenticated', r.sig);
  end loop;
end;
$$;

do $$
begin
  perform cron.schedule('familysync-recurring-expenses', '25 0 * * *', 'select private.dispatch_recurring_expenses()');
exception when others then
  raise notice 'pg_cron not available: %', sqlerrm;
end;
$$;
