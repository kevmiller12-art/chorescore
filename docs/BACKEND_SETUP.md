# Backend setup (Supabase)

The app talks to Supabase when `apps/ios/ChoreScore/Config/SupabaseConfig.plist` exists.
Without it, the app runs on sample data.

## 1. Create the project

1. Sign up at supabase.com and create a project named `chorescore`.
2. Save the database password in a password manager. Nobody else needs it.

## 2. Apply the database

Either:

- **SQL editor**: open SQL Editor in the dashboard, paste
  `supabase/migrations/20261129000001_core_schema.sql`, run it, then do the same with
  `20261129000002_operations.sql`. Run them in order, once each.
- **Supabase CLI**: `supabase login`, `supabase link --project-ref <ref>`, `supabase db push`.

Do not run anything in `supabase/tests/` against the hosted project. The shim there is for local Postgres only.

## 3. Auth settings

In Authentication:

1. **Sign In / Providers → Email**: enabled. Leave "Confirm email" on.
2. **Sign In / Providers → Allow anonymous sign-ins**: on. Child devices sign in anonymously, then
   redeem a parent's pairing code. An anonymous session without a code can read nothing.
3. **Emails → Templates → Magic Link**: make the body show the code, for example
   `<p>Your Chore Score code is <strong>{{ .Token }}</strong>. It expires in 1 hour.</p>`
   Do the same for **Confirm signup** so first-time sign-ins get a code too.
4. **Rate limits**: the built-in email sender allows only a few emails per hour. Set up custom SMTP
   (Resend, Postmark, etc.) before inviting real families.

## 4. Connect the app

1. In Project Settings → API (or Data API), copy the **Project URL** and the **anon / publishable** key.
   Never put the `service_role` / secret key in the app.
2. Copy `apps/ios/SupabaseConfig.example.plist` to `apps/ios/ChoreScore/Config/SupabaseConfig.plist`
   and fill in both values. This file is gitignored.
3. Regenerate the project so the plist is bundled: `cd apps/ios && xcodegen generate`.
4. Run the app. You'll see the email sign-in screen. "Explore with sample data" still works.

UI tests always pass `-useDemoData`, so they never touch the live backend.

## Local testing

`scripts/test-backend.sh` runs the migrations and SQL tests against a local Postgres 16 using a small
auth shim. See the script header for the connection variables.

## Before the App Store

- Account deletion must remove the auth user. That needs an edge function with the service key
  (`deleteAccount` in the app currently leaves all boards and signs out).
- Sign in with Apple needs a paid Apple Developer account.
