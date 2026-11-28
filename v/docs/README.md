# Aleia Docs setup

Aleia Docs is published at `/v/docs/` and has its own isolated Supabase tables prefixed `aleia_`.

## Supabase

1. Open the Supabase project SQL Editor.
2. Review and run `supabase-setup.sql`. It only creates `aleia_*` tables and the private `aleia-docs` image bucket; it does not modify the other app's tables.
3. In Authentication settings, enable the sign-in method you want (email/password is simplest) and add `https://villin.lol/v/docs/` to the allowed redirect URLs.
4. `app-config.js` contains the browser-safe project URL and publishable key. Never place a service-role/secret key in this folder or GitHub.

## Current limitation

The current UI is still a local-storage prototype. Running the SQL does not make documents shared yet. The app must be updated to use Supabase Auth, the `aleia_*` tables, Realtime, and Storage before staff data is actually synced across browsers. Its current `PVP` gate is a prototype convenience and must not be treated as secure authentication.

## Hosting

The repository's existing GitHub Pages/Cloudflare configuration controls deployment. The Aleia Docs files are self-contained in this folder; configure the existing Cloudflare Pages project to deploy the repository's current root/build setup. No new Cloudflare project or database is created by this folder.
