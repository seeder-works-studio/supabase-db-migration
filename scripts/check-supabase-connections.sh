#!/bin/bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ENV_FILE="$ROOT_DIR/.env.migration"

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

SOURCE_DB_URL="$(pick_db_url "${OLD_SUPABASE_DB_DIRECT_URL:-}" "${OLD_SUPABASE_DB_SESSION_POOL_URL:-}" "${OLD_SUPABASE_DB_TRANSACTION_POOL_URL:-}")"
TARGET_DB_URL="$(pick_db_url "${NEW_SUPABASE_DB_DIRECT_URL:-}" "${NEW_SUPABASE_DB_SESSION_POOL_URL:-}" "${NEW_SUPABASE_DB_TRANSACTION_POOL_URL:-}")"

if [[ -z "$SOURCE_DB_URL" || -z "$TARGET_DB_URL" ]]; then
  echo "Missing a usable source or target DB URL." >&2
  exit 1
fi

for label in source target; do
  if [[ "$label" == "source" ]]; then
    url="$SOURCE_DB_URL"
  else
    url="$TARGET_DB_URL"
  fi

  echo "Testing $label"
  docker run --rm postgres:17 psql "$url" -tAc "select current_database(), current_user, version()"
done
