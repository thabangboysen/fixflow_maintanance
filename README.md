# FixFlow

Residence maintenance management system for Corridor Hills (and future residences).

## Tech Stack

- **Frontend**: React 19 + TypeScript + TanStack Start (Router + Start)
- **UI**: Tailwind CSS + Radix UI + shadcn/ui components
- **Backend**: Supabase (PostgreSQL + Auth + Storage)
- **Hosting**: Vercel (planned)

## Getting Started

### Prerequisites

- Node.js 22.12+ or 24+
- npm 10+

### 1. Clone the repository

This project is maintained in the private repository
`https://github.com/thabangboysen/fixflow-remediation`.

```bash
git clone https://github.com/thabangboysen/fixflow-remediation.git
cd fixflow-remediation
```

### 2. Install dependencies

```bash
npm ci
```

For a clean-clone quality check, run:

```bash
npx tsc --noEmit
npm test
npm run lint
npm run build
```

Database migrations are not part of cloning, installing, development, build,
or quality-check setup. For isolated local migration testing, follow
[Local Supabase migration testing](./docs/LOCAL_SUPABASE_TESTING.md) and use
`npm run db:migrate:local`. The hosted migration command is not for ordinary
setup or checks; it requires deliberate operator review and explicit
authorization.

### 3. Environment variables

Copy the example file and fill in your values:

```bash
cp .env.example .env
```

The browser and server each need the project URL and publishable key:

```
APP_URL=http://localhost:3000
VITE_SUPABASE_URL=https://your-project-id.supabase.co
VITE_SUPABASE_PUBLISHABLE_KEY=your-publishable-or-anon-key
SUPABASE_URL=https://your-project-id.supabase.co
SUPABASE_PUBLISHABLE_KEY=your-publishable-or-anon-key
```

`APP_URL` is the canonical application origin used for staff password setup
redirects. Set it to `http://localhost:3000` locally and the exact HTTPS origin
of the deployed app in production. It is read only by server functions;
redirect destinations are not accepted from browser input. Add
`${APP_URL}/reset-password` to the Supabase Auth redirect URL allowlist (and
replace `APP_URL` with the literal origin when configuring the dashboard).

The public report form requires a student number, room number, first name, and
surname, but does not check those values against student or room records. They
are stored as unverified claims and are never linked to a student account.
Public report references are high-entropy tracking capabilities; tracking
returns status and category only, not names, room details, photos, or private
history. Previously verified student accounts can continue to view their own
reports through RLS.

On Vercel, the reporting endpoint rate-limits using the platform-provided
`X-Real-IP` header and fails closed if it is missing or invalid. It does not
trust `CF-Connecting-IP` or caller-supplied forwarding-header fallbacks.

Staff, management, and administrator email-code authentication remains
unchanged. The local Supabase Auth email settings and template are in
`supabase/config.toml` and `supabase/templates/magic_link.html`; SMTP delivery
is configured separately in Supabase Auth. Do not put an SMTP password in
application variables or frontend configuration.

The VITE-prefixed pair is public and is used only by the browser. The
non-prefixed pair is read by server functions. Configure both pairs in local
development and in the deployment environment.

Server functions that use privileged database operations also require:

```
SUPABASE_SERVICE_ROLE_KEY=your-service-role-key
```

Set this as a server-only secret in the hosting provider. Never add a `VITE_`
prefix to it, commit its value, or expose it to client code. Database
migrations additionally use `SUPABASE_DB_MIGRATION_URL` when run through
Drizzle; this is a private database connection string and must also remain
server-only.

### Public student demo deployment

The public `/report` and `/track` pages persist data in the existing Supabase
project, not in browser storage, process memory, or the hosting filesystem.
Submission writes the unverified reporter claims and report reference to
`public.maintenance_reports`; optional re-encoded photos go to the private
`report-photos` bucket. Tracking looks up that same stored reference and
returns only the report status, category, and timestamps. This lets a visitor
submit on one device and track from another.

Before deploying, apply the reviewed migrations through
`0011_public_unverified_report_claims.sql` to the intended Supabase database
after reconciling its migration history. Do not run migrations as part of the
build or against a hosted database without explicit operator approval. The
deployed app also needs `APP_URL` set to its exact HTTPS origin,
`SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, the matching `VITE_SUPABASE_URL`
and `VITE_SUPABASE_PUBLISHABLE_KEY`, and `SUPABASE_SERVICE_ROLE_KEY` as a
server-only secret. Never use a `VITE_` prefix for the service-role key.

The Vercel preset is selected when Vercel sets `VERCEL=1`. After deployment,
verify a report submission and its reference lookup from a separate browser or
device. A successful local build alone does not verify deployed environment
variables, database migration state, or hosted persistence.

### Database migrations

For isolated local testing, start the local Supabase stack separately, set
`SUPABASE_LOCAL_DB_URL` to the local database URL, and use:

```bash
npm run db:migrate:local
```

This command explicitly selects the local configuration, which accepts only
`127.0.0.1:54322` and reads only `SUPABASE_LOCAL_DB_URL`.

`npm run db:migrate` is the hosted-database migration command. It uses
`SUPABASE_DB_MIGRATION_URL` and must be run only after deliberate operator
review and explicit authorization for the intended hosted project. Never run
it as part of ordinary clone, install, development, build, or test checks. The
application runtime does not need this database-owner connection string.

### Database schema and integrity

The ordered, reviewed SQL files in `drizzle/migrations` are the single
authoritative schema history. The Drizzle migrator is used only to apply these
versioned SQL migrations; do not use `drizzle-kit generate` or `drizzle-kit
push` to create a competing schema. `drizzle/schema.ts` is intentionally
documentation-only because the schema includes Supabase Auth, Storage, RLS,
and PostgreSQL trigger definitions that are managed in SQL.

Before applying Phase 2, run the read-only queries in
`drizzle/validation/phase2_preflight.sql` in the Supabase SQL Editor and review
the results. For local testing, apply the migration with
`npm run db:migrate:local` and run the validation queries again. Hosted
migration execution requires the separate review and explicit authorization
described above. The migration stops on identity, directory, report, or
timestamp conflicts instead of silently choosing or deleting records.

The Phase 3 migration (`0003_phase3_maintenance_workflow.sql`) requires the
Phase 1 and Phase 2 migrations to have been applied first. It enforces report
acknowledgement, skill-checked assignment, staff acknowledgement and progress,
completion submission, and management verification/reopening through
role-checked PostgreSQL operations. A completion submission remains open until
management verifies it; only verification closes a report. For local testing,
apply it with `npm run db:migrate:local` after confirming the preceding
migrations are recorded. Hosted application requires separate explicit
authorization.

The Phase 4 migration (`0004_phase4_notifications.sql`) adds user-owned,
database-backed in-app notifications and per-event preferences. Database
triggers create notifications in the same transaction as report submission,
acknowledgement, assignment/reassignment, work start, private-note progress
updates, completion submission, verification, and reopening. Notification
records contain generic report updates only; private staff notes are never
copied into a student notification. RLS restricts each account to its own
notification history and preferences. Supabase Realtime is used when the
publication exists; the client also polls as a fallback.

After applying Phase 4, run the read-only checks in
`drizzle/validation/phase4_notifications.sql`. Then, with separate student,
staff, management, and administrator accounts, exercise each workflow event
and confirm only its intended recipients receive a notification. Verify read,
unread, preferences, report links, and cross-account denial. This project has
no configured general-purpose email or SMS notification provider, so Phase 4
delivers in-app notifications only. No student OTP delivery is used.

`students` is the authoritative student directory. `residence_students` is
retained as a read-only reconciliation archive and is no longer written by
application code. The legacy schema did not contain personal email or phone
fields; missing canonical student records therefore need a human-verified
email/phone before they can be imported. New CSV imports require an email and
support an optional phone column; omitted contact columns preserve existing
values. An email change is rejected for already-linked accounts.

The preflight query reports the exact `TMP-` report-reference count and rows.
No test report is deleted automatically: review the identified rows, back up
each report and its history, confirm it is a test record, then perform a
separate reviewed cleanup. The migration preserves all maintenance reports.
It also keeps the report-photo bucket private, with an 8 MiB upload limit and
owner/assignment-scoped policies. Before a photo is linked to a report, the
server decodes and re-encodes its bytes, accepting only JPEG, PNG, or WebP
content whose format matches its extension. Malformed or undecodable files,
animated images, and images exceeding 40 megapixels are rejected.

For the first administrator, use the manual provisioning steps in
[Administrator provisioning](#administrator-provisioning) rather than a public
bootstrap endpoint.

### 4. Run locally

```bash
npm run dev
```

The app will be available at `http://localhost:3000`.

## Project Structure

```
src/
  components/     # UI and feature components
  hooks/          # React hooks (including auth)
  integrations/   # Supabase client and related
  routes/         # TanStack Router routes
  lib/            # Shared utilities
drizzle/          # Database schema and migrations
```

## Important Notes

- This project is independent of hosted project-builder integrations.
- Authentication, database access and private report-photo storage are
  provided by the configured Supabase project.
- Never commit the real `.env` file.

## Scripts

| Command                    | Description                                                                     |
| -------------------------- | ------------------------------------------------------------------------------- |
| `npm run dev`              | Start development server                                                        |
| `npm run build`            | Production build                                                                |
| `npm run preview`          | Preview production build                                                        |
| `npm run lint`             | Run ESLint                                                                      |
| `npm run test`             | Run tests                                                                       |
| `npm run db:migrate:local` | Apply Drizzle migrations to the exact local endpoint `127.0.0.1:54322`          |
| `npm run db:migrate`       | Hosted migration command; requires deliberate review and explicit authorization |

## Administrator provisioning

There is intentionally no public first-administrator signup endpoint. A
trusted project owner must provision the first account:

1. In the Supabase SQL Editor, run the following guarded statement after
   replacing the two placeholders. It refuses to run if an administrator
   account already exists:

   ```sql
   do $$
   begin
     if exists (
       select 1 from public.staff_accounts
       where role = 'admin'
     ) then
       raise exception 'An administrator account already exists.';
     end if;

     insert into public.staff_accounts (full_name, email, role, active)
     values ('REPLACE WITH ADMIN NAME', 'admin@example.edu', 'admin', true);
   end
   $$;
   ```

2. Invite that same email through the Supabase Dashboard (or create its auth
   user there). The database trigger links the auth identity and assigns the
   directory role.
3. Use the staff sign-in page's password setup link to set a password after
   confirming access to that mailbox.

Do not grant administrator access to an address until its owner is verified.
Subsequent accounts should be added by an administrator through the existing
team-management workflow.

## License

Private – All rights reserved.
#   f i x f l o w _ m a i n t a n a n c e  
 #   f i x f l o w _ m a i n t a n a n c e  
 #   f i x f l o w _ m a i n t a n a n c e  
 #   f i x f l o w _ m a i n t a n a n c e  
 