-- Portal admins: team members who may use Backup & transfer (and, later,
-- other owner-only tools). Like the team role, this is set by hand in the
-- SQL Editor; no one can change it through the portal:
--
--   update public.profiles set is_admin = true where email = 'you@levinkong.com';
--
-- Note: a backup contains every deal and file, which every team member can
-- already read in the portal. Limiting the button keeps bulk export and
-- restore with the people responsible for them; it is not a wall between
-- team members.

alter table public.profiles add column if not exists is_admin boolean not null default false;

-- Team members can read it (to show or hide admin tools). Only the
-- full_name column is writable by signed-in users (see 0001), so no one can
-- make themselves an admin.
grant select on public.profiles to authenticated;
