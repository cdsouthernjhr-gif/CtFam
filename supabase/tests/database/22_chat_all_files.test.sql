-- FamilySync — chat accepts all kinds of files (one shared type list),
-- audio up to 50 MB, web-page types refused.
begin;
select no_plan();

select tests.create_user('fa@test.local', 'Aminah') as ua \gset
select tests.create_user('fb@test.local', 'Badrul') as ub \gset
select tests.authenticate_as(:'ua');
select public.create_family('Keluarga Fail') as f1 \gset
select code as inv from public.create_invitation(:'f1', 5, 24) \gset
select tests.authenticate_as(:'ub'); select public.redeem_invitation(:'inv');
select public.create_group_conversation(gen_random_uuid(), :'f1', 'Fail', null, array[:'ua']::uuid[]) as g \gset

create temp table cases (mime text, name text, size bigint, ok boolean, label text);
insert into cases values
  ('application/zip', 'gambar.zip', 9000000, true, 'zip archive'),
  ('application/vnd.android.package-archive', 'app.apk', 9000000, true, 'APK'),
  ('application/octet-stream', 'data.xyz', 5000, true, 'unknown format as octet-stream'),
  ('audio/mpeg', 'lagu.mp3', 30000000, true, '30 MB audio'),
  ('audio/mpeg', 'panjang.mp3', 60000000, false, 'audio over 50 MB'),
  ('application/vnd.oasis.opendocument.text', 'surat.odt', 100000, true, 'OpenDocument'),
  ('text/csv', 'senarai.csv', 1000, true, 'CSV'),
  ('text/vcard', 'kenalan.vcf', 1000, true, 'contact card'),
  ('application/zip', 'besar.zip', 20000000, false, 'other files stay at 10 MB'),
  ('text/html', 'laman.html', 1000, false, 'HTML refused (sent as octet-stream instead)'),
  ('image/svg+xml', 'logo.svg', 1000, false, 'SVG refused'),
  ('application/javascript', 'kod.js', 1000, false, 'JavaScript refused');

select tests.authenticate_as(:'ua');
do $$
declare
  c record;
  v_msg uuid;
  v_g uuid := (select id from public.conversations where name = 'Fail');
  v_ok boolean;
begin
  for c in select * from cases loop
    v_msg := gen_random_uuid();
    insert into storage.objects (bucket_id, name) values ('chat-attachments', v_g || '/' || v_msg || '/' || c.name);
    begin
      perform public.send_message(v_msg, v_g, null, null, jsonb_build_array(jsonb_build_object(
        'path', v_g || '/' || v_msg || '/' || c.name, 'mime_type', c.mime, 'size_bytes', c.size, 'file_name', c.name)));
      v_ok := true;
    exception when sqlstate '22023' then
      v_ok := false;
    end;
    update cases set label = label || case when v_ok = c.ok then ' ✓' else ' ✗' end where cases.name = c.name;
  end loop;
end $$;
select ok(label like '% ✓', label) from cases;

select tests.clear_authentication();
reset role;

select is((select allowed_mime_types from storage.buckets where id = 'chat-attachments'), private.chat_mime_types(),
  'the bucket uses the same type list as send_message');
select is((select file_size_limit from storage.buckets where id = 'chat-attachments'), 52428800::bigint,
  'bucket limit 50 MB');
select ok(not ('text/html' = any (private.chat_mime_types()) or 'image/svg+xml' = any (private.chat_mime_types())),
  'no web-page types in the list');

select * from finish();
rollback;
