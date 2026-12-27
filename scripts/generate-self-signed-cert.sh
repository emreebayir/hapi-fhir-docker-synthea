#!/usr/bin/env bash
# Generates a self-signed TLS certificate and private key under ./certs/
# Usage: ./scripts/generate-self-signed-cert.sh [hostname_or_ip]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
CERT_DIR="${PROJECT_ROOT}/certs"
HOST_ARG="${1:-localhost}"
DAYS="${CERT_DAYS:-365}"

mkdir -p "$CERT_DIR"

SAN_ENTRIES="DNS:localhost,IP:127.0.0.1"
if [ "$HOST_ARG" != "localhost" ] && [ "$HOST_ARG" != "127.0.0.1" ]; then
  if [[ "$HOST_ARG" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    SAN_ENTRIES="${SAN_ENTRIES},IP:${HOST_ARG}"
  else
    SAN_ENTRIES="${SAN_ENTRIES},DNS:${HOST_ARG}"
  fi
fi

TMP_CNF="$(mktemp)"
trap 'rm -f "$TMP_CNF"' EXIT

cat > "$TMP_CNF" <<EOF
[req]
default_bits       = 2048
prompt             = no
default_md         = sha256
x509_extensions    = v3_req
distinguished_name = dn

[dn]
CN = ${HOST_ARG}
O  = HAPI FHIR R4 Stack

[v3_req]
subjectAltName = ${SAN_ENTRIES}
keyUsage = digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
EOF

echo "Generating self-signed TLS certificate for CN=${HOST_ARG} (SAN: ${SAN_ENTRIES})..."
openssl req -x509 -nodes -newkey rsa:2048 \
  -days "$DAYS" \
  -keyout "${CERT_DIR}/server.key" \
  -out "${CERT_DIR}/server.crt" \
  -config "$TMP_CNF" >/dev/null 2>&1

chmod 600 "${CERT_DIR}/server.key"
chmod 644 "${CERT_DIR}/server.crt"

echo "TLS certificate generated:"
echo "  Certificate : ${CERT_DIR}/server.crt"
echo "  Private Key : ${CERT_DIR}/server.key"
