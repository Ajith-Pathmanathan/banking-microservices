# Code Review: Day 7 / T2 (KAN-161) — accounts table migration, re-review
**Date**: 2026-11-28 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 1 · **Previous review**: [`day-07-review.md`](day-07-review.md)

**Scope**: `services/account-service/src/main/resources/db/migration/V001__create_accounts.sql` (untracked; no commits under KAN-161 yet).
**How it was checked**: applied as `accounts_user` to a throwaway `postgres:15-alpine` (the same image as `compose.yml`), then probing INSERTs. The container was removed afterwards.

## Summary
**Verdict**: 🟡 Ready after fixes · **Requirements**: 20/23 met · **Findings**: 🔴 0 · 🟠 1 · 🟡 2 · 🔵 1

V001 now applies cleanly to an empty database. Every allowed status and account type inserts. A row with no status, version or id gets `pending_activation`, version `0`, a generated id and a `created_at`. A `banana` status, a lowercase `usd` and a `closed_at` before `opened_at` are all rejected. Eight of the eleven earlier problems are fixed correctly. What's left is one real risk (a nullable `version`) and two small items. About 5 minutes of work.

## Earlier findings
| Finding (day-07-review) | Status |
|---|---|
| F1 `match` → `~`, `VARCHAR(20)` | ✅ fixed |
| F2 `closing`, `savings` | ✅ fixed |
| F3 TIMESTAMPTZ, `created_at`/`updated_at NOT NULL DEFAULT now()`, UUID actors | ✅ fixed |
| F4 `version` nullable | ❌ still present → F1 below |
| F5 `user_id` / `status` indexes | ❌ still present → F2 below |
| F6 `id` default, `closed_at >= opened_at` | ✅ fixed |
| F7 constraint names / formatting | ❌ partly (3 of 5 names) → F3 below |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 4 | TIMESTAMPTZ, UUID actors, closed-iff and closed-after-opened checks ✅; nullable `version` |
| Architecture & patterns | 4 | Metadata only, no FK to IAM, DB-enforced rules |
| Code quality | 4 | Applies cleanly; indexes missing |
| Naming & structure | 3 | Two naming patterns in one file |
| Tests | — | T5's job |
| Security / Infra / Observability | — | Not in scope |
| Documentation & collaboration | — | Not committed yet |
| System architecture | 3 | A1 (FSM vs Day 21) still open, see the day review |

## Findings

### F1. 🟠 `version` can still be NULL
**Where**: `V001__create_accounts.sql:13`, `version BIGINT DEFAULT 0`
**Category**: Banking correctness (concurrency)

**What's wrong**
The column has a default but no `NOT NULL`. Proved: `INSERT ... version = null` was accepted, and the row has an empty version.

**Why it matters (explained)**
A default only applies when the column is *left out* of the INSERT. An explicit NULL from a seed script, a data fix or a bug still gets in. Optimistic locking updates with `UPDATE ... SET version = version + 1 WHERE id = ? AND version = ?`. In SQL, `NULL = NULL` is *unknown*, not true, and `NULL + 1` is NULL. So a NULL-version row can never be updated by the locking query. Hibernate also treats a NULL `@Version` as "this entity was never saved".
*Failure scenario*: a backfill inserts accounts with NULL versions. Compliance tries to freeze one, and the freeze fails with a stale-state error every time. Someone then writes a manual UPDATE without the version check, and it silently overwrites a concurrent unfreeze. A lost update on a legal hold is a compliance incident.

**How to fix**
```sql
version BIGINT NOT NULL DEFAULT 0,
```
Apply the same rule to every `version` column (V002 `account_holders` too).

**Learn more**
- SQL three-valued logic (NULL comparisons)
- Hibernate `@Version` and how a null version is interpreted
- Optimistic vs pessimistic locking

### F2. 🟡 The `user_id` and `status` indexes are missing
**Where**: end of `V001__create_accounts.sql`
**Category**: Code quality (performance)

**What's wrong**
The only indexes are the primary key and the UNIQUE on `account_number`. That UNIQUE is correctly not duplicated.

**Why it matters (explained)**
PostgreSQL never indexes a column just because you filter on it. "Show my accounts" (`WHERE user_id = ? AND deleted_at IS NULL`) is the most frequent query in a banking app. Without an index it reads every account in the bank: fine with 10 rows, a latency incident with 5 million. A *partial* index (`WHERE deleted_at IS NULL`) only holds live rows, so it stays small and matches the soft-delete filter Hibernate will add.

**How to fix**
```sql
CREATE INDEX idx_accounts_user_id ON accounts (user_id) WHERE deleted_at IS NULL;
CREATE INDEX idx_accounts_status  ON accounts (status)  WHERE deleted_at IS NULL;
```

**Learn more**
- PostgreSQL docs, "Partial Indexes"
- use-the-index-luke.com, "The Where Clause"

### F3. 🟡 Three constraint names use a different pattern; uneven formatting
**Where**: `V001__create_accounts.sql:19,20,22` (`ck_account_type`, `ck_currency`, `ck_account_status`)
**Category**: Naming

**What's wrong**
The two newer constraints are `ck_accounts_*`; the three older ones aren't. There are stray spaces before commas (`PRIMARY KEY default gen_random_uuid() ,`), a lowercase `default` among uppercase keywords, and `);` on the last constraint line.

**Why it matters (explained)**
Constraint names appear in every error message, and on Day 21 your `@RestControllerAdvice` will map them to RFC 7807 problem types. `ck_<table>_<rule>` keeps names unique across the database (a future `ck_currency` on another table would clash) and tells the on-call engineer which table failed. Consistent SQL formatting keeps migration diffs readable in review, and migrations are the code that is hardest to undo.

**How to fix**
Rename to `ck_accounts_account_type`, `ck_accounts_currency` and `ck_accounts_status`. Use one keyword case, no space before commas, and put `);` on its own line.

### F4. 🔵 A closed account with no `opened_at` passes `ck_accounts_closed_after_opened`
**Where**: `V001__create_accounts.sql:23`

`closed_at >= NULL` is *unknown*, and a CHECK constraint accepts unknown. That's correct for a rejected application (`pending_activation → closed`) if `opened_at` means "activated". Write that meaning down in T6. No change needed now.

## Requirements checklist (KAN-161)
| # | Requirement | Status | Evidence |
|---|---|---|---|
| 1 | `id UUID PK DEFAULT gen_random_uuid()` | ✅ | `:2`, default shown in `\d` |
| 2 | `account_number VARCHAR(20) NOT NULL UNIQUE` | ✅ | `:3` |
| 3 | `user_id UUID NOT NULL`, no FK | ✅ | `:4` |
| 4 | `account_type` holds every allowed type | ✅ | `premium_checking` inserted |
| 5 | `status` default `pending_activation` | ✅ | default applied on insert |
| 6 | `currency CHAR(3)` | ✅ | `:7` |
| 7 | status/opened/closed reason and time columns | ✅ | `:8-12` |
| 8 | `version BIGINT NOT NULL DEFAULT 0` | ❌ | NULL accepted (F1) |
| 9 | `deleted_at` | ✅ | `:14` |
| 10 | `created_at`/`updated_at NOT NULL DEFAULT now()` | ✅ | `:15-16` |
| 11 | `created_by`/`updated_by UUID` | ✅ | `:17-18` |
| 12 | Timestamps `TIMESTAMPTZ` | ✅ | `\d`: timestamp with time zone |
| 13 | Every CHECK named | ✅ | five names (pattern: F3) |
| 14 | Status CHECK has the 6 FSM values | ✅ | all 6 inserted, `banana` rejected |
| 15 | Type CHECK `checking, savings, premium_checking, business` | ✅ | `savings`, `business` inserted |
| 16 | Currency matches `'^[A-Z]{3}$'` | ✅ | `usd` rejected by `ck_currency` |
| 17 | `closed_at` set iff `closed` | ✅ | `:21` |
| 18 | `closed_at >= opened_at` | ✅ | rejected by `ck_accounts_closed_after_opened` |
| 19 | No balance columns | ✅ | `grep -ci balance` → 0 |
| 20 | Index `user_id` | ❌ | F2 |
| 21 | Partial index `status WHERE deleted_at IS NULL` | ❌ | F2 |
| 22 | No second index on `account_number` | ✅ | only `accounts_account_number_key` |
| 23 | Verify: `grep -ci balance` prints 0 | ✅ | 0 |

**Parent DONE WHEN items owned by T2**: [x] `version` + `deleted_at` exist (F1 still needed) · [x] balances not stored here.
**Not T2's job**: the status-transition trigger and `status_changed_at` maintenance (T4); the failing-INSERT proofs and `flyway info` (T5).

## What you did well
- **All eight fixes are correct and proved**, including the tricky ones: `~` for regex, and `TIMESTAMPTZ` everywhere.
- **`ck_accounts_closed_after_opened` (`:23`)** is named in the right pattern and written the NULL-safe way (`closed_at IS NULL OR …`).
- **`created_by`/`updated_by UUID NOT NULL`**: the audit trail now records the immutable user id.

## What you have to correct
1. `:13` → `version BIGINT NOT NULL DEFAULT 0,`
2. Add the two partial indexes (F2).
3. Rename `ck_account_type`, `ck_currency`, `ck_account_status` → `ck_accounts_*`, and tidy the spacing (F3).

Then commit: `KAN-161 feat(account): add accounts table migration`. T3 (`account_holders`) is next.

## Questions to reflect on
1. Why does PostgreSQL say `value too long` instead of naming your CHECK when a value is too long for its column? Which rule runs first?
2. `CHAR(3)` pads `'US'` to `'US '`. Does your regex still reject it, and why?
3. If the app sets `created_at` itself *and* the column has `DEFAULT now()`, which value wins? Which clock should an auditor trust?
