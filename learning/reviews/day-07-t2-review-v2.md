# Code Review: Day 7 / T2 (KAN-161) — accounts table migration, re-review 2
**Date**: 2026-11-28 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 1 · **Previous review**: [`day-07-t2-review.md`](day-07-t2-review.md)

**Scope**: `services/account-service/src/main/resources/db/migration/V001__create_accounts.sql` (untracked; no commits under KAN-161 yet).
**How it was checked**: applied as `accounts_user` to a throwaway `postgres:15-alpine` (the same image as `compose.yml`), then probing INSERTs. The container was removed afterwards.

## Summary
**Verdict**: ✅ T2 complete (ready to commit) · **Requirements**: 23/23 met · **Findings**: 🔴 0 · 🟠 0 · 🟡 1 · 🔵 1

V001 applies cleanly and creates the table plus both partial indexes. Every allowed status and type inserts, and the defaults (`pending_activation`, version `0`, id, timestamps) apply. Each rule rejects what it should, with its own named error:

| Probe | Result |
|---|---|
| `version = NULL` | `null value in column "version" ... violates not-null constraint` |
| status `banana` | `violates check constraint "ck_accounts_status"` |
| duplicate `account_number` | `duplicate key value violates unique constraint "accounts_account_number_key"` |
| `closed` without `closed_at` | `violates check constraint "ck_accounts_closed_consistency"` |

The schema is now correct for what T2 asks. The two items left are cosmetic and don't block the commit.

## Earlier findings
| Finding (day-07-t2-review) | Status |
|---|---|
| F1 `version` nullable | ✅ fixed: `NOT NULL DEFAULT 0` (`:13`), NULL rejected |
| F2 `user_id` / `status` indexes | ✅ fixed: `:25-26`, both partial on `deleted_at IS NULL` |
| F3 constraint names | ✅ fixed: all five are `ck_accounts_*` |
| F3 formatting | ⚠️ partly, see F2 below |
| F4 closed with NULL `opened_at` | 🔵 unchanged, decide the meaning of `opened_at` in T6 |

## Findings

### F1. 🟡 Index names use the singular table name
**Where**: `V001__create_accounts.sql:25-26` (`idx_account_user_id`, `idx_account_status`)
**Category**: Naming

**What's wrong**: the table is `accounts` and every constraint is now `ck_accounts_*`, but the indexes are `idx_account_*`.

**Why it matters (explained)**: the point of the `<prefix>_<table>_<column>` pattern is that you can tell from the name alone which table an object belongs to, and names never clash. One file using both `account` and `accounts` is the kind of small drift that later turns into `idx_account_holders_user_id` next to `idx_accounts_holders_…`. It's also harder to find everything for a table with `\di idx_accounts_*`.

**How to fix**: `idx_accounts_user_id` and `idx_accounts_status`. V001 hasn't been applied anywhere yet, so rename in place.

### F2. 🔵 Formatting is still uneven
**Where**: `:2-4,7,15-17` (space before commas: `gen_random_uuid() ,`, `UNIQUE ,`), `:2` lowercase `default`, `:9` double space, `:25-26` lowercase `on`, `:24` indented `);`, two blank lines at the end.

**Why it matters**: no runtime effect. Consistent SQL keeps migration diffs easy to review, and migrations can never be edited once applied, so they stay in this shape forever. Pick one keyword case (uppercase matches the rest of the file).

## Requirements checklist (KAN-161)
All 23 items from [`day-07-t2-review.md`](day-07-t2-review.md#requirements-checklist-kan-161) are met. The three that were open:
- #8 `version BIGINT NOT NULL DEFAULT 0`: ✅ `:13`, NULL rejected
- #20 index on `user_id`: ✅ `:25` (partial)
- #21 partial index on `status`: ✅ `:26`

**Parent DONE WHEN items owned by T2**: [x] `version` + `deleted_at` exist · [x] balances not stored here (`grep -ci balance` → 0).
**Next, not T2's job**: `account_holders` (T3), the status-transition trigger (T4), Flyway `migrate`/`info` and the failing-INSERT proofs (T5).

## What you did well
- **Every finding from both reviews was fixed correctly**, and you made the naming change across all five constraints, not just the ones listed.
- **Partial indexes (`:25-26`)**: `WHERE deleted_at IS NULL` matches the soft-delete filter Hibernate will add, so the indexes stay small.
- **The migration is now a real safety net**: each rule fails with its own constraint name, which is exactly what you'll map to RFC 7807 errors on Day 21.

## What you have to correct
1. (optional, 1 min) Rename the indexes to `idx_accounts_user_id` / `idx_accounts_status`.
2. (optional) Tidy the formatting (F2).

Then commit, kept separate from the Jira backup and the skill changes:
```
KAN-161 feat(account): add accounts table migration
```
and move KAN-161 to Done. T3 (`account_holders`, KAN-162) is next.

## Questions to reflect on
1. Your `user_id` index is partial (`WHERE deleted_at IS NULL`). Will a query that forgets the `deleted_at` filter use it? What does that tell you about where the soft-delete filter must live?
2. T3 adds `account_holders` with a FK to `accounts(id)`. PostgreSQL doesn't index FK columns automatically. Which query becomes slow if you forget, and when?
