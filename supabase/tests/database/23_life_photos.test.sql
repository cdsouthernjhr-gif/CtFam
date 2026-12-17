-- FamilySync — photos by year: who may add, tag, edit, untag and delete;
-- clan-wide reading; storage rules; merges move tags; daily memories.
begin;
select no_plan();

select tests.create_user('la@test.local', 'Pemilik') as ua \gset
select tests.create_user('lb@test.local', 'Hasan') as ub \gset
select tests.create_user('lc@test.local', 'Tiada Rekod') as uc \gset
select tests.create_user('ld@test.local', 'Cabang') as ud \gset
select tests.create_user('le@test.local', 'Luar') as ue \gset
select tests.create_user('lf@test.local', 'Ahli Cabang') as uf \gset

select tests.authenticate_as(:'ua');
select public.create_family('Keluarga Gambar') as f1 \gset
select code as inv from public.create_invitation(:'f1', 10, 24) \gset
select tests.authenticate_as(:'ub'); select public.redeem_invitation(:'inv');
select tests.authenticate_as(:'uc'); select public.redeem_invitation(:'inv');
select tests.authenticate_as(:'ud'); select public.redeem_invitation(:'inv');
select public.create_family('Cabang') as f3 \gset
select code as inv3 from public.create_invitation(:'f3', 10, 24) \gset
select (public.request_family_link(:'f1', :'f3')).id as link \gset
select tests.authenticate_as(:'ua'); select public.respond_family_link(:'link', true);
select tests.authenticate_as(:'uf'); select public.redeem_invitation(:'inv3');
select tests.authenticate_as(:'ue'); select public.create_family('Luar') as f2 \gset

select gen_random_uuid() as hasan, gen_random_uuid() as siti, gen_random_uuid() as dani, gen_random_uuid() as dup,
       gen_random_uuid() as luar \gset
select tests.authenticate_as(:'ua');
select public.upsert_person(:'hasan', :'f1', 'Hasan', 'male', '1980-05-05');
select public.upsert_person(:'siti', :'f1', 'Siti', 'female', '1982-07-07');
select public.upsert_person(:'dup', :'f1', 'Hasan B', 'male', '1980-05-05');
select public.link_person_account(:'hasan', :'ub');
select tests.authenticate_as(:'ud');
select public.upsert_person(:'dani', :'f3', 'Dani', 'male', '2000-01-01');
select tests.authenticate_as(:'ue');
select public.upsert_person(:'luar', :'f2', 'Luar', 'male', '1990-01-01');

-- ---------------------------------------------------------------- storage
select tests.authenticate_as(:'ub');
select lives_ok(format($$ insert into storage.objects (bucket_id, name, owner) values ('life-photos', '%s/p1.jpg', %L) $$, :'f1', :'ub'),
  'a member uploads into their family folder');
select throws_ok(format($$ insert into storage.objects (bucket_id, name) values ('life-photos', '%s/x/p.jpg') $$, :'f1'),
  '42501', null, 'nested paths are refused');
select tests.authenticate_as(:'ue');
select throws_ok(format($$ insert into storage.objects (bucket_id, name) values ('life-photos', '%s/z.jpg') $$, :'f1'),
  '42501', null, 'outsiders cannot upload into the family folder');

-- ---------------------------------------------------------------- add (4a)
select gen_random_uuid() as p1, gen_random_uuid() as p2, gen_random_uuid() as p3 \gset
select tests.authenticate_as(:'ub');
select throws_ok(format($$ select public.add_life_photo(%L, %L, '%s/p1.jpg', 1995, 'year', null, 'x', array[%L]::uuid[]) $$,
  :'p1', :'f1', :'f1', :'siti'), '42501', null, 'a member cannot add a photo of someone else only');
select lives_ok(format($$ select public.add_life_photo(%L, %L, '%s/p1.jpg', 1987, 'decade', null, ' Raya ', array[%L, %L]::uuid[], 800, 600) $$,
  :'p1', :'f1', :'f1', :'hasan', :'siti'), 'a member adds a photo of themself, tagging others too');
select is((select year::int || ' ' || date_precision || ' ' || caption from public.life_photos where id = :'p1'), '1980 decade Raya',
  'decade rounded down, caption trimmed');
select is((select count(*)::int from public.life_photo_people where photo_id = :'p1'), 2, 'two people tagged');
select lives_ok(format($$ select public.add_life_photo(%L, %L, '%s/p1.jpg', 1987, 'decade', null, null, array[%L]::uuid[]) $$,
  :'p1', :'f1', :'f1', :'hasan'), 'a retry of the same id is harmless');

select tests.authenticate_as(:'uc');
insert into storage.objects (bucket_id, name, owner) values ('life-photos', :'f1' || '/c.jpg', :'uc');
select throws_ok(format($$ select public.add_life_photo(%L, %L, '%s/c.jpg', 2000, 'year', null, null, array[%L]::uuid[]) $$,
  :'p2', :'f1', :'f1', :'hasan'), '42501', null, 'a member without a record cannot add photos of others');

select tests.authenticate_as(:'ua');
insert into storage.objects (bucket_id, name, owner) values ('life-photos', :'f1' || '/a.jpg', :'ua');
select throws_ok(format($$ select public.add_life_photo(%L, %L, '%s/missing.jpg', 2000, 'year', null, null, array[%L]::uuid[]) $$,
  :'p2', :'f1', :'f1', :'siti'), '22023', null, 'the file must exist');
select throws_ok(format($$ select public.add_life_photo(%L, %L, '%s/a.jpg', 2000, 'year', null, null, array[%L]::uuid[]) $$,
  :'p2', :'f1', :'f1', :'luar'), 'P0002', null, 'people outside the clan cannot be tagged');
select throws_ok(format($$ select public.add_life_photo(%L, %L, '%s/a.jpg', 2000, 'year', null, null, '{}'::uuid[]) $$,
  :'p2', :'f1', :'f1'), '22023', null, 'at least one person');
select throws_ok(format($$ select public.add_life_photo(%L, %L, '%s/a.jpg', 2000, 'day', null, null, array[%L]::uuid[]) $$,
  :'p2', :'f1', :'f1', :'siti'), '22023', null, 'an exact date needs the date');
select throws_ok(format($$ select public.add_life_photo(%L, %L, '%s/a.jpg', 2999, 'year', null, null, array[%L]::uuid[]) $$,
  :'p2', :'f1', :'f1', :'siti'), '22023', null, 'no future years');
select lives_ok(format($$ select public.add_life_photo(%L, %L, '%s/a.jpg', 1900, 'day', '2001-12-18', null, array[%L, %L]::uuid[]) $$,
  :'p2', :'f1', :'f1', :'siti', :'dani'), 'an admin tags anyone, also a branch-family member');
select is((select year::int from public.life_photos where id = :'p2'), 2001, 'the date sets the year');
select tests.clear_authentication(); reset role;
select is((select count(*)::int from public.notifications where dedupe_key like 'lifephoto:%'), 0,
  'no notice for the uploader themself or records without an account');
select tests.authenticate_as(:'ua');

-- ---------------------------------------------------------------- reading (6a)
select tests.authenticate_as(:'uf');
select is((select count(*)::int from public.life_photos), 2, 'the linked branch family sees the clan''s photos');
select is((select count(*)::int from public.life_photo_people where person_id = :'dani'), 1, 'and its own tags');
select ok(private.can_read_life_file(:'f1' || '/a.jpg'), 'and can read the file of a visible photo');
select tests.authenticate_as(:'ue');
select is((select count(*)::int from public.life_photos), 0, 'outsiders see nothing');
select ok(not private.can_read_life_file(:'f1' || '/a.jpg'), 'outsiders cannot read the files');

-- ---------------------------------------------------------------- edit / untag / delete
select tests.authenticate_as(:'ub');
select throws_ok(format($$ select public.update_life_photo(%L, 2001, 'year', null, null, array[%L]::uuid[]) $$, :'p2', :'hasan'),
  '42501', null, 'a member cannot edit someone else''s upload');
select throws_ok(format($$ select public.update_life_photo(%L, 1987, 'year', null, null, array[%L]::uuid[]) $$, :'p1', :'siti'),
  '42501', null, 'a member uploader keeps their own tag');
select lives_ok(format($$ select public.update_life_photo(%L, 1987, 'year', null, 'Raya 1987', array[%L]::uuid[]) $$, :'p1', :'hasan'),
  'the uploader edits year, caption and tags');
select is((select array_agg(person_id) from public.life_photo_people where photo_id = :'p1'), array[:'hasan']::uuid[], 'Siti untagged');
select throws_ok(format($$ select public.untag_life_photo(%L, %L) $$, :'p1', :'hasan'), '22023', 'last_tag',
  'the last tag stays (delete the photo instead)');

select tests.authenticate_as(:'ua');
select lives_ok(format($$ select public.update_life_photo(%L, 2001, 'day', '2001-12-18', null, array[%L, %L, %L]::uuid[]) $$,
  :'p2', :'siti', :'dani', :'hasan'), 'admin adds Hasan to a photo');
select tests.authenticate_as(:'ub');
select is((select count(*)::int from public.notifications where user_id = :'ub' and dedupe_key = 'lifephoto:' || :'p2' || ':' || :'hasan'), 1,
  'Hasan is told he was tagged');
select lives_ok(format($$ select public.untag_life_photo(%L, %L) $$, :'p2', :'hasan'), 'a person removes their own tag');
select tests.authenticate_as(:'ud');
select lives_ok(format($$ select public.untag_life_photo(%L, %L) $$, :'p2', :'dani'), 'the branch admin removes their member''s tag');
select throws_ok(format($$ select public.delete_life_photo(%L) $$, :'p2'), '42501', null, 'only the uploader or the owning family''s admins delete');

select tests.authenticate_as(:'ub');
delete from storage.objects where bucket_id = 'life-photos' and name = :'f1' || '/p1.jpg';
select tests.clear_authentication(); reset role;
select is((select count(*)::int from storage.objects where bucket_id = 'life-photos' and name = :'f1' || '/p1.jpg'), 1,
  'a file in use cannot be deleted');
select tests.authenticate_as(:'ub');
select is(public.delete_life_photo(:'p1'), :'f1' || '/p1.jpg', 'the uploader deletes; the path comes back');
delete from storage.objects where bucket_id = 'life-photos' and name = :'f1' || '/p1.jpg';
select tests.clear_authentication(); reset role;
select is((select count(*)::int from storage.objects where bucket_id = 'life-photos' and name = :'f1' || '/p1.jpg'), 0,
  'then the uploader removes the file');

-- ---------------------------------------------------------------- merge + memories
select tests.authenticate_as(:'ua');
select public.update_life_photo(:'p2', 2001, 'day', '2001-12-18', null, array[:'siti', :'dup']::uuid[]);
select public.merge_persons(:'hasan', :'dup');
select ok(exists (select 1 from public.life_photo_people where photo_id = :'p2' and person_id = :'hasan')
          and not exists (select 1 from public.life_photo_people where person_id = :'dup'), 'a merge moves the tags');

select tests.clear_authentication(); reset role;
delete from public.notifications;
select is(private.dispatch_life_memories('2026-12-18'), 4, 'memories: the four active members of the photo''s family');
select is((select body from public.notifications where user_id = :'ub'), 'Gambar 25 tahun lalu pada hari ini', 'memory text');
select is(private.dispatch_life_memories('2026-12-19'), 0, 'no memories on other days');

select * from finish();
rollback;
