# Aleia Docs setup

## Database and first administrator

1. Run `supabase-setup.sql` in Supabase SQL Editor. It only creates Aleia-prefixed objects.
2. Create the first invite with a private code of your choice using SQL Editor (replace the sample code):

```sql
insert into public.aleia_invite_codes(code_hash,label,max_uses,created_by)
values (encode(digest(upper('REPLACE-WITH-YOUR-PRIVATE-CODE'), 'sha256'), 'hex'),
        'Initial admin signup', 1, null);
```

This requires that `Distance@mail.com` already has a Supabase Auth account. If it does not, create a temporary invite through Supabase Auth Admin/API for this account, or ask me to help with the bootstrap once the account exists. Do not share service-role keys.

3. Create/confirm the `Distance@mail.com` account from Aleia Docs using that invite code. Then in SQL Editor run:

```sql
select public.aleia_promote_workspace_admin('Distance@mail.com');
select public.aleia_promote_workspace_admin('bricecrandall88@gmail.com');
```

Only those two email addresses can be promoted. The second address must have a confirmed account first. The function is not callable from the browser.
4. Both admins can now generate one-use or multi-use invitation codes in Settings. Codes are only displayed once; share them privately with staff.
5. Enable Email/password under Auth providers and allow `https://villin.lol/v/docs/` in Supabase URL Configuration.
6. For a fresh Aleia Docs database, the setup SQL includes the tables and Realtime policies needed by the collaborative editor. If the base setup has already been run, run `supabase-collaboration-migration.sql` once instead.

## Notes

New accounts require a valid invite code in the signup form; a database trigger also enforces this against direct API signups. Sessions persist in the browser. Documents and passage links sync through Aleia tables; images use the private `aleia-docs` bucket. Documents save shortly after typing stops and refresh from the database periodically. Saves merge changed text blocks so separate paragraphs can be edited without replacing the whole document. Refreshing an open document keeps its document link. Never put a service-role key in this repository.


