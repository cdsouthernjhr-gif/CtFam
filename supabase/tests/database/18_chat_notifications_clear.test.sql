-- FamilySync — reading a conversation removes its chat notifications.
begin;
select no_plan();

select tests.create_user('ca@test.local', 'Aminah') as ua \gset
select tests.create_user('cb@test.local', 'Badrul') as ub \gset
select tests.authenticate_as(:'ua');
select public.create_family('Keluarga Chat') as f1 \gset
select code as inv from public.create_invitation(:'f1', 5, 24) \gset
select tests.authenticate_as(:'ub'); select public.redeem_invitation(:'inv');
select tests.authenticate_as(:'ub'); select public.register_device_token('token-bbbbbbbbbbbbbbbbbbbbbbbb');

select tests.authenticate_as(:'ua');
select public.get_or_create_direct_conversation(:'f1', :'ub') as dm \gset
select public.create_group_conversation(gen_random_uuid(), :'f1', 'Kumpulan', null, array[:'ub']::uuid[]) as grp \gset
select public.send_message(gen_random_uuid(), :'dm', 'Satu');
select public.send_message(gen_random_uuid(), :'dm', 'Dua');
select public.send_message(gen_random_uuid(), :'grp', 'Hai semua');
select public.post_announcement(:'f1', 'Mesyuarat', 'Malam ini');
select tests.clear_authentication();
select ok((select count(*) from public.notifications where user_id = :'ub' and data ->> 'tag' = 'chat:' || :'dm') >= 1,
  'Badrul has notifications for the direct chat');

-- Badrul opens the direct chat
select tests.authenticate_as(:'ub');
select public.mark_conversation_read(:'dm');
select tests.clear_authentication();
select is((select count(*)::int from public.notifications where user_id = :'ub' and data ->> 'tag' = 'chat:' || :'dm'), 0,
  'its chat notifications are gone');
select is((select count(*)::int from public.notification_queue q join public.notifications n on n.id = q.notification_id
           where n.user_id = :'ub' and n.data ->> 'tag' = 'chat:' || :'dm'), 0, 'and so are their queued pushes');
select ok((select count(*) from public.notifications where user_id = :'ub' and data ->> 'tag' = 'chat:' || :'grp') >= 1,
  'the group chat''s notifications stay until that chat is opened');
select ok((select count(*) from public.notifications where user_id = :'ub' and type = 'announcement') = 1,
  'other notifications are untouched');

-- Reading up to an earlier point keeps later notifications
select tests.authenticate_as(:'ua');
select public.send_message(gen_random_uuid(), :'grp', 'Lagi');
select tests.clear_authentication();
-- (inside one test transaction every row has the same now(); push one into the future)
update public.notifications set created_at = now() + interval '1 hour'
 where id = (select id from public.notifications where user_id = :'ub' and data ->> 'tag' = 'chat:' || :'grp' limit 1);
select tests.authenticate_as(:'ub');
select public.mark_conversation_read(:'grp', now());
select tests.clear_authentication();
select is((select count(*)::int from public.notifications where user_id = :'ub' and data ->> 'tag' = 'chat:' || :'grp'), 1,
  'a notification newer than the read point stays');

-- Only your own notifications
select tests.authenticate_as(:'ub');
select public.send_message(gen_random_uuid(), :'dm', 'Balas');
select tests.authenticate_as(:'ub');
select public.mark_conversation_read(:'dm');
select tests.clear_authentication();
select ok((select count(*) from public.notifications where user_id = :'ua' and data ->> 'tag' = 'chat:' || :'dm') >= 1,
  'reading never removes someone else''s notifications');

select * from finish();
rollback;
