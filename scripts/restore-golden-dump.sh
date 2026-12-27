#!/usr/bin/env bash
# Restores a PostgreSQL golden dump from scratch into fhir-postgres.
# Temporarily stops fhir-server to release active JDBC connections and
# resets the public schema before running pg_restore.
#
# Usage:
#   ./scripts/restore-golden-dump.sh [INPUT_DUMP_PATH]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "$PROJECT_ROOT"

if [ -f "${PROJECT_ROOT}/.env" ]; then
  set -a
  # shellcheck disable=SC1091
  . "${PROJECT_ROOT}/.env"
  set +a
fi

PG_CONTAINER="${PG_CONTAINER:-fhir-postgres}"
PG_USER="${POSTGRES_USER:-hapi}"
PG_DB="${POSTGRES_DB:-hapi}"
DUMP_FILE="${1:-${PROJECT_ROOT}/backups/hapi_golden.dump}"

if [ ! -s "$DUMP_FILE" ]; then
  echo "Error: Dump file '${DUMP_FILE}' does not exist or is empty." >&2
  exit 1
fi

echo "Ensuring PostgreSQL container is running..."
docker compose up -d fhir-postgres

echo "Waiting for PostgreSQL readiness..."
READY=0
for _ in $(seq 1 30); do
  if docker exec "$PG_CONTAINER" pg_isready -U "$PG_USER" -d "$PG_DB" >/dev/null 2>&1; then
    READY=1
    break
  fi
  sleep 2
done

if [ "$READY" -ne 1 ]; then
  echo "Error: PostgreSQL did not become ready in time." >&2
  exit 1
fi

echo "Stopping fhir-server temporarily to release active database sessions..."
docker compose stop fhir-server

echo "Resetting database schema and restoring '${DUMP_FILE}'..."
START_TS="$(date +%s)"
docker exec "$PG_CONTAINER" psql -v ON_ERROR_STOP=1 -U "$PG_USER" -d "$PG_DB" \
  -c "DROP SCHEMA public CASCADE; CREATE SCHEMA public;" >/dev/null

docker exec -i "$PG_CONTAINER" pg_restore \
  -U "$PG_USER" \
  -d "$PG_DB" \
  --no-owner \
  --no-acl \
  --exit-on-error < "$DUMP_FILE"

END_TS="$(date +%s)"
echo "Database restored in $(( END_TS - START_TS ))s."

echo "Starting full HAPI FHIR R4 stack..."
docker compose up -d

echo "Waiting for HAPI FHIR R4 API to become available..."
for _ in $(seq 1 60); do
  if curl -fsS -m 5 http://127.0.0.1:8080/fhir/metadata >/dev/null 2>&1; then
    echo "Restore complete. HAPI FHIR R4 server is healthy and serving requests."
    exit 0
  fi
  sleep 3
done

echo "Warning: Database restored, but HAPI FHIR is still warming up. Check 'docker compose logs -f fhir-server'."
