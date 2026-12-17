-- FamilySync — family expenses: family vs personal privacy, who may edit,
-- receipts, splits and balances, settling up, categories, budget alerts,
-- recurring expenses.
begin;
select no_plan();

select tests.create_user('xa@test.local', 'Ayah') as ua \gset
select tests.create_user('xb@test.local', 'Ibu') as ub \gset
select tests.create_user('xc@test.local', 'Anak') as uc \gset
select tests.create_user('xe@test.local', 'Luar') as ue \gset

select tests.authenticate_as(:'ua');
select public.create_family('Keluarga Belanja') as f1 \gset
select code as inv from public.create_invitation(:'f1', 10, 24) \gset
select tests.authenticate_as(:'ub'); select public.redeem_invitation(:'inv');
select tests.authenticate_as(:'uc'); select public.redeem_invitation(:'inv');
select tests.authenticate_as(:'ue'); select public.create_family('Luar') as f2 \gset

select gen_random_uuid() as e1, gen_random_uuid() as e2, gen_random_uuid() as e3, gen_random_uuid() as pe1,
       gen_random_uuid() as s1, gen_random_uuid() as c1, gen_random_uuid() as c2, gen_random_uuid() as r1,
       gen_random_uuid() as r2, (now() at time zone 'Asia/Kuala_Lumpur')::date as today \gset

-- ---------------------------------------------------------------- receipts storage
select tests.authenticate_as(:'ub');
select lives_ok(format($$ insert into storage.objects (bucket_id, name, owner) values ('expense-receipts', '%s/%s/r1.jpg', %L) $$,
  :'f1', :'e1', :'ub'), 'a member uploads a receipt for a new expense');
select throws_ok(format($$ insert into storage.objects (bucket_id, name) values ('expense-receipts', '%s/r.jpg') $$, :'f1'),
  '42501', null, 'the path needs the expense folder');
select tests.authenticate_as(:'ue');
select throws_ok(format($$ insert into storage.objects (bucket_id, name) values ('expense-receipts', '%s/%s/x.jpg') $$, :'f1', :'e2'),
  '42501', null, 'outsiders cannot upload into the family');

-- ---------------------------------------------------------------- save (family + personal)
select tests.authenticate_as(:'ub');
select lives_ok(format($$ select public.save_expense(%L, %L, 'personal', 12.50, %L, 'food', null, ' Kopi ') $$,
  :'pe1', :'f1', :'today'), 'a personal expense');
select lives_ok(format($$ select public.save_expense(%L, %L, 'family', 300, %L, 'bills', null, 'Sewa homestay', null,
  array['%s/%s/r1.jpg'], null, '[{"user_id": "%s", "amount": 100}, {"user_id": "%s", "amount": 100}, {"user_id": "%s", "amount": 100}]') $$,
  :'e1', :'f1', :'today', :'f1', :'e1', :'ua', :'ub', :'uc'), 'a family expense, split three ways, with a receipt');
select is((select paid_by from public.expenses where id = :'e1'), :'ub'::uuid, 'the recorder paid by default');
select is((select description from public.expenses where id = :'pe1'), 'Kopi', 'text is trimmed');

select throws_ok(format($$ select public.save_expense(%L, %L, 'family', 300, %L, 'bills', null, 'x', null, '{}', null,
  '[{"user_id": "%s", "amount": 100}]') $$, :'e2', :'f1', :'today', :'ua'), '22023', null, 'shares must add up to the amount');
select throws_ok(format($$ select public.save_expense(%L, %L, 'family', 100, %L, 'bills', null, 'x', null, '{}', null,
  '[{"user_id": "%s", "amount": 100}]') $$, :'e2', :'f1', :'today', :'ue'), 'P0002', null, 'only family members share');
select throws_ok(format($$ select public.save_expense(%L, %L, 'family', 10, %L, 'kucing', null, 'x') $$, :'e2', :'f1', :'today'),
  '22023', null, 'unknown category');
select throws_ok(format($$ select public.save_expense(%L, %L, 'personal', 10, %L, 'food', null, 'x', null, '{}', %L) $$,
  :'e2', :'f1', :'today', :'ub'), '22023', null, 'personal expenses are not split or paid for others');
select throws_ok(format($$ select public.save_expense(%L, %L, 'family', 10, %L, 'food', null, 'x', null, array['%s/%s/r1.jpg']) $$,
  :'e2', :'f1', :'today', :'f1', :'e1'), '22023', null, 'a receipt from another expense is refused');
select throws_ok(format($$ select public.save_expense(%L, %L, 'family', 10, %L, 'food', null, 'x') $$,
  :'e2', :'f1', (:'today'::date + 5)), '22023', null, 'no future dates');
select tests.authenticate_as(:'ue');
select throws_ok(format($$ select public.save_expense(%L, %L, 'family', 10, %L, 'food', null, 'x') $$, :'e2', :'f1', :'today'),
  '42501', null, 'outsiders cannot record');

-- ---------------------------------------------------------------- privacy (1c)
select tests.authenticate_as(:'uc');
select is((select count(*)::int from public.expenses), 1, 'members see family expenses only');
select is((select count(*)::int from public.expense_shares where expense_id = :'e1'), 3, 'and their split');
select is((select count(*)::int from public.notifications where type = 'expense' and data ->> 'route' = '/expenses/balances'), 1,
  'a member is told their share');
select ok(private.can_read_expense_file(:'f1' || '/' || :'e1' || '/r1.jpg'), 'members read the receipt');
select tests.authenticate_as(:'ua');
select is((select count(*)::int from public.expenses where id = :'pe1'), 0, 'even the owner cannot see a personal expense');
select tests.authenticate_as(:'ub');
select is((select count(*)::int from public.expenses), 2, 'the recorder sees their personal expense');
select tests.authenticate_as(:'ue');
select is((select count(*)::int from public.expenses), 0, 'outsiders see nothing');

-- ---------------------------------------------------------------- edit rights (6a)
select tests.authenticate_as(:'uc');
select throws_ok(format($$ select public.save_expense(%L, %L, 'family', 1, %L, 'bills', null, 'x') $$, :'e1', :'f1', :'today'),
  '42501', null, 'other members cannot edit');
select throws_ok(format($$ select public.delete_expense(%L) $$, :'e1'), '42501', null, 'or delete');
select tests.authenticate_as(:'ua');
select throws_ok(format($$ select public.save_expense(%L, %L, 'personal', 1, %L, 'food', null, 'x') $$, :'pe1', :'f1', :'today'),
  '42501', null, 'admins cannot touch personal expenses');
select throws_ok(format($$ select public.save_expense(%L, %L, 'personal', 300, %L, 'bills', null, 'x') $$, :'e1', :'f1', :'today'),
  '22023', null, 'the scope cannot change');
select throws_ok(format($$ select public.save_expense(%L, %L, 'family', 300, %L, 'bills', null, 'x', null, '{}', null, null, 7) $$,
  :'e1', :'f1', :'today'), 'P0409', null, 'a stale revision is refused');
select lives_ok(format($$ select public.save_expense(%L, %L, 'family', 300, %L, 'bills', null, 'Sewa homestay', null,
  array['%s/%s/r1.jpg'], null, '[{"user_id": "%s", "amount": 150}, {"user_id": "%s", "amount": 150}]', 1) $$,
  :'e1', :'f1', :'today', :'f1', :'e1', :'ub', :'uc'), 'an owner edits a family expense');
select is((select revision from public.expenses where id = :'e1'), 2, 'revision bumped');

-- ---------------------------------------------------------------- balances + settling (4a)
select tests.authenticate_as(:'uc');
select results_eq(format($$ select from_user, to_user, amount from public.expense_balances(%L) $$, :'f1'),
  format($$ values (%L::uuid, %L::uuid, 150.00::numeric) $$, :'uc', :'ub'), 'Anak owes Ibu 150');
select lives_ok(format($$ select public.record_expense_settlement(%L, %L, %L, %L, 50) $$, :'s1', :'f1', :'uc', :'ub'),
  'the debtor records paying back');
select results_eq(format($$ select amount from public.expense_balances(%L) $$, :'f1'), $$ values (100.00::numeric) $$,
  'the balance goes down');
select throws_ok(format($$ select public.record_expense_settlement(%L, %L, %L, %L, 5) $$, gen_random_uuid(), :'f1', :'ua', :'ub'),
  '42501', null, 'members cannot record for two other people');
select tests.authenticate_as(:'ub');
select is((select count(*)::int from public.notifications where data ->> 'tag' = 'settle'), 1, 'the creditor is told');
select throws_ok(format($$ select public.delete_expense_settlement(%L) $$, :'s1'), '42501', null,
  'only its recorder or an admin removes a settlement');
select tests.authenticate_as(:'ue');
select throws_ok(format($$ select public.record_expense_settlement(%L, %L, %L, %L, 5) $$, gen_random_uuid(), :'f1', :'ue', :'ub'),
  '42501', null, 'outsiders cannot settle');
select is((select count(*)::int from public.expense_balances(:'f1')), 0, 'outsiders see no balances');

-- ---------------------------------------------------------------- categories + budgets (2a, 3a)
select tests.authenticate_as(:'uc');
select throws_ok(format($$ select public.save_expense_category(%L, %L, 'Kucing') $$, :'c1', :'f1'), '42501', null,
  'members cannot add categories');
select throws_ok(format($$ select public.set_expense_budget(%L, 'bills', null, 400) $$, :'f1'), '42501', null,
  'or budgets');
select tests.authenticate_as(:'ua');
select lives_ok(format($$ select public.save_expense_category(%L, %L, ' Kucing ', 'pets') $$, :'c1', :'f1'), 'an admin adds a category');
select throws_ok(format($$ select public.save_expense_category(%L, %L, 'kucing') $$, :'c2', :'f1'), '23505', null,
  'names are unique');
select lives_ok(format($$ select public.set_expense_budget(%L, 'bills', null, 400) $$, :'f1'), 'a monthly budget');
select lives_ok(format($$ select public.set_expense_budget(%L, null, %L, 100) $$, :'f1', :'c1'), 'also for a family category');
select lives_ok(format($$ select public.set_expense_budget(%L, 'bills', null, 400) $$, :'f1'), 'setting it again updates it');
select is((select count(*)::int from public.expense_budgets where family_id = :'f1'), 2, 'one budget per category');

select tests.authenticate_as(:'uc');
select public.save_expense(:'e2', :'f1', 'family', 30, :'today', 'bills', null, 'Air');  -- 330 of 400 = 82%
select public.save_expense(:'e3', :'f1', 'family', 20, :'today', 'bills', null, 'Elektrik');  -- 350, still the same level
select tests.clear_authentication(); reset role;
select is((select count(*)::int from public.notifications where dedupe_key like 'budget:%:80'), 3,
  'at 80% every member is told once');
select is((select title from public.notifications where dedupe_key like 'budget:%:80' and user_id = :'ub'),
  'Bajet hampir habis: Bil & utiliti', 'budget alert text');
select tests.authenticate_as(:'uc');
select public.save_expense(gen_random_uuid(), :'f1', 'family', 60, :'today', 'bills', null, 'Internet');  -- 410
select public.save_expense(gen_random_uuid(), :'f1', 'personal', 999, :'today', 'bills', null, 'Peribadi');
select tests.clear_authentication(); reset role;
select is((select count(*)::int from public.notifications where dedupe_key like 'budget:%:100'), 3, 'and again at 100%');
select is((select count(*)::int from public.notifications where dedupe_key like 'budget:%'), 6,
  'personal expenses do not count towards the budget');

select tests.authenticate_as(:'ub');
select lives_ok(format($$ select public.save_expense(gen_random_uuid(), %L, 'family', 5, %L, null, %L, 'Makanan kucing') $$,
  :'f1', :'today', :'c1'), 'members use family categories');
select tests.authenticate_as(:'ua');
select lives_ok(format($$ select public.delete_expense_category(%L) $$, :'c1'), 'an admin removes a category');
select is((select count(*)::int from public.expense_budgets where category_id = :'c1'), 0, 'its budget goes too');
select is((select count(*)::int from public.expenses where category_id = :'c1'), 1, 'its expenses stay');
select throws_ok(format($$ select public.save_expense(gen_random_uuid(), %L, 'family', 5, %L, null, %L, 'x') $$,
  :'f1', :'today', :'c1'), '22023', null, 'a removed category is no longer offered');
select lives_ok(format($$ select public.set_expense_budget(%L, 'bills', null, null) $$, :'f1'), 'a budget is removed with null');

-- ---------------------------------------------------------------- recurring
select tests.clear_authentication(); reset role;
select is(private.next_recurring_date('2027-01-31', 'monthly', 31), '2027-02-28'::date, 'monthly keeps the end of month');
select is(private.next_recurring_date('2027-02-28', 'monthly', 31), '2027-03-31'::date, 'and goes back to the 31st');
select is(private.next_recurring_date('2028-02-29', 'yearly', 29), '2029-02-28'::date, 'yearly on 29 February');
select is(private.next_recurring_date('2027-01-01', 'weekly', 1), '2027-01-08'::date, 'weekly');

select tests.authenticate_as(:'ub');
select lives_ok(format($$ select public.save_recurring_expense(%L, %L, 'family', 120, 'bills', null, 'Bil elektrik', 'monthly', %L) $$,
  :'r1', :'f1', :'today'), 'a monthly bill starting today');
select is((select count(*)::int from public.expenses where recurring_id = :'r1'), 1, 'is recorded straight away');
select ok((select next_on from public.expense_recurring where id = :'r1') between :'today'::date + 28 and :'today'::date + 31,
  'and moves to next month');
select lives_ok(format($$ select public.save_recurring_expense(%L, %L, 'personal', 40, 'transport', null, 'Tol', 'weekly', %L) $$,
  :'r2', :'f1', (:'today'::date + 3)), 'a personal weekly one, starting later');
select is((select count(*)::int from public.expenses where recurring_id = :'r2'), 0, 'not recorded before its day');
select tests.authenticate_as(:'ua');
select is((select count(*)::int from public.expense_recurring), 1, 'others do not see personal recurring expenses');
select tests.authenticate_as(:'uc');
select throws_ok(format($$ select public.delete_recurring_expense(%L) $$, :'r1'), '42501', null,
  'other members cannot change someone''s recurring expense');

select tests.clear_authentication(); reset role;
select is(private.dispatch_recurring_expenses(:'today'::date + 10), 2, 'the daily job records what is due (one weekly, catch-up)');
select is((select count(*)::int from public.expenses where recurring_id = :'r2'), 2, 'two weeks of tolls');
select is((select count(*)::int from public.notifications where user_id = :'ub' and data ->> 'tag' = 'recurring'), 2,
  'the owner is told each time');
select is(private.dispatch_recurring_expenses(:'today'::date + 10), 0, 'running again adds nothing');

-- ---------------------------------------------------------------- delete + receipts
select tests.authenticate_as(:'ub');
select is(public.delete_expense(:'e1'), array[:'f1' || '/' || :'e1' || '/r1.jpg'], 'deleting returns the receipts');
select is((select count(*)::int from public.expense_shares where expense_id = :'e1'), 0, 'shares go with it');
delete from storage.objects where bucket_id = 'expense-receipts' and name = :'f1' || '/' || :'e1' || '/r1.jpg';
select tests.clear_authentication(); reset role;
select is((select count(*)::int from storage.objects where bucket_id = 'expense-receipts'), 0, 'then the receipt file is removed');

select * from finish();
rollback;
