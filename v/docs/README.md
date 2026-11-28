# Aleia Docs setup

Aleia Docs is published at `/v/docs/` and uses isolated `aleia_*` tables in the existing Supabase project.

## Supabase

1. Run `supabase-setup.sql` from the Supabase SQL Editor. It creates the Aleia tables and private `aleia-docs` image bucket without altering the other app's tables. Re-running it refreshes the Aleia policies.
2. Enable Email/password under Authentication providers, disable email confirmation for an invite-only staff test if desired, and allow `https://villin.lol/v/docs/` in URL Configuration.
3. `app-config.js` contains only the browser-safe project URL and publishable key. Never put a service-role/secret key in this folder.
4. Staff create accounts using the site login. They need a valid staff account and select their display name and department on sign-in.

## Notes

Documents, departments, passage links, and inserted images are stored in the Aleia tables/private bucket. Sign-in sessions persist in the browser. Realtime notifies other open clients when a document changes; simultaneous edits are last-save-wins and are not character-by-character collaboration yet. Existing content saved in localStorage on a device is imported only when the cloud has no documents. The old `PVP` gate is not used for Supabase sign-in.

## Hosting

The existing Cloudflare Pages project controls deployment. The files are in `/v/docs/`; deploying the repository's updated `main` branch publishes the change.
