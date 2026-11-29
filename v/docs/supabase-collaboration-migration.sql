-- Aleia Docs real-time collaboration storage.
-- Run after supabase-setup.sql in the Aleia Docs Supabase project.
-- This migration adds only Aleia-prefixed objects.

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

-- Broadcast is used as a low-latency transport. The authoritative updates are
-- also appended to the two Aleia tables above so reconnecting users can catch up.
drop policy if exists "Aleia staff receive document broadcasts" on realtime.messages;
create policy "Aleia staff receive document broadcasts"
  on realtime.messages for select to authenticated
  using (topic like 'aleia-doc:%');
drop policy if exists "Aleia staff send document broadcasts" on realtime.messages;
create policy "Aleia staff send document broadcasts"
  on realtime.messages for insert to authenticated
  with check (topic like 'aleia-doc:%');
