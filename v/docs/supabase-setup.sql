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

insert into public.aleia_departments(name) values
  ('Test 1'),('Test 2'),('Test 3'),('Test 4'),('Test 5'),('Test 6'),('Test 7')
on conflict (name) do nothing;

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
