# Code Review: Day 8 / T0 (KAN-187): move Oracle to 23ai Free and add the LEDGER_APP user
**Date**: 2026-12-01 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 3

**Scope**: uncommitted changes to `infrastructure/docker/compose.yml` (Oracle service) and `infrastructure/docker/init-scripts/oracle/01-create-databases.sh`. `infrastructure/docker/.env.example` was not changed. There are no commits under KAN-187.
**How it was checked**: I ran `docker compose config` to see how Docker actually resolves the service (volumes, healthcheck). The image tag was checked against Docker Hub, and the image's behaviour (script folders, env vars, healthcheck) against the official `gvenzl/oci-oracle-free` README. I didn't start a container: the static evidence below already shows the setup cannot work, and the dev container and volumes were not touched.

## Summary
**Verdict**: 🔴 Needs rework. The database would start, but neither user would be created, so T0's Verify step cannot pass.
**Requirements**: 1/7 met, 2 partial · **Findings**: fix now 🔴 0 · 🟠 6 · 🟡 2 · advanced 🔵 1

Picking the image went well: `gvenzl/oracle-free:23.26.4-slim` is the newest slim tag on Docker Hub, it's pinned exactly, and you switched the PDB to `FREEPDB1` and the password variable to `ORACLE_PASSWORD`. The rest of the change fails together. The init script is mounted from a host path that doesn't exist into a folder the new image never reads. Even if it ran, `LEDGER_APP_DB_PASSWORD` never reaches the container, the new user gets no `CREATE SESSION`, and its password "rotation" changes `ledger`'s password instead. The lesson for this round: **when you change a container image, re-read that image's documentation for every setting you carry over.** Volume paths, script folders, the healthcheck command and env var names all differ between images.

## Earlier findings
None. This is the first review of Day 8.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | n/a | No money logic in T0 |
| Architecture & patterns | 3 | Owner/app user split is the right design; not wired yet |
| Code quality | 2 | Copy-paste errors in the `ELSE` branch and the grant (F3, F4) |
| Naming & structure | 4 | Good names (`LEDGER_APP`, `LEDGER_APP_DB_PASSWORD`); stale comments (F8) |
| Tests | n/a | Manual Verify only, as planned |
| Security | 3 | Secrets from `.env` with `:?` kept, ports on 127.0.0.1 kept; app user gets a table quota it shouldn't need (F4) |
| Infrastructure | 2 | Wrong script mount, reused XE volume, healthcheck from the old image (F1, F5, F6) |
| Observability & ops | 2 | The container would stay "unhealthy" forever (F6) |
| Documentation & collaboration | 3 | `.env.example` not updated (F2); comments still describe XE (F8) |
| System architecture | 4 | Matches ADR-010 / docs now; KAN-155 can close once T0 works |

## Findings
Severity: 🔴 Critical · 🟠 Major · 🟡 Minor · 🔵 Suggestion.

### F1. 🟠 The init script is never mounted where the new image runs it
**Where**: `infrastructure/docker/compose.yml:57`
**Category**: Infra

**What's wrong**
```yaml
- /container-entrypoint-startdb.d.:/opt/oracle/scripts/startup:ro
```
The two sides of the mount are swapped and both are wrong. The left side is the **host** path: `/container-entrypoint-startdb.d.` is an absolute path at the root of your laptop's disk, with a trailing dot. `docker compose config` resolves it to `source: /container-entrypoint-startdb.d.`. The right side is the **container** path: `/opt/oracle/scripts/startup` is the folder of Oracle's *official* XE image, and the gvenzl image never looks there.

**Why it matters (explained)**
A bind mount is `HOST_PATH:CONTAINER_PATH`. If the host path doesn't exist, Docker creates it as an empty, root-owned directory, so you get no error at all. According to the README, the gvenzl image runs scripts from `/container-entrypoint-startdb.d` (every start) and `/container-entrypoint-initdb.d` (first start only). Scenario: `docker compose up` → database healthy → `sqlplus ledger_app/...@FREEPDB1` → `ORA-01017: invalid username/password`, because `LEDGER` and `LEDGER_APP` were never created. T1–T5 can't run, since Flyway connects as `LEDGER`. This failure is silent, which is the worst kind in infrastructure: everything looks up, and the problem only shows when someone tries to log in.

**How to fix**
```yaml
- ./init-scripts/oracle:/container-entrypoint-startdb.d:ro   # gvenzl: runs on every start; script must stay idempotent
```
Then delete the stray empty directory Docker may have created: `ls -ld /container-entrypoint-startdb.d.` and `sudo rmdir` it if it exists.

**Learn more**
- Docker docs: bind mounts (`source:target`, what happens when the source is missing)
- gvenzl/oci-oracle-free README: "Initialization scripts" / "Startup scripts"

### F2. 🟠 `LEDGER_APP_DB_PASSWORD` never reaches the container, so the script runs with an empty password
**Where**: `compose.yml:46-50` (not in `environment:`), `01-create-databases.sh:21`, `.env.example` (no entry)
**Category**: Infra / Security

**What's wrong**
The variable is in your local `.env`, but `compose.yml` only passes `ORACLE_PASSWORD`, `ORACLE_CHARACTERSET` and `LEDGER_DB_PASSWORD` into the container. The `.env` file is read by **Compose** on the host. A container only sees what is listed under `environment:`. Inside the container, `${LEDGER_APP_DB_PASSWORD}` in the heredoc expands to an empty string, so the statement becomes `CREATE USER ledger_app IDENTIFIED BY ""`. Oracle rejects that, and `WHENEVER SQLERROR EXIT` stops the script, so the rest of it is skipped too. `.env.example` wasn't updated either, so a teammate cloning the repo doesn't know the variable exists.

**Why it matters (explained)**
This is why the project uses `${VAR:?message}`: if a secret is missing, startup should fail loudly, not continue with an empty value. Without the `:?` entry, nothing tells you the password is missing.

**How to fix**
```yaml
       LEDGER_DB_PASSWORD: ${LEDGER_DB_PASSWORD:?LEDGER_DB_PASSWORD must be set}
       LEDGER_APP_DB_PASSWORD: ${LEDGER_APP_DB_PASSWORD:?LEDGER_APP_DB_PASSWORD must be set}
```
and in `.env.example`: `LEDGER_APP_DB_PASSWORD=change-me`. Update the script's header comment (`:2-4`) to name both variables.

**Learn more**
- Docker Compose: "Interpolation" vs "environment" (host `.env` vs container env)

### F3. 🟠 The `ELSE` branch for `LEDGER_APP` rotates `LEDGER`'s password instead
**Where**: `01-create-databases.sh:22-24`
**Category**: Code quality / Security

**What's wrong**
```sql
    ELSE
      -- existing user: rotate to the current password from .env
      EXECUTE IMMEDIATE 'ALTER USER ledger IDENTIFIED BY "${LEDGER_DB_PASSWORD}"';
```
This was copied from the `LEDGER` block and not changed. On every restart after the first, `ledger_app`'s password is never updated, and `ledger` gets rotated a second time.

**Why it matters (explained)**
Day 5 made the script *rotate* passwords: change `.env`, restart, and the database follows. That is how password rotation works in a bank (a scheduled change, usually driven by Vault). Scenario: security rotates `LEDGER_APP_DB_PASSWORD` in `.env`/Vault → restart → the Ledger service connects with the new password → `ORA-01017` → the Ledger is down, and so is every transfer that needs it. Because the script reports success, on-call staff will look everywhere except here.

**How to fix**
```sql
      EXECUTE IMMEDIATE 'ALTER USER ledger_app IDENTIFIED BY "${LEDGER_APP_DB_PASSWORD}"';
```
Also align the indentation of the second `IF` block with the first (`:20-25`).

**Learn more**
- OWASP Secrets Management Cheat Sheet: "Rotation"

### F4. 🟠 `LEDGER_APP` gets no `CREATE SESSION` (the new grant goes to `ledger` again) but does get a table quota
**Where**: `01-create-databases.sh:32-33`, `:21`
**Category**: Security / Infra

**What's wrong**
```sql
   GRANT CREATE SESSION
      TO ledger;
```
`ledger` already has `CREATE SESSION` from `:29`, so this line does nothing. `ledger_app` gets no privileges at all, so even with F1–F3 fixed its login fails with `ORA-01045: user LEDGER_APP lacks CREATE SESSION privilege`. Line `:21` also gives it `QUOTA UNLIMITED ON users`.

**Why it matters (explained)**
The *principle of least privilege* means each account gets exactly what its job needs and nothing more. `LEDGER_APP`'s job is to log in and use tables that `LEDGER` owns, so it needs `CREATE SESSION` and, from T4, object grants. A quota is only needed by a user that **creates** tables. Giving the app user one invites someone to "just create a quick table" from application code, outside Flyway and outside review. In real banks, application accounts own no objects. Auditors check this, because a user that can't create objects can't hide data in its own tables.

**How to fix**
```sql
GRANT CREATE SESSION TO ledger_app;   -- login only; table access comes from LEDGER's grants (T4)
```
and in `:21`: `CREATE USER ledger_app IDENTIFIED BY "..."` with no `DEFAULT TABLESPACE … QUOTA …`.

**Learn more**
- Oracle 23ai Security Guide: "Managing User Privileges and Roles", least privilege
- ADR-010 / `docs/services/ledger/overview.md` "Grants"

### F5. 🟠 The XE 21c data volume is reused for the 23ai database
**Where**: `compose.yml:56` (`oracleData:/opt/oracle/oradata`), `:232`
**Category**: Infra

**What's wrong**
The plan asks for a new named volume. `oracleData` (on disk: `docker_oracleData`) still holds the XE 21c database files, which use a different SID (`XE`, not `FREE`).

**Why it matters (explained)**
A database volume holds the binary data files of one specific database. The 23ai image can't open XE 21c files. What happens depends on what the startup script finds: it either fails, or creates a second database next to the old files in the same directory. Both leave you with a volume you can't reason about. In production, a version change like this is a planned *migration*: a backup, an upgrade or export/import, and a verification. It never means pointing the new engine at the old files. You can't easily undo a mixed volume except by deleting it, and that also deletes the old data you might still want.

**How to fix**
```yaml
      - oracleFreeData:/opt/oracle/oradata
...
volumes:
   oracleFreeData:
```
Keep `oracleData` declared until the new DB works, then remove it (deferred item in KAN-194).

**Learn more**
- Oracle Upgrade Guide (21c → 23ai paths: AutoUpgrade, Data Pump)
- Docker docs: named volumes

### F6. 🟠 The healthcheck calls a script from the old image
**Where**: `compose.yml:59`
**Category**: Infra / Observability

**What's wrong**
`/opt/oracle/checkDBStatus.sh` comes with Oracle's official XE image. The gvenzl README documents `healthcheck.sh` (on the `PATH`) for this.

**Why it matters (explained)**
A healthcheck is how Docker and Kubernetes know a service is ready. With a missing script, the check always fails, so the container stays `unhealthy` forever. Anything that later says `depends_on: oracle_db_primary: condition: service_healthy` (the Ledger service, Flyway in CI) will then never start. In Kubernetes, a readiness probe that always fails means no traffic, and a failing liveness probe means restart loops.

**How to fix**
```yaml
      test: ["CMD", "healthcheck.sh"]
```
`start_period: 120s` can stay; the slim image usually starts well within that.

**Learn more**
- Docker docs: `HEALTHCHECK` and `depends_on.condition`
- Kubernetes: liveness vs readiness vs startup probes

### F7. 🟡 The memory reservation went up instead of the limit coming down
**Where**: `compose.yml:64-71`
**Category**: Infra

**What's wrong**
The plan says to lower the **limit** to about 3G, because Oracle Free uses at most 2 GB of RAM. You raised the **reservation** from 1G to 3G and left the limit at 6G.

**Why it matters (explained)**
The *limit* is a hard ceiling: above it, the container is killed. The *reservation* is memory the scheduler promises to keep free for the container. A 3G reservation for a database that can't use more than 2 GB holds back laptop memory that Kafka and Postgres need. A 6G limit is a ceiling that will never be reached. Sizing resources to what the software really uses is everyday work for platform teams, because cloud bills and pod scheduling depend on it.

**How to fix**
`limits.memory: 3G`, `reservations.memory: 1G` (or 2G). `cpus: '4.0'` can go down too: Oracle Free is limited to 2 CPU threads.

**Learn more**
- Oracle Database Free: resource limits (2 CPU threads, 2 GB RAM, 12 GB user data)

### F8. 🟡 Leftovers from the XE image: comments, `ORACLE_CHARACTERSET`, port 5500, variable name
**Where**: `compose.yml:47`, `:48`, `:54`, `:57` (comment); `01-create-databases.sh:2-4`
**Category**: Docs / Infra

**What's wrong**
- `:57` comment still says "the XE image ships a pre-built DB, so scripts/setup is skipped".
- `:48` `ORACLE_CHARACTERSET` is an XE-image setting. The gvenzl README doesn't document it, and its databases are already AL32UTF8.
- `:54` port 5500 (EM Express) belonged to the XE image. The slim flavour strips extra features; check with `curl -s localhost:5500` after startup and remove the port if nothing answers.
- `:47` `ORACLE_PASSWORD: ${ORACLE_PWD…}` works, but the `.env` name no longer matches the image variable. Renaming it to `ORACLE_PASSWORD` in `.env` and `.env.example` removes one translation step for readers.

**Why it matters / how to fix**
Config that says one thing and does another wastes the next person's time. Update or remove each item above. Open ports that serve nothing also widen the attack surface (CLAUDE.md: "only needed ports exposed").

## Architecture review (whole application)
The direction is right. The running database now matches `CLAUDE.md`, ADR-010, `docs/services/ledger/overview.md` and `docs/infrastructure/docker/docker-setup.md` (`FREEPDB1`). The owner/app user split is what the ledger overview's "Grants" section assumes. Once T0 works, **KAN-155 can close**, but only after ADR-010 names the exact image tag as that ticket asks. Note that the `23.26.x` image line is the release Oracle now markets as **26ai**, while the docs say "23ai". One sentence in ADR-010 avoids confusion. No new system-level problems were found in this change.

### A1. 🔵 Advanced (KAN-195): Oracle passwords are plain environment variables
**Where**: `compose.yml:47-50`
`docker inspect oracle-ledger` shows the SYS, `LEDGER` and `LEDGER_APP` passwords in clear text. The image supports `ORACLE_PASSWORD_FILE` / `APP_USER_PASSWORD_FILE`. Use Compose `secrets:` filled from Vault (Day 5), and mounted files in Kubernetes. This is fine for local dev today, but required before any shared environment.

| Issue | Files/docs to change | Ticket | Priority |
|---|---|---|---|
| Docs say 23ai, image is 23.26.x (26ai); ADR-010 must name the exact tag | `DECISION.md` ADR-010, `docker-setup.md:45` | KAN-155 (existing) | with T0 / before closing KAN-155 |
| Passwords as env vars | `compose.yml`, init script | KAN-195 | advanced, before go-live |

## Missing tests
Not applicable. T0 is infrastructure with a manual Verify step. An automated "init script is idempotent across restarts" check belongs with the Testcontainers work in KAN-194.

## What you have to correct
1. **F1**: mount `./init-scripts/oracle:/container-entrypoint-startdb.d:ro`, and remove the stray host directory `/container-entrypoint-startdb.d.` if Docker created it.
2. **F2**: pass `LEDGER_APP_DB_PASSWORD` with `:?` in `compose.yml`, add a placeholder to `.env.example`, and update the script header.
3. **F3**: in the `LEDGER_APP` `ELSE` branch, rotate `ledger_app` with `LEDGER_APP_DB_PASSWORD`.
4. **F4**: `GRANT CREATE SESSION TO ledger_app`. Remove the duplicate grant to `ledger` and the quota on `ledger_app`.
5. **F5**: use a new named volume (`oracleFreeData`) for the 23ai data.
6. **F6**: healthcheck `["CMD", "healthcheck.sh"]`.
7. **F7**: memory limit about 3G, reservation 1–2G.
8. **F8**: update the XE comments, drop `ORACLE_CHARACTERSET` and check port 5500, and consider renaming `ORACLE_PWD` to `ORACLE_PASSWORD`.

Then run T0's Verify step: `select user from dual` as `ledger_app` → `LEDGER_APP`.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-195 | A1 | Oracle passwords as secret files (Compose secrets / Vault), not env vars |

## What you did well
- **An exact, current tag** (`compose.yml:43`): `23.26.4-slim` is the newest slim release on Docker Hub, and you avoided both `latest` and the floating `23-slim` the docs show. Pinning means every developer and CI run gets the same database.
- **You found the variable rename** (`:47` `ORACLE_PASSWORD`). That's the one env var the gvenzl image needs, and getting it wrong means no database at all.
- **`FREEPDB1`** (`01-create-databases.sh:7`). The PDB switch is right, and it makes `CLAUDE.md`'s `sqlplus ledger/…@FREEPDB1` command true for the first time.
- **You followed the idempotent create-or-rotate pattern for the new user** (`:19-25`). The structure is right; only the copied names inside it are wrong (F3).
- **The security habits stayed**: `${VAR:?}` for every secret, ports on `127.0.0.1`, `.env` gitignored (`.gitignore:55`).

## Requirements checklist (KAN-187)
- [x] XE image replaced by `gvenzl/oracle-free` pinned to the newest exact slim tag: `compose.yml:43`, verified on Docker Hub
- [ ] New named volume for the 23ai data: still `oracleData` (F5)
- [~] Container name `oracle-ledger`, `127.0.0.1` ports and `${VAR:?}` secrets kept: ✅ all kept; port 5500 probably unused (F8)
- [~] Init script uses `FREEPDB1`; creates/rotates `LEDGER`: ✅ `:7`, `:12-18`, but the script is never mounted (F1)
- [ ] `LEDGER_APP` created and rotated the same way, with only `CREATE SESSION`: wrong user rotated, no `CREATE SESSION`, extra quota (F3, F4)
- [ ] `LEDGER_APP_DB_PASSWORD` in `.env` / `.env.example` (placeholder) and passed to the container: only in `.env` (F2)
- [ ] **Verify**: `select user from dual` as `ledger_app` → `LEDGER_APP`: would fail (`ORA-01017`) because of F1 and F2, then `ORA-01045` because of F4

Parent DONE WHEN item owned by T0: "the application user has no UPDATE or DELETE privilege on `journal_lines`" (T0 + T4). It's not met yet: the user doesn't exist (F1–F4).

## Production-readiness gaps
- Passwords as secret files from Vault (KAN-195).
- A real upgrade path for an existing ledger (backup → AutoUpgrade or Data Pump → verify row counts and balances), not a new empty volume.
- A DB-level check that `LEDGER_APP` holds only `CREATE SESSION` plus object grants. For example `SELECT * FROM dba_sys_privs WHERE grantee = 'LEDGER_APP'` as a recurring audit query.
- Oracle Free's limits (2 GB RAM, 12 GB user data) make it dev-only. Production needs Enterprise or Standard Edition (or a managed service), with Data Guard for high availability.

## Learning plan from this review
1. **Docker bind mounts and the host/container boundary**: which side is which, and what Compose's `.env` does compared with `environment:`. Docker docs, "Bind mounts" and "Environment variables in Compose".
2. **Reading an image's contract before using it**: entrypoint, script folders, env vars, healthcheck. gvenzl/oci-oracle-free README.
3. **Oracle users, system privileges vs object privileges, least privilege**. Oracle Security Guide, chapter "Configuring Privilege and Role Authorization".
4. **Database version upgrades in production**. Oracle Upgrade Guide, "AutoUpgrade".

## Questions to reflect on
1. After the fixes, you change `LEDGER_APP_DB_PASSWORD` in `.env` and run `docker compose up -d`. Does the container restart, and does the script run? (Hint: does Compose recreate a container when only its env changes?)
2. Why should `LEDGER_APP` be unable to `CREATE TABLE`, even in dev?
3. The script runs on *every* start. What would happen if it contained `CREATE USER` without the `IF n = 0` check?
4. `docker inspect oracle-ledger` shows the SYS password. Who on your team can run `docker inspect` on the production host, and should they be able to read that password?
