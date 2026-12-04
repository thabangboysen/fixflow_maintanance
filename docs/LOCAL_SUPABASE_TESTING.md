# Local Supabase migration testing

This workflow is for an isolated Supabase stack on this machine. It does not
link the Supabase CLI to a hosted project. The project identity in
`supabase/config.toml` is local-only. The local Drizzle config accepts only a
PostgreSQL URL whose hostname is exactly `127.0.0.1` and whose port is exactly
`54322`.

Do not use `supabase link`, hosted database URLs, `.env.example` database
values, or `npm run db:migrate` for this test. Use only
`npm run db:migrate:local`; it explicitly selects `drizzle.local.config.ts`.
That configuration reads only `SUPABASE_LOCAL_DB_URL` and never falls back to
`SUPABASE_DB_MIGRATION_URL` or another hosted database variable.

## Commands for the separately approved local test stage

Starting Supabase and applying project migrations are separate operations.
Run the start command only when local stack startup is approved. Apply
migrations only after separate, explicit approval:

```powershell
npx supabase start
```

The CLI reports the local database URL at startup. Set the local URL explicitly before applying the checked-in Drizzle
migrations. It must point exactly to `127.0.0.1:54322`; the default local
Supabase database URL is:

```powershell
$env:SUPABASE_LOCAL_DB_URL = 'postgresql://postgres:postgres@127.0.0.1:54322/postgres'
npm run db:migrate:local
Remove-Item Env:SUPABASE_LOCAL_DB_URL
```

The local Drizzle config fails closed if the variable is missing, malformed,
uses a non-PostgreSQL protocol, does not use the exact hostname and port, or
contains connection overrides. It never reads `SUPABASE_DB_MIGRATION_URL` or
uses the hosted connection documented in `.env.example`.

The project migration history is stored under `drizzle/migrations`, not
`supabase/migrations`. Therefore `supabase start` only starts the local
services; it does not apply the project migrations. The Drizzle command above
is the migration-application step and must remain separately approved. Do not
use `npm run db:migrate` for local testing; that command uses the
production-oriented Drizzle configuration.

## Fresh-database suitability

The migration SQL references Supabase-managed `auth` and `storage` schemas, so
it must be tested against a Supabase local stack rather than a plain PostgreSQL
container.

The checked-in history contains twelve forward-only migrations, `0000`
through `0011_public_unverified_report_claims.sql`. Migration `0011` stores
public reporter details as claims, leaves their `student_id` unset, prevents
automatic linking, and adds a separate rate limit for reference tracking.
It also detaches records created as unverified by migration `0010` from
directory-derived student identities without deleting reports, students,
assignments, or history. The Drizzle journal registers all twelve SQL files.
The reviewed SQL files remain authoritative; do not generate replacement
schemas or snapshots.

Before applying the repaired journal to **any existing database**, inspect that
target's Drizzle migration history and establish whether `0008` was previously
applied outside the journal. Reconcile the recorded history with the actual
database schema before running another migration; blindly applying a newly
registered `0008` to a database where it already ran can fail or leave history
inconsistent. Repeat this check independently for every target database. Do not
use a hosted database for this local test.

An isolated, fresh local Supabase stack has no existing project migration
history to reconcile, but a successful application run has not yet been
verified. Apply only after the local stack and reviewed migration history are
confirmed and the separate migration-application step is explicitly approved.
Review any failure before considering the sequence validated. Do not edit
historical migrations to make a test pass.

Use `npx supabase status` to verify that the local stack is running. The CLI's
`migration list` reports Supabase CLI migrations, not this project's Drizzle
history. Inspect Drizzle history with a read-only query against the verified
local URL:

```powershell
$env:SUPABASE_LOCAL_DB_URL = 'postgresql://postgres:postgres@127.0.0.1:54322/postgres'
node --input-type=module -e 'import postgres from "postgres"; const sql=postgres(process.env.SUPABASE_LOCAL_DB_URL); try { await sql.begin(async tx => { await tx`set transaction read only`; const [table]=await tx`select to_regclass(''drizzle.__drizzle_migrations'') as name`; if (!table.name) { console.log("Drizzle history table is absent."); return; } console.table(await tx.unsafe("select created_at from drizzle.__drizzle_migrations order by created_at")); }); } finally { await sql.end(); }'
Remove-Item Env:SUPABASE_LOCAL_DB_URL
```

Match the returned `created_at` values to `when` in
`drizzle/migrations/meta/_journal.json` to determine which project migrations
ran. Do not query or migrate any URL other than the validated local endpoint.
Never use `supabase link` or the production Drizzle configuration for this
test.
