# Production-Ready HAPI FHIR R4 Stack with Docker, Nginx & Synthea

A clean, self-hosted reference architecture for running **HAPI FHIR R4 JPA Server** backed by **PostgreSQL 16**, protected behind an **Nginx TLS & HTTP Basic Auth reverse proxy**, and equipped with tooling for ordered **Synthea R4 synthetic dataset ingestion** and fast **PostgreSQL snapshot backup/restore**.

> **⚡ 1-Click AWS EC2 Option (Skip the 45-Minute Synthea Ingestion)**
> Want a pre-loaded HAPI FHIR R4 instance with **1,180 Synthea patients**, PostgreSQL 16, and Nginx HTTPS/Basic Auth ready in under 2 minutes?
> - **Launch Community AMI (`us-east-1`):** [Launch `ami-0a68b6d2cd4b27fd7` on AWS EC2](https://console.aws.amazon.com/ec2/home?region=us-east-1#LaunchInstances:ami=ami-0a68b6d2cd4b27fd7) *(Recommended: `t3.large`, open ports `22` & `443`)*
> - **Trial & Licensing:** Includes a **14-day free trial** out of the box. Continue afterwards with a BYOL subscription at [mebaytech.com](https://mebaytech.com).

---

## Architecture

```text
                        External Clients / FHIR Consumers
                                       |
                           HTTPS :443 (TLS 1.2 / 1.3)
                               HTTP Basic Auth
                                       |
                                       v
                     +-----------------------------------+
                     |        fhir-proxy (Nginx)         |
                     |  - TLS Termination                |
                     |  - Dynamic .htpasswd Basic Auth   |
                     |  - Reverse Proxy (/fhir)          |
                     +-----------------------------------+
                                       |
                         Docker Bridge Network (fhir-net)
                                 HTTP :8080
                                       |
                                       v
+--------------------+   +-----------------------------------+
|  Host Loopback     |   |      fhir-server (HAPI FHIR)      |
|  127.0.0.1:8080 ---+-->|  - FHIR R4 JPA Server             |
|  (Bulk Loader CLI) |   |  - Forwarded-Header Aware         |
+--------------------+   +-----------------------------------+
                                       |
                                  JDBC :5432
                                       |
                                       v
                     +-----------------------------------+
                     |    fhir-postgres (PostgreSQL 16)  |
                     |  - Tuned Memory Buffers           |
                     |  - Persistent Volume & Snapshots  |
                     +-----------------------------------+
```

---

## Key Features

- **Multi-Container Docker Compose Stack:** Clean separation between `fhir-postgres` (PostgreSQL 16), `fhir-server` (HAPI FHIR R4 JPA), and `fhir-proxy` (Nginx 1.27), all configured strictly through `.env` variables.
- **Nginx TLS Termination & Basic Authentication:** Enforces HTTPS redirects on port `80`, terminates TLS 1.2/1.3 on port `443`, dynamically hashes Basic Auth credentials on container boot, strips proxy `Authorization` headers upstream, and preserves `X-Forwarded-*` headers so FHIR `Bundle` self-links resolve accurately.
- **Referentially Ordered Synthea R4 Bulk Loader:** Automatically ingests `Organization` (`hospitalInformation*`) and `Practitioner` (`practitionerInformation*`) bundles prior to `Patient` clinical bundles, with retry backoff and resumable state tracking.
- **PostgreSQL Snapshot Backup & Fast Restore:** Capture compressed custom-format (`pg_dump -Fc`) golden snapshots and restore datasets in seconds (`pg_restore`) instead of re-posting thousands of individual FHIR transaction bundles.

---

## Repository Structure

```text
hapi-fhir-docker-synthea/
├── docker-compose.yml               # Orchestrates fhir-postgres, fhir-server, and fhir-proxy
├── .env.example                     # Template environment configuration (no hardcoded secrets)
├── .gitignore                       # Excludes .env, certs, JSON patient bundles, and DB dumps
├── nginx/
│   ├── default.conf                 # TLS termination, Basic Auth, and /fhir reverse proxy
│   └── 40-generate-htpasswd.sh      # Startup hook generating hashed .htpasswd from .env
├── scripts/
│   ├── generate-self-signed-cert.sh # One-command local/test TLS certificate generator
│   ├── load-synthea-sample.sh       # Ordered, resumable Synthea FHIR R4 bundle loader
│   ├── create-golden-dump.sh        # Compressed PostgreSQL pg_dump snapshot creator
│   └── restore-golden-dump.sh       # Clean schema reset & fast pg_restore workflow
├── certs/                           # Mounted TLS server.crt & server.key (git-ignored)
├── data/                            # Synthea FHIR R4 JSON bundles directory (git-ignored)
└── backups/                         # PostgreSQL *.dump snapshots directory (git-ignored)
```

---

## Prerequisites

- **Docker Engine** 24.0+ and **Docker Compose** v2+
- **OpenSSL** (for local self-signed certificate generation)
- **Python 3.8+** (standard library only, used by `load-synthea-sample.sh`)
- At least **4 GB RAM** recommended (`2 GB` allocated to the HAPI FHIR JVM heap by default)

---

## Quick Start

### 1. Clone the Repository

```bash
git clone https://github.com/emreebayir/hapi-fhir-docker-synthea.git
cd hapi-fhir-docker-synthea
```

### 2. Configure Environment Variables

Copy `.env.example` to `.env` and set strong passwords for PostgreSQL and HTTP Basic Auth:

```bash
cp .env.example .env
```

Edit `.env`:

```dotenv
POSTGRES_PASSWORD=replace_with_strong_db_password
FHIR_BASIC_AUTH_USER=fhiruser
FHIR_BASIC_AUTH_PASSWORD=replace_with_strong_api_password
```

### 3. Generate a TLS Certificate

For local development or a staging IP/hostname, generate a self-signed certificate in `./certs/`:

```bash
chmod +x scripts/*.sh nginx/*.sh
./scripts/generate-self-signed-cert.sh localhost
```

*(For production domains, place your CA-issued or Let's Encrypt fullchain certificate at `certs/server.crt` and private key at `certs/server.key`.)*

### 4. Start the Stack

```bash
docker compose up -d
```

Monitor HAPI FHIR initialization until Spring Boot finishes starting (~45-90 seconds on first boot):

```bash
docker compose logs -f fhir-server
```

### 5. Load Synthea FHIR R4 Sample Data (Optional)

Place Synthea FHIR R4 transaction bundle `*.json` files into `./data/` (including `hospitalInformation*.json` and `practitionerInformation*.json` if exported by Synthea), then run:

```bash
./scripts/load-synthea-sample.sh ./data
```

<details>
<summary><strong>Tip: Generating synthetic R4 bundles locally with Synthea</strong></summary>

If you have Java 17+ installed locally, you can generate a 50-patient synthetic R4 dataset using the official Synthea release JAR:

```bash
curl -fLO https://github.com/synthetichealth/synthea/releases/download/master-branch-latest/synthea-with-dependencies.jar
java -jar synthea-with-dependencies.jar -s 12345 -p 50 \
  --exporter.fhir.export=true \
  --exporter.fhir.transaction_bundle=true \
  --exporter.hospital.fhir.export=true \
  --exporter.practitioner.fhir.export=true \
  --exporter.baseDirectory=./output \
  Massachusetts
cp ./output/fhir/*.json ./data/
./scripts/load-synthea-sample.sh ./data
```
</details>

### 6. Verify & Query the FHIR R4 API

Fetch the server `CapabilityStatement` (`/fhir/metadata`) through Nginx HTTPS + Basic Auth (`-k` skips self-signed certificate verification in local testing):

```bash
curl -k -u fhiruser:replace_with_strong_api_password \
  "https://localhost/fhir/metadata"
```

Search `Patient` resources:

```bash
curl -k -u fhiruser:replace_with_strong_api_password \
  "https://localhost/fhir/Patient?_count=5&_pretty=true"
```

---

## Snapshot Backup & Fast Restore

Once you have loaded a baseline synthetic cohort into HAPI FHIR, create a compressed PostgreSQL golden snapshot so future resets or CI test environments initialize in seconds rather than re-running HTTP bundle ingestion:

```bash
# Create ./backups/hapi_golden.dump (or pass a custom output path)
./scripts/create-golden-dump.sh

# Restore from ./backups/hapi_golden.dump cleanly from scratch
./scripts/restore-golden-dump.sh
```

---

## Production Notes

- **Network Exposure:** `fhir-server` binds port `8080` exclusively to `127.0.0.1` on the host so external network traffic cannot bypass Nginx TLS and authentication. Keep firewall rules restricted to ports `80` and `443`.
- **Memory Sizing:** On hosts with **8 GB+ RAM**, increase `HAPI_JAVA_OPTS=-Xms2g -Xmx4g` and `PG_SHARED_BUFFERS=1GB` in `.env` for higher concurrent search and transaction throughput.
- **Trusted TLS:** Replace the self-signed `certs/server.crt` and `certs/server.key` with certificates from Let's Encrypt or your organization's PKI and run `docker compose restart fhir-proxy`.

---

## Pre-Built AWS Community AMI Option

For teams that prefer not to spend ~45 minutes provisioning servers and ingesting synthetic patient bundles manually, **MebayTech** maintains a turn-key **AWS EC2 Community AMI** pre-loaded with **1,180 Synthea R4 patients**, automated first-boot credential generation, and Let's Encrypt CLI tooling:

- **Region & AMI ID:** `us-east-1` — `ami-0a68b6d2cd4b27fd7`
- **1-Click Launch:** [Launch on AWS EC2 Console](https://console.aws.amazon.com/ec2/home?region=us-east-1#LaunchInstances:ami=ami-0a68b6d2cd4b27fd7) (`t3.large` recommended, inbound ports `22` and `443`)
- **Free Trial & Licensing:** Starts immediately with a **14-day free trial**; after the trial period, activate a BYOL subscription key from [mebaytech.com](https://mebaytech.com).

## License & Attribution

This repository is provided under the **MIT License**. HAPI FHIR and Synthea are open-source projects licensed under the **Apache License 2.0**.
