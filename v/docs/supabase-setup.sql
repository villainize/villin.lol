-- Aleia Docs tables are isolated under aleia_* names in the existing project.
-- Run in Supabase SQL Editor. Requires Supabase Auth; do not expose service_role keys.
create extension if not exists pgcrypto;

create table if not exists public.aleia_departments (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  enabled boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.aleia_documents (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  description text not null default '',
  department_id uuid not null references public.aleia_departments(id),
  content jsonb not null default '{}'::jsonb,
  created_by uuid not null references auth.users(id),
  updated_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.aleia_document_links (
  id uuid primary key default gen_random_uuid(),
  document_id uuid not null references public.aleia_documents(id) on delete cascade,
  source_key text not null,
  target_key text not null,
  color text not null default '#7c5cf2',
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  constraint aleia_document_links_distinct check (source_key <> target_key)
);

create table if not exists public.aleia_document_members (
  document_id uuid not null references public.aleia_documents(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null default 'editor' check (role in ('viewer','editor','admin')),
  created_at timestamptz not null default now(),
  primary key (document_id, user_id)
);

create table if not exists public.aleia_activity (
  id bigint generated always as identity primary key,
  document_id uuid references public.aleia_documents(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  action text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.aleia_invite_codes (
  id uuid primary key default gen_random_uuid(),
  code_hash text not null unique,
  label text not null default '',
  max_uses integer,
  uses integer not null default 0,
  enabled boolean not null default true,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  constraint aleia_invite_uses_valid check (uses >= 0 and (max_uses is null or max_uses > 0))
);
alter table public.aleia_invite_codes alter column created_by drop not null;

create table if not exists public.aleia_workspace_admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

create or replace function public.aleia_allow_invited_auth_user()
returns trigger language plpgsql security definer set search_path = public, extensions, auth as $$
declare invite text; claimed_id uuid;
begin
  invite := upper(trim(coalesce(new.raw_user_meta_data->>'invite_code','')));
  if invite = '' then
    raise exception 'A valid Aleia Docs invitation code is required.';
  end if;

  -- Consume the code in this trigger's transaction so the account insert and
  -- one-time-use accounting succeed or fail together without a nested RPC.
  update public.aleia_invite_codes
     set uses = uses + 1
   where code_hash = encode(digest(invite, 'sha256'), 'hex')
     and enabled
     and (max_uses is null or uses < max_uses)
  returning id into claimed_id;

  if claimed_id is null then
    raise exception 'A valid Aleia Docs invitation code is required.';
  end if;
  return new;
end;
$$;
drop trigger if exists aleia_require_invite_for_signup on auth.users;
create trigger aleia_require_invite_for_signup before insert on auth.users
for each row execute function public.aleia_allow_invited_auth_user();

create or replace function public.aleia_promote_workspace_admin(admin_email text)
returns boolean language plpgsql security definer set search_path = public, auth as $$
declare target_id uuid;
begin
  if lower(trim(admin_email)) not in ('distance@mail.com','bricecrandall88@gmail.com') then
    raise exception 'This email is not allowed to be an Aleia Docs admin.';
  end if;
  select id into target_id from auth.users where lower(email)=lower(trim(admin_email));
  if target_id is null then raise exception 'Create and confirm this email account before promoting it.'; end if;
  insert into public.aleia_workspace_admins(user_id) values(target_id) on conflict do nothing;
  return true;
end;
$$;
revoke all on function public.aleia_promote_workspace_admin(text) from public, anon, authenticated;
grant execute on function public.aleia_promote_workspace_admin(text) to service_role;

alter table public.aleia_invite_codes enable row level security;
alter table public.aleia_workspace_admins enable row level security;

create or replace function public.aleia_consume_invite(input_code text)
returns boolean
language plpgsql
security definer
set search_path = public, extensions
as $$
declare claimed_id uuid;
begin
  update public.aleia_invite_codes
     set uses = uses + 1
   where code_hash = encode(digest(upper(trim(input_code)), 'sha256'), 'hex')
     and enabled
     and (max_uses is null or uses < max_uses)
   returning id into claimed_id;
  return claimed_id is not null;
end;
$$;

revoke all on function public.aleia_consume_invite(text) from public, anon, authenticated;
grant execute on function public.aleia_consume_invite(text) to service_role;

drop policy if exists "Aleia admins read invite codes" on public.aleia_invite_codes;
create policy "Aleia admins read invite codes" on public.aleia_invite_codes
  for select to authenticated using (exists(select 1 from public.aleia_workspace_admins a where a.user_id = auth.uid()));
drop policy if exists "Aleia admins manage invite codes" on public.aleia_invite_codes;
create policy "Aleia admins manage invite codes" on public.aleia_invite_codes
  for all to authenticated
  using (exists(select 1 from public.aleia_workspace_admins a where a.user_id = auth.uid()))
  with check (exists(select 1 from public.aleia_workspace_admins a where a.user_id = auth.uid()) and created_by = auth.uid());
alter table public.aleia_workspace_admins enable row level security;

drop policy if exists "Aleia admins read admin list" on public.aleia_workspace_admins;
create policy "Aleia admins read admin list" on public.aleia_workspace_admins
  for select to authenticated using (user_id = auth.uid());

create index if not exists aleia_documents_department_updated_idx
  on public.aleia_documents(department_id, updated_at desc);
create index if not exists aleia_activity_document_created_idx
  on public.aleia_activity(document_id, created_at desc);

alter table public.aleia_departments enable row level security;
alter table public.aleia_documents enable row level security;
alter table public.aleia_document_links enable row level security;
alter table public.aleia_document_members enable row level security;
alter table public.aleia_activity enable row level security;

-- Signed-in staff share the workspace. A true administrator role should be added
-- before enabling self-service department management in a public deployment.
drop policy if exists "Aleia signed in departments read" on public.aleia_departments;
create policy "Aleia signed in departments read" on public.aleia_departments
  for select to authenticated using (true);
drop policy if exists "Aleia signed in departments manage" on public.aleia_departments;
create policy "Aleia signed in departments manage" on public.aleia_departments
  for all to authenticated using (true) with check (true);

drop policy if exists "Aleia signed in documents read" on public.aleia_documents;
create policy "Aleia signed in documents read" on public.aleia_documents
  for select to authenticated using (true);
drop policy if exists "Aleia signed in documents create" on public.aleia_documents;
create policy "Aleia signed in documents create" on public.aleia_documents
  for insert to authenticated with check (auth.uid() = created_by and auth.uid() = updated_by);
drop policy if exists "Aleia signed in documents update" on public.aleia_documents;
create policy "Aleia signed in documents update" on public.aleia_documents
  for update to authenticated using (true) with check (auth.uid() = updated_by);
drop policy if exists "Aleia signed in documents delete" on public.aleia_documents;
create policy "Aleia signed in documents delete" on public.aleia_documents
  for delete to authenticated using (true);

drop policy if exists "Aleia signed in links read" on public.aleia_document_links;
create policy "Aleia signed in links read" on public.aleia_document_links
  for select to authenticated using (true);
drop policy if exists "Aleia signed in links manage" on public.aleia_document_links;
create policy "Aleia signed in links manage" on public.aleia_document_links
  for all to authenticated using (true) with check (auth.uid() = created_by);

drop policy if exists "Aleia signed in members read" on public.aleia_document_members;
create policy "Aleia signed in members read" on public.aleia_document_members
  for select to authenticated using (true);
drop policy if exists "Aleia signed in members manage" on public.aleia_document_members;
create policy "Aleia signed in members manage" on public.aleia_document_members
  for all to authenticated using (true) with check (true);

drop policy if exists "Aleia signed in activity read" on public.aleia_activity;
create policy "Aleia signed in activity read" on public.aleia_activity
  for select to authenticated using (true);
drop policy if exists "Aleia signed in activity create" on public.aleia_activity;
create policy "Aleia signed in activity create" on public.aleia_activity
  for insert to authenticated with check (auth.uid() = user_id);

-- Replace the sample divisions while preserving existing document assignments.
do $$
declare old_name text; new_name text; old_id uuid; new_id uuid; n integer;
begin
  for n in 1..7 loop
    old_name := 'Test ' || n;
    new_name := (array['Leads','QA','Community facing/bfrevived website','PvP','Frontier Hunter','Unlocked','Progression'])[n];
    select id into old_id from public.aleia_departments where name=old_name;
    select id into new_id from public.aleia_departments where name=new_name;
    if old_id is not null and new_id is null then
      update public.aleia_departments set name=new_name, enabled=true where id=old_id;
    elsif old_id is not null and new_id is not null then
      update public.aleia_documents set department_id=new_id where department_id=old_id;
      delete from public.aleia_departments where id=old_id;
    else
      insert into public.aleia_departments(name,enabled) values(new_name,true) on conflict(name) do nothing;
    end if;
  end loop;
end $$;

-- Images use a dedicated private bucket. Add policies for signed-in staff only.
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('aleia-docs','aleia-docs',false,15728640,array['image/jpeg','image/png','image/gif','image/webp'])
on conflict (id) do nothing;

drop policy if exists "Aleia staff read files" on storage.objects;
create policy "Aleia staff read files" on storage.objects for select to authenticated
  using (bucket_id = 'aleia-docs');
drop policy if exists "Aleia staff upload files" on storage.objects;
create policy "Aleia staff upload files" on storage.objects for insert to authenticated
  with check (bucket_id = 'aleia-docs');
drop policy if exists "Aleia staff update files" on storage.objects;
create policy "Aleia staff update files" on storage.objects for update to authenticated
  using (bucket_id = 'aleia-docs') with check (bucket_id = 'aleia-docs');
drop policy if exists "Aleia staff delete files" on storage.objects;
create policy "Aleia staff delete files" on storage.objects for delete to authenticated
  using (bucket_id = 'aleia-docs');

-- Real-time collaborative editor storage. This is part of the full Aleia setup.
create table if not exists public.aleia_document_collab_updates (
  id bigint generated always as identity primary key,
  document_id uuid not null references public.aleia_documents(id) on delete cascade,
  update_b64 text not null,
  created_by uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
create index if not exists aleia_collab_updates_document_id_idx
  on public.aleia_document_collab_updates(document_id, id);

create table if not exists public.aleia_document_collab_snapshots (
  document_id uuid primary key references public.aleia_documents(id) on delete cascade,
  snapshot_b64 text,
  created_by uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
alter table public.aleia_document_collab_updates enable row level security;
alter table public.aleia_document_collab_snapshots enable row level security;

drop policy if exists "Aleia staff read collaborative updates" on public.aleia_document_collab_updates;
create policy "Aleia staff read collaborative updates"
  on public.aleia_document_collab_updates for select to authenticated using (true);
drop policy if exists "Aleia staff add collaborative updates" on public.aleia_document_collab_updates;
create policy "Aleia staff add collaborative updates"
  on public.aleia_document_collab_updates for insert to authenticated
  with check (auth.uid() = created_by);

drop policy if exists "Aleia staff read collaborative snapshots" on public.aleia_document_collab_snapshots;
create policy "Aleia staff read collaborative snapshots"
  on public.aleia_document_collab_snapshots for select to authenticated using (true);
drop policy if exists "Aleia staff seed collaborative snapshots" on public.aleia_document_collab_snapshots;
create policy "Aleia staff seed collaborative snapshots"
  on public.aleia_document_collab_snapshots for insert to authenticated
  with check (auth.uid() = created_by);
drop policy if exists "Aleia snapshot owner completes seed" on public.aleia_document_collab_snapshots;
create policy "Aleia snapshot owner completes seed"
  on public.aleia_document_collab_snapshots for update to authenticated
  using (auth.uid() = created_by) with check (auth.uid() = created_by);

drop policy if exists "Aleia staff receive document broadcasts" on realtime.messages;
create policy "Aleia staff receive document broadcasts"
  on realtime.messages for select to authenticated using (topic like 'aleia-doc:%');
drop policy if exists "Aleia staff send document broadcasts" on realtime.messages;
create policy "Aleia staff send document broadcasts"
  on realtime.messages for insert to authenticated with check (topic like 'aleia-doc:%');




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
