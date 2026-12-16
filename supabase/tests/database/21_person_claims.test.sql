-- FamilySync — "Is this you?": claiming an existing family-tree record.
begin;
select no_plan();

select tests.create_user('ca@claim.local', 'Owner') as ua \gset
select tests.create_user('cb@claim.local', 'Danish') as ub \gset
select tests.create_user('cc@claim.local', 'Chong') as uc \gset
select tests.create_user('ce@claim.local', 'Luar') as ue \gset
select tests.authenticate_as(:'ua');
select public.create_family('Keluarga Tuntut') as f1 \gset
select code as inv from public.create_invitation(:'f1', 5, 24) \gset
select tests.authenticate_as(:'ub'); select public.redeem_invitation(:'inv');
select tests.authenticate_as(:'uc'); select public.redeem_invitation(:'inv');
select tests.authenticate_as(:'ue'); select public.create_family('Lain');
select tests.clear_authentication();
delete from public.notifications;

select gen_random_uuid() as danish, gen_random_uuid() as other \gset
select tests.authenticate_as(:'ua');
select public.upsert_person(:'danish', :'f1', 'Ahmad Danish Aiman', 'male', '1999-04-17');
select public.upsert_person(:'other', :'f1', 'Orang Lain', 'male', '1990-01-01');

-- claim
select tests.authenticate_as(:'ue');
select throws_ok(format($$ select public.claim_person(%L) $$, :'danish'), '42501', null, 'outsiders cannot claim');
select tests.authenticate_as(:'ub');
select is((public.claim_person(:'danish')).status, 'pending', 'a member asks: pending');
select is((public.claim_person(:'danish')).status, 'pending', 'asking again is harmless');
select is((select count(*)::int from public.person_claims where user_id = :'ub'), 1, 'one claim');
select is((select user_id from public.family_persons where id = :'danish'), null::uuid, 'not linked yet');
select throws_ok(format($$ select public.review_person_claim(id, true) from public.person_claims where user_id = %L $$, :'ub'),
  '42501', null, 'the claimer cannot approve');
select tests.clear_authentication();
select is((select count(*)::int from public.notifications where dedupe_key like 'person-claim:%' and user_id = :'ua'), 1,
  'the owner is asked');

-- another member claims the same record; the owner approves Danish
select tests.authenticate_as(:'uc');
select is((public.claim_person(:'danish')).status, 'pending', 'someone else may also claim it');
select is((select count(*)::int from public.person_claims), 1, 'members only see their own claims');
select tests.authenticate_as(:'ua');
select is((select count(*)::int from public.person_claims where status = 'pending'), 2, 'admins see all claims');
select is((public.review_person_claim((select id from public.person_claims where user_id = :'ub'), true)).status, 'approved', 'approved');
select is((select user_id from public.family_persons where id = :'danish'), :'ub'::uuid, 'Danish is linked to his record');
select is((select status from public.person_claims where user_id = :'uc'), 'rejected', 'the other claim is closed');
select tests.clear_authentication();
select is((select count(*)::int from public.notifications where dedupe_key like 'person-claim-review:%' and user_id = :'ub'), 1,
  'Danish is told');

-- no duplicates
select tests.authenticate_as(:'ub');
select throws_ok(format($$ select public.claim_person(%L) $$, :'other'), '22023', 'already_linked',
  'one record per account per family');
select tests.authenticate_as(:'uc');
select throws_ok(format($$ select public.claim_person(%L) $$, :'danish'), '22023', 'already_linked',
  'a linked record cannot be claimed');

-- admins are linked at once
select tests.authenticate_as(:'ua');
select gen_random_uuid() as own \gset
select public.upsert_person(:'own', :'f1', 'Owner', 'male', '1970-01-01');
select is((public.claim_person(:'own')).status, 'approved', 'an admin claiming in their own family is linked at once');

-- reject path
select tests.authenticate_as(:'uc');
select public.claim_person(:'other');
select tests.authenticate_as(:'ua');
select is((public.review_person_claim((select id from public.person_claims where user_id = :'uc' and status = 'pending'), false)).status,
  'rejected', 'rejected');
select is((select user_id from public.family_persons where id = :'other'), null::uuid, 'not linked');

select * from finish();
rollback;
