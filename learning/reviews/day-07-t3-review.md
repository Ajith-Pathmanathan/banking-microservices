# Code Review: Day 7 / T3 (KAN-162) — account_holders junction table
**Date**: 2026-11-28 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 1 (+ V001 for context) · **Previous reviews**: [`day-07-review.md`](day-07-review.md), [`day-07-t2-review-v2.md`](day-07-t2-review-v2.md)

**Scope**: `services/account-service/src/main/resources/db/migration/V002__create_account_holders.sql` (untracked; no commits under KAN-162).
**How it was checked**: V001 then V002 applied as `accounts_user` to a throwaway `postgres:15-alpine` (the same image as `compose.yml`). V002 was first run as written, then with each blocking error patched *in a copy* to reach the next one, followed by probing INSERTs. The container was removed afterwards; your file was not changed.

## Summary
**Verdict**: 🔴 Needs rework (the migration does not apply) · **Requirements**: 7/12 met · **Findings**: 🔴 0 · 🟠 2 · 🟡 3 · 🔵 1 · **Advanced**: 1 ticket (KAN-179)

The design is right. The FK has no cascade, the soft delete uses `removed_at`, `version` is `NOT NULL DEFAULT 0` this time, and both partial unique indexes do their job. I proved that a second live primary and the same user twice are both rejected, and that a removed holder can be re-added. But the file fails on line 6 (`TIMESTAMPZ` is not a type) and then on line 16 (an index name used twice). `role VARCHAR(10)` repeats exactly the T2 mistake: `authorized_user` is 15 characters. **Lesson**: run every migration against an empty database before you ask for a review. It takes 30 seconds and catches all three errors.

## Earlier findings (Day 7)
| Finding | Status |
|---|---|
| T2 review: all items | ✅ V001 committed in `1e3a6c6`, applies cleanly (re-applied today as T3's base) |
| Day review F8: commit message format, mixed commits | ❌ still present. `1e3a6c6 KAN-161 T2. Write the accounts table migration (~25 min)` also mixes the migration with skill changes, review files and the Jira backup |
| Day review S1: primary owner stored twice (`accounts.user_id` + primary holder row) | ➡️ now advanced ticket KAN-179 (see below) |
| Day review A1: FSM vs Day 21 roadmap | ❌ still open, fix before Day 21 |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 3 | No cascade ✅, soft delete ✅, version NOT NULL ✅, one-primary rule ✅; no `removed_by` |
| Architecture & patterns | 4 | Correct junction-table design; `user_id` without FK (IAM owns users) ✅ |
| Code quality | 1 | Doesn't apply: type typo, duplicate index name, `VARCHAR(10)` |
| Naming & structure | 2 | `ck_account_holders` (no rule name), `idx_` for unique indexes, duplicate name |
| Tests | — | T5's job |
| Security | — | Nothing in scope (ownership invariant → KAN-179) |
| Infrastructure / Observability | — | Not in scope |
| Documentation & collaboration | 2 | F8 commit format repeated in `1e3a6c6` |
| System architecture | 3 | A1 still open; ownership in two places (KAN-179) |

## Findings

### F1. 🟠 V002 does not apply: `TIMESTAMPZ` typo and a duplicate index name
**Where**: `V002__create_account_holders.sql:6,8` (`TIMESTAMPZ`) and `:15-16` (`idx_account_holders_primary_unique` twice)
**Category**: Code quality (SQL)

**What's wrong**
```
ERROR:  type "timestampz" does not exist
LINE 6:     added_at TIMESTAMPZ NOT NULL ,
```
With that patched, the next error is:
```
ERROR:  relation "idx_account_holders_primary_unique" already exists
```
Line 16 (the plain `user_id` index) reuses line 15's name. Indexes live in the same namespace as tables, so names must be unique in the whole schema.

**Why it matters (explained)**
The type is `TIMESTAMPTZ` (timestamp *with time zone*: T-Z for "time zone"). PostgreSQL DDL is transactional, so with Flyway the failed V002 leaves no table behind, but the service won't start until the file is fixed. In a pipeline this blocks every deployment after it. The copy-paste index name is the more dangerous habit. In a less strict tool, or with `CREATE INDEX IF NOT EXISTS`, the second index would be *silently skipped* and you'd ship without the index you thought you had.

**How to fix**
```sql
added_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
removed_at TIMESTAMPTZ,
...
CREATE INDEX idx_account_holders_user_id ON account_holders (user_id) WHERE removed_at IS NULL;
```
Before every review, apply the migration to an empty database (the T5 Flyway command, or a throwaway `docker run --rm postgres:15-alpine`).

**Learn more**
- PostgreSQL docs, "Date/Time Types" (`timestamp with time zone` = `timestamptz`)
- PostgreSQL: indexes, tables and sequences share the `pg_class` namespace

### F2. 🟠 `role VARCHAR(10)` can't hold `authorized_user`, the same mistake as T2
**Where**: `V002__create_account_holders.sql:5`, `:11`
**Category**: Banking correctness

**What's wrong**
The CHECK allows `authorized_user` (15 characters), but the column is `VARCHAR(10)`. Proved: inserting that role gives `value too long for type character varying(10)`.

**Why it matters (explained)**
This is the rule from T2 F1: the type is checked *before* the CHECK, so a value the CHECK allows can still be impossible to store. An *authorized user* is someone who may operate the account without owning it: a carer, an employee on a business account, a power of attorney. With this column, the bank can't record them. In practice someone then adds them as a `holder`, which wrongly gives them ownership rights, including the right to the money if the account is closed.
It's the second time today, so build a habit: **size enum-like columns from the longest allowed value**, and in T5 insert one row per allowed value.

**How to fix**
`role VARCHAR(20) NOT NULL,`

### F3. 🟡 The unique index leads with `user_id`, so "who holds this account?" has no good index
**Where**: `V002__create_account_holders.sql:14,16`
**Category**: Code quality (performance)

**What's wrong**
`ON account_holders(user_id, account_id)` puts `user_id` first. The T3 hint asked for `(account_id, user_id)`. The plain index on line 16 is then also on `user_id`, so two indexes start with the same column, and none starts with `account_id` (the primary index only covers `role = 'primary'` rows). With sequential scans disabled, the planner had to walk the *whole* unique index to find one account's holders (`Index Scan using idx_account_holders_unique ... Index Cond: (account_id = ...)`).

**Why it matters (explained)**
A B-tree index on `(a, b)` is sorted by `a` first, like a phone book sorted by surname and then first name. It's fast for "surname = X" and for "surname = X and first name = Y", but useless for "first name = Y" alone. You'll run "list the holders of account X" on every authorization check ("may this user act on this account?") and every statement run. With millions of rows, a full index walk turns into seconds per request.
Uniqueness is the same in both orders, so you lose nothing by swapping.

**How to fix**
```sql
CREATE UNIQUE INDEX uk_account_holders_account_user ON account_holders (account_id, user_id) WHERE removed_at IS NULL;
CREATE INDEX        idx_account_holders_user_id     ON account_holders (user_id)             WHERE removed_at IS NULL;
```
The first serves "holders of an account" and enforces "one live row per user". The second serves "accounts I can see".

**Learn more**
- use-the-index-luke.com, "Concatenated Indexes" (column order)
- PostgreSQL docs, "Multicolumn Indexes"

### F4. 🟡 No `removed_by`: the audit trail records who added a holder, but not who removed them
**Where**: `V002__create_account_holders.sql:7-8`
**Category**: Banking correctness (audit)

**What's wrong**
`added_by` exists, but `removed_at` has no matching `removed_by`. The T3 plan didn't ask for it; this is a gap in the plan, not your mistake.

**Why it matters (explained)**
Removing an owner from a joint account is one of the highest-risk changes in retail banking. It's a classic fraud and elder-abuse pattern: one holder removes the other and then empties the account. An audit trail (ADR-007) must answer *who* and *when* for every change of ownership. Today you can say when a holder was removed, but not by whom.

**How to fix**
```sql
removed_at TIMESTAMPTZ,
removed_by UUID,
CONSTRAINT ck_account_holders_removed_by CHECK ((removed_at IS NULL) = (removed_by IS NULL))
```
The same "if and only if" trick as `ck_accounts_closed_consistency` in V001.

### F5. 🟡 Naming and formatting
**Where**: `V002__create_account_holders.sql:11,14,15`, whole file
**Category**: Naming

**What's wrong**
- `ck_account_holders` says which table but not which rule. Rename it `ck_account_holders_role`.
- The two unique indexes use `idx_`. The project convention (`pk_/fk_/uk_/idx_/ck_`) keeps `uk_` for uniqueness, so the error message `violates unique constraint "uk_…"` tells the reader it's a uniqueness rule.
- `fk_account_holders_account` and `ck_account_holders_removed_after_added` are well named ✅.
- Lowercase `check`, spaces before commas, `account_holders(` with no space, a stray ` ;` on line 14, no newline at the end of the file. Ctrl+Alt+L with SQL keywords set to upper case fixes all of it.

### F6. 🔵 Defaults: `id` has no `DEFAULT gen_random_uuid()`, `added_at` has no `DEFAULT now()`
**Where**: `:2`, `:6`

V001 generates its id in the DB, but V002 doesn't. Proved: an insert without `id` fails with `null value in column "id"`. Pick one rule for the whole service. Since V001 already uses DB defaults, add `DEFAULT gen_random_uuid()` here too, and map both entities the same way in T6. `DEFAULT now()` on `added_at` gives every row a server-side timestamp, matching `created_at` in V001.

## Architecture review (whole application)
The junction table is the right model for joint accounts, and you correctly didn't add an FK to IAM's users (database-per-service). Two system-level points:
- **A1 (FSM vs Day 21 roadmap)** from the day review is still open. Fix it before Day 21.
- **Ownership invariant → KAN-179 (advanced).** The partial unique index guarantees *at most one* live primary, but nothing guarantees *at least one*. Proved: soft-removing the primary leaves the account with no owner. The primary owner is also stored twice (`accounts.user_id` and the primary holder row). Enforcing "exactly one" needs a deferred constraint trigger or a single-source-of-truth decision, which is beyond today's 2-hour scope, so it's an advanced ticket.

| Issue | Files/docs to change | Priority |
|---|---|---|
| A1 FSM conflict | `ENTERPRISE_ROADMAP.md:837,1155-1177`, `overview.md`, new ADR | before Day 21 |
| KAN-179 exactly one live primary | V00n trigger, `overview.md` ownership rule | advanced |

## Requirements checklist (KAN-162)
| # | Requirement | Status | Evidence |
|---|---|---|---|
| 1 | `id` | ✅ | `:2` (no default: F6) |
| 2 | `account_id UUID NOT NULL REFERENCES accounts(id)` | ✅ | `:3,10`, unknown account rejected by `fk_account_holders_account` |
| 3 | `user_id UUID NOT NULL` | ✅ | `:4` |
| 4 | `role` CHECK in `primary, holder, authorized_user` | ❌ | CHECK ✅, but `authorized_user` doesn't fit (F2) |
| 5 | `added_at` | ❌ | `TIMESTAMPZ` doesn't exist (F1) |
| 6 | `added_by` | ✅ | `:7` |
| 7 | `removed_at` (soft delete) | ❌ | `TIMESTAMPZ` (F1) |
| 8 | `version` | ✅ | `:9` `NOT NULL DEFAULT 0` |
| 9 | Partial unique `(account_id, user_id) WHERE removed_at IS NULL` | ✅ | `:14`, same user twice → rejected; removed then re-added → allowed (column order: F3) |
| 10 | Partial unique `(account_id) WHERE role = 'primary' AND removed_at IS NULL` | ✅ | `:15`, second primary → rejected |
| 11 | Index `user_id` | ❌ | `:16` name collision (F1) |
| 12 | Hint: FK without `ON DELETE CASCADE` | ✅ | hard `DELETE FROM accounts` → rejected, history kept |

**Parent DONE WHEN**: none of the five items is tagged T3. The "same holder twice" proof belongs to T5 (KAN-164).

## What you did well
- **`version BIGINT NOT NULL DEFAULT 0` (`:9`)**: you applied the T2 lesson straight away.
- **Named FK, no cascade (`:10`)**: `fk_account_holders_account` shows up by name in the error, and a hard delete of an account with holders is refused, so ownership history can't vanish.
- **Both partial unique indexes (`:14-15`) work as intended**: a second live primary is rejected, the same user twice is rejected, and a removed holder can be added again. That's the soft-delete pitfall from the plan, handled correctly.
- **`ck_account_holders_removed_after_added` (`:12`)**: a good extra rule nobody asked for, written NULL-safe.

## Missing tests (for T5)
| Test | Scenario | Why |
|---|---|---|
| one row per role | insert `primary`, `holder`, `authorized_user` | would have caught F2 |
| same user twice | expect `uk_account_holders_account_user` violation | KAN-164 requirement |
| second primary | expect unique violation | the one-primary rule |
| remove + re-add | `removed_at = now()`, then insert again → OK | proves the index is partial |
| unknown account | expect FK violation | no orphan holders |
| hard delete account | expect FK violation | no lost history |

## What you have to correct
1. `:6,8` `TIMESTAMPZ` → `TIMESTAMPTZ` (add `DEFAULT now()` to `added_at`).
2. `:5` `role VARCHAR(20)`.
3. `:14` swap to `(account_id, user_id)` and rename it `uk_account_holders_account_user`; `:15` rename it `uk_account_holders_primary`; `:16` rename it `idx_account_holders_user_id` and add `WHERE removed_at IS NULL`.
4. Add `removed_by UUID` + `ck_account_holders_removed_by` (F4).
5. `:11` rename it `ck_account_holders_role`; `:2` add `DEFAULT gen_random_uuid()`.
6. Format (Ctrl+Alt+L), then **apply V001 + V002 to an empty DB before the next review**.
7. Next commit: `KAN-162 feat(account): add account_holders table`, on its own (no skill files, reviews or Jira backup in it).

## Questions to reflect on
1. A joint account has Alice (primary) and Bob (holder). Alice wants Bob to become primary. In what order do the two statements run, and which index stops you if you get the order wrong?
2. Your FK refuses `DELETE FROM accounts`. What will Hibernate do on Day 21 if someone calls `session.remove(account)`, and what should happen instead?
3. A business account has 40 authorized users. Which query lists one user's accounts, and which index serves it after your fix?
