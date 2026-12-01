# Code Review: Day 8 / T2 (KAN-189): `journal_entries` and `journal_lines`
**Date**: 2026-12-02 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 1 (+ V001 as context)

**Scope**: `services/ledger-service/src/main/resources/db/migration/V002__create_journal.sql` (untracked; no commits under KAN-189).
**How it was checked**: a throwaway `gvenzl/oracle-free:23.26.4-slim` container set up with the committed T0 init script, on a throwaway Docker network.
1. **Flyway 13.13.0** `migrate` with your committed V001 + your V002 **as-is**, exactly the T5 command.
2. Each table statement in SQL\*Plus, fixing one error at a time to reveal the next. Oracle stops at the first error per statement, so one run only shows one problem.
3. INSERT probes against your tables after only the minimal syntax fixes, to test their behaviour rather than their syntax.
4. Flyway again with a **corrected copy**, to confirm that the fix list below is complete and that the indexes and foreign keys work.

The container and network were removed afterwards. Your file was not changed.

## Summary
**Verdict**: 🔴 Needs rework. The migration does not apply.
**Requirements**: 0/4 met (2 partly) · **Findings**: fix now 🔴 1 · 🟠 3 · 🟡 2 · advanced 🟡 1

The design is right: two tables, lines pointing at their entry and at a ledger account, a positive amount plus a `direction` column, both foreign keys, and a unique idempotency key. The SQL isn't finished, though. Flyway stops at line 1 with `ORA-03076`, and behind that are **five more errors** (two trailing commas, `NUMER`, `jornal_entries`, `DEFAULT` after `NOT NULL`). The most important finding isn't a syntax error. `amount` has no `NOT NULL`, and a line **without an amount** was accepted, because a CHECK treats NULL as "not false". The main lesson: **run your migration before you call it done.** One `flyway migrate` would have shown the first error in seconds.

## Earlier findings
None about this file. T1's review (`day-08-t1-review.md`) covers V001, which applied cleanly again here.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 2 | Right model; NULL amount allowed (F1); idempotency key type can't hold a real key (F3) |
| Architecture & patterns | 4 | Entry/line split, FKs, `direction` + positive amount |
| Code quality | 1 | Doesn't apply: 6 syntax errors (F2) |
| Naming & structure | 3 | Good names for CHECKs/FKs; PK/UNIQUE unnamed → `SYS_C…` (F6) |
| Tests | n/a | Proved manually; automated migration tests in KAN-194 |
| Security | n/a | Grants are T4 |
| Infrastructure | n/a | |
| Observability & ops | 3 | Unnamed constraints give useless error messages (F6) |
| Documentation & collaboration | 3 | No comments on the money rules |
| System architecture | 4 | Line/account currency gap for later (A1) |

## Findings
Severity: 🔴 Critical · 🟠 Major · 🟡 Minor · 🔵 Suggestion.

### F1. 🔴 `amount` can be NULL, so a journal line without an amount is accepted
**Where**: `V002__create_journal.sql:14`
**Category**: Banking correctness

**What's wrong**
```sql
amount NUMER(19,4),                                   -- no NOT NULL
CONSTRAINT ck_journal_lines_amount CHECK ( amount>0 ),
```
After fixing only the typo, this INSERT **succeeded**:
```sql
INSERT INTO journal_lines (id, journal_entry_id, ledger_account_id, direction, currency) VALUES (..., 'debit', 'USD');
-- 1 row created.   →   lines with NULL amount: 1
```

**Why it matters (explained)**
SQL uses *three-valued logic*: `NULL > 0` is neither true nor false but `UNKNOWN`, and a CHECK constraint only rejects rows where the condition is **FALSE**. So `CHECK (amount > 0)` lets NULL straight through. You need `NOT NULL` to forbid the missing value and the CHECK to forbid the wrong value.

In a ledger this is data corruption of the book of record. A line with no amount is a posting to an account that moves an unknown amount of money. It also defeats T3: `SUM()` **ignores NULLs**, so an entry with "debit 100, credit 100, debit NULL" sums to 0 and passes the balance check. The ledger then holds a row that no auditor can explain, and that a balance recalculation either ignores or chokes on.

**How to fix**
```sql
amount  NUMBER(19,4)  NOT NULL,
```
Keep the CHECK. Check every other money or key column in both tables for the same thing. The others are fine: `journal_entry_id`, `ledger_account_id`, `direction` and `currency` are all `NOT NULL`.

**Learn more**
- PostgreSQL/Oracle docs: "NULL and three-valued logic", how CHECK treats UNKNOWN
- Oracle SQL Reference: `SUM` and other aggregates ignore NULLs

### F2. 🟠 The migration doesn't apply: six syntax errors
**Where**: `:6`, `:6-8`, `:14`, `:19`, `:20-22`
**Category**: Code quality

**What's wrong**, in the order Oracle reports them:
| # | Line | Problem | Oracle says |
|---|---|---|---|
| 1 | `:6` | `NOT NULL DEFAULT SYSTIMESTAMP`: in Oracle, `DEFAULT` must come **before** constraints | `ORA-03076: unexpected item DEFAULT` (this is where Flyway stops) |
| 2 | `:6` | trailing comma before `)` | `ORA-00931: missing identifier` / `ORA-03078: unexpected right parenthesis after ,` |
| 3 | `:14` | `NUMER(19,4)` | `ORA-03060: Data type NUMER is invalid` |
| 4 | `:20` | trailing comma before `)` | `ORA-03078` |
| 5 | `:19` | `REFERENCES jornal_entries` | `ORA-00942: table or view "PUBLIC"."JORNAL_ENTRIES" does not exist` |
| 6 | `:22` | no `;` after the last `)`, and no newline at end of file | (Flyway can cope with a final statement without `;`, but every other statement in the project ends with one) |

**Why it matters (explained)**
The plan's Verify step for T2 was a query against the created tables, which implies running the migration first. On Oracle there's an extra reason to test before merging: **DDL auto-commits**, so a migration that fails halfway leaves the statements before the failure applied, and Flyway marks the version as failed. You then have to drop what was created by hand and run `flyway repair` before you can try again. In a shared environment that's a broken deployment for the whole team.

**How to fix**
Fix all six, then run it locally: a `docker run --rm … flyway/flyway:13.13.0 migrate` against a scratch database, or against your dev DB if you're ready for T5. Use V001 as your template; it already has the right order (`DEFAULT … NOT NULL`) and layout.

**Learn more**
- Oracle SQL Reference: `CREATE TABLE` column definition order (`datatype [DEFAULT expr] [inline_constraint…]`)
- Flyway docs: failed migrations on databases without transactional DDL, `flyway repair`

### F3. 🟠 `idempotency_key RAW(16)` can't hold a real idempotency key
**Where**: `:3`
**Category**: Banking correctness / Architecture

**What's wrong**
`RAW(16)` is 16 bytes of binary, which only fits a UUID in binary form. Inserting a key the way it arrives from a client failed:
```
INSERT INTO journal_entries (..., idempotency_key, ...) VALUES (..., 'tx-abc-123', ...)
ORA-01465: invalid hex number
```

**Why it matters (explained)**
The idempotency key is the client's or calling service's **string** from the `X-Idempotency-Key` header (`docs/patterns/idempotency.md`). It can be a UUID in text form, or a composite like `transfer:<id>:debit`, up to 255 characters. Its whole job is to make the same request, sent twice, produce one entry. If the column can't store the key as received, the Ledger code has to convert it. One service hashes, another parses a UUID, and soon the same request maps to two different keys: a **double posting**, which is exactly what the column exists to prevent. The plan and `docs/services/ledger/overview.md` both use `VARCHAR2(255)`.

**How to fix**
```sql
idempotency_key  VARCHAR2(255)  NOT NULL,
...
CONSTRAINT uq_journal_entries_idempotency_key UNIQUE (idempotency_key)
```

**Learn more**
- `docs/patterns/idempotency.md`; Stripe API docs "Idempotent requests" (keys are strings up to 255 chars)

### F4. 🟠 No indexes for balance calculations (requirement)
**Where**: missing after `:22`
**Category**: Code quality (performance)

**What's wrong**
The only indexes on your tables are the ones Oracle creates for the PK and UNIQUE constraints. The plan asks for `journal_lines(journal_entry_id)` and `journal_lines(ledger_account_id, created_at)`.

**Why it matters (explained)**
Unlike PostgreSQL and MySQL, **Oracle does not index foreign keys automatically**. That causes two problems:
1. **Locking.** When a parent row (`journal_entries`, `ledger_accounts`) is updated on its key or deleted, Oracle must check for child rows. Without an index on the FK column it takes a **table-level lock on `journal_lines`**, which blocks every concurrent posting. That's a classic Oracle production incident.
2. **Speed.** "Lines of entry E1" (T3's balance check runs this for every insert) and "statement for account A between two dates" both become full scans of the largest table in the bank.

**How to fix**
```sql
CREATE INDEX idx_journal_lines_entry   ON journal_lines (journal_entry_id);
CREATE INDEX idx_journal_lines_account ON journal_lines (ledger_account_id, created_at);
```
Verified in the corrected copy: both indexes exist and Flyway reports `Successfully applied 2 migrations`. You'll see the second index listed with columns `LEDGER_ACCOUNT_ID` and `SYS_NC00008$`. That isn't an error: Oracle indexes a `TIMESTAMP WITH TIME ZONE` column through a hidden expression (`SYS_EXTRACT_UTC(created_at)`), so it sorts by the real instant whatever the time zone.

**Learn more**
- Oracle docs: "Indexes and Foreign Keys" / unindexed foreign keys and table locks
- Oracle docs: function-based indexes on `TIMESTAMP WITH TIME ZONE`

### F5. 🟡 No `DEFAULT SYS_GUID()` on the ids
**Where**: `:2`, `:10`
**Category**: Code quality

Proved: `INSERT INTO journal_entries (idempotency_key, entry_type) …` → `ORA-01400: cannot insert NULL into ("LEDGER"."JOURNAL_ENTRIES"."ID")`. V001 and the ledger overview give every `RAW(16)` id `DEFAULT SYS_GUID()`. Without it, every insert in T3 and T5 (and every seed script) must generate ids itself. When you write the two lines of an entry in one `INSERT ALL`, that's error-prone. Add `DEFAULT SYS_GUID()` to both ids, to match V001.

### F6. 🟡 Unnamed PK/UNIQUE constraints; layout differs from V001
**Where**: `:2`, `:3`, `:10` (inline `PRIMARY KEY`, `UNIQUE`); `:15-16` (`NOT NULL ,`); FK names `:19-20`
**Category**: Naming / Docs

Proved: the PK and UNIQUE constraints became `SYS_C008955`, `SYS_C008956` and `SYS_C008964`. A duplicate idempotency key will then fail with `ORA-00001: unique constraint (LEDGER.SYS_C008956) violated`. The Ledger code has to recognise *that* error to return the cached response (the idempotency pattern), and `SYS_C008956` is a different name in every database. Declare them out of line with names, as in V001: `pk_journal_entries`, `uq_journal_entries_idempotency_key`, `pk_journal_lines`. Also write `REFERENCES journal_entries (id)` with the column, align the columns like V001, and add one comment explaining the `amount > 0` + `direction` rule.

## Architecture review (whole application)
The model is the standard one: an entry groups the lines of one business event, and each line hits exactly one ledger account on one side. Both foreign keys work. In the corrected copy, an orphan line was rejected with `ORA-02291 … FK_JOURNAL_LINES_LEDGER_ACCOUNT`. `journal_entries` has no link to the Account Service, and that's correct: the Ledger only knows ledger accounts.

Two gaps, already covered by planned work:
- **An entry with zero lines** can exist. T3's trigger fires on *line* inserts, so it never sees an entry that got no lines. The commit-time check (the materialized view on the KAN-194 deferred list) is what closes that gap.
- **Immutability** of lines is T4 (grants).

### A1. 🟡 Advanced (KAN-198): a line's currency can differ from its account's currency
**Where**: `:15`
Nothing ties `journal_lines.currency` to the currency of the ledger account it posts to. And T3 will sum amounts per entry regardless of currency, so "debit 100 USD, credit 100 EUR" would balance. Fix with a composite foreign key `(ledger_account_id, currency) → ledger_accounts (id, currency)`, and later balance per `(entry, currency)`.

| Issue | Files/docs to change | Ticket | Priority |
|---|---|---|---|
| Line currency ≠ account currency | new migration (composite FK), T3 trigger | KAN-198 | advanced, before Day 26 |
| Entry with no lines | commit-time check | KAN-194 (deferred) | advanced |
| Currency format | new migration | KAN-196 (exists) | advanced |

## Missing tests
Automated migration tests are on the deferred list (KAN-194). No new ticket.

## What you have to correct
1. **F1**: `amount NUMBER(19,4) NOT NULL` (keep the CHECK).
2. **F2**: fix the six syntax errors (DEFAULT before NOT NULL, two trailing commas, `NUMBER`, `journal_entries`, final `;` and newline), then **run** the migration.
3. **F3**: `idempotency_key VARCHAR2(255) NOT NULL` with a named UNIQUE constraint.
4. **F4**: add `idx_journal_lines_entry (journal_entry_id)` and `idx_journal_lines_account (ledger_account_id, created_at)`.
5. **F5**: `DEFAULT SYS_GUID()` on both `id` columns.
6. **F6**: named `pk_`/`uq_` constraints, `REFERENCES … (id)`, V001-style layout.

The file hasn't been applied to your dev DB yet, so you can still edit it freely.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-198 | A1 | Journal line currency must match its ledger account |

## What you did well
- **`direction` + positive amount** (`:13`, `:17-18`) instead of signed amounts. Both CHECKs are named and proved. This is how most ledgers model it: "debit 100" can only be written one way, and a negative amount can't secretly flip the side.
- **Both foreign keys declared and named** (`:19-20`). With the typo fixed, an orphan line is rejected (`ORA-02291`), which is half of DONE WHEN #1 ("a line cannot exist without its entry").
- **Idempotency built into the entry** (`:3`, unique). The type needs fixing, but you put the duplicate-protection where it belongs: on the row that represents the money movement, in the same transaction.
- **`currency` on every line** (`:15`). The amount never travels without its unit, which is a CLAUDE.md money rule.

## Requirements checklist (KAN-189)
- [~] `journal_entries`: id, `idempotency_key` unique NOT NULL, `entry_type`, `description`, `created_at`: all columns present, but the key's type is wrong (F3), there's no id default (F5), and the statement doesn't apply (F2)
- [~] `journal_lines`: id, `journal_entry_id` → FK, `ledger_account_id` → FK, `direction`, `amount NUMBER(19,4)` CHECK > 0, `currency`, `created_at`: all present, but `amount` is nullable (F1), `NUMER`/`jornal` typos (F2)
- [ ] Indexes `journal_lines(journal_entry_id)` and `journal_lines(ledger_account_id, created_at)`: missing (F4)
- [ ] **Verify** (`user_ind_columns` on `JOURNAL_LINES`): can't run, because the tables are never created (F2)

Parent DONE WHEN item owned by T2: "`journal_entries` and `journal_lines` exist; a line cannot exist without its entry". **Not met yet**: the tables don't get created. With the fixes, the FK enforces it (proved in the corrected copy).

## Production-readiness gaps
- Entries without lines; line/account currency (KAN-194, KAN-198).
- `entry_type` is free text. Real ledgers restrict it (CHECK or reference table) so reporting can rely on it.
- Partitioning `journal_lines` by date once volumes grow (hundreds of millions of rows is normal for a bank).

## Learning plan from this review
1. **NULL semantics in constraints and aggregates**: the root of F1. Oracle SQL Reference, "Nulls" and "Aggregate Functions".
2. **Oracle `CREATE TABLE` grammar**: column definition order, out-of-line constraints. Oracle SQL Language Reference.
3. **Unindexed foreign keys in Oracle**: why they lock the child table. Oracle Concepts Guide, "Indexes and Foreign Keys".
4. **Idempotency keys in payment APIs**. Stripe's "Designing robust and predictable APIs with idempotency" blog post.

## Questions to reflect on
1. An entry has lines "debit 100", "credit 100" and "debit NULL". What does `SUM(CASE direction WHEN 'debit' THEN amount ELSE -amount END)` return, and why is that dangerous?
2. The same transfer request arrives twice within 5 ms. Which constraint makes the second one fail, and what should the Ledger code do when it sees that error?
3. Why does Oracle need an index on `journal_lines(journal_entry_id)` even if you never query lines by entry?
4. If V002 had failed halfway *after* creating `journal_entries`, what would you have to do before running `flyway migrate` again?
