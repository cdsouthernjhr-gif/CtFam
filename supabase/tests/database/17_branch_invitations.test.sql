-- FamilySync — branch invitations: invite a person of the tree to start a
-- branch family; their branch moves there; unlinking moves it back.
begin;
select no_plan();

select tests.create_user('ba@test.local', 'Owner') as ua \gset
select tests.create_user('bb@test.local', 'Badrul') as ub \gset
select tests.create_user('bk@test.local', 'Kakak') as uk \gset
select tests.create_user('bx@test.local', 'Lain') as ux \gset
select tests.authenticate_as(:'ua');
select public.create_family('Keluarga Besar') as f1 \gset
select code as inv from public.create_invitation(:'f1', 5, 24) \gset
select tests.authenticate_as(:'ub'); select public.redeem_invitation(:'inv');

select gen_random_uuid() as atok, gen_random_uuid() as opah, gen_random_uuid() as kakak, gen_random_uuid() as ipar,
       gen_random_uuid() as bapa_ipar, gen_random_uuid() as adik, gen_random_uuid() as c1, gen_random_uuid() as c1sp,
       gen_random_uuid() as c2, gen_random_uuid() as g1 \gset
select tests.authenticate_as(:'ua');
select public.upsert_person(:'atok', :'f1', 'Atok', 'male', '1930-01-01');
select public.upsert_person(:'opah', :'f1', 'Opah', 'female', '1932-01-01');
select public.upsert_person(:'kakak', :'f1', 'Kakak', 'female', '1960-01-01');
select public.upsert_person(:'ipar', :'f1', 'Abang Ipar', 'male', '1958-01-01');
select public.upsert_person(:'bapa_ipar', :'f1', 'Bapa Ipar', 'male', '1930-06-01');
select public.upsert_person(:'adik', :'f1', 'Adik', 'male', '1965-01-01');
select public.upsert_person(:'c1', :'f1', 'Cucu Satu', 'male', '1985-01-01');
select public.upsert_person(:'c1sp', :'f1', 'Isteri Cucu', 'female', '1986-01-01');
select public.upsert_person(:'c2', :'f1', 'Cucu Dua', 'female', '1988-01-01');
select public.upsert_person(:'g1', :'f1', 'Cicit', 'male', '2010-01-01');
select public.propose_relation(gen_random_uuid(), :'f1', 'spouse', :'atok', :'opah');
select public.propose_relation(gen_random_uuid(), :'f1', 'parent', :'atok', :'kakak');
select public.propose_relation(gen_random_uuid(), :'f1', 'parent', :'atok', :'adik');
select public.propose_relation(gen_random_uuid(), :'f1', 'spouse', :'kakak', :'ipar');
select public.propose_relation(gen_random_uuid(), :'f1', 'parent', :'bapa_ipar', :'ipar');
select public.propose_relation(gen_random_uuid(), :'f1', 'parent', :'kakak', :'c1');
select public.propose_relation(gen_random_uuid(), :'f1', 'parent', :'ipar', :'c1');
select public.propose_relation(gen_random_uuid(), :'f1', 'parent', :'kakak', :'c2');
select public.propose_relation(gen_random_uuid(), :'f1', 'spouse', :'c1', :'c1sp');
select public.propose_relation(gen_random_uuid(), :'f1', 'parent', :'c1', :'g1');
-- a photo of Cucu Dua uploaded by the main family before the move
insert into storage.objects (bucket_id, name) values ('tree-photos', :'f1' || '/' || :'c2' || '/p.jpg');
select public.set_person_photo(:'c2', :'f1' || '/' || :'c2' || '/p.jpg');

-- ---------------------------------------------------------------- inviting
select tests.authenticate_as(:'ub');
select throws_ok(format($$ select public.create_branch_invitation(%L) $$, :'kakak'), '42501', null,
  'a plain member cannot invite a branch');
select tests.authenticate_as(:'ua');
select code as bcode from public.create_branch_invitation(:'kakak') \gset
select is((select count(*)::int from public.branch_invitations where person_id = :'kakak'), 1, 'admins see the invitation');
select ok((select token_hash <> private.hash_invite_code(:'bcode') from public.branch_invitations where person_id = :'kakak'),
  'branch codes are hashed apart from family invitations');

select tests.authenticate_as(:'uk');
select is((select count(*)::int from public.preview_invitation(:'bcode')), 0, 'a branch code is not a family invitation');
select is((select person_name from public.preview_branch_invitation(:'bcode')), 'Kakak', 'preview names the person');
select is((select people_count from public.preview_branch_invitation(:'bcode')), 6,
  'branch = Kakak, her husband, children, the son''s wife and the grandchild (not her husband''s father, not her brother)');
select is((select count(*)::int from public.branch_invitations), 0, 'the invitee cannot list invitations');

-- ---------------------------------------------------------------- redeeming
select (public.redeem_branch_invitation(:'bcode', 'Keluarga Kakak')) ->> 'family_id' as fk \gset
select isnt(:'fk'::uuid, null::uuid, 'redeemed: a branch family was created');
select is((select role::text from public.family_members where family_id = :'fk' and user_id = :'uk'), 'owner', 'Kakak owns it');
select is((select status from public.family_links where child_family_id = :'fk'), 'active', 'linked under the main family at once');
select is((select user_id from public.family_persons where id = :'kakak'), :'uk'::uuid, 'her account is linked to her record');
select is((select count(*)::int from public.family_persons where family_id = :'fk'), 6, 'six records moved to the branch');
select is((select count(*)::int from public.family_persons where family_id = :'f1'), 4, 'Atok, Opah, Adik and the in-law''s father stay');
select is((public.redeem_branch_invitation(:'bcode', 'Keluarga Kakak')) ->> 'family_id', :'fk', 'redeeming again is harmless');
select is((select count(*)::int from public.family_persons), 10, 'the branch still sees the whole clan (2a)');

-- relations follow their people and stay confirmed
select is((select row(family_id, other_family_id, status)::text from public.family_relations where person_a = :'atok' and person_b = :'kakak'),
  row(:'f1'::uuid, :'fk'::uuid, 'confirmed')::text, 'Atok -> Kakak spans both families, still confirmed');
select is((select row(family_id, other_family_id)::text from public.family_relations where person_a = :'kakak' and person_b = :'c1'),
  row(:'fk'::uuid, null::uuid)::text, 'inside the branch');

-- who edits now (1a)
select lives_ok(format($$ select public.upsert_person(%L, %L, 'Cucu Dua binti Ipar', 'female', '1988-01-01') $$, :'c2', :'fk'),
  'the branch owner edits her branch');
select lives_ok(format($$ select public.upsert_person(gen_random_uuid(), %L, 'Cicit Baru', 'female', '2015-01-01') $$, :'fk'),
  'and adds people to it');
select tests.authenticate_as(:'ua');
select throws_ok(format($$ select public.upsert_person(%L, %L, 'X', 'female', '1988-01-01') $$, :'c2', :'f1'), '42501', null,
  'the main family no longer edits moved records');
select tests.authenticate_as(:'uk');
select is((select count(*)::int from storage.objects where bucket_id = 'tree-photos' and name like '%/p.jpg'), 1,
  'the earlier photo stays readable');
with d as (delete from storage.objects where bucket_id = 'tree-photos' and name like '%/p.jpg' returning 1) select count(*) as deleted from d \gset
select is(:deleted::int, 1, 'and the branch can replace/delete it');

-- used / other people
select tests.authenticate_as(:'ux');
select is((public.redeem_branch_invitation(:'bcode', 'X')) ->> 'status', 'used', 'single use');
select is((public.redeem_branch_invitation('AAAA-BBBB-CCCC-DDDD', 'X')) ->> 'status', 'invalid', 'unknown code');

-- someone already linked
select tests.authenticate_as(:'ua');
select public.link_person_account(:'adik', :'ub');
select code as bcode2 from public.create_branch_invitation(:'adik') \gset
select tests.authenticate_as(:'ux');
select is((public.redeem_branch_invitation(:'bcode2', 'Keluarga Adik')) ->> 'status', 'already_in_tree',
  'a record linked to another account cannot be taken');
select tests.authenticate_as(:'ua');
select public.revoke_branch_invitation(id) from public.branch_invitations where person_id = :'adik';
select tests.authenticate_as(:'ub');
select is((select count(*)::int from public.preview_branch_invitation(:'bcode2')), 0, 'revoked codes do not preview');
select is((public.redeem_branch_invitation(:'bcode2', 'Keluarga Adik')) ->> 'status', 'revoked', 'or redeem');

-- ---------------------------------------------------------------- hand over to an existing branch
select tests.authenticate_as(:'ub');
select public.create_family('Keluarga Adik') as f2 \gset
select (public.request_family_link(:'f1', :'f2')).id as link2 \gset
select tests.authenticate_as(:'ua'); select public.respond_family_link(:'link2', true);
select tests.authenticate_as(:'ub');
select throws_ok(format($$ select public.transfer_branch(%L, %L) $$, :'adik', :'f2'), '42501', null,
  'only an admin of the person''s family hands a branch over');
select tests.authenticate_as(:'ua');
select is(public.transfer_branch(:'adik', :'f2'), 1, 'admin hands Adik to his linked family');
select tests.authenticate_as(:'uk');
select throws_ok(format($$ select public.transfer_branch(%L, %L) $$, :'atok', :'fk'), '42501', null,
  'a branch cannot pull records from the main family');
select tests.authenticate_as(:'ua');
select throws_ok(format($$ select public.transfer_branch(%L, %L) $$, :'opah', gen_random_uuid()), '22023', 'not_a_branch',
  'only to a family linked directly under yours');

-- ---------------------------------------------------------------- unlinking gives records back (4a)
select tests.authenticate_as(:'uk');
select public.remove_family_link(id) from public.family_links where child_family_id = :'fk';
select tests.clear_authentication();  -- the two families no longer see each other
select is((select count(*)::int from public.family_persons where family_id = :'f1' and id in (:'kakak', :'ipar', :'c1', :'c1sp', :'c2', :'g1')), 6,
  'the six moved records are back in the main family');
select is((select count(*)::int from public.family_persons where family_id = :'fk'), 1, 'what the branch added stays with the branch');
select is((select row(family_id, other_family_id)::text from public.family_relations where person_a = :'atok' and person_b = :'kakak'),
  row(:'f1'::uuid, null::uuid)::text, 'relations follow back');
select is((select count(*)::int from public.branch_transfers where to_family_id = :'fk'), 0, 'transfer records cleared');

-- deleting a branch family also gives records back
select tests.authenticate_as(:'ub');
select public.delete_family(:'f2', 'Keluarga Adik');
select is((select family_id from public.family_persons where id = :'adik'), :'f1'::uuid, 'deleting the branch returns Adik');

select * from finish();
rollback;
