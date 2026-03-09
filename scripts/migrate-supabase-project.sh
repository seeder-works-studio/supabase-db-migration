#!/bin/bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ENV_FILE="$ROOT_DIR/.env.migration"
DUMP_DIR="$ROOT_DIR/.tmp"
DUMP_FILE="$DUMP_DIR/supabase-project-migration.dump"
INCLUDE_AUTH=0
DRY_RUN=0
USE_DOCKER=1

usage() {
  cat <<EOH
Usage: bash scripts/migrate-supabase-project.sh [options]

Options:
  --dry-run       Show the plan only
  --include-auth  Include the auth schema in the dump/restore
  --no-docker     Use local pg_dump/pg_restore/psql if installed
  --help          Show help
EOH
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --include-auth)
      INCLUDE_AUTH=1
      shift
      ;;
    --no-docker)
      USE_DOCKER=0
      shift
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

if [[ ! -f "$ENV_FILE" ]]; then
  echo "Missing $ENV_FILE" >&2
  echo "Copy .env.migration.example to .env.migration first." >&2
  exit 1
fi

# shellcheck disable=SC1090
source "$ENV_FILE"

normalize_pg_url() {
  local url="$1"
  if [[ "$url" == */postgres ]]; then
    printf %sn "$url"
  else
    printf %s/postgresn "${url%/}"
  fi
}

pick_db_url() {
  local direct="${1:-}"
  local session="${2:-}"
  local transaction="${3:-}"

  if [[ -n "$direct" ]]; then
    normalize_pg_url "$direct"
    return
  fi

  if [[ -n "$session" ]]; then
    normalize_pg_url "$session"
    return
  fi

  if [[ -n "$transaction" ]]; then
    normalize_pg_url "$transaction"
    return
  fi
}

require_var() {
  local name="$1"
  if [[ -z "${!name:-}" ]]; then
    echo "Missing required variable: $name" >&2
    exit 1
  fi
}

require_var OLD_SUPABASE_PROJECT_ID
require_var NEW_SUPABASE_PROJECT_ID

SOURCE_DB_URL="$(pick_db_url "${OLD_SUPABASE_DB_DIRECT_URL:-}" "${OLD_SUPABASE_DB_SESSION_POOL_URL:-}" "${OLD_SUPABASE_DB_TRANSACTION_POOL_URL:-}")"
TARGET_DB_URL="$(pick_db_url "${NEW_SUPABASE_DB_DIRECT_URL:-}" "${NEW_SUPABASE_DB_SESSION_POOL_URL:-}" "${NEW_SUPABASE_DB_TRANSACTION_POOL_URL:-}")"

if [[ -z "$SOURCE_DB_URL" || -z "$TARGET_DB_URL" ]]; then
  echo "Missing a usable source or target DB URL." >&2
  exit 1
fi

SCHEMAS=(--schema=public)
if [[ "$INCLUDE_AUTH" -eq 1 ]]; then
  SCHEMAS+=(--schema=auth)
fi

mkdir -p "$DUMP_DIR"

if [[ "$USE_DOCKER" -eq 1 ]]; then
  PG_DUMP_CMD=(docker run --rm -v "$ROOT_DIR:/work" -w /work postgres:17 pg_dump)
  PG_RESTORE_CMD=(docker run --rm -v "$ROOT_DIR:/work" -w /work postgres:17 pg_restore)
  PSQL_CMD=(docker run --rm postgres:17 psql)
else
  PG_DUMP_CMD=("${PG_DUMP_BIN:-pg_dump}")
  PG_RESTORE_CMD=("${PG_RESTORE_BIN:-pg_restore}")
  PSQL_CMD=("${PSQL_BIN:-psql}")
fi

echo "Migration plan"
echo "  Source project: $OLD_SUPABASE_PROJECT_ID"
echo "  Target project: $NEW_SUPABASE_PROJECT_ID"
echo "  Dump file: $DUMP_FILE"
echo "  Schemas: ${SCHEMAS[*]//--schema=/}"
echo "  Transport: $( [[ "$USE_DOCKER" -eq 1 ]] && echo docker-postgres-17 || echo local-clients )"
echo ""

if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "Dry run only. No changes were made."
  exit 0
fi

read -r -p "Type migrate to continue: " confirmation
if [[ "$confirmation" != "migrate" ]]; then
  echo "Cancelled."
  exit 1
fi

"${PG_DUMP_CMD[@]}" \
  --format=custom \
  --no-owner \
  --no-privileges \
  "${SCHEMAS[@]}" \
  --file="$DUMP_FILE" \
  "$SOURCE_DB_URL"

"${PG_RESTORE_CMD[@]}" \
  --clean \
  --if-exists \
  --no-owner \
  --no-privileges \
  --dbname="$TARGET_DB_URL" \
  "$DUMP_FILE"

echo ""
echo "Validating target tables"
"${PSQL_CMD[@]}" "$TARGET_DB_URL" -tAc "select to_regclass(public.suppliers), to_regclass(public.categories), to_regclass(public.metros);"
"${PSQL_CMD[@]}" "$TARGET_DB_URL" -tAc "select suppliers, count(*) from public.suppliers union all select categories, count(*) from public.categories union all select metros, count(*) from public.metros order by 1;"

cat <<EOH

Migration finished.

Next steps:
  1. Update app runtime envs to the new project
  2. Redeploy
  3. Test reads, writes, auth, and admin flows
  4. Rotate any exposed service-role keys or DB passwords
EOH
