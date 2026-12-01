# Code Review: Day 8 / T0 (KAN-187): Oracle 23ai Free + LEDGER_APP user, re-review
**Date**: 2026-12-01 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 3 · **Previous review**: [`day-08-t0-review.md`](day-08-t0-review.md)

**Scope**: uncommitted changes to `infrastructure/docker/compose.yml` (Oracle service), `infrastructure/docker/init-scripts/oracle/01-create-databases.sh` and `infrastructure/docker/.env.example`.
**How it was checked**: I started two throwaway containers from the pinned image `gvenzl/oracle-free:23.26.4-slim`, each with its own random passwords and no volumes shared with the dev stack. One ran **your script as committed to disk**; the other ran the same script with **only line 21 corrected**. With the corrected copy I logged in as both users, listed their system privileges and quotas, tried `CREATE TABLE` as `ledger_app`, restarted the container, and re-ran the script with new passwords to test rotation. Both containers were removed afterwards. Your files and dev containers were not changed.

## Summary
**Verdict**: 🟡 Ready after fixes. One line blocks it.
**Requirements**: 5/7 met, 2 not met (both fixed by the line-21 change + `.env.example`) · **Findings**: fix now 🔴 0 · 🟠 1 · 🟡 4 · advanced: none new

Big progress. The mount, rotation target, grant, volume and healthcheck are all fixed, and with the corrected line the setup works end to end. `LEDGER_APP` logs in, has **only** `CREATE SESSION`, has no quota, can't create a table (`ORA-01031`), and its password rotates on a re-run. Removing `QUOTA UNLIMITED` left `... DEFAULT TABLESPACE users  ON users`, which is invalid SQL. In the real image that error doesn't just skip the user: the script exits non-zero and **the container stops (exit code 154)**. With `restart: unless-stopped` your ledger database would restart in a loop. The lesson: **after editing a SQL statement, run it.** A 10-second test catches what reading misses.

## Earlier findings
| Finding (day-08-t0-review) | Status |
|---|---|
| F1 🟠 script never mounted | ✅ fixed: `compose.yml:59` `./init-scripts/oracle:/container-entrypoint-startdb.d:ro`; the log shows the image running it on every start |
| F2 🟠 `LEDGER_APP_DB_PASSWORD` not passed | ⚠️ partly: passed with `:?` (`compose.yml:51`) ✅; **`.env.example` still has no entry**, script header (`:2-4`) still names only `LEDGER_DB_PASSWORD` (F3 below) |
| F3 🟠 `ELSE` rotated `ledger` | ✅ fixed (`:24`). Proved: re-run with a new password → old password `ORA-01017`, new one logs in |
| F4 🟠 no `CREATE SESSION` for `ledger_app`, quota | ✅ grant fixed (`:32-33`); quota removed, **but the removal broke the statement** (F1 below). Proved with the fixed line: `LEDGER_APP CREATE SESSION` only, no row in `dba_ts_quotas`, `CREATE TABLE` → `ORA-01031` |
| F5 🟠 XE volume reused | ✅ fixed: `oracleFreeData` (`compose.yml:58`, `:234`) |
| F6 🟠 healthcheck from old image | ✅ fixed: `["CMD", "healthcheck.sh"]`. Proved: container reports `healthy` |
| F7 🟡 memory | ⚠️ partly: reservation 2G ✅, limit still 6G (F4 below) |
| F8 🟡 XE leftovers | ❌ still present (F5 below) |
| A1 🔵 KAN-195 secrets as files | ⏳ advanced, not due |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | n/a | No money logic in T0 |
| Architecture & patterns | 5 | Owner/app split proved: app user can log in and nothing else |
| Code quality | 3 | One invalid statement (F1); indentation mixed |
| Naming & structure | 4 | Good names; header comment outdated (F2, F3) |
| Tests | n/a | Manual Verify, as planned |
| Security | 5 | Least privilege proved; `:?` secrets; 127.0.0.1 ports |
| Infrastructure | 3 | Restart loop until F1 is fixed; limit oversized (F4) |
| Observability & ops | 4 | Healthcheck works; fail-fast exit needs a comment (F2) |
| Documentation & collaboration | 3 | `.env.example` and comments not updated (F3, F5) |
| System architecture | 4 | Matches docs; KAN-155 closable after T0 + ADR-010 tag line |

## Findings
Severity: 🔴 Critical · 🟠 Major · 🟡 Minor · 🔵 Suggestion.

### F1. 🟠 `CREATE USER ledger_app` is invalid SQL now, and the container stops
**Where**: `infrastructure/docker/init-scripts/oracle/01-create-databases.sh:21`
**Category**: Infra / Code quality

**What's wrong**
```sql
EXECUTE IMMEDIATE 'CREATE USER ledger_app IDENTIFIED BY "${LEDGER_APP_DB_PASSWORD}" DEFAULT TABLESPACE users  ON users';
```
`ON users` was left over when `QUOTA UNLIMITED` was removed. In the throwaway container running your file:
```
CONTAINER: running /container-entrypoint-startdb.d/01-create-databases.sh ...
ORA-00922: missing or invalid option
ORA-06512: at line 13
→ container exited, code 154
```

**Why it matters (explained)**
`WHENEVER SQLERROR EXIT SQL.SQLCODE` turns any SQL error into a non-zero exit code. The gvenzl image **executes** `.sh` files that have the executable bit (yours is `775`) and **stops the container** if they exit non-zero (README: "A non-zero return value will tell the main entrypoint script that something has gone wrong and that the container should be stopped"). Together with `restart: unless-stopped` that's a *crash loop*: start → fail → stop → restart, every 1–2 minutes, with the ledger database never available. In production, a crash-looping database means every transfer fails until someone reads the logs. Note that `LEDGER` was already created by the time the error hit: PL/SQL `EXECUTE IMMEDIATE` of DDL commits immediately, so a half-run leaves a half-set-up database.

**How to fix**
```sql
EXECUTE IMMEDIATE 'CREATE USER ledger_app IDENTIFIED BY "${LEDGER_APP_DB_PASSWORD}"';
```
That's the only change the second container had, and with it every check passed. Without a `DEFAULT TABLESPACE`, Oracle uses the PDB default (`USERS`). That's fine, because `ledger_app` creates nothing.

**Learn more**
- Oracle SQL Reference: `CREATE USER` (clause order: `IDENTIFIED BY`, `DEFAULT TABLESPACE`, `QUOTA … ON …`)
- Kubernetes/Docker: crash-loop backoff and why restart policies hide failures

### F2. 🟡 The script header says "Sourced … no `exit`", but the new image *executes* it
**Where**: `01-create-databases.sh:1-4`
**Category**: Docs

**What's wrong**
The comment was true for the XE image. In the gvenzl image an executable `.sh` runs in its own shell, so a non-zero exit stops the container. Fail-fast is actually a good behaviour: a database without its users shouldn't look healthy. But the comment now says the opposite of what happens.

**How to fix**
For example: "Executed (file is +x) by the gvenzl image on every start from /container-entrypoint-startdb.d. Any SQL error exits non-zero and stops the container (fail fast). Keep it idempotent."

### F3. 🟡 `.env.example` still has no `LEDGER_APP_DB_PASSWORD`
**Where**: `infrastructure/docker/.env.example` (has `ORACLE_PWD:6`, `LEDGER_DB_PASSWORD:19` only); header `01-create-databases.sh:4`
**Category**: Docs (requirement)

**Why it matters**
With the new `${LEDGER_APP_DB_PASSWORD:?}` in `compose.yml`, a teammate who copies `.env.example` gets `LEDGER_APP_DB_PASSWORD must be set` and doesn't know where it comes from. `.env.example` is the contract for which secrets a service needs.

**How to fix**
Add `LEDGER_APP_DB_PASSWORD=change-me` below `LEDGER_DB_PASSWORD`, and name both variables in the script header.

### F4. 🟡 The memory limit is still 6G
**Where**: `compose.yml:70`
Oracle Free uses at most 2 GB of RAM and 2 CPU threads. Set `limits.memory: 3G` (and `cpus: '2.0'`), as the plan asks. See the first review's F7 for why.

### F5. 🟡 XE leftovers and formatting
**Where**: `compose.yml:48` `ORACLE_CHARACTERSET`, `:56` port 5500, `:59` comment "the XE image ships a pre-built DB, so scripts/setup is skipped", `:52` blank line inside `environment:`; `01-create-databases.sh:19-25`, `:32-33` indentation
**How to fix**
Change the `:59` comment to "gvenzl: runs on every start; must stay idempotent". Remove `ORACLE_CHARACTERSET` (not a gvenzl variable). Check port 5500 with `curl -s localhost:5500` after `up` and remove it if nothing answers. Indent the second `IF` block and the grant like the first.

## Architecture review (whole application)
No change from the first review. Once F1 is fixed, the running database matches `CLAUDE.md`, ADR-010 and the ledger/docker docs. The container's own banner says **"Oracle AI Database 26ai Free Release 23.26.4.0.0"**, while the docs say "23ai". Add one sentence and the exact tag to ADR-010 before closing **KAN-155**. No new system-level findings.

## Missing tests
Not applicable (infrastructure, manual Verify). See the first review.

## What you have to correct
1. **F1**: `01-create-databases.sh:21` → `CREATE USER ledger_app IDENTIFIED BY "${LEDGER_APP_DB_PASSWORD}"` (remove `DEFAULT TABLESPACE users  ON users`).
2. **F2**: update the script header: it is executed, fails fast, and must stay idempotent.
3. **F3**: add `LEDGER_APP_DB_PASSWORD=change-me` to `.env.example`.
4. **F4**: memory limit 3G (and `cpus: '2.0'`).
5. **F5**: fix the `:59` comment, drop `ORACLE_CHARACTERSET`, check port 5500, remove the blank line, align indentation.

Then: `docker compose up -d oracle_db_primary`, wait for `healthy`, and run T0's Verify step.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-195 | A1 (first review) | Oracle passwords as secret files, not env vars |

No new tickets.

## What you did well
- **All five 🟠 fixes from the first review landed in one round** (mount, env var, rotation, grant, volume, healthcheck). Each one was checked in a real container, not just by reading.
- **Least privilege, proved** (`:32-33`, `:21` without quota): `dba_sys_privs` shows `LEDGER_APP CREATE SESSION` and nothing else, and `dba_ts_quotas` has no row for it. That's exactly what an auditor's privilege report should show for an application account.
- **Rotation works** (`:24`): re-running the script with a new password locked out the old one (`ORA-01017`) and accepted the new one. That's a working password-rotation procedure, which many teams only build after an incident.
- **Idempotent**: the second container start ran the script again without errors.

## Requirements checklist (KAN-187)
- [x] `gvenzl/oracle-free` pinned to the newest exact slim tag: `compose.yml:43`; the banner confirms `23.26.4.0.0`
- [x] New named volume: `oracleFreeData` (`:58`, `:234`)
- [x] Container name, `127.0.0.1` ports, `${VAR:?}` secrets kept: `:44`, `:55-56`, `:47-51` (port 5500 check in F5)
- [x] `FREEPDB1`; `LEDGER` created/rotated: proved (`ledger` logs in, then logs in with the rotated password)
- [ ] `LEDGER_APP` created/rotated with only `CREATE SESSION`: ❌ as written (`ORA-00922`, F1); ✅ proved with the one-line fix
- [ ] `LEDGER_APP_DB_PASSWORD` in `.env` / `.env.example` and passed to the container: `.env` ✅, compose ✅, `.env.example` ❌ (F3)
- [ ] **Verify** `select user from dual` as `ledger_app` → `LEDGER_APP`: ❌ as written (container stops); ✅ with the F1 fix (`LEDGER_APP` returned)

Parent DONE WHEN item (T0 + T4): "the application user has no UPDATE or DELETE privilege on `journal_lines`". The T0 half is ready once F1 is fixed: `LEDGER_APP` exists with no system privileges beyond login. T4 adds the object grants.

## Production-readiness gaps
Unchanged from the first review: secrets as files (KAN-195), a real upgrade path for a non-empty ledger, a recurring privilege audit query, and Oracle Free being dev-only.

## Learning plan from this review
1. **Oracle `CREATE USER` / `ALTER USER` syntax and clause order**. Oracle SQL Language Reference.
2. **How container entrypoints run init scripts** (sourced vs executed, exit codes, restart policies). gvenzl README "Initialization scripts".
3. **Fail-fast vs. fail-safe startup**. When a service should refuse to start rather than run half-configured. Search "fail fast" in Michael Nygard, *Release It!*

## Questions to reflect on
1. The `LEDGER` user was created even though the script failed later in the same block. Why, and how would you make the setup all-or-nothing?
2. Is it better for this container to stop on a script error, or to start and log the error? Which is safer for a ledger, and why?
3. `restart: unless-stopped` turned one bad line into a crash loop. Where would you notice that first: Grafana, `docker ps`, or the Ledger service's logs?
