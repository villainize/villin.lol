-- Run once if supabase-setup.sql was already applied.
-- Global workspace settings, including the document refresh interval.
create table if not exists public.aleia_workspace_settings (
  setting_key text primary key,
  setting_value jsonb not null default '{}'::jsonb,
  updated_by uuid references auth.users(id),
  updated_at timestamptz not null default now()
);
alter table public.aleia_workspace_settings enable row level security;
drop policy if exists "Aleia staff read workspace settings" on public.aleia_workspace_settings;
create policy "Aleia staff read workspace settings" on public.aleia_workspace_settings
  for select to authenticated using (true);
drop policy if exists "Aleia admins insert workspace settings" on public.aleia_workspace_settings;
create policy "Aleia admins insert workspace settings" on public.aleia_workspace_settings
  for insert to authenticated with check (exists(select 1 from public.aleia_workspace_admins a where a.user_id=auth.uid()) and updated_by=auth.uid());
drop policy if exists "Aleia admins update workspace settings" on public.aleia_workspace_settings;
create policy "Aleia admins update workspace settings" on public.aleia_workspace_settings
  for update to authenticated using (exists(select 1 from public.aleia_workspace_admins a where a.user_id=auth.uid()))
  with check (exists(select 1 from public.aleia_workspace_admins a where a.user_id=auth.uid()) and updated_by=auth.uid());
insert into public.aleia_workspace_settings(setting_key,setting_value)
values ('autosave_interval_seconds','5'::jsonb) on conflict (setting_key) do nothing;


-- Let the two approved owner accounts change global settings without requiring a seeded admin row.
drop policy if exists "Aleia admins insert workspace settings" on public.aleia_workspace_settings;
create policy "Aleia admins insert workspace settings" on public.aleia_workspace_settings for insert to authenticated
 with check ((exists(select 1 from public.aleia_workspace_admins a where a.user_id=auth.uid()) or lower(coalesce(auth.jwt()->>'email','')) in ('distance@mail.com','bricecrandall88@gmail.com')) and updated_by=auth.uid());
drop policy if exists "Aleia admins update workspace settings" on public.aleia_workspace_settings;
create policy "Aleia admins update workspace settings" on public.aleia_workspace_settings for update to authenticated
 using (exists(select 1 from public.aleia_workspace_admins a where a.user_id=auth.uid()) or lower(coalesce(auth.jwt()->>'email','')) in ('distance@mail.com','bricecrandall88@gmail.com'))
 with check ((exists(select 1 from public.aleia_workspace_admins a where a.user_id=auth.uid()) or lower(coalesce(auth.jwt()->>'email','')) in ('distance@mail.com','bricecrandall88@gmail.com')) and updated_by=auth.uid());

-- Admin dashboard user directory and role editor.
create or replace function public.aleia_admin_list_users()
returns table(user_id uuid,email text,display_name text,role text,department text)
language plpgsql security definer set search_path=public,auth as $$
begin
  if not exists(select 1 from public.aleia_workspace_admins where user_id=auth.uid()) and lower(coalesce(auth.jwt()->>'email','')) not in ('distance@mail.com','bricecrandall88@gmail.com') then
    raise exception 'Workspace admin access required.';
  end if;
  return query select u.id,u.email,
    coalesce(u.raw_user_meta_data->>'display_name',split_part(u.email,'@',1)),
    coalesce(u.raw_user_meta_data->>'role','Staff'),
    coalesce(u.raw_user_meta_data->>'department','')
  from auth.users u order by lower(u.email);
end; $$;
revoke all on function public.aleia_admin_list_users() from public,anon;
grant execute on function public.aleia_admin_list_users() to authenticated;

create or replace function public.aleia_admin_update_user_role(target_user_id uuid,new_role text,new_department text default '')
returns boolean language plpgsql security definer set search_path=public,auth as $$
declare target_metadata jsonb;
begin
  if not exists(select 1 from public.aleia_workspace_admins where user_id=auth.uid()) and lower(coalesce(auth.jwt()->>'email','')) not in ('distance@mail.com','bricecrandall88@gmail.com') then
    raise exception 'Workspace admin access required.';
  end if;
  if length(trim(coalesce(new_role,'')))=0 or length(new_role)>80 then
    raise exception 'Enter a role between 1 and 80 characters.';
  end if;
  select raw_user_meta_data into target_metadata from auth.users where id=target_user_id;
  if target_metadata is null then raise exception 'Staff account not found.'; end if;
  update auth.users set raw_user_meta_data=target_metadata || jsonb_build_object('role',trim(new_role),'department',coalesce(new_department,'')) where id=target_user_id;
  return true;
end; $$;
revoke all on function public.aleia_admin_update_user_role(uuid,text,text) from public,anon;
grant execute on function public.aleia_admin_update_user_role(uuid,text,text) to authenticated;


-- Allow only the two approved owner accounts to use admin dashboard data even
-- if their admin-table row has not been seeded yet.
drop policy if exists "Aleia admins read invite codes" on public.aleia_invite_codes;
create policy "Aleia admins read invite codes" on public.aleia_invite_codes for select to authenticated
 using (exists(select 1 from public.aleia_workspace_admins a where a.user_id=auth.uid()) or lower(coalesce(auth.jwt()->>'email','')) in ('distance@mail.com','bricecrandall88@gmail.com'));
drop policy if exists "Aleia admins manage invite codes" on public.aleia_invite_codes;
create policy "Aleia admins manage invite codes" on public.aleia_invite_codes for all to authenticated
 using (exists(select 1 from public.aleia_workspace_admins a where a.user_id=auth.uid()) or lower(coalesce(auth.jwt()->>'email','')) in ('distance@mail.com','bricecrandall88@gmail.com'))
 with check ((exists(select 1 from public.aleia_workspace_admins a where a.user_id=auth.uid()) or lower(coalesce(auth.jwt()->>'email','')) in ('distance@mail.com','bricecrandall88@gmail.com')) and created_by=auth.uid());
