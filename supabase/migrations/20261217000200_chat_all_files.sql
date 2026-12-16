-- =============================================================================
-- FamilySync — Migration 20261217000200: chat accepts all kinds of files
--
-- Owner request: chat can send files of every format.
--
--   * One list of accepted types (private.chat_mime_types) is used by both the
--     storage bucket and send_message: photos, videos, audio, documents
--     (Office, OpenDocument, PDF, text, CSV), archives (zip, rar, 7z), APK,
--     contacts/calendar files and application/octet-stream. The app uploads
--     any other format as application/octet-stream, so every file can be sent.
--   * Types a browser would run as a web page (HTML, SVG, XML, JavaScript) are
--     deliberately left out; the app sends them as application/octet-stream,
--     so opening one only downloads it.
--   * Size limit: videos and audio up to 50 MB, other files 10 MB.
-- =============================================================================

create or replace function private.chat_mime_types()
returns text[]
language sql
immutable
set search_path = ''
as $$
  select array[
    -- photos
    'image/jpeg', 'image/png', 'image/webp', 'image/gif', 'image/heic', 'image/heif', 'image/bmp',
    -- videos
    'video/mp4', 'video/3gpp', 'video/quicktime', 'video/webm', 'video/x-matroska', 'video/x-msvideo',
    'video/mpeg',
    -- audio
    'audio/mpeg', 'audio/mp4', 'audio/x-m4a', 'audio/aac', 'audio/ogg', 'audio/opus', 'audio/wav',
    'audio/x-wav', 'audio/amr', 'audio/3gpp', 'audio/flac', 'audio/webm',
    -- documents
    'application/pdf', 'text/plain', 'text/csv', 'text/markdown', 'application/rtf',
    'application/msword', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'application/vnd.ms-excel', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'application/vnd.ms-powerpoint', 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'application/vnd.oasis.opendocument.text', 'application/vnd.oasis.opendocument.spreadsheet',
    'application/vnd.oasis.opendocument.presentation', 'application/epub+zip', 'application/json',
    -- contacts and calendar
    'text/vcard', 'text/x-vcard', 'text/calendar',
    -- archives and apps
    'application/zip', 'application/vnd.rar', 'application/x-7z-compressed', 'application/gzip',
    'application/x-tar', 'application/vnd.android.package-archive',
    -- anything else
    'application/octet-stream'];
$$;
revoke all on function private.chat_mime_types() from public;

create or replace function private.allowed_attachment_mime(p_mime text)
returns boolean
language sql
immutable
set search_path = ''
as $$ select p_mime = any (private.chat_mime_types()); $$;

create or replace function private.max_attachment_bytes(p_mime text)
returns bigint
language sql
immutable
set search_path = ''
as $$
  select case when p_mime like 'video/%' or p_mime like 'audio/%' then 52428800::bigint
              else 10485760::bigint end;
$$;

alter table public.message_attachments drop constraint if exists message_attachments_size_bytes_check;
alter table public.message_attachments
  add constraint message_attachments_size_bytes_check check (
    size_bytes between 1
      and (case when mime_type like 'video/%' or mime_type like 'audio/%' then 52428800 else 10485760 end));

update storage.buckets
   set file_size_limit = 50 * 1024 * 1024,
       allowed_mime_types = private.chat_mime_types()
 where id = 'chat-attachments';
