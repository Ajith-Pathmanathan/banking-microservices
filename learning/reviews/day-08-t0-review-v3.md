# Code Review: Day 8 / T0 (KAN-187): Oracle 23ai Free + LEDGER_APP user, re-review 2
**Date**: 2026-12-01 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 3 · **Previous review**: [`day-08-t0-review-v2.md`](day-08-t0-review-v2.md)

**Scope**: uncommitted changes to `infrastructure/docker/compose.yml` (Oracle service), `infrastructure/docker/init-scripts/oracle/01-create-databases.sh` and `infrastructure/docker/.env.example`. The untracked `services/ledger-service/` folder belongs to T1+ and is not reviewed here.
**How it was checked**: I started a throwaway container from `gvenzl/oracle-free:23.26.4-slim` with **your script file copied as-is** (mode `775`), random passwords and no shared volumes. In it I ran the T0 Verify step, listed privileges and quotas, re-ran the script with new passwords, and probed port 5500 from the host and inside the database. The container was removed afterwards.

## Summary
**Verdict**: ✅ Ready. All requirements are met; the three items left are minor.
**Requirements**: 7/7 met · **Findings**: fix now 🔴 0 · 🟠 0 · 🟡 1 · 🔵 2 · advanced: none new

The script now runs cleanly (`CONTAINER: DONE: running …/01-create-databases.sh`) and the container reports `healthy`. `ledger_app` logs in and returns `LEDGER_APP`, has only `CREATE SESSION` and no quota, and its password rotates on a re-run (exit 0, new password works). This is a solid least-privilege setup for the ledger. What's left is housekeeping: port 5500 is proven to serve nothing, the CPU settings are swapped, and the indentation is mixed. Over three rounds the important lesson was **verify in the real runtime**. Reading found the obvious mistakes, but only running it showed the crash loop.

## Earlier findings
| Finding (day-08-t0-review-v2) | Status |
|---|---|
| F1 🟠 invalid `CREATE USER ledger_app` → container stops | ✅ fixed (`01-create-databases.sh:25`). Proved: script `DONE`, container `healthy` |
| F2 🟡 header said "sourced" | ✅ fixed (`:3-8`) |
| F3 🟡 `.env.example` missing `LEDGER_APP_DB_PASSWORD` | ✅ fixed (`.env.example:21`, placeholder `change-me`) |
| F4 🟡 memory limit 6G | ✅ memory fixed (`compose.yml:68` 3G); CPU values swapped (F2 below) |
| F5 🟡 XE leftovers / formatting | ⚠️ mostly: `ORACLE_CHARACTERSET` removed ✅, blank line removed ✅, `:57` comment fixed ✅; **port 5500 still open** (F1 below), indentation still mixed (F3 below) |
| First review A1 🔵 KAN-195 | ⏳ advanced, not due |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | n/a | No money logic in T0 |
| Architecture & patterns | 5 | Owner/app user split proved |
| Code quality | 4 | Works; indentation mixed (F3) |
| Naming & structure | 5 | Clear names and an accurate header |
| Tests | n/a | Manual Verify, as planned, proved in a container |
| Security | 4 | Least privilege proved; one unused port open (F1) |
| Infrastructure | 4 | Healthy, idempotent, pinned; CPU sizing swapped (F2) |
| Observability & ops | 5 | Real healthcheck; fail-fast startup documented |
| Documentation & collaboration | 5 | `.env.example` and comments match the behaviour |
| System architecture | 4 | Matches docs; ADR-010 needs the exact tag before closing KAN-155 |

## Findings
Severity: 🔴 Critical · 🟠 Major · 🟡 Minor · 🔵 Suggestion.

### F1. 🟡 Port 5500 is published but nothing listens on it
**Where**: `infrastructure/docker/compose.yml:54`
**Category**: Security / Infra

**What's wrong**
`- "127.0.0.1:5500:5500" # Oracle EM Express`. In the test container, `curl http://127.0.0.1:<port>/em/` got no answer (HTTP code `000`), and `SELECT dbms_xdb_config.gethttpsport FROM dual` returned **0**. EM Express (Oracle's web admin console) is not enabled in this image.

**Why it matters (explained)**
"Only expose what you need" (CLAUDE.md, checklist G) has two reasons. Every open port is something an attacker can probe. Every misleading line of config is something a teammate will waste time on ("why doesn't the EM console load?"). If someone later turns EM Express on with `dbms_xdb_config.sethttpsport(5500)`, this mapping would quietly expose an admin UI for the ledger database without any review.

**How to fix**
Delete the line. If you ever want EM Express, add it back on purpose, together with the `sethttpsport` call and a comment.

### F2. 🔵 CPU reservation and limit are swapped
**Where**: `compose.yml:67` (`limits.cpus: '4.0'`), `:70` (`reservations.cpus: '2.0'`)
**Category**: Infra

Oracle Free uses at most 2 CPU threads. A **reservation** of 2 keeps 2 cores of your laptop set aside for it even when it's idle. A **limit** of 4 is a ceiling it can never reach. Suggested: `limits.cpus: '2.0'`, `reservations.cpus: '0.5'`, the same reasoning as the memory change you already made.

### F3. 🔵 Indentation of the second user block and grant
**Where**: `01-create-databases.sh:24-29`, `:36-37`
**Category**: Code quality

The `LEDGER_APP` `IF` block is indented two spaces deeper than the identical `LEDGER` block above it (`:17-22`), and `GRANT CREATE SESSION TO ledger_app` is indented as if it were nested in something. In SQL scripts, indentation is the only cue for structure. Align both blocks so they read as two copies of the same pattern.

## Architecture review (whole application)
No change since the first review. The running database now matches `CLAUDE.md`, ADR-010, `docs/services/ledger/overview.md` and `docs/infrastructure/docker/docker-setup.md` (`FREEPDB1`). To close **KAN-155**, add to ADR-010's Consequences the exact image (`gvenzl/oracle-free:23.26.4-slim`) and the note that Oracle markets release 23.26 as "26ai". The startup banner says "Oracle AI Database 26ai Free Release 23.26.4.0.0". `docker-setup.md:45` should show the same exact tag instead of `23-slim`.

## Missing tests
Not applicable (infrastructure, manual Verify).

## What you have to correct
Nothing blocks T0. Recommended before you commit:
1. **F1**: delete the port 5500 line (`compose.yml:54`).
2. **F2**: CPU `limits: '2.0'`, `reservations: '0.5'`.
3. **F3**: align the indentation in `01-create-databases.sh:24-29`, `:36-37`.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-195 | first review A1 | Oracle passwords as secret files, not env vars |

No new tickets.

## What you did well
- **You fixed every 🟠 from two rounds** (mount, env var, rotation target, grant, quota, volume, healthcheck, invalid SQL), and each fix was proved in a container, not just read.
- **Least privilege in practice**: the privilege query returns `LEDGER_APP CREATE SESSION` and nothing else, and only `LEDGER` has a quota. This is the evidence an auditor asks for when they review database access.
- **Working rotation**: a re-run with new passwords exits 0 and the new `ledger_app` password works. Credential rotation that is tested is rare and valuable.
- **Accurate operational comments** (`01-create-databases.sh:3-8`, `compose.yml:57`): the next person knows the script runs on every start, stops the container on error, and must stay idempotent.

## Requirements checklist (KAN-187)
- [x] `gvenzl/oracle-free` pinned to the newest exact slim tag: `compose.yml:43`; banner `23.26.4.0.0`
- [x] New named volume: `oracleFreeData` (`:56`, `:232`)
- [x] Container name, `127.0.0.1` ports, `${VAR:?}` secrets kept: `:44`, `:53-54`, `:47-50` (one unused port, F1)
- [x] `FREEPDB1`; `LEDGER` created/rotated: `:11`, `:16-22`; proved
- [x] `LEDGER_APP` created/rotated with only `CREATE SESSION`: `:23-29`, `:36-37`; proved (privileges, no quota, rotation)
- [x] `LEDGER_APP_DB_PASSWORD` in `.env` / `.env.example` and passed to the container: `.env` ✅, `.env.example:21` ✅, `compose.yml:50` ✅
- [x] **Verify** `select user from dual` as `ledger_app` → `LEDGER_APP`: proved in the throwaway container

Parent DONE WHEN item (T0 + T4) "the application user has no UPDATE or DELETE privilege on `journal_lines`": the T0 half is done. `LEDGER_APP` exists with login only, and T4 adds the object grants.

## Production-readiness gaps
Unchanged: secrets as files (KAN-195), an upgrade path for a non-empty ledger, a recurring privilege audit, and Oracle Free being dev-only.

## Learning plan from this review
1. **Container resource requests vs limits**: what each one does to scheduling and throttling. Kubernetes docs, "Resource Management for Pods and Containers".
2. **Oracle XML DB / EM Express ports** (`dbms_xdb_config`). Oracle docs, "Getting Started with EM Express".

## Questions to reflect on
1. When you commit, which files belong under KAN-187, and which (the `services/ledger-service/` folder, the review files, the Jira backup) belong to other keys?
2. Now that `ledger_app` exists, what exactly will T4 have to grant it, and what must it *never* be granted?
3. If you later had to give an operator temporary read access to the ledger, would you grant it to `ledger_app`, `ledger`, or a new user? Why?
