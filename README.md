# DVG Factory Management System

## Database setup
1. Create a project at supabase.com (Mumbai region).
2. SQL Editor: run `supabase/migrations/001_schema.sql`, then `002_security.sql`, once each.
3. Authentication: turn off public sign-ups. Add 4 users: admin, security, office1, office2.
4. For each, in SQL Editor (use the user's UUID; role is admin, security or office):
   `insert into profiles (id, full_name, role) values ('UUID', 'Name', 'admin');`
5. Set the real guard names:
   `update app_settings set value = '["Name A","Name B"]' where key = 'guard_names';`

The app will need only the Project URL and anon (publishable) key. Never the service role key.

## Project structure (Flutter, to be built)
    lib/
      main.dart
      core/        config, theme, router, validators, IST formatting
      data/        models, Supabase repositories
      features/    auth, inward, outward, camera, parties, materials,
                   dashboard, invoice_pending, reports, audit
      widgets/     shared form fields, buttons
    supabase/migrations/
    test/

## Saving an entry
App creates a UUID, uploads photos to `entry-photos/<inward|outward>/<id>/`,
then calls `submit_entry`. Vehicle numbers: capitals, no spaces.
