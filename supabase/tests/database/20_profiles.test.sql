-- FamilySync — profile extensions: status/theme/cover, private details,
-- per-field privacy through profile_card.
begin;
select no_plan();

select tests.create_user('pa@prof.local', 'Owner') as ua \gset
select tests.create_user('pb@prof.local', 'Badrul') as ub \gset
select tests.create_user('pc@prof.local', 'Chong') as uc \gset
select tests.create_user('pe@prof.local', 'Luar') as ue \gset
select tests.authenticate_as(:'ua');
select public.create_family('Keluarga Profil') as f1 \gset
select code as inv from public.create_invitation(:'f1', 5, 24) \gset
select tests.authenticate_as(:'ub'); select public.redeem_invitation(:'inv');
select tests.authenticate_as(:'uc'); select public.redeem_invitation(:'inv');
select tests.authenticate_as(:'ue'); select public.create_family('Lain');

-- ---------------------------------------------------------------- public part
select tests.authenticate_as(:'ub');
select lives_ok(format($$ update public.profiles set status_emoji = '🚗', status_text = 'Dalam perjalanan', profile_theme = 'songket' where id = %L $$, :'ub'),
  'status and profile theme can be set');
select throws_ok(format($$ update public.profiles set profile_theme = 'neon' where id = %L $$, :'ub'), '23514', null,
  'unknown profile themes are refused');
select throws_ok(format($$ update public.profiles set cover_path = '%s/c.jpg' where id = %L $$, :'uc', :'ub'), '23514', null,
  'the cover must be in your own folder');
select lives_ok(format($$ update public.profiles set cover_path = '%s/cover.jpg' where id = %L $$, :'ub', :'ub'), 'own cover path');
select tests.authenticate_as(:'uc');
select is((select status_text from public.profiles where id = :'ub'), 'Dalam perjalanan', 'family sees the status');
select is((select profile_theme from public.profiles where id = :'ub'), 'songket', 'and the theme');

-- ---------------------------------------------------------------- private part
select tests.authenticate_as(:'ub');
select lives_ok(format($$ insert into public.profile_details (user_id, birth_date, city, state, occupation, blood_type, allergies, emergency_name, emergency_phone)
  values (%L, '1990-05-05', 'Shah Alam', 'Selangor', 'Guru', 'O+', 'Kacang', 'Mak', '+60123456789') $$, :'ub'), 'details saved');
select throws_ok(format($$ update public.profile_details set privacy = '{"birth_date":"public"}' where user_id = %L $$, :'ub'), '23514', null,
  'privacy values are family / admins / me');
select throws_ok(format($$ update public.profile_details set blood_type = 'Z' where user_id = %L $$, :'ub'), '23514', null, 'blood type checked');
select throws_ok(format($$ insert into public.profile_details (user_id) values (%L) $$, :'uc'), '42501', null,
  'nobody writes someone else''s details');

select tests.authenticate_as(:'uc');
select is((select count(*)::int from public.profile_details where user_id = :'ub'), 0, 'details are not readable directly by others');
select is((public.profile_card(:'ub')) ->> 'city', 'Shah Alam', 'a member sees the city (default: family)');
select is((public.profile_card(:'ub')) ->> 'birth_date', '1990-05-05', 'and the birth date');
select ok(not (public.profile_card(:'ub')) ? 'blood_type', 'emergency info is for admins by default');
select ok(not (public.profile_card(:'ub')) ? 'privacy', 'others do not see the settings');
select tests.authenticate_as(:'ua');
select is((public.profile_card(:'ub')) ->> 'blood_type', 'O+', 'the family owner sees emergency info');
select tests.authenticate_as(:'ue');
select throws_ok(format($$ select public.profile_card(%L) $$, :'ub'), '42501', null, 'outsiders see nothing');

-- privacy: location only for me
select tests.authenticate_as(:'ub');
update public.profile_details set privacy = '{"location":"me","emergency":"family"}' where user_id = :'ub';
select is((public.profile_card(:'ub')) -> 'privacy' ->> 'location', 'me', 'own card shows the settings');
select is((public.profile_card(:'ub')) ->> 'city', 'Shah Alam', 'and everything');
select tests.authenticate_as(:'ua');
select ok(not (public.profile_card(:'ub')) ? 'city', '"only me" hides it even from admins');
select tests.authenticate_as(:'uc');
select is((public.profile_card(:'ub')) ->> 'allergies', 'Kacang', 'emergency set to family: members see it');

-- birth date from the family tree
select tests.authenticate_as(:'ua');
select gen_random_uuid() as pc \gset
select public.upsert_person(:'pc', :'f1', 'Chong', 'male', '1985-03-03');
select public.link_person_account(:'pc', :'uc');
select tests.authenticate_as(:'ub');
select is((public.profile_card(:'uc')) ->> 'birth_date', '1985-03-03', 'no birth date in the profile: taken from the tree');
select is(((public.profile_card(:'uc')) ->> 'birth_date_from_tree')::boolean, true, 'and marked as such');

-- summary
select gen_random_uuid() as l1, gen_random_uuid() as i1 \gset
select public.create_todo_list(:'l1', :'f1', 'Rumah', 'household');
select public.upsert_todo_item(:'i1', :'l1', 'Sapu');
select public.set_todo_item_status(:'i1', true);
select tests.authenticate_as(:'uc');
select is(((public.profile_card(:'ub')) ->> 'tasks_done')::int, 1, 'tasks completed are counted');
select is(((public.profile_card(:'ub')) ->> 'families')::int, 1, 'families shared with the viewer');

select * from finish();
rollback;
