#!/usr/bin/env bash
# Creates a compressed PostgreSQL custom-format snapshot ("golden dump")
# from the running fhir-postgres container and verifies archive integrity.
#
# Usage:
#   ./scripts/create-golden-dump.sh [OUTPUT_DUMP_PATH]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

if [ -f "${PROJECT_ROOT}/.env" ]; then
  set -a
  # shellcheck disable=SC1091
  . "${PROJECT_ROOT}/.env"
  set +a
fi

PG_CONTAINER="${PG_CONTAINER:-fhir-postgres}"
PG_USER="${POSTGRES_USER:-hapi}"
PG_DB="${POSTGRES_DB:-hapi}"
BACKUP_DIR="${PROJECT_ROOT}/backups"
DUMP_FILE="${1:-${BACKUP_DIR}/hapi_golden.dump}"
TMP_FILE="${DUMP_FILE}.tmp"

if ! docker inspect -f '{{.State.Running}}' "$PG_CONTAINER" 2>/dev/null | grep -qx "true"; then
  echo "Error: Container '${PG_CONTAINER}' is not running. Start the stack first with 'docker compose up -d'." >&2
  exit 1
fi

mkdir -p "$(dirname "$DUMP_FILE")"

echo "Checking PostgreSQL readiness..."
docker exec "$PG_CONTAINER" pg_isready -U "$PG_USER" -d "$PG_DB" >/dev/null

echo "Creating compressed snapshot at ${DUMP_FILE}..."
rm -f "$TMP_FILE"
docker exec "$PG_CONTAINER" pg_dump \
  -U "$PG_USER" \
  -d "$PG_DB" \
  -Fc \
  --compress=6 \
  --no-owner \
  --no-acl > "$TMP_FILE"

if [ ! -s "$TMP_FILE" ]; then
  rm -f "$TMP_FILE"
  echo "Error: Generated dump file is empty." >&2
  exit 1
fi

echo "Verifying dump archive integrity..."
docker exec -i "$PG_CONTAINER" pg_restore --list < "$TMP_FILE" >/dev/null

mv "$TMP_FILE" "$DUMP_FILE"
echo "Golden dump created successfully:"
ls -lh "$DUMP_FILE"
