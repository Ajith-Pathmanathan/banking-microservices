# Code Review: Day 9 / T4 (KAN-207): write the idempotency_keys migration
**Date**: 2026-12-06 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 1

**Scope**: `services/account-service/src/main/resources/db/migration/V004__create_idempotency_keys.sql` (untracked, no KAN-207 commits yet).
**How it was checked**: throwaway `postgres:15-alpine` container (same tag as `infrastructure/docker/compose.yml`). The repo's V001–V003 were applied, then V004 **as-is**. To see the problems hidden behind the syntax errors, I also applied a scratch copy with only the two syntax errors patched and ran 6 probe INSERTs against it. The container was removed afterwards. Your file was not changed.

## Summary
**Verdict**: 🔴 Needs rework
**Requirements**: 1/6 met · parent DONE WHEN (T4 item): not met · **Findings**: fix now 🔴 0 · 🟠 4 · 🟡 2 · advanced 🟡 1 · 🔵 1

The column list is close to the spec, and you clearly understood the main ideas: a composite key per user, a `processing`/`completed` CHECK in the `(a) = (b IS NOT NULL)` style, and an index for the cleanup job. But the migration **does not apply**: there are two syntax errors (F1). Once those are patched, the constraints still **reject every valid row and accept only an invalid one** (F2, F3). And a leftover global `UNIQUE` on `idempotency_key` breaks the per-user scope decided in T2 (F4). The lesson from this review: **a migration isn't written until you've run it.** Run the plan's Verify step (Flyway `migrate` + the `ON CONFLICT` probes) before you call a schema task done, because the database finds these mistakes in seconds.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 2 | Right shape, but no valid idempotency record can be stored; cross-user key clash (F2–F4) |
| Architecture & patterns | 3 | Per-service table in `accounts_db`, as ADR-002/T3 require; composite key present |
| Code quality | 1 | Doesn't parse; CHECK on the wrong column; typo in a status value |
| Naming & structure | 2 | Constraint/index names don't follow V001–V003 or the names the plan uses (F5) |
| Tests | n/a | Plan proves it by hand in Verify; automated tests → KAN-214 |
| Security | 3 | Global UNIQUE lets one user block or probe another user's key (F4) |
| Infrastructure | n/a | |
| Observability & ops | n/a | |
| Documentation & collaboration | 2 | Hinted SQL comment missing; formatting differs from earlier migrations (F6) |
| System architecture | 4 | Fits the Day 9 storage decision; Ledger side deferred (KAN-211) |

## Findings
Severity: 🔴 Critical (money loss, data corruption, security breach, compliance breach) ·
🟠 Major (production incident likely, rule/ADR violation, missing tests on money paths) ·
🟡 Minor (maintainability, naming, docs) · 🔵 Suggestion (polish, alternatives).

### F1. 🟠 The migration doesn't parse: two syntax errors
**Where**: `V004__create_idempotency_keys.sql:2`, `:7`
**Category**: Code quality

**What's wrong**
```sql
id UUID PRIMARY KEY DEFAULT ,                    -- :2  DEFAULT with no value
request_hash CHAR(64) (SHA-256 hex) NOT NULL,    -- :7  the ticket's description pasted as SQL
```
Applied as-is on Postgres 15:
```
ERROR:  syntax error at or near ","
LINE 2:     id UUID PRIMARY KEY DEFAULT ,
```
With line 2 patched, it stops at line 7: `syntax error at or near "("`.

**Why it matters (explained)**
Flyway runs migrations in version order and stops at the first one that fails. A broken V004 means `accounts_db` can never get V005 or anything after it. In a team, the next developer who pulls `develop` and starts the service gets a failed startup. In a pipeline, the release is blocked. On PostgreSQL the failed DDL is rolled back (DDL is transactional there), so nothing half-applied is left behind. Oracle, which the Ledger uses, has no transactional DDL, so a half-applied migration there needs manual repair. That's another reason to run every migration locally before committing.

The `(SHA-256 hex)` text is a note for humans. Notes belong in a SQL comment: `-- SHA-256 of method + path + body, lowercase hex`.

**How to fix**
```sql
id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),   -- same as V001/V002
request_hash CHAR(64) NOT NULL,                            -- SHA-256 hex of method + path + body
```

**Learn more**
- Flyway: how a failed migration blocks later ones; `flyway repair`
- PostgreSQL transactional DDL vs Oracle implicit commit

### F2. 🟠 The status rules are inverted: no valid row can be stored
**Where**: `V004__create_idempotency_keys.sql:9`, `:16`, `:17`
**Category**: Banking correctness

**What's wrong**
Three mistakes that together make the lifecycle impossible:
```sql
response_status INT NOT NULL ,                                                  -- :9
CONSTRAINT ck_status CHECK ( status in ('completed','precessing') ),            -- :16 typo
CONSTRAINT ck_status_valid CHECK ( (status ='precessing') = (response_status IS NOT NULL ) )  -- :17
```
- `'precessing'` is a typo, so `'processing'`, the value T5 and the docs use, is rejected.
- `:17` says "**processing** ⇔ has a response". The spec says the opposite: "**completed** ⇔ has a response".
- `NOT NULL` on `response_status` contradicts the CHECK anyway: a `processing` row has no response yet.

Probes on the syntax-patched copy:

| Row | Expected | Actual |
|---|---|---|
| `processing`, no response (the claim) | ✅ accepted | ❌ `null value in column "response_status"` |
| `completed`, response 201 | ✅ accepted | ❌ `violates check constraint "ck_status_valid"` (after passing F3's check) |
| `precessing`, response 201 | ❌ rejected | ✅ **accepted**: the only shape the table takes |

**Why it matters (explained)**
The idempotency flow (Day 9 Part 1, T5) is: **claim** the key with a `processing` row in the same transaction as the business change → run → **complete** it with the response. The first step is a plain INSERT with no response. If the database refuses it, every mutation endpoint fails with a 500. Customers can't open accounts or move money until someone ships a new migration. Worse, the one row the table does accept is meaningless: a "still processing" request that already has a response. Code written to fit that would be wrong.

This is why the spec asks for the `(status = 'completed') = (response_status IS NOT NULL)` form. It is an *equivalence*, so it rejects both bad states (completed without a response, processing with one) in one constraint. It's the same pattern as `ck_accounts_closed_consistency` in V001.

**How to fix**
```sql
status          VARCHAR(20) NOT NULL,      -- 'processing' is exactly 10 chars; 20 like accounts.status
response_status INT,                       -- NULL while processing
...
CONSTRAINT ck_idempotency_keys_status
    CHECK (status IN ('processing', 'completed')),
CONSTRAINT ck_idempotency_keys_completed_consistency
    CHECK ((status = 'completed') = (response_status IS NOT NULL))
```

**Learn more**
- State-consistency CHECKs (`(a) = (b IS NOT NULL)`), as in V001 `ck_accounts_closed_consistency`
- Idempotency record lifecycle: Stripe's idempotency design; IETF `Idempotency-Key` draft

### F3. 🟠 `ck_request_method` checks the wrong column and misses PATCH
**Where**: `V004__create_idempotency_keys.sql:5`, `:15`
**Category**: Banking correctness

**What's wrong**
```sql
request_method CHAR(5) NOT NULL ,                                             -- :5
CONSTRAINT ck_request_method CHECK ( request_hash in ('PUT', 'POST', 'DELETE')),  -- :15
```
- The CHECK tests `request_hash`, not `request_method`. A real SHA-256 hash is never `'POST'`, so every honest row fails. (Probe: a `completed` row with a 64-hex hash → `violates check constraint "ck_request_method"`.) And `request_method` itself isn't checked at all.
- `PATCH` is missing. The Day 9 decision says the key is required on **POST, PUT, PATCH and DELETE**.
- `CHAR(5)` pads `'PUT'` to `'PUT  '`. Postgres hides that in comparisons, but JDBC/Hibernate read the padded value back. The project uses `VARCHAR` for codes (`accounts.status`, `account_holders.role`); `CHAR(n)` only for truly fixed-width values like currency and the 64-char hash.

**Why it matters (explained)**
A CHECK on the wrong column is worse than no CHECK. It gives false confidence ("methods are validated") while blocking real data. And a PATCH endpoint (e.g. updating account details) could never be made idempotent, so its retries would apply twice.

**How to fix**
```sql
request_method VARCHAR(10) NOT NULL,
...
CONSTRAINT ck_idempotency_keys_request_method
    CHECK (request_method IN ('POST', 'PUT', 'PATCH', 'DELETE'))
```

**Learn more**
- RFC 9110 §9.2.2: which methods are idempotent by definition (and why POST/PATCH still need keys)
- PostgreSQL `char(n)` vs `varchar(n)`: the docs recommend avoiding `char(n)`

### F4. 🟠 Global `UNIQUE` on `idempotency_key` breaks the per-user scope
**Where**: `V004__create_idempotency_keys.sql:4`
**Category**: Banking correctness / Security

**What's wrong**
```sql
idempotency_key VARCHAR(255) UNIQUE  NOT NULL,
```
This adds a second, **global** unique constraint (`idempotency_keys_idempotency_key_key`) next to your correct composite one on `:14`. Probe: user A stores key `k4`. Then user B claims `k4` with exactly the plan's statement:
```sql
INSERT ... ON CONFLICT (user_id, idempotency_key) DO NOTHING RETURNING id;
ERROR:  duplicate key value violates unique constraint "idempotency_keys_idempotency_key_key"
```
`ON CONFLICT (user_id, idempotency_key)` only absorbs conflicts on *that* constraint, so the global one raises `23505` instead of returning 0 rows.

**Why it matters (explained)**
T2 decided "a key is unique per `(user_id, key)` … so user A can never replay or block user B's request", and the Day 9 Pitfalls name this exact mistake. With a global unique:
- **Denial of service**: anyone who learns or guesses another customer's key (keys show up in logs, proxies and support screenshots) can send it first, and the victim's payment fails.
- **Information leak**: a 409 vs 201 tells an attacker whether some key already exists.
- **Bugs**: two honest clients using a weak key generator collide with each other.

**How to fix**
Delete `UNIQUE` from `:4`. Keep only the composite constraint, renamed as in F5:
```sql
idempotency_key VARCHAR(255) NOT NULL,
...
CONSTRAINT uq_idempotency_keys_user_key UNIQUE (user_id, idempotency_key)
```
That index starts with `user_id`, so it also serves lookups by user. No extra index is needed.

**Learn more**
- Multi-tenant uniqueness: scope every natural key by its owner
- PostgreSQL `ON CONFLICT` conflict targets (it only handles the constraint you name)

### F5. 🟡 Constraint and index names don't follow the convention or the plan
**Where**: `V004__create_idempotency_keys.sql:14–19`
**Category**: Naming

**What's wrong**
| Yours | Expected | Why |
|---|---|---|
| `uq_idempotency_key_user_id` | `uq_idempotency_keys_user_key` | Required by T4 and by the Day 9 DONE WHEN |
| `idx_expires_at` | `idx_idempotency_keys_expires_at` | T6's Verify looks for this name in `EXPLAIN` |
| `ck_request_method`, `ck_status`, `ck_status_valid` | `ck_idempotency_keys_<rule>` | V001–V003 use `ck_<table>_<rule>` |

**Why it matters (explained)**
Constraint names show up in error messages, logs and the app's exception mapping. A name like `ck_status` exists in several tables, so on-call can't tell which table rejected the row. Index and constraint names must also be unique per schema in PostgreSQL. A bare `idx_expires_at` collides as soon as a second table gets an `expires_at` index (e.g. holds).

**How to fix**
Use the names in the table, and the F2/F3 names (`ck_idempotency_keys_status`, `ck_idempotency_keys_completed_consistency`, `ck_idempotency_keys_request_method`).

**Learn more**
- `CLAUDE.md` / review checklist D: `pk_/fk_/uk_/idx_/ck_` naming

### F6. 🟡 Hinted comment missing, `expires_at` default chosen early, style differs from V001–V003
**Where**: `V004__create_idempotency_keys.sql:1`, `:13`, whole file
**Category**: Docs

**What's wrong**
- The hint asks for a one-line SQL comment saying why there's no `version`/`deleted_at`/soft delete. It's missing.
- `:13` `DEFAULT now() + interval '24 hours'`: the hint says to leave `expires_at` without a default, because T6 decides who sets it (the app or the DB).
- Formatting: `NOt NULL` (`:12`), stray spaces before commas, `CREATE TABLE idempotency_keys(` without the newline/aligned columns V001–V003 use, and no newline at the end of the file.

**Why it matters (explained)**
The comment heads off a reviewer or auditor asking "why can rows in this table be deleted, when CLAUDE.md says financial records are never hard-deleted?" Answer it once in the file. Choosing the default now means T6's decision is already made for you. If T6 picks "app sets it", you'd have to remove it. That's easy before V004 is applied anywhere, and needs a new migration after.

**How to fix**
```sql
-- Request bookkeeping, not a financial record: rows expire and are deleted by a cleanup job,
-- so no version, deleted_at or soft delete. The permanent duplicate guard is the business-level key.
CREATE TABLE idempotency_keys
(
    ...
    expires_at TIMESTAMPTZ NOT NULL,        -- set per T6
```
Align the columns like V001 and end the file with a newline.

**Learn more**
- `docs/patterns/idempotency.md` → Decisions (Day 9) → Storage

### F7. 🔵 Advanced (KAN-213): stronger CHECK constraints
**Where**: `V004__create_idempotency_keys.sql:4`, `:7`, `:9`, `:13`
**Category**: Banking correctness

**What's wrong**
The table doesn't check the hash format (`^[0-9a-f]{64}$`), the HTTP status range (100–599), `expires_at > created_at`, or the key format decided in T2 (`[A-Za-z0-9_-]{1,255}`).

**Why it matters (explained)**
If a filter bug stores the raw body instead of its hash, every retry is rejected as a "different request". A row that expires before it's created protects nothing, so the retry executes twice. Defence in depth means the DB refuses impossible rows, not only the app.

**How to fix**
Add the four CHECKs in a later migration, with one passing and one failing INSERT each. Details in KAN-213.

**Learn more**
- PostgreSQL CHECK constraints with POSIX regex

### F8. 🟡 Advanced (KAN-214): automated migration tests
**Where**: `V004__create_idempotency_keys.sql`
**Category**: Tests

**What's wrong**
The rules are proved only by hand in psql. This review is the proof that it matters: the typo and the inverted CHECK would have been caught by the first test run.

**How to fix**
See *Missing tests* below. Details in KAN-214.

**Learn more**
- Testcontainers PostgreSQL module; `docs/testing/testing-strategy.md`

## Architecture review (whole application)
The table fits the Day 9 design. It's an `idempotency_keys` table in the Account Service's own `accounts_db` (ADR-002), written in the same transaction as the business change, with Redis deferred to a cache (T3, ADR-004 amendment). The second layer, Ledger's permanent `uq_journal_entries_idempotency_key`, already exists from Day 8. No new system-level problems came out of this sub-task.

Known, already tracked:
- `docs/patterns/idempotency.md` → "Database-Level Idempotency (Ledger)" still shows a PostgreSQL `plpgsql` function, but the Ledger is Oracle + Spring JDBC (ADR-010). T1 lists it. Ledger idempotency is on the Deferred list (**KAN-211**: "Idempotency in the Ledger (Oracle, Spring JDBC) …").
- `response_body JSONB` will hold customer data (names, account numbers) for 24 h. Redaction/encryption and GDPR retention are on **KAN-211** ("PII in stored response bodies").

| Issue | Files/docs to change | Ticket | Priority |
|---|---|---|---|
| Ledger example is PostgreSQL, Ledger is Oracle | `docs/patterns/idempotency.md` | KAN-211 | advanced, before Ledger posting (Day 28) |
| PII in `response_body` | V004 / filter design | KAN-211 | advanced, before go-live |

## Missing tests
Advanced: **KAN-214** (the plan proves T4 by hand; not part of "What you have to correct").

| Test class | Test case | Scenario | Why |
|---|---|---|---|
| `IdempotencyKeysMigrationIT` | `migrate_whenEmptyDatabase_thenV001ToV004ApplyAndValidate` | Flyway on a fresh Postgres 15 | Catches F1-type errors |
| | `claim_whenSameUserAndKeyTwice_thenSecondReturnsNoRow` | `ON CONFLICT … DO NOTHING RETURNING id` twice | Core claim semantics |
| | `claim_whenDifferentUsersSameKey_thenBothSucceed` | user A and B, same key | Catches F4 |
| | `insert_whenSameUserAndKeyWithoutOnConflict_thenUniqueViolation23505` | plain second INSERT | Plan's Verify |
| | `insert_whenProcessingWithResponseStatus_thenRejected` / `…CompletedWithoutResponseStatus…` | both bad states | Catches F2 |
| | `insert_whenUnknownStatusOrMethod_thenRejected` | `'precessing'`, `'GET'` | Catches F2/F3 |

The concurrency test (10 parallel claims → one winner) is already on KAN-211.

## What you have to correct
1. **F1**: fix the two syntax errors: `DEFAULT gen_random_uuid()` on `id` (`:2`); remove `(SHA-256 hex)` from `request_hash` (`:7`) and make it a comment.
2. **F2**: `status IN ('processing', 'completed')` (fix the typo); make `response_status` nullable; the consistency CHECK must be `(status = 'completed') = (response_status IS NOT NULL)`.
3. **F3**: point the method CHECK at `request_method`, add `PATCH`, use `VARCHAR(10)` instead of `CHAR(5)`.
4. **F4**: remove the inline `UNIQUE` on `idempotency_key` (`:4`); keep only the composite constraint.
5. **F5**: rename to `uq_idempotency_keys_user_key`, `idx_idempotency_keys_expires_at`, and `ck_idempotency_keys_<rule>` for the CHECKs.
6. **F6**: add the one-line "bookkeeping, not financial records" comment; drop the `expires_at` default until T6 decides; format like V001–V003 with a final newline.
7. Then run the plan's **Verify**: Flyway `migrate` + `info` against `accounts_db` (V004 = `Success`), and as `accounts_user` inside `BEGIN; … ROLLBACK;` the `ON CONFLICT` INSERT twice (1 row, then 0 rows) and a plain second INSERT (`23505`).

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-213 | F7 🔵 | Stronger CHECKs: hash hex format, HTTP status range, expiry after creation, key format |
| KAN-214 | F8 🟡 | `IdempotencyKeysMigrationIT` with Testcontainers PostgreSQL |

## What you did well
- **The composite key is there** (`:14`, `UNIQUE (user_id, idempotency_key)`). That's the heart of T2's scope decision. Once the global one on `:4` is gone (F4), this single constraint does the atomic "claim" for you, with no application locking.
- **The consistency-CHECK pattern** (`:17`): you reused the `(a) = (b IS NOT NULL)` equivalence from `ck_accounts_closed_consistency`. One constraint that rejects both inconsistent states is exactly the right tool. Only the direction and the typo are wrong.
- **Right types for the hard parts**: `UUID` ids, `VARCHAR(255)` for the key (matches the T2 decision), `CHAR(64)` for a fixed-length SHA-256 hex, `JSONB` for the stored response, `TIMESTAMPTZ` for every time column. All of them are correct choices for Postgres.
- **The cleanup index exists** (`:19`). You're thinking ahead to how expired rows get deleted without a full table scan.
- **No `version`/`deleted_at`**: you correctly didn't copy the financial-record columns from V001 into a bookkeeping table.

## Requirements checklist (KAN-207)
- [ ] Table with all 12 columns and types: columns all present, but `id` default broken (F1), `request_hash` doesn't parse (F1), `response_status` wrongly `NOT NULL` (F2)
- [ ] `CONSTRAINT uq_idempotency_keys_user_key UNIQUE (user_id, idempotency_key)`: composite present at `:14` but named `uq_idempotency_key_user_id` (F5), and undermined by the global UNIQUE on `:4` (F4)
- [ ] `status` CHECK (`processing`/`completed`): `'precessing'` typo (F2)
- [ ] `(status = 'completed') = (response_status IS NOT NULL)`: inverted (F2)
- [x] Index on `expires_at`: present at `:19` (name: F5)
- [ ] Naming and style of V001–V003: see F5, F6
- [ ] Verify: Flyway `migrate` + `info` → V004 `Success`: **fails**, syntax error at `:2`
- [ ] Verify: `ON CONFLICT` twice → 1 row then 0; plain INSERT → `23505`: can't run, the table can't be created

**Parent DONE WHEN item owned by T4**
- [ ] "UNIQUE constraint on the idempotency key: `uq_idempotency_keys_user_key` in `accounts_db`": not met (V004 doesn't apply; wrong name)

**Not T4's job**: the `expires_at` mechanism (T6, KAN-209); conflict/lifecycle rules and status codes (T5, KAN-208); the commit (T7, KAN-210).

## Production-readiness gaps
- Cleanup job with batched deletes and metrics (KAN-211)
- Stale `processing` takeover after N seconds of `locked_at` (decided in T5, built later, KAN-211)
- PII in `response_body` (KAN-211)

## Learning plan from this review
1. **Run before you review**: apply every migration to a throwaway container before calling it done. Resource: Flyway "Migrate" and "Info" docs.
2. **PostgreSQL `INSERT … ON CONFLICT`**: how the conflict target picks one constraint, and why a second UNIQUE breaks `DO NOTHING`. Resource: PostgreSQL 15 docs, *INSERT → ON CONFLICT Clause*.
3. **State-consistency CHECKs**: encode "X ⇔ Y" in one constraint. Resource: PostgreSQL docs, *Check Constraints*.
4. **Idempotency record lifecycle**: processing → completed, why 5xx isn't stored. Resource: Stripe engineering blog, "Designing robust and predictable APIs with idempotency".

## Questions to reflect on
1. Two requests with the same user and key arrive 5 ms apart. With your fixed table, which statement decides the winner, and what does the loser see?
2. User A and user B both send key `abc`. With the `:4` UNIQUE still in place, what HTTP response does B get, and what could an attacker learn from it?
3. Why must `response_status` be NULL while `processing`? What would a replay return if it weren't?
4. If T6 decides the app sets `expires_at`, what goes wrong when the app server's clock is 10 minutes off? Would a DB default avoid that?
5. Why is it fine to hard-delete these rows when CLAUDE.md forbids hard deletes of financial records?
