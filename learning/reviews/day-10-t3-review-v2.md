# Code Review: Day 10 / T3 (KAN-218): write the IAM users migration, re-review 1
**Date**: 2026-12-08 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 2 · **Previous review**: [`day-10-t3-review.md`](day-10-t3-review.md)

**Scope**: `services/iam-service/pom.xml` and `services/iam-service/src/main/resources/db/migration/V001__create_users.sql` (both untracked).
**How it was checked**: throwaway `postgres:15-alpine` (same tag as `compose.yml`) with an `iam_db` owned by a non-superuser `iam_user` and `CONNECT` revoked from `public`, like `01-create-databases.sh`. Then, from `services/iam-service`: `mvn flyway:migrate`, `mvn flyway:info`, `mvn flyway:migrate` again, and 5 probes as `iam_user`. The container was removed. Your dev `iam_db` was only read: V001 is **not applied there yet**. Your files were not changed.

## Summary
**Verdict**: ✅ Ready, once you run the Verify on your dev `iam_db`
**Requirements**: 9/9 met · Verify: 3/3 met on the scratch DB (dev pending) · **Findings**: fix now 🔴 0 · 🟠 0 · 🟡 0 · 🔵 1 (optional) · advanced: none new (KAN-222, KAN-223, KAN-224 remain)

Both fix-now findings are fixed. The pom is T1's pom with only the `artifactId` changed, which is exactly what was asked. The migration applies through Maven as a non-superuser `iam_user`, a second `migrate` is a no-op, and every constraint fires with the right SQLSTATE. The last step is yours: apply it to the dev `iam_db` and run the Verify there. Before that, optionally tidy the file (F1), because after the first apply even a whitespace change breaks Flyway's checksum.

## Earlier findings
| Finding (day-10-t3-review) | Status |
|---|---|
| F1 🟠 migration doesn't apply (`:21` expression in a table constraint, `:2` `gen_randon_uuid`) | ✅ fixed: `:2` `gen_random_uuid()`; `:26` `CREATE UNIQUE INDEX uq_users_email ON users (lower(email));` · migrate → `Successfully applied 1 migration … v001` |
| F1 (optional part): spacing, final newline, comment on `uq_users_email` | ⏳ not done → **F1 below** (🔵, optional) |
| F2 🟠 `pom.xml` empty | ✅ fixed: `diff` with `account-service/pom.xml` differs only in `artifactId` (`:8` `iam-service`) |
| KAN-222 🟡 non-blank / format CHECKs | ⏳ advanced |
| KAN-223 🟡 migration tests | ⏳ advanced |
| KAN-224 🟡 PII classification | ⏳ advanced |

## Probe results
| # | Probe | Expected | Result |
|---|---|---|---|
| — | `mvn flyway:migrate` (1st) as `iam_user` | V001 applied | ✅ `Successfully applied 1 migration to schema "public", now at version v001` |
| — | `mvn flyway:info` | V001 `Success` | ✅ `001 · create users · Success` |
| — | `mvn flyway:migrate` (2nd) | no-op | ✅ `Schema "public" is up to date. No migration necessary.` |
| — | Table owner | `iam_user` | ✅ `iam_user` |
| P1 | `A@x.com`, required columns only | defaults | ✅ `pending_verification · none · v0` |
| P2 | `a@x.com` | `23505` | ✅ `23505 … "uq_users_email"` |
| P3 | `status = 'ACTIVE'` | `23514` | ✅ `ck_users_status` |
| P4 | `kyc_level = 'gold'` | `23514` | ✅ `ck_users_kyc_level` |
| P5 | `failed_login_attempts = -1` | `23514` | ✅ `ck_users_failed_login_attempts` |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 4 | Case-insensitive email, lifecycle CHECKs, `version`, soft delete; blank strings → KAN-222 |
| Architecture & patterns | 5 | Own DB, owned by `iam_user`; no cross-service FKs; no cascade |
| Code quality | 4 | Applies cleanly; layout not yet like V001 Account (F1) |
| Naming & structure | 5 | `uq_/ck_/idx_users_*`, `V001__create_users.sql`, `com.banking:iam-service` |
| Tests | 2 | None, not asked today → KAN-223 |
| Security | 3 | No credentials in the pom; PII plan → KAN-224 |
| Infrastructure | 5 | Pom identical to the verified T1 pom; versions pinned; `cleanDisabled` |
| Observability & ops | n/a | Schema only |
| Documentation & collaboration | 3 | Not committed yet; no comment on the case-insensitive index |
| System architecture | 3 | Unchanged since v1 (KAN-224) |

## Findings

### F1. 🔵 Tidy the file before the first apply (optional)
**Where**: `V001__create_users.sql:3`, `:5–8`, `:10` (`NOT NULL ,`), `:22` (double space), `:26` (no final newline), `:1` (`users(` without a space)
**Category**: Code quality

**What's wrong**
The file works, but it doesn't look like the Account migrations: no column alignment, a space before commas, no newline at the end, and no comment on why the email index uses `lower()`.

**Why it matters (explained)**
This is cosmetic today and becomes permanent tomorrow. Flyway stores a checksum of every applied file, so once V001 runs on your dev `iam_db`, changing even one space makes `validate`/`migrate` fail everywhere it was applied. You would then need `flyway repair` on each database, or have to live with the layout. A missing final newline also shows up as `\ No newline at end of file` in every diff and annoys reviewers. The comment matters most: a future developer who sees `lower(email)` without a reason may "simplify" it to `UNIQUE (email)`, and then `A@x.com` and `a@x.com` become two customers.

**How to fix**
Before you run `mvn flyway:migrate` on dev: align columns like `services/account-service/src/main/resources/db/migration/V001__create_accounts.sql`, write `NOT NULL,`, add a final newline, and add above `:26`:
```sql
-- Case-insensitive: A@x.com and a@x.com are the same user.
CREATE UNIQUE INDEX uq_users_email ON users (lower(email));
```
Skip it if you prefer; it doesn't block T3.

**Learn more**
- Flyway checksum and `repair`: Day 10 Part 1; `learning/reviews/day-08-t1-review.md` F1

## Architecture review (whole application)
No change since [v1](day-10-t3-review.md#architecture-review-whole-application). The IAM schema stays inside `iam_db`, owned by `iam_user`. The open system-level item is PII classification and protection (KAN-224, before IAM goes live).

## Missing tests
Unchanged: tracked in **KAN-223**.

## What you have to correct
Nothing blocking. To finish T3:
1. (Optional) F1: tidy the file **before** step 2.
2. Run the Verify on your dev DB from `services/iam-service`:
   ```bash
   set -a; source ../../infrastructure/docker/.env; set +a
   export FLYWAY_URL=jdbc:postgresql://127.0.0.1:5433/iam_db FLYWAY_USER=iam_user FLYWAY_PASSWORD="$IAM_DB_PASSWORD"
   mvn flyway:migrate && mvn flyway:info      # V001 Success
   ```
   Then in psql as `iam_user`: `\d users`, insert `A@x.com`, then `a@x.com` → `23505`. Delete the test row afterwards (`DELETE FROM users WHERE lower(email) = 'a@x.com';` is fine here: it's your dev DB with test data, not a financial record).

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-222 | v1 F3 | Non-blank and format CHECKs on IAM users |
| KAN-223 | Missing tests | IAM users migration tests with Testcontainers PostgreSQL |
| KAN-224 | v1 F4 | PII classification and protection for IAM users |

## What you did well
- **You fixed the error the right way** (`:26`): an expression index, not a `UNIQUE (email)` workaround that would have lost the case-insensitivity.
- **The pom is a true copy of a verified one** (`pom.xml:8` is the only difference). Starting from something proven, instead of retyping it, avoids a whole class of mistakes. You now have three identical poms, which is the signal that a parent pom will pay off later.
- **It works as a non-superuser.** The migration needs no superuser rights (`gen_random_uuid()` is built into PostgreSQL 13+, no extension), so `iam_user` can own and migrate its schema.

## Requirements checklist (KAN-218)
- [x] `users` table, UUID id via `gen_random_uuid()` (`:2`)
- [x] `email` unique, case-insensitive (`:26`, P2 `23505`)
- [x] `password_hash`, names (`:5–7`)
- [x] `status` and `kyc_level` with CHECK lists (`:21–22`; P3, P4)
- [x] `failed_login_attempts NOT NULL DEFAULT 0` (`:13`) + `>= 0` (`:23`, P5)
- [x] Every time column `TIMESTAMPTZ`; `version`; `deleted_at`; `created_at`/`updated_at NOT NULL DEFAULT now()` (`:14–20`)
- [x] Constraint and index names `uq_/ck_/idx_users_*`
- [x] `pom.xml` as in T1, `artifactId iam-service`; applies with `mvn flyway:migrate` as `iam_user` (scratch DB)
- [x] Only `users` today

**Verify**
- [x] `mvn flyway:info` → V001 `Success` (scratch DB; **run it on dev**)
- [x] `\d users` shows the constraints (scratch DB, as `iam_user`)
- [x] `A@x.com` then `a@x.com` → `23505` (P2)

**Parent DONE WHEN (KAN-26) item owned by T1–T4**
- [x] IAM part: `mvn flyway:migrate` applies V001 on an empty PostgreSQL database, and a second run is a no-op. (Ledger is T2, the full proof is T4.)

## Production-readiness gaps
Unchanged from v1: migration tests in CI (KAN-223), PII protection (KAN-224), a separate migration user vs runtime user (Deferred list, KAN-221), `updated_at` maintenance on UPDATE.

## Questions to reflect on
1. You tidy the file *after* applying it to dev. What exactly does the next `mvn flyway:migrate` print, and what are your two ways out?
2. `mvn flyway:migrate` ran as `iam_user`, the same user the IAM app will connect as. What could an SQL-injection bug in the app do to this table that it couldn't if the app used a separate user with only `SELECT/INSERT/UPDATE`?
3. Why didn't this migration need `CREATE EXTENSION pgcrypto` for `gen_random_uuid()`, when many older tutorials say it does?
