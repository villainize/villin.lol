create table if not exists public.admin_messages (
  id uuid primary key default gen_random_uuid(),
  sender_id uuid not null references auth.users(id) on delete cascade,
  sender_email text not null,
  subject text not null check (length(trim(subject)) between 1 and 160),
  body text not null check (length(trim(body)) between 1 and 10000),
  requested_date date not null,
  created_at timestamptz not null default now()
);

alter table public.admin_messages add column if not exists requested_date date;
update public.admin_messages set requested_date = created_at::date where requested_date is null;
alter table public.admin_messages alter column requested_date set not null;

create index if not exists admin_messages_created_idx
  on public.admin_messages (created_at desc);

alter table public.admin_messages enable row level security;
revoke all on public.admin_messages from anon, authenticated;
grant select, delete on public.admin_messages to authenticated;

drop policy if exists "Only distance admin can read private messages" on public.admin_messages;
create policy "Only distance admin can read private messages"
on public.admin_messages for select to authenticated
using (
  lower(trim(auth.jwt() ->> 'email')) = 'distance@mail.com'
  and public.is_letter_admin()
);

drop policy if exists "Only distance admin can delete private messages" on public.admin_messages;
create policy "Only distance admin can delete private messages"
on public.admin_messages for delete to authenticated
using (
  lower(trim(auth.jwt() ->> 'email')) = 'distance@mail.com'
  and public.is_letter_admin()
);

drop function if exists public.send_admin_message(text, text);
create or replace function public.send_admin_message(message_subject text, message_body text, message_date date)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  sender uuid := auth.uid();
  sender_address text;
  message_id uuid;
begin
  if sender is null then raise exception 'Sign in to contact the admin.'; end if;
  if message_subject is null or length(trim(message_subject)) not between 1 and 160 then
    raise exception 'Subject must contain 1 to 160 characters.';
  end if;
  if message_body is null or length(trim(message_body)) not between 1 and 10000 then
    raise exception 'Message must contain 1 to 10000 characters.';
  end if;
  if message_date is null then raise exception 'Choose a date.'; end if;
  select lower(trim(email)) into sender_address from auth.users where id = sender;
  if sender_address is null then raise exception 'Could not verify your account email.'; end if;
  if (select count(*) from public.admin_messages
      where sender_id = sender and created_at > now() - interval '1 day') >= 50 then
    raise exception 'Daily message limit reached. Please try again tomorrow.';
  end if;
  insert into public.admin_messages (sender_id, sender_email, subject, body, requested_date)
  values (sender, sender_address, trim(message_subject), trim(message_body), message_date)
  returning id into message_id;
  return message_id;
end;
$$;

revoke all on function public.send_admin_message(text, text, date) from public, anon;
grant execute on function public.send_admin_message(text, text, date) to authenticated;

create table if not exists public.admin_message_replies (
  id uuid primary key default gen_random_uuid(),
  admin_message_id uuid references public.admin_messages(id) on delete set null,
  recipient_id uuid not null references auth.users(id) on delete cascade,
  subject text not null check (length(trim(subject)) between 1 and 160),
  body text not null check (length(trim(body)) between 1 and 10000),
  created_at timestamptz not null default now(),
  read_at timestamptz
);

create index if not exists admin_message_replies_recipient_created_idx
  on public.admin_message_replies (recipient_id, created_at desc);

alter table public.admin_message_replies enable row level security;
revoke all on public.admin_message_replies from anon, authenticated;
grant select, insert on public.admin_message_replies to authenticated;
grant update (read_at) on public.admin_message_replies to authenticated;

drop policy if exists "Recipients can read their admin replies" on public.admin_message_replies;
create policy "Recipients can read their admin replies"
on public.admin_message_replies for select to authenticated
using (recipient_id = auth.uid());

drop policy if exists "Distance admin can view sent replies" on public.admin_message_replies;
create policy "Distance admin can view sent replies"
on public.admin_message_replies for select to authenticated
using (
  lower(trim(auth.jwt() ->> 'email')) = 'distance@mail.com'
  and public.is_letter_admin()
);

drop policy if exists "Only distance admin can send private replies" on public.admin_message_replies;
create policy "Only distance admin can send private replies"
on public.admin_message_replies for insert to authenticated
with check (
  lower(trim(auth.jwt() ->> 'email')) = 'distance@mail.com'
  and public.is_letter_admin()
  and exists (
    select 1 from public.admin_messages message
    where message.id = admin_message_id
      and message.sender_id = recipient_id
  )
);

drop policy if exists "Recipients can update their reply read status" on public.admin_message_replies;
create policy "Recipients can update their reply read status"
on public.admin_message_replies for update to authenticated
using (recipient_id = auth.uid())
with check (recipient_id = auth.uid());

create or replace function public.edit_admin_message_reply(reply_id uuid, new_subject text, new_body text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or lower(trim(auth.jwt() ->> 'email')) is distinct from 'distance@mail.com'
    or not public.is_letter_admin() then
    raise exception 'Admin access required.';
  end if;
  if new_subject is null or length(trim(new_subject)) not between 1 and 160
    or new_body is null or length(trim(new_body)) not between 1 and 10000 then
    raise exception 'Enter a subject and reply within the allowed lengths.';
  end if;
  update public.admin_message_replies
  set subject = trim(new_subject), body = trim(new_body), read_at = null
  where id = reply_id;
  if not found then raise exception 'Reply not found.'; end if;
end;
$$;

revoke all on function public.edit_admin_message_reply(uuid, text, text) from public, anon;
grant execute on function public.edit_admin_message_reply(uuid, text, text) to authenticated;

notify pgrst, 'reload schema';
