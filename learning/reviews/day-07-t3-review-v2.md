# Code Review: Day 7 / T3 (KAN-162) — account_holders, re-review
**Date**: 2026-11-28 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 1 · **Previous review**: [`day-07-t3-review.md`](day-07-t3-review.md)

**Scope**: `services/account-service/src/main/resources/db/migration/V002__create_account_holders.sql` (untracked; no commits under KAN-162).
**How it was checked**: V001 then V002 applied as `accounts_user` to a throwaway `postgres:15-alpine`. V002 was run as written, then *a copy* was patched to get past each error, followed by probing INSERTs. The container was removed afterwards; your file was not changed.

## Summary
**Verdict**: 🔴 Needs rework (still does not apply) · **Requirements**: 12/12 once the two typos are fixed · **Findings**: 🔴 0 · 🟠 1 · 🟡 0 · 🔵 2

The design work is done, and done well. Every design fix from the last review is in and works: the swapped index column order, `removed_by` with its iff-check, the `uk_`/`idx_` names, the role check name, the id default and the `added_at` default. With two typos patched, every probe passes. But the file as written still fails on its first column type: `TIMESTAMPZ` is still on lines 7 and 10, and a new typo, `gen_randon_uuid()`, is on line 3. Step 6 of the last review ("apply V001 + V002 to an empty DB before the next review") would have caught both in under a minute. **That habit is the lesson of this review.**

## Earlier findings
| Finding (day-07-t3-review) | Status |
|---|---|
| F1 `TIMESTAMPZ` (`:6,8` then) | ❌ **still present** (`:7,10`), see F1 below |
| F1 duplicate index name | ✅ fixed: `idx_account_holders_user_id` (`:19`) |
| F2 `role VARCHAR(10)` | ✅ fixed: `VARCHAR(15)`, `authorized_user` inserts (headroom: F2 below) |
| F3 index column order | ✅ fixed: `(account_id, user_id)`; the plan now uses `uk_account_holders_account_user` for account lookups |
| F4 `removed_by` | ✅ fixed: `:9` + `ck_account_holders_removed_by` (`:15`), removing without `removed_by` rejected |
| F5 naming | ✅ fixed: `ck_account_holders_role`, `uk_…`, `idx_…` (two lowercase keywords left: F3 below) |
| F6 `id` / `added_at` defaults | ⚠️ `added_at DEFAULT now()` ✅; `id` default has a typo, see F1 |
| Day review F8 commit format | ⏳ nothing committed yet, check on the KAN-162 commit |

## Findings

### F1. 🟠 V002 still does not apply: `TIMESTAMPZ` (again) and `gen_randon_uuid()`
**Where**: `V002__create_account_holders.sql:7,10` and `:3`
**Category**: Code quality (SQL)

**What's wrong**
As written:
```
ERROR:  type "timestampz" does not exist
LINE 7:     added_at   TIMESTAMPZ  NOT NULL DEFAULT now(),
```
With that patched in a copy, the next error:
```
ERROR:  function gen_randon_uuid() does not exist
LINE 3:     id         UUID PRIMARY KEY     DEFAULT gen_randon_uuid(...
```
With both patched, the table and all three indexes are created and every probe passes.

**Why it matters (explained)**
Unlike Java, SQL migrations have no compiler that runs while you type. IntelliJ's SQL inspection can underline these (with the PostgreSQL dialect set and a data source connected), but the only reliable check is to run the file. A typo in a migration doesn't stay in your laptop. Flyway runs at service startup, so on Day 21 the Account Service would fail to start in every environment until someone fixes it, and an urgent hotfix on a broken pipeline is how mistakes get into production.
Real teams make "migration applies to an empty DB" an automatic CI check (Testcontainers + Flyway, on the advanced list). Until you have that, run it yourself before every review.

**How to fix**
- `:3` → `DEFAULT gen_random_uuid()`
- `:7` → `TIMESTAMPTZ`; `:10` → `TIMESTAMPTZ`
- Then check it yourself (about 30 seconds):
```bash
docker run -d --rm --name pg-check -e POSTGRES_PASSWORD=x postgres:15-alpine && sleep 5
cat services/account-service/src/main/resources/db/migration/V00*.sql \
  | docker exec -i pg-check psql -U postgres -v ON_ERROR_STOP=1
docker rm -f pg-check
```
No `ERROR` line = ready for review.

**Learn more**
- Flyway `validate`/`migrate` in CI; Testcontainers PostgreSQL module
- IntelliJ: *Settings → Languages & Frameworks → SQL Dialects → PostgreSQL*, then attach a data source for type checking

### F2. 🔵 `role VARCHAR(15)` fits `authorized_user` exactly, with zero headroom
**Where**: `:6`

`authorized_user` is exactly 15 characters, so it works today (proved). But the next role the bank adds (`power_of_attorney` is 17, `beneficial_owner` is 16) needs an `ALTER COLUMN TYPE` on a live table. Sizing to *longest + room*, e.g. `VARCHAR(20)` as in V001, costs nothing, because PostgreSQL stores only the actual length.

### F3. 🔵 Two lowercase keywords left
**Where**: `:14` `check`, `:19` `on`

The rest of the file is now uppercase and aligned, a clear improvement. Ctrl+Alt+L with *Code Style → SQL → Case → Keywords: To upper* fixes both.

## Probes (on the patched copy)
| Probe | Result |
|---|---|
| insert `primary`, `authorized_user`, `holder` without `id` / `added_at` | ✅ all inserted, id and `added_at` filled by defaults |
| same user twice on one account | ✅ rejected by `uk_account_holders_account_user` |
| second live primary | ✅ rejected by `uk_account_holders_primary` |
| `removed_at` set without `removed_by` | ✅ rejected by `ck_account_holders_removed_by` |
| remove with `removed_by`, then re-add | ✅ allowed (the index is partial) |
| "holders of account X" | ✅ `Index Scan using uk_account_holders_account_user` with `Index Cond: (account_id = …)` |

## Requirements checklist (KAN-162)
| # | Requirement | As written | After the 2 typo fixes |
|---|---|---|---|
| 1 | `id` | ❌ (`gen_randon_uuid`) | ✅ |
| 2 | `account_id … REFERENCES accounts(id)` | ✅ | ✅ |
| 3 | `user_id UUID NOT NULL` | ✅ | ✅ |
| 4 | `role` CHECK, 3 values | ✅ | ✅ |
| 5 | `added_at` | ❌ (`TIMESTAMPZ`) | ✅ |
| 6 | `added_by` | ✅ | ✅ |
| 7 | `removed_at` | ❌ (`TIMESTAMPZ`) | ✅ |
| 8 | `version` | ✅ | ✅ |
| 9 | partial unique `(account_id, user_id)` | ✅ | ✅ |
| 10 | partial unique one live primary | ✅ | ✅ |
| 11 | index `user_id` | ✅ | ✅ |
| 12 | FK without cascade | ✅ | ✅ |

## What you did well
- **All six design fixes are correct, and you went one step further**: `idx_account_holders_user_id` is partial (`WHERE removed_at IS NULL`), matching the soft-delete filter.
- **`ck_account_holders_removed_by` (`:15`)**: you reused the iff pattern from V001. Applying a pattern you learned to a new table is exactly how good schemas get built.
- **The index plan is right now**: one index per access path ("holders of an account", "accounts of a user"), and nothing duplicated.
- **The formatting is aligned and readable**, a big step up from the first version.

## What you have to correct
1. `:3` `gen_randon_uuid()` → `gen_random_uuid()`
2. `:7` and `:10` `TIMESTAMPZ` → `TIMESTAMPTZ`
3. Run the 30-second check from F1 and see no `ERROR` before asking for a review.
4. (optional) `role VARCHAR(20)`; uppercase `CHECK` / `ON`.
5. Commit on its own: `KAN-162 feat(account): add account_holders table`.

After 1–3, T3 is done. T4 (status-transition trigger, KAN-163) is next.

## Questions to reflect on
1. IntelliJ didn't flag `gen_randon_uuid()`. What would it need (dialect + data source) to resolve function names, and why can't a plain-text editor ever catch this?
2. If V002 had been applied to the dev DB with a typo that *did* parse (e.g. `VARCHAR(15)` instead of the intended 20), how would you fix it now that editing V002 is forbidden?
