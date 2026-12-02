# Code Review: Day 8 / T2 (KAN-189): `journal_entries` and `journal_lines`, re-review
**Date**: 2026-12-02 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 1 · **Previous review**: [`day-08-t2-review.md`](day-08-t2-review.md)

**Scope**: `services/ledger-service/src/main/resources/db/migration/V002__create_journal.sql` (untracked).
**How it was checked**: on a throwaway `gvenzl/oracle-free:23.26.4-slim` with the committed T0 init script, **Flyway 13.13.0** applied committed V001 plus your V002 **as-is**. I then reset the schema and applied a copy with **only the two remaining hard errors fixed** (lines 9 and 18), and ran constraint, index and INSERT probes against it. The container was removed afterwards, and your file was not changed.

## Summary
**Verdict**: 🟡 Ready after fixes. Two small syntax errors and the constraint names are left.
**Requirements**: 3/4 met, 1 not met (it applies only after the 2-line fix) · **Findings**: fix now 🔴 0 · 🟠 1 · 🟡 1 · advanced: none new

Big step forward: four of the six findings are fixed, and the money rules now hold. A line without an amount is rejected (`ORA-01400`), amount 0 is rejected (`ORA-02290`), an orphan line is rejected (`ORA-02291`), and a real string idempotency key is accepted while its duplicate is refused. Two typos still stop Flyway, and the as-is run showed the Oracle trap from the first review for real: **`journal_entries` was created, then the migration failed, and Flyway recorded V002 as `Failed`**. On your dev DB that would mean a manual `DROP TABLE` plus `flyway repair` before you could retry. The lesson again: **run it before you commit it.**

## Earlier findings
| Finding (day-08-t2-review) | Status |
|---|---|
| F1 🔴 `amount` nullable | ✅ fixed (`:13` `NOT NULL`). Proved: `ORA-01400: cannot insert NULL into ("LEDGER"."JOURNAL_LINES"."AMOUNT")` |
| F2 🟠 six syntax errors | ⚠️ 4 of 6 fixed. **Still**: `:9` `PRIMARY KEY DEFAULT`, `:18` `jornal_entries` (F1 below). Missing final `;` (`:22`): Flyway tolerates it (proved), but add it anyway |
| F3 🟠 `idempotency_key RAW(16)` | ✅ fixed (`:3` `VARCHAR2(255)`). Proved: `'tx-abc-123'` accepted; a second insert gives `ORA-00001` |
| F4 🟠 missing indexes | ✅ fixed (`:21-22`). Proved: `IDX_JOURNAL_LINES_ENTRY (journal_entry_id)`, `IDX_JOURNAL_LINES_ACCOUNT (ledger_account_id, created_at)` |
| F5 🟡 no `SYS_GUID()` default | ✅ fixed (`:2`, `:9`). Proved: an entry inserted without an id gets one |
| F6 🟡 unnamed PK/UNIQUE | ❌ still present (F2 below). Proved: `SYS_C008987`, `SYS_C008988`, `SYS_C008997` |
| A1 🟡 KAN-198 | ⏳ advanced |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 5 | Amount required and positive, idempotency key correct, orphan lines rejected, all proved |
| Architecture & patterns | 5 | Entry/line model, both FKs, indexes for the two key access paths |
| Code quality | 3 | Two syntax errors left (F1) |
| Naming & structure | 3 | PK/UNIQUE still `SYS_C…` (F2) |
| Tests | n/a | Proved manually |
| Security | n/a | Grants are T4 |
| Infrastructure | n/a | |
| Observability & ops | 3 | A duplicate request fails with `SYS_C008988`, a name no one can map (F2) |
| Documentation & collaboration | 3 | Layout differs from V001; no comment on the money rules |
| System architecture | 4 | Unchanged |

## Findings

### F1. 🟠 Still doesn't apply: two syntax errors
**Where**: `V002__create_journal.sql:9`, `:18`
**Category**: Code quality

**What's wrong**
- `:9` `id RAW(16) PRIMARY KEY DEFAULT SYS_GUID(),` → `ORA-03076: unexpected item DEFAULT in a column definition or inline constraint`. Line 2 already has the right order; line 9 doesn't.
- `:18` `REFERENCES jornal_entries(id)` → `ORA-00942`. This one hides behind the first error.

**Why it matters (explained)**: this was proved on a real run. The as-is migration **created `journal_entries` and stopped**:
```
TABLE_NAME: JOURNAL_ENTRIES, LEDGER_ACCOUNTS, flyway_schema_history
| Versioned | 002 | create journal | Failed |
```
Oracle commits each `CREATE TABLE` immediately (*DDL auto-commit*), so there's nothing to roll back. A re-run fails with "table already exists" until someone drops the table and runs `flyway repair`. PostgreSQL would have rolled the whole migration back. This difference is why the ledger overview says "keep one DDL change per migration file" on Oracle.

**How to fix**
```sql
    id RAW(16) DEFAULT SYS_GUID() PRIMARY KEY,                               -- :9
    ... REFERENCES journal_entries (id),                                     -- :18
```
With exactly these two changes the copy applied: `Successfully applied 2 migrations … now at version v002`.

### F2. 🟡 PK and UNIQUE constraints are still unnamed
**Where**: `:2`, `:3`, `:9`; final `;` missing at `:22`; layout
**Category**: Naming / Observability

**What's wrong**
Proved: `user_constraints` shows `SYS_C008987` (PK), `SYS_C008988` (UNIQUE `idempotency_key`) and `SYS_C008997` (PK). A duplicate request now fails like this:
```
ORA-00001: unique constraint (LEDGER.SYS_C008988) violated ... columns (IDEMPOTENCY_KEY)
```

**Why it matters (explained)**
That error *is* the idempotency mechanism. When the same transfer arrives twice, the Ledger code catches the duplicate on this constraint and returns the first result instead of posting again (`docs/patterns/idempotency.md`). To recognise it, the code must match the **constraint name**, and `SYS_C008988` is generated, so it's a different number in your dev DB, in CI and in production. If the code matches the wrong name, a retried transfer becomes a 500 error for the customer. A fixed name such as `UQ_JOURNAL_ENTRIES_IDEMPOTENCY_KEY` works everywhere.

**How to fix** (inline style, as you prefer)
```sql
    id               RAW(16)        DEFAULT SYS_GUID()  CONSTRAINT pk_journal_entries PRIMARY KEY,
    idempotency_key  VARCHAR2(255)  NOT NULL            CONSTRAINT uq_journal_entries_idempotency_key UNIQUE,
    ...
    id               RAW(16)        DEFAULT SYS_GUID()  CONSTRAINT pk_journal_lines PRIMARY KEY,
```
Also add the final `;` and newline after `:22`, remove the leading space before both `CREATE INDEX` lines, and align the columns like V001.

## Why an index on `(ledger_account_id, created_at)`?
You asked this directly, so here's the full answer.

The Ledger will run one query far more than any other: **"the lines of account X, in time order"**. Statements, the transaction history API (`GET /accounts/{id}/transactions`), "balance as of date D", and reconciliation of one account all run some form of:
```sql
SELECT … FROM journal_lines
WHERE  ledger_account_id = :acct
AND    created_at >= :from AND created_at < :to
ORDER  BY created_at;
```
`journal_lines` is the biggest table in a bank (hundreds of millions of rows is normal). What different indexes do for that query:

| Index | What Oracle does |
|---|---|
| none | reads **every line of every customer**, keeps Alice's, then sorts them |
| `(ledger_account_id)` only | jumps to Alice's lines, but must read **all** of them (10 years' worth) to find March, then **sort** |
| `(ledger_account_id, created_at)` | jumps to Alice's lines **already in time order**, reads only March, no sort, and can stop after page 1 (`FETCH FIRST 50 ROWS`) |

The order of the columns matters. The equality column (`ledger_account_id`) comes first, the range/sort column (`created_at`) second. Think of a phone book sorted by surname, then first name: you can find "Smith, A–C" quickly, but not "everyone called John".

It also covers the foreign key. Because `ledger_account_id` is the **leading** column, this index also protects the FK to `ledger_accounts` from the table-lock problem described in the first review (F4). So you don't need a separate index on `ledger_account_id` alone.

On `SYS_NC00008$` in the index listing: Oracle indexes a `TIMESTAMP WITH TIME ZONE` column by its UTC value (a hidden expression column). That way, lines written in different time zones still sort by the real moment they happened.

## Architecture review (whole application)
Unchanged from the first review. KAN-198 (line/account currency) and the "entry with no lines" gap (KAN-194) are advanced. No new findings.

## Missing tests
Automated migration tests: KAN-194 (deferred).

## What you have to correct
1. **F1**: `:9` → `DEFAULT SYS_GUID() PRIMARY KEY`; `:18` → `journal_entries (id)`.
2. **F2**: name the PK/UNIQUE constraints (`pk_journal_entries`, `uq_journal_entries_idempotency_key`, `pk_journal_lines`); add the final `;` and newline; tidy the layout.

Then run `flyway migrate` against a scratch DB (or your dev DB for T5) and check `user_constraints` for any remaining `SYS_C…` names on P/U constraints.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-198 | first review A1 | Journal line currency must match its ledger account |

## What you did well
- **Every money rule from the first review now holds, proved**: NULL amount → `ORA-01400`, zero → `ORA-02290 CK_JOURNAL_LINES_AMOUNT`, orphan line → `ORA-02291 FK_JOURNAL_LINES_JOURNAL_ENTRY_ID`. That's DONE WHEN #1 ("a line cannot exist without its entry") ready to be ticked once the file applies.
- **The idempotency key now works with real keys** (`:3`): a string key is stored, and the same key is refused a second time.
- **Both indexes, in the right column order** (`:21-22`): equality column first, range column second. See the section above for why that order is the important part.
- **`amount` without a default** (`:13`): you dropped the `DEFAULT 0` that could never pass the CHECK, so every caller must state the amount.

## Requirements checklist (KAN-189)
- [x] `journal_entries`: id, `idempotency_key` unique NOT NULL, `entry_type`, `description`, `created_at`: `:2-6`; proved (default id, string key, duplicate refused)
- [x] `journal_lines`: id, both FKs, `direction`, `amount NUMBER(19,4)` CHECK > 0, `currency`, `created_at`: `:9-19`; proved (`ORA-01400`, `ORA-02290`, `ORA-02291`), after the two-line fix
- [x] Indexes `journal_lines(journal_entry_id)` and `journal_lines(ledger_account_id, created_at)`: `:21-22`; proved in `user_ind_columns`
- [ ] **The migration applies**: ❌ as-is (`ORA-03076`, V002 `Failed`, `journal_entries` left behind); ✅ with the F1 fix

Parent DONE WHEN item owned by T2: "`journal_entries` and `journal_lines` exist; a line cannot exist without its entry". It will be met as soon as F1 is fixed; the FK was proved with `ORA-02291`.

## Production-readiness gaps
Unchanged: entries without lines, line/account currency (KAN-194, KAN-198), free-text `entry_type`, and partitioning `journal_lines` by date at scale.

## Learning plan from this review
1. **Composite indexes and column order** ("equality first, range second"). Use The Index, Luke! (use-the-index-luke.com), chapter "The Where Clause → Concatenated Keys".
2. **DDL and transactions in Oracle vs PostgreSQL**: why a half-applied migration is possible in one and not the other. Flyway docs, "Migrations → Transactions".

## Questions to reflect on
1. A customer asks for their last 20 transactions. Write the query, and explain which index Oracle uses and why it doesn't need to sort.
2. If the index were `(created_at, ledger_account_id)` instead, which query would get faster and which slower?
3. Your dev DB got V002 as `Failed` with `journal_entries` already created. List the exact steps to recover.
