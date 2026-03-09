# Supabase DB Migration

Guide and scripts for moving a PostgreSQL-backed Supabase project from one Supabase project/account to another.

This repo focuses on the database migration path we used successfully:
- export from the old Supabase project
- restore into the new Supabase project
- validate row counts and critical tables
- cut application runtime over only after validation

## What This Covers

- `public` schema migration between Supabase projects
- optional `auth` schema inclusion
- direct connection vs session/transaction pooler handling
- PostgreSQL client version mismatch workaround via Docker
- post-restore validation

## What This Does Not Fully Automate

- storage bucket object migration
- edge functions migration
- dashboard settings migration
- secrets rotation
- application-specific smoke tests

If you rely on Supabase Auth users, decide explicitly whether to migrate `auth` as part of the DB move. Many teams migrate `public` first and treat auth separately.

## Files

- `.env.migration.example`: template for source and target connection info
- `scripts/migrate-supabase-project.sh`: dump, restore, validate
- `scripts/check-supabase-connections.sh`: sanity-check source/target URLs before restore

## Prerequisites

You need one of:
- PostgreSQL client tools matching or newer than the server version
- Docker, so the scripts can use `postgres:17`

You also need:
- old project database credentials
- new project database credentials
- project URL / publishable key / service role key for cutover

## Recommended Migration Strategy

1. Freeze writes or schedule a maintenance window.
2. Fill in `.env.migration` from `.env.migration.example`.
3. Verify source and target connectivity.
4. Run a dry run.
5. Dump source and restore target.
6. Validate critical tables and counts.
7. Update app runtime config to the new Supabase project.
8. Redeploy and smoke-test the app.
9. Rotate any exposed DB passwords or service role keys.

## Quick Start

Copy the template:

```bash
cp .env.migration.example .env.migration
```

Check connections:

```bash
bash scripts/check-supabase-connections.sh
```

Dry run:

```bash
bash scripts/migrate-supabase-project.sh --dry-run
```

Run the migration:

```bash
bash scripts/migrate-supabase-project.sh
```

Include Supabase Auth schema too:

```bash
bash scripts/migrate-supabase-project.sh --include-auth
```

## Connection Notes

Supabase commonly gives you multiple connection options:

- direct DB host
- session pooler
- transaction pooler

Use this order of preference:

1. direct
2. session pooler
3. transaction pooler

Why:
- direct is best for full dump/restore
- session pooler is often the best fallback when direct is IPv6-only
- transaction pooler can work for some operations but is less ideal for larger restore flows

If your direct host is IPv6-only and your environment cannot reach it, use the session pooler URL for the target restore.

## Auth and Other Schemas

By default the migration script restores only the `public` schema.

That is usually the safest default because:
- it moves your app data
- it avoids coupling the migration to Supabase-managed auth internals unless you intend to do that

If you need auth users in the same restore, pass `--include-auth`.

## Security

- Do not commit `.env.migration`
- Treat service role keys and DB passwords as secrets
- Rotate keys after any accidental exposure

## Cutover Checklist

After the restore succeeds, update your app to point at the new project:

- worker/server runtime `SUPABASE_URL`
- worker/server runtime `SUPABASE_ANON_KEY` or publishable key
- worker/server secret `SUPABASE_SERVICE_ROLE_KEY`
- frontend `VITE_SUPABASE_URL`
- frontend `VITE_SUPABASE_PUBLISHABLE_KEY`

Then:
- redeploy
- test auth
- test reads
- test writes
- test any admin flow

## Troubleshooting

### `pg_dump: server version mismatch`

Your local client is older than the Supabase server. Use Docker:

```bash
docker run --rm postgres:17 pg_dump --version
```

### `Cannot assign requested address`

This usually means the direct host is IPv6-only and your current environment cannot reach it. Switch to the session pooler URL.

### `Tenant or user not found`

Your pooler URI is wrong. Copy the full session/transaction pooler URI directly from the Supabase dashboard instead of constructing it manually.

### Restore warnings on `DROP ... does not exist`

Those are common when the target project is mostly empty. Validate the final tables and row counts before deciding the restore failed.
