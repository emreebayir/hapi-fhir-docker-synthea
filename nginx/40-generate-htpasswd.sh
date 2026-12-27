#!/bin/sh
# Automatically generates /etc/nginx/.htpasswd on container startup
# from FHIR_BASIC_AUTH_USER and FHIR_BASIC_AUTH_PASSWORD environment variables.
set -eu

if [ -z "${FHIR_BASIC_AUTH_USER:-}" ] || [ -z "${FHIR_BASIC_AUTH_PASSWORD:-}" ]; then
  echo "ERROR: FHIR_BASIC_AUTH_USER and FHIR_BASIC_AUTH_PASSWORD must be provided." >&2
  exit 1
fi

HTPASSWD_FILE="/etc/nginx/.htpasswd"

if command -v htpasswd >/dev/null 2>&1; then
  htpasswd -bc "$HTPASSWD_FILE" "$FHIR_BASIC_AUTH_USER" "$FHIR_BASIC_AUTH_PASSWORD" >/dev/null 2>&1
elif command -v openssl >/dev/null 2>&1; then
  HASH="$(openssl passwd -apr1 "$FHIR_BASIC_AUTH_PASSWORD")"
  printf '%s:%s\n' "$FHIR_BASIC_AUTH_USER" "$HASH" > "$HTPASSWD_FILE"
elif command -v mkpasswd >/dev/null 2>&1; then
  HASH="$(mkpasswd -m sha-512 "$FHIR_BASIC_AUTH_PASSWORD")"
  printf '%s:%s\n' "$FHIR_BASIC_AUTH_USER" "$HASH" > "$HTPASSWD_FILE"
else
  printf '%s:{PLAIN}%s\n' "$FHIR_BASIC_AUTH_USER" "$FHIR_BASIC_AUTH_PASSWORD" > "$HTPASSWD_FILE"
fi

chown root:nginx "$HTPASSWD_FILE" 2>/dev/null || true
chmod 640 "$HTPASSWD_FILE" 2>/dev/null || chmod 644 "$HTPASSWD_FILE"
