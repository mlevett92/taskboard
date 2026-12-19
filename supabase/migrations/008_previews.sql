-- Small picture previews for attachments. Run once in Supabase > SQL Editor, after
-- 007_attachments.sql. Pictures added before this show their file type instead.
begin;

alter table public.ticket_attachments add column preview text
  check (char_length(preview) <= 8000 and preview ~ '^data:image/jpeg;base64,[A-Za-z0-9+/]+=*$');  -- a tiny copy of a picture
grant insert (preview) on public.ticket_attachments to authenticated;

commit;
