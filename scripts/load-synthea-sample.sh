#!/usr/bin/env bash
# Ordered, resumable bulk loader for Synthea FHIR R4 transaction bundles.
# Loads Organization/Location bundles first, Practitioner bundles second,
# and Patient / clinical resource bundles afterward to satisfy FHIR references.
#
# Usage:
#   ./scripts/load-synthea-sample.sh [DATA_DIR]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

if [ -f "${PROJECT_ROOT}/.env" ]; then
  set -a
  # shellcheck disable=SC1091
  . "${PROJECT_ROOT}/.env"
  set +a
fi

export DATA_DIR="${1:-${PROJECT_ROOT}/data}"
export FHIR_BASE_URL="${FHIR_BASE_URL:-http://127.0.0.1:8080/fhir}"
export LOAD_STATE_FILE="${LOAD_STATE_FILE:-${DATA_DIR}/.loaded_bundles.state}"

if [ ! -d "$DATA_DIR" ]; then
  echo "Error: Data directory '${DATA_DIR}' does not exist." >&2
  exit 1
fi

python3 - <<'PY'
import base64
import glob
import json
import os
import ssl
import sys
import time
import urllib.error
import urllib.request

BASE_URL = os.environ["FHIR_BASE_URL"].rstrip("/")
DATA_DIR = os.environ["DATA_DIR"]
STATE_FILE = os.environ["LOAD_STATE_FILE"]
BASIC_USER = os.environ.get("FHIR_BASIC_AUTH_USER", "")
BASIC_PASS = os.environ.get("FHIR_BASIC_AUTH_PASSWORD", "")
INSECURE_TLS = os.environ.get("FHIR_INSECURE_TLS", "false").lower() in ("1", "true", "yes")
MAX_RETRIES = 3


def classify_bundle(path: str) -> int:
    """Return load priority: 0=Organization/Hospital, 1=Practitioner, 2=Patient & clinical."""
    name = os.path.basename(path)
    lower = name.lower()
    if lower.startswith("hospitalinformation") or lower.startswith("organization"):
        return 0
    if lower.startswith("practitionerinformation") or lower.startswith("practitioner"):
        return 1

    # Fallback inspection of first entry resourceType for custom-named files
    try:
        with open(path, "r", encoding="utf-8") as fh:
            head = fh.read(4096)
        if '"resourceType": "Organization"' in head or '"resourceType":"Organization"' in head:
            if '"resourceType": "Patient"' not in head and '"resourceType":"Patient"' not in head:
                return 0
        if '"resourceType": "Practitioner"' in head or '"resourceType":"Practitioner"' in head:
            if '"resourceType": "Patient"' not in head and '"resourceType":"Patient"' not in head:
                return 1
    except OSError:
        pass
    return 2


def build_headers() -> dict:
    headers = {
        "Content-Type": "application/fhir+json",
        "Accept": "application/fhir+json",
    }
    if BASE_URL.startswith("https://") and BASIC_USER and BASIC_PASS:
        token = base64.b64encode(f"{BASIC_USER}:{BASIC_PASS}".encode("utf-8")).decode("ascii")
        headers["Authorization"] = f"Basic {token}"
    return headers


def ssl_context():
    if BASE_URL.startswith("https://") and INSECURE_TLS:
        ctx = ssl.create_default_context()
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        return ctx
    return None


def wait_for_server(timeout_sec: int = 300) -> None:
    meta_url = f"{BASE_URL}/metadata"
    headers = build_headers()
    ctx = ssl_context()
    deadline = time.time() + timeout_sec
    print(f"Checking HAPI FHIR server readiness at {meta_url}...", flush=True)
    while time.time() < deadline:
        try:
            req = urllib.request.Request(meta_url, headers=headers, method="GET")
            with urllib.request.urlopen(req, timeout=10, context=ctx) as resp:
                if resp.status == 200:
                    print("HAPI FHIR server is ready.", flush=True)
                    return
        except Exception:
            pass
        time.sleep(3)
    print(f"Error: HAPI FHIR server did not respond within {timeout_sec}s.", file=sys.stderr)
    sys.exit(1)


def load_completed() -> set:
    if not os.path.exists(STATE_FILE):
        return set()
    with open(STATE_FILE, "r", encoding="utf-8") as fh:
        return {line.strip() for line in fh if line.strip()}


def post_bundle(path: str, headers: dict, ctx) -> int:
    with open(path, "rb") as fh:
        payload = fh.read()
    # Sanity-check valid JSON object before sending
    if not payload.lstrip().startswith(b"{"):
        raise ValueError("File is not a JSON FHIR Bundle")
    req = urllib.request.Request(BASE_URL, data=payload, headers=headers, method="POST")
    with urllib.request.urlopen(req, timeout=600, context=ctx) as resp:
        return resp.status


def main() -> int:
    candidates = glob.glob(os.path.join(DATA_DIR, "*.json"))
    if not candidates:
        print(f"No *.json FHIR bundle files found in {DATA_DIR}.")
        print("Place Synthea R4 transaction bundle JSON files in ./data/ and re-run.")
        return 0

    files = sorted(candidates, key=lambda p: (classify_bundle(p), os.path.basename(p)))
    wait_for_server()

    os.makedirs(os.path.dirname(os.path.abspath(STATE_FILE)), exist_ok=True)
    done = load_completed()
    headers = build_headers()
    ctx = ssl_context()

    total = len(files)
    failed = 0
    skipped = 0
    start_ts = time.time()

    tier_names = {0: "Organization", 1: "Practitioner", 2: "Patient/Clinical"}

    for idx, path in enumerate(files, start=1):
        name = os.path.basename(path)
        if name in done:
            skipped += 1
            continue

        tier = tier_names[classify_bundle(path)]
        for attempt in range(1, MAX_RETRIES + 1):
            t0 = time.time()
            try:
                status = post_bundle(path, headers, ctx)
                with open(STATE_FILE, "a", encoding="utf-8") as sf:
                    sf.write(name + "\n")
                dt = time.time() - t0
                print(f"[{idx}/{total}] ({tier}) {name} -> HTTP {status} ({dt:.1f}s)", flush=True)
                break
            except urllib.error.HTTPError as err:
                detail = err.read().decode("utf-8", "replace")[:350].replace("\n", " ")
                print(
                    f"[{idx}/{total}] {name} attempt {attempt}/{MAX_RETRIES} failed: HTTP {err.code} {detail}",
                    file=sys.stderr,
                    flush=True,
                )
                time.sleep(4 * attempt)
            except Exception as err:
                print(
                    f"[{idx}/{total}] {name} attempt {attempt}/{MAX_RETRIES} failed: {err}",
                    file=sys.stderr,
                    flush=True,
                )
                time.sleep(4 * attempt)
        else:
            failed += 1

    elapsed = int(time.time() - start_ts)
    loaded = total - skipped - failed
    print(f"\nSummary: {loaded} loaded, {skipped} already present, {failed} failed ({elapsed}s total).")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
PY
