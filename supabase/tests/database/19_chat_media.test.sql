-- FamilySync — chat media: videos, delete-for-me, deleting attachments,
-- multi-delete, group photos and the storage rules behind them.
begin;
select no_plan();

select tests.create_user('ma@test.local', 'Aminah') as ua \gset
select tests.create_user('mb@test.local', 'Badrul') as ub \gset
select tests.create_user('mc@test.local', 'Chong') as uc \gset
select tests.authenticate_as(:'ua');
select public.create_family('Keluarga Media') as f1 \gset
select code as inv from public.create_invitation(:'f1', 5, 24) \gset
select tests.authenticate_as(:'ub'); select public.redeem_invitation(:'inv');
select tests.authenticate_as(:'uc'); select public.redeem_invitation(:'inv');

select tests.authenticate_as(:'ub');
select public.create_group_conversation(gen_random_uuid(), :'f1', 'Sepupu', null, array[:'ua', :'uc']::uuid[]) as g \gset

-- ---------------------------------------------------------------- videos
select gen_random_uuid() as mv, gen_random_uuid() as mbig, gen_random_uuid() as mpdf, gen_random_uuid() as mgif \gset
select tests.authenticate_as(:'ua');
insert into storage.objects (bucket_id, name) values
  ('chat-attachments', :'g' || '/' || :'mv' || '/v.mp4'),
  ('chat-attachments', :'g' || '/' || :'mbig' || '/big.mp4'),
  ('chat-attachments', :'g' || '/' || :'mpdf' || '/doc.pdf'),
  ('chat-attachments', :'g' || '/' || :'mgif' || '/a.gif');
select lives_ok(format($$ select public.send_message(%L, %L, null, null, jsonb_build_array(jsonb_build_object(
  'path', '%s/%s/v.mp4', 'mime_type', 'video/mp4', 'size_bytes', 40000000, 'file_name', 'v.mp4'))) $$, :'mv', :'g', :'g', :'mv'),
  'a 40 MB video can be sent');
select is((select last_message_preview from public.conversations where id = :'g'), '🎬 Video', 'chat list preview for a video');
select throws_ok(format($$ select public.send_message(%L, %L, null, null, jsonb_build_array(jsonb_build_object(
  'path', '%s/%s/big.mp4', 'mime_type', 'video/mp4', 'size_bytes', 60000000, 'file_name', 'big.mp4'))) $$, :'mbig', :'g', :'g', :'mbig'),
  '22023', 'invalid_attachment', 'videos are limited to 50 MB');
select throws_ok(format($$ select public.send_message(%L, %L, null, null, jsonb_build_array(jsonb_build_object(
  'path', '%s/%s/doc.pdf', 'mime_type', 'application/pdf', 'size_bytes', 20000000, 'file_name', 'doc.pdf'))) $$, :'mpdf', :'g', :'g', :'mpdf'),
  '22023', 'invalid_attachment', 'other files stay at 10 MB');
select lives_ok(format($$ select public.send_message(%L, %L, null, null, jsonb_build_array(jsonb_build_object(
  'path', '%s/%s/a.gif', 'mime_type', 'image/gif', 'size_bytes', 900000, 'file_name', 'a.gif'))) $$, :'mgif', :'g', :'g', :'mgif'),
  'a GIF can be sent');
select is((select last_message_preview from public.conversations where id = :'g'), '🎞️ GIF', 'chat list preview for a GIF');
select lives_ok(format($$ select public.send_message(gen_random_uuid(), %L, 'Hai 😀🎉👍🏽 👨‍👩‍👧‍👦') $$, :'g'), 'emoji text is stored as is');
select is((select body from public.messages where conversation_id = :'g' and body like 'Hai%'), 'Hai 😀🎉👍🏽 👨‍👩‍👧‍👦', 'emoji intact');

-- ---------------------------------------------------------------- delete for me
select tests.authenticate_as(:'uc');
select isnt(public.clear_conversation_for_me(:'g'), null, 'Chong deletes the chat for himself');
select is((select count(*)::int from public.conversation_summaries(:'f1') where id = :'g'), 0, 'it leaves his chat list');
select tests.authenticate_as(:'ua');
select is((select count(*)::int from public.conversation_summaries(:'f1') where id = :'g'), 1, 'others still have it');
select is((select count(*)::int from public.messages where conversation_id = :'g' and deleted_at is null and kind <> 'system'), 3, 'no message was deleted');
select tests.authenticate_as(:'ub');
select public.send_message(gen_random_uuid(), :'g', 'Mesej baharu');
select tests.authenticate_as(:'uc');
select is((select unread_count from public.conversation_summaries(:'f1') where id = :'g'), 1,
  'a new message brings it back, counting only what came after');

-- ---------------------------------------------------------------- deleting attachments
select tests.authenticate_as(:'uc');
select throws_ok(format($$ select public.delete_message_attachments(array(select id from public.message_attachments where message_id = %L)) $$, :'mv'),
  '42501', null, 'a plain member cannot delete someone else''s attachment');
with d as (delete from storage.objects where bucket_id = 'chat-attachments' and name like '%/v.mp4' returning 1) select count(*) as deleted from d \gset
select is(:deleted::int, 0, 'files in use cannot be deleted from storage');
select tests.authenticate_as(:'ub');  -- group admin
select is((select cardinality(public.delete_message_attachments(array(select id from public.message_attachments where message_id = :'mv'))))::int, 1,
  'a group admin deletes it; the storage path is returned');
select is((select (meta ->> 'attachments_removed')::int from public.messages where id = :'mv'), 1, 'the message says an attachment was removed');
select is((select count(*)::int from public.message_attachments where message_id = :'mv'), 0, 'attachment row gone');
with d as (delete from storage.objects where bucket_id = 'chat-attachments' and name like '%/v.mp4' returning 1) select count(*) as deleted from d \gset
select is(:deleted::int, 1, 'and the file can now be removed to free space');
select tests.authenticate_as(:'ua');
select is((select cardinality(public.delete_message_attachments(array(select id from public.message_attachments where message_id = :'mgif'))))::int, 1,
  'the sender deletes their own attachment');

-- unsent upload: only the uploader
select tests.authenticate_as(:'uc');
with d as (delete from storage.objects where bucket_id = 'chat-attachments' and name like '%/big.mp4' returning 1) select count(*) as deleted from d \gset
select is(:deleted::int, 0, 'a member cannot delete someone else''s unsent upload');
select tests.authenticate_as(:'ua');
with d as (delete from storage.objects where bucket_id = 'chat-attachments' and name like '%/big.mp4' returning 1) select count(*) as deleted from d \gset
select is(:deleted::int, 1, 'the uploader can');

-- ---------------------------------------------------------------- multi-delete
select tests.authenticate_as(:'ua');
select (public.send_message(gen_random_uuid(), :'g', 'satu')).id as s1 \gset
select (public.send_message(gen_random_uuid(), :'g', 'dua')).id as s2 \gset
select is(public.delete_messages(array[:'s1'::uuid, :'s2'::uuid]), 2, 'two messages deleted at once');
select is(public.delete_messages(array[:'s1'::uuid]), 0, 'again: nothing new deleted');
select tests.authenticate_as(:'uc');
select throws_ok(format($$ select public.delete_messages(array[%L]::uuid[]) $$, :'mpdf'), '42501', null,
  'cannot delete messages that are not yours (unsent id)');

-- ---------------------------------------------------------------- group photo
select tests.authenticate_as(:'uc');
insert into storage.objects (bucket_id, name) values ('chat-attachments', :'g' || '/group/c.jpg');
select throws_ok(format($$ select public.set_group_photo(%L, '%s/group/c.jpg') $$, :'g', :'g'), '42501', null,
  'plain members cannot change the group photo');
select tests.authenticate_as(:'ub');
insert into storage.objects (bucket_id, name) values ('chat-attachments', :'g' || '/group/p.jpg');
select is(public.set_group_photo(:'g', :'g' || '/group/p.jpg'), null, 'group admin sets the photo');
select tests.authenticate_as(:'uc');
select is((select count(*)::int from storage.objects where bucket_id = 'chat-attachments' and name = :'g' || '/group/p.jpg'), 1,
  'members can see the group photo');
select tests.authenticate_as(:'ub');
insert into storage.objects (bucket_id, name) values ('chat-attachments', :'g' || '/group/q.jpg');
select is(public.set_group_photo(:'g', :'g' || '/group/q.jpg'), :'g' || '/group/p.jpg', 'replacing returns the old path');
with d as (delete from storage.objects where bucket_id = 'chat-attachments' and name = :'g' || '/group/p.jpg' returning 1) select count(*) as deleted from d \gset
select is(:deleted::int, 1, 'the old photo can be deleted');
with d as (delete from storage.objects where bucket_id = 'chat-attachments' and name = :'g' || '/group/q.jpg' returning 1) select count(*) as deleted from d \gset
select is(:deleted::int, 0, 'the current photo cannot');
select is(public.set_group_photo(:'g', null), :'g' || '/group/q.jpg', 'and it can be removed');
select throws_ok(format($$ select public.set_group_photo(%L, '%s/%s/v.mp4') $$, :'g', :'g', :'mv'), '22023', null,
  'only files in the group photo folder');

select * from finish();
rollback;
