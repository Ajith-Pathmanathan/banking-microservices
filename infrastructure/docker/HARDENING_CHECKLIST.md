# Docker Hardening Checklist (Apply After Project Completion)

This is a **post-project hardening backlog** for the current banking microservices Docker setup.  
Do not apply now; use this when core implementation is finished.

## Planned Architecture Baseline (Do Not Change)

| Service | Planned Data Store |
|---|---|
| API Gateway | Redis |
| IAM Service | PostgreSQL (`iam_db`) |
| Account Service | PostgreSQL (`accounts_db`) |
| Ledger Service | Oracle (`FREEPDB1`, `LEDGER` schema) |
| Transaction Service | PostgreSQL (`transactions_db`) |
| Payment Service | PostgreSQL (`payments_db`) |
| Notification Service | PostgreSQL (`notifications_db`) + Redis (cache/workflow state) |
| Audit Service | PostgreSQL (`audit_db`, TimescaleDB extension as planned) |

Hardening work must follow this split; **do not move all services to Oracle**.

## High Priority

1. **.env hygiene**
   - Keep real `.env` files out of git.
   - Commit only `.env.example` with fake values.
   - Never commit live passwords/keys.

2. **Secrets management**
   - Move DB passwords from plain env vars to Docker secrets (file-based secrets).
   - Use `*_PASSWORD_FILE` where image support exists (for example PostgreSQL).

3. **Least-privilege DB users**
   - App must not connect as PostgreSQL superuser (`POSTGRES_USER`) or Oracle `SYSTEM`.
   - Create separate app users with only required grants.
   - Keep owner/admin users for setup/migrations only.
   - In Oracle, apply this to **Ledger** schema users.
   - In PostgreSQL, apply this to all non-ledger service databases.

4. **Backups + restore testing**
   - Add scheduled backups (`pg_dump`/`pg_basebackup`, Oracle Data Pump or RMAN).
   - Verify restore regularly in a clean environment.
   - Treat untested backups as invalid.

5. **Production posture**
   - Do not use this local dev setup directly in production.
   - For production: managed/HA DB, TLS in transit, encryption at rest, audit logging.

## Medium Priority

1. **Log rotation**
   - Add Docker log limits:
     - `max-size: "10m"`
     - `max-file: "3"`

2. **Graceful shutdown**
   - Add `stop_grace_period` (ex: PostgreSQL `60s`, Oracle higher if needed).

3. **Container hardening**
   - Add `security_opt: [no-new-privileges:true]`.
   - Evaluate `cap_drop: [ALL]` and add only required capabilities after testing.

4. **Image immutability**
   - For production, pin images by digest (`@sha256:...`), not only by tag.

5. **Private DB networking**
   - Use an `internal: true` network when host exposure is not required.
   - Keep dev host ports in override/profile files only.

6. **Compose separation**
   - Keep base `compose.yml` production-safe.
   - Put dev-only ports/tools in `compose.override.yml` or profiles.

## Team Habits / Process

1. Run `docker compose config` before every `up`.
2. Keep YAML indentation consistent (2 spaces).
3. Monitor real resource usage with `docker stats`.
4. Use `docker compose down` for normal stop; use `down -v` only when intentionally deleting data.
5. For app services, use `depends_on: condition: service_healthy` (not plain startup order).
6. Add image vulnerability scanning (Docker Scout/Trivy) in CI.

## Suggested Rollout Order (Later)

1. Secrets + `.env` hygiene  
2. Least-privilege users  
3. Logging + graceful shutdown + no-new-privileges  
4. Compose base/override split  
5. Backup + restore drills  
6. CI vulnerability scanning
