-- A colour and a picture for each person. Run once in Supabase > SQL Editor,
-- after 002_teams.sql. Everyone already in a team gets a random colour.
begin;

alter table public.team_members
  add column colour text not null default (array['green', 'teal', 'blue', 'purple', 'pink', 'red', 'orange', 'grey'])[1 + floor(random() * 8)::int]
    check (colour in ('green', 'teal', 'blue', 'purple', 'pink', 'red', 'orange', 'grey')),
  add column picture text check (char_length(picture) <= 40000 and picture ~ '^data:image/(jpeg|png|webp);base64,[A-Za-z0-9+/]+=*$');

-- People choose their own colour and picture, never anyone else's. The website
-- shrinks the picture first; leave it null for initials.
create function public.save_profile(new_colour text, new_picture text) returns void
language plpgsql security definer set search_path = public as $$
begin
  update team_members set colour = new_colour, picture = new_picture where user_id = auth.uid();
  if not found then raise exception 'Join or create a team first.'; end if;
end $$;
revoke execute on function public.save_profile(text, text) from public, anon, authenticated;
grant execute on function public.save_profile(text, text) to authenticated;

commit;
