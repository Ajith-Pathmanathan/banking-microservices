# Code Review: Day 9 / T4 (KAN-207): write the idempotency_keys migration, re-review 2
**Date**: 2026-12-06 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 1 · **Previous review**: [`day-09-t4-review-v2.md`](day-09-t4-review-v2.md)

**Scope**: `services/account-service/src/main/resources/db/migration/V004__create_idempotency_keys.sql` (untracked).
**How it was checked**: throwaway `postgres:15-alpine` (same tag as compose), database `accounts_db`, on its own Docker network. **Flyway 13.13.0** ran `migrate` + `info` on V001–V004 **as-is**, mounted read-only. Then 8 probes ran, the multi-statement ones inside `BEGIN; … ROLLBACK;`. The container and network were removed. Your file was not changed.

## Summary
**Verdict**: ✅ Ready (for T4's behaviour), with one 🟡 to fix **before you commit**
**Requirements**: 5/6 met · Verify: 2/2 met · parent DONE WHEN (T4 item): met · **Findings**: fix now 🔴 0 · 🟠 0 · 🟡 1 · advanced: none new (KAN-213, KAN-214 remain)

The table now does exactly what the idempotency flow needs. A request can **claim** its key as `processing` with no response, a parallel retry gets 0 rows back, and completing the row with a response works. Every inconsistent shape is refused, and the per-user scope holds. What's left is the item carried over from v2: the `expires_at` default the hint asked you to hold back for T6, plus layout and the final newline (F1). Fix it before the commit. Once V004 is applied anywhere, Flyway freezes its checksum, and even a whitespace change then needs a new migration.

## Earlier findings
| Finding (day-09-t4-review-v2) | Status |
|---|---|
| F1 🟠 `response_status NOT NULL` blocks the `processing` claim | ✅ fixed: `:11` `response_status INT` (nullable); probe P1 returns 1 row |
| F2 🟡 `expires_at` default, formatting, final newline | ⚠️ partly: `NOt NULL` fixed (`:14`); default (`:15`), stray spaces, layout and final newline still open → **F1 below** |
| KAN-213 🔵 stronger CHECKs | ⏳ advanced |
| KAN-214 🟡 migration tests | ⏳ advanced |

## Probe results
| # | Probe | Expected | Result |
|---|---|---|---|
| — | Flyway `migrate` + `info` | V004 `Success` | ✅ `004 · create idempotency keys · Success` |
| P1 | `processing` claim, `ON CONFLICT … DO NOTHING RETURNING id` twice | 1 row, then 0 | ✅ 1 row, then 0 rows |
| P1b | Complete it: `UPDATE … SET status='completed', response_status=201, response_body=…` | allowed | ✅ `completed · 201` |
| P1c | Plain second INSERT, same user + key | `23505` | ✅ `duplicate key … "uq_idempotency_keys_user_key"` |
| P2 | `completed` without a response | rejected | ✅ `ck_idempotency_keys_status_valid` |
| P3 | `processing` with a response | rejected | ✅ `ck_idempotency_keys_status_valid` |
| P4 | User B, same key as user A | 1 row | ✅ 1 row |
| P5 | `GET` | rejected | ✅ `ck_idempotency_keys_request_method` |

Probes ran as the container superuser. The constraints behave the same for `accounts_user`, but do the Verify once yourself in your dev `accounts_db` as `accounts_user`, as the ticket says.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 5 | Full claim → complete lifecycle enforced; both bad states refused |
| Architecture & patterns | 5 | Per-service table, per-user key, one equivalence CHECK |
| Code quality | 4 | Correct; layout not yet like V001–V003 (F1) |
| Naming & structure | 5 | `<prefix>_idempotency_keys_<rule>` throughout |
| Tests | n/a | Proved by hand per plan; automated → KAN-214 |
| Security | 5 | No cross-user clash (P4) |
| Infrastructure | n/a | |
| Observability & ops | n/a | |
| Documentation & collaboration | 4 | Good header comment; formatting (F1) |
| System architecture | 4 | Unchanged |

## Findings

### F1. 🟡 `expires_at` default chosen before T6; layout and final newline (carried over from v2 F2)
**Where**: `V004__create_idempotency_keys.sql:15` (default); `:3`, `:4`, `:6`, `:7`, `:8`, `:9`, `:10`, `:11`, `:13`, `:15` (spacing); `:21` (no final newline)
**Category**: Docs

**What's wrong**
- `:15` `expires_at TIMESTAMPTZ DEFAULT now() + interval '24 hours' NOT NULL ,`: the T4 hint says no default yet, because T6 (KAN-209) decides who sets it.
- Spaces before commas (`gen_random_uuid() ,`, `NOT NULL ,`, `INT  ,`) and double spaces (`VARCHAR(255)   NOT NULL`, `CHAR(64)  NOT NULL`).
- `:3` `CREATE TABLE idempotency_keys(`: V001–V003 put `(` on its own line with aligned columns.
- The file ends in `;` with no newline (last byte `0x3b`).

**Why it matters (explained)**
This isn't a bug. It's about the migration being final once applied. Flyway stores a checksum of every applied file. If you edit V004 after it has run on any database (yours, a teammate's, CI), the next `migrate` fails validation, and the only clean fix is a new migration. So now, before the first commit, is the cheapest moment to settle the default and the layout. The T6 decision belongs in T6. If it picks a DB default, T6's ticket already says to add it to V004.

**How to fix**
```sql
CREATE TABLE idempotency_keys
(
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         UUID         NOT NULL,
    idempotency_key VARCHAR(255) NOT NULL,
    ...
    response_status INT,                    -- NULL while processing
    ...
    expires_at      TIMESTAMPTZ  NOT NULL,  -- set per T6 (KAN-209)
    ...
);
CREATE INDEX idx_idempotency_keys_expires_at ON idempotency_keys (expires_at);
```
End the file with a newline (most IDEs: *Ensure line feed at file end on save*). If you prefer to keep the default because T6 is next anyway, that's acceptable. Then write in T6 that the DB sets `expires_at`, and why (one clock, the DB's).

**Learn more**
- Flyway checksums and `validate`; why applied migrations are never edited

## Architecture review (whole application)
No change. The Account Service side of the Day 9 storage decision is now built and proven. Ledger idempotency (Oracle) and PII in `response_body` remain on **KAN-211**.

## Missing tests
Unchanged: **KAN-214** (advanced). Probes P1–P5 above are the cases to automate.

## What you have to correct
1. **F1**: before committing, remove the `expires_at` default (or keep it and record that choice in T6), tidy the spacing and layout to match V001–V003, and add a final newline.
2. Run the Verify once yourself as `accounts_user` in your dev `accounts_db` (`BEGIN; … ROLLBACK;`): the `processing` claim twice → 1 row then 0; a plain duplicate → `23505`.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-213 | first review F7 🔵 | Stronger CHECKs: hash format, status range, expiry, key format |
| KAN-214 | first review F8 🟡 | `IdempotencyKeysMigrationIT` with Testcontainers PostgreSQL |

## What you did well
- **The lifecycle is now enforced end to end** (`:11` + `:19`). Claim as `processing` (P1), complete with a response (P1b), and both impossible states are refused (P2, P3). The database, not the app, guarantees an idempotency record is never half-written.
- **Atomic claim without app locking** (`:16`). `ON CONFLICT (user_id, idempotency_key) DO NOTHING RETURNING id` gives exactly one winner (P1). It's the cheapest correct concurrency control there is.
- **You fixed the root cause each round.** You made `response_status` nullable instead of loosening the CHECK, which kept the invariant intact.
- **Clear header comment** (`:1-2`), and consistent constraint names (`:16-21`).

## Requirements checklist (KAN-207)
- [x] Table with the 12 columns and types: `:4–15`
- [x] `CONSTRAINT uq_idempotency_keys_user_key UNIQUE (user_id, idempotency_key)`: `:16`; P1, P1c, P4
- [x] `status` CHECK (`processing`/`completed`): `:18`
- [x] `(status = 'completed') = (response_status IS NOT NULL)`: `:19`; P2, P3
- [x] Index on `expires_at`: `:21`
- [ ] Naming and style of V001–V003: names ✅; layout, final newline and the hinted "no default" open (F1)
- [x] Verify: Flyway `migrate` + `info` → V004 `Success`
- [x] Verify: `ON CONFLICT` twice → 1 then 0; plain INSERT → `23505`: P1, P1c (as superuser; repeat as `accounts_user`)

**Parent DONE WHEN item owned by T4**
- [x] "UNIQUE constraint on the idempotency key: `uq_idempotency_keys_user_key` in `accounts_db`"

## Production-readiness gaps
Unchanged (KAN-211): cleanup job, stale `processing` takeover, PII in `response_body`.

## Learning plan from this review
1. **Flyway checksums**: why "fix it before the first apply" is a rule. Resource: Flyway docs, *Validate*.

## Questions to reflect on
1. A teammate applies your V004, then you reformat it. What does their next `flyway migrate` say, and what are the two ways out?
2. The app server's clock is 10 minutes slow. Which choice in T6 (app sets `expires_at` vs DB default) protects you, and why?
