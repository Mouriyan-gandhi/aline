# Aline development deployment

The deployment uses one Render Free Docker web service and external Supabase PostgreSQL.
Render Dashboard/MCP service settings are the active deployment configuration. This is a
team-testing deployment; it does not establish that every app feature is complete.

## Configuration

- Repository: Harshit-OO7/Aline-Backend, branch codex/supabase-render-20261219.
- Service root: backend; Dockerfile: ./Dockerfile; listen: 0.0.0.0:8080.
- Compute plan: free; health check: /health (includes a database query).
- DATABASE_URL: private Supabase transaction-pooler URI, set in Render environment settings.
- ALINE_AUTH_MODE=supabase and SEED_DEMO_QUESTIONS=0.
- The existing public Supabase URL/publishable key identify the development Auth project.
  SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY can override them.
- No admin secret is needed for runtime token validation. SUPABASE_SECRET_KEY is configured
  privately on the backend for coordinated Auth/app-data account deletion with durable retries.

## Data and migration

All account/community/resume metadata and original upload bytes use the private aline
PostgreSQL schema. Bytes use BYTEA columns so the document and file commit atomically.
This consumes the Supabase database allowance; separate object storage is not used yet.
No data relies on Render's local filesystem. The SQLite path remains for local fixtures.
Render startup refuses to fall back to SQLite when DATABASE_URL is missing.

Private schema access is revoked from PUBLIC, anon and authenticated database roles;
RLS is enabled without client policies. The backend connects using its trusted server
connection and derives request ownership from a Supabase-validated bearer token.
Database credentials must never be embedded in iOS, committed, or printed in logs.

Create a consistent local SQLite backup and upgrade that snapshot using init_db with
SQLite selected, then run `python -m app.migrate_sqlite /private/path/snapshot.db` with
DATABASE_URL configured. The importer refuses a nonempty destination, compares every
field and file byte, commits in one transaction, and recognizes repeated imports.
Never automatically assign legacy device identities to a different Supabase user.

## Verification

`PYTHONPATH=backend python -m unittest discover -s tests -v` runs local contracts.
Set ALINE_TEST_POSTGRES_URL explicitly to also exercise disposable aline_test_* schemas.
Tests never truncate the live aline schema. /health returning 200 and data_store=postgresql
verifies database connectivity; verify private routes reject unauthenticated requests too.

## iOS and free limits

Open Aline-iOS/Aline.xcodeproj and choose the Aline Cloud scheme for hosted
testing; the shared HTTPS API URL is configured. Aline Local retains localhost for Mac simulator work.
App appearance and navigation are unchanged by deployment configuration.

Render Free may sleep after 15 minutes without traffic and take about a minute to wake.
The existing opensync-api service shares workspace free allowances. No paid disk, paid
compute, managed Render database or always-on worker is required or provisioned.
Official limits: https://render.com/docs/free
