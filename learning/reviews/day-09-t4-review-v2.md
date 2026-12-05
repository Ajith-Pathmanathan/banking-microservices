# Code Review: Day 9 / T4 (KAN-207): write the idempotency_keys migration, re-review 1
**Date**: 2026-12-06 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 1 · **Previous review**: [`day-09-t4-review.md`](day-09-t4-review.md)

**Scope**: `services/account-service/src/main/resources/db/migration/V004__create_idempotency_keys.sql` (untracked).
**How it was checked**: throwaway `postgres:15-alpine` (same tag as compose) on its own Docker network, database `accounts_db`. **Flyway 13.13.0** (`flyway/flyway:13.13.0`, as on Days 7–8) ran `migrate` + `info` on the repo's V001–V004 **as-is**, mounted read-only. Then 8 probes ran inside `BEGIN; … ROLLBACK;`. The container and network were removed. Your file was not changed.

## Summary
**Verdict**: 🟡 Ready after fixes
**Requirements**: 4/6 met · Verify: 1/2 met (the second only partly) · parent DONE WHEN (T4 item): met · **Findings**: fix now 🔴 0 · 🟠 1 · 🟡 1 · 🔵 0 · advanced: none new (KAN-213, KAN-214 remain)

Big step forward. V004 now applies (`flyway info` → `Success`), the per-user scope works (user B can reuse user A's key), PATCH is allowed and GET refused, and the typo is gone. Every constraint has a proper `ck_/uq_/idx_idempotency_keys_*` name, and the "bookkeeping, not a financial record" comment is exactly what an auditor needs. **One real bug is left**: `response_status` is still `NOT NULL`, so the `processing` claim, the first step of every idempotent request, is rejected (F1). Fix that plus the small style items in F2, run the probes once more, and T4 is done.

## Earlier findings
| Finding (day-09-t4-review) | Status |
|---|---|
| F1 🟠 two syntax errors | ✅ fixed: `:4` `DEFAULT gen_random_uuid()`, `:9` `CHAR(64) NOT NULL`; Flyway `migrate` → *Successfully applied 4 migrations* |
| F2 🟠 status rules inverted | ⚠️ partly: typo fixed (`:18`), CHECK direction fixed (`:19`), `VARCHAR(20)` ✅; but `response_status INT NOT NULL` (`:11`) is still there → **F1 below** |
| F3 🟠 method CHECK on wrong column, no PATCH, `CHAR(5)` | ✅ fixed: `:7` `VARCHAR(10)`, `:17` checks `request_method` and includes `PATCH` (probe P5) |
| F4 🟠 global UNIQUE on `idempotency_key` | ✅ fixed: `:6` has no inline UNIQUE; only `uq_idempotency_keys_user_key` exists (probes P3, P4) |
| F5 🟡 constraint/index names | ✅ fixed: `uq_idempotency_keys_user_key`, `idx_idempotency_keys_expires_at`, `ck_idempotency_keys_*` |
| F6 🟡 comment, `expires_at` default, style | ⚠️ partly: comment ✅ (`:1-2`); `expires_at` default and formatting still open → **F2 below** |
| F7 🔵 KAN-213 stronger CHECKs | ⏳ advanced |
| F8 🟡 KAN-214 migration tests | ⏳ advanced |

## Probe results
| # | Probe | Expected | Result |
|---|---|---|---|
| — | Flyway `migrate` + `info` | V004 `Success` | ✅ `004 · create idempotency keys · Success` |
| P1 | Claim: `processing`, no response, `ON CONFLICT … DO NOTHING RETURNING id` | 1 row | ❌ `null value in column "response_status" … violates not-null constraint` |
| P2 | `completed` + 201, `ON CONFLICT` twice, same user + key | 1 row, then 0 | ✅ 1 row, then 0 rows |
| P3 | Plain second INSERT, same user + key | `23505` | ✅ `duplicate key … "uq_idempotency_keys_user_key"` |
| P4 | User B, same key as user A | 1 row | ✅ 1 row |
| P5 | `PATCH` / `GET` | accepted / rejected | ✅ / ✅ `ck_idempotency_keys_request_method` |
| P6 | status `'precessing'` | rejected | ✅ `ck_idempotency_keys_status` |
| P7 | `processing` **with** a response | rejected | ✅ `ck_idempotency_keys_status_valid` |

Probes ran as the container superuser, not `accounts_user`. The constraints behave the same for any role, so the result carries over. Re-run P1–P3 as `accounts_user` in your dev `accounts_db`, as the Verify says.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 3 | Scope and dedup proven; the claim step still impossible (F1) |
| Architecture & patterns | 5 | Per-service table, per-user key, one equivalence CHECK |
| Code quality | 4 | Applies cleanly; one leftover `NOT NULL` |
| Naming & structure | 5 | All names follow `<prefix>_idempotency_keys_<rule>` |
| Tests | n/a | Proved by hand per plan; automated → KAN-214 |
| Security | 5 | Cross-user clash gone (P4) |
| Infrastructure | n/a | |
| Observability & ops | n/a | |
| Documentation & collaboration | 4 | Good header comment; formatting differs from V001–V003 (F2) |
| System architecture | 4 | Unchanged from the first review |

## Findings

### F1. 🟠 `response_status NOT NULL` still blocks the `processing` claim
**Where**: `V004__create_idempotency_keys.sql:11` (conflicts with `:19`)
**Category**: Banking correctness

**What's wrong**
```sql
response_status INT NOT NULL ,                                                         -- :11
CONSTRAINT ck_idempotency_keys_status_valid CHECK ( (status ='completed') = (response_status IS NOT NULL ) )  -- :19
```
`:19` now correctly says "a `processing` row has **no** response". But `:11` says every row must have one. Together they allow only `completed` rows. Probe P1: the claim INSERT fails with `violates not-null constraint`. Half of the equivalence check can never be reached.

**Why it matters (explained)**
Under the Day 9 design (Part 1, T3), a request **claims** its key first: it inserts a `processing` row inside the business transaction. That row is what makes a parallel retry wait (`409` + `Retry-After`, T5) instead of executing a second time. Only after the business change does the row become `completed` with the response. If the claim can't be inserted, the app has two bad options:
- every mutation fails (500), or
- someone "works around" it by inserting only after the business change, as `completed`. Then two retries 5 ms apart both find no row, both run the transfer, and only the second INSERT fails. **The money has moved twice.** That's the double charge the whole day exists to prevent.

When two constraints contradict each other, the stricter one silently wins. That's why the plan's Verify includes an INSERT of the real claim shape, not just a `completed` row.

**How to fix**
```sql
response_status INT,        -- NULL while processing; set when completed (ck_idempotency_keys_status_valid)
```
Then re-run P1: one row back. And P7 must still be rejected.

**Learn more**
- Idempotency record lifecycle: claim → execute → complete (Stripe, IETF `Idempotency-Key` draft)
- How `NOT NULL` and CHECK constraints combine (both must pass)

### F2. 🟡 `expires_at` default chosen before T6, and formatting differs from V001–V003
**Where**: `V004__create_idempotency_keys.sql:3`, `:4–15`, `:14`, `:15`, `:21`
**Category**: Docs

**What's wrong**
- `:15` `expires_at TIMESTAMPTZ DEFAULT now() + interval '24 hours' NOT NULL`: T4's hint says no default yet. T6 (KAN-209) decides whether the app or the DB sets it.
- `:14` `NOt NULL` (mixed case).
- Stray spaces before commas (`:4`, `:7`, `:8`, `:10`, `:11`, `:13`, `:15`) and double spaces (`:6`, `:9`).
- `:3` `CREATE TABLE idempotency_keys(`: V001–V003 put `(` on its own line and align columns.
- `:21` no newline at the end of the file (`cat -A` shows no final `$`).

**Why it matters (explained)**
On the default: once V004 is applied anywhere, its checksum is frozen and any change needs a new migration. Leave the default out now, and T6 either adds it to V004 (still unapplied) or the app sets the value. Either way the decision lives in one place. On formatting: migrations are read far more often than written (during incidents, audits and code reviews). A consistent layout lets the eye find "which column is nullable?" in a second. The missing final newline makes every later diff of this file show a spurious change on the last line.

**How to fix**
```sql
CREATE TABLE idempotency_keys
(
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    ...
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_at      TIMESTAMPTZ NOT NULL,   -- set per T6 (KAN-209)
    ...
);
CREATE INDEX idx_idempotency_keys_expires_at ON idempotency_keys (expires_at);
```
with a newline after the last line. Your IDE's SQL formatter can do the alignment.

**Learn more**
- Flyway checksums: why applied migrations are never edited

## Architecture review (whole application)
No change since the first review. The table now does what the Day 9 storage decision needs, except for the claim step (F1). Ledger idempotency (Oracle) and PII in `response_body` remain on **KAN-211**.

## Missing tests
Unchanged: **KAN-214** (advanced). Add P1 (claim) to its cases. It's the one that caught F1 here.

## What you have to correct
1. **F1**: remove `NOT NULL` from `response_status` (`:11`).
2. **F2**: drop the `expires_at` default (`:15`) until T6 decides; fix `NOt NULL`, stray spaces and layout to match V001–V003; add a final newline.
3. Re-run the Verify as `accounts_user` in `BEGIN; … ROLLBACK;`, including a **`processing` claim** (no `response_status`) with `ON CONFLICT … DO NOTHING RETURNING id` twice → 1 row, then 0.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-213 | first review F7 🔵 | Stronger CHECKs: hash format, status range, expiry, key format |
| KAN-214 | first review F8 🟡 | `IdempotencyKeysMigrationIT` with Testcontainers PostgreSQL |

## What you did well
- **Every earlier 🟠 but one is fixed, and fixed the right way.** The global UNIQUE is gone rather than worked around (`:6`), so `ON CONFLICT (user_id, idempotency_key)` now absorbs every duplicate (P2, P4).
- **The equivalence CHECK now points the right way** (`:19`). P7 proves a `processing` row with a response is refused. Once F1 is fixed, both inconsistent states are blocked by one constraint.
- **The header comment** (`:1-2`) explains why hard deletes are allowed here, in two lines. It's precise enough that nobody will "fix" it by adding `deleted_at`.
- **Names are consistent and greppable** (`:16-21`). An error message like `ck_idempotency_keys_request_method` tells on-call the table and the rule without opening the file.
- **You applied it with Flyway this time.** It goes through `migrate` cleanly alongside V001–V003.

## Requirements checklist (KAN-207)
- [ ] Table with the 12 columns and types: all present and correctly typed, except `response_status` must be nullable (F1)
- [x] `CONSTRAINT uq_idempotency_keys_user_key UNIQUE (user_id, idempotency_key)`: `:16`; P3, P4
- [x] `status` CHECK (`processing`/`completed`): `:18`; P6
- [x] `(status = 'completed') = (response_status IS NOT NULL)`: `:19`; P7
- [x] Index on `expires_at`: `:21` `idx_idempotency_keys_expires_at`
- [ ] Naming and style of V001–V003: names ✅, layout/formatting and the hinted "no default" not yet (F2)
- [x] Verify: Flyway `migrate` + `info` → V004 `Success`
- [ ] Verify: `ON CONFLICT` twice → 1 then 0; plain INSERT → `23505`: ✅ for a `completed` row (P2, P3), ❌ for the real `processing` claim (P1)

**Parent DONE WHEN item owned by T4**
- [x] "UNIQUE constraint on the idempotency key: `uq_idempotency_keys_user_key` in `accounts_db`": present and enforced (P3)

## Production-readiness gaps
Unchanged (KAN-211): cleanup job, stale `processing` takeover, PII in `response_body`.

## Learning plan from this review
1. **Test the first step of a flow, not only the end state.** P2 passed and P1 failed. The happy-path row can hide a broken entry point. Resource: the Day 9 Part 1 "Claiming a key atomically" note.
2. **Constraint interaction**: NOT NULL, CHECK and UNIQUE all apply at once; read them together. Resource: PostgreSQL 15 docs, *Constraints*.

## Questions to reflect on
1. With `:11` as it is, how would a developer insert the key "in the same transaction as the business change"? Where would the race window open?
2. After F1, what stops a buggy app from setting `status = 'completed'` without a response?
3. Two parallel requests claim the same key. One gets a row, the other gets 0 rows. What should the loser do next, and which T5 row covers it?
