# Code Review: Day 8 / T1 (KAN-188): `ledger_accounts` with the balance invariant
**Date**: 2026-12-02 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 1

**Scope**: `services/ledger-service/src/main/resources/db/migration/V001__create_ledger_accounts.sql` (untracked; no commits under KAN-188).
**How it was checked**: I used a throwaway `gvenzl/oracle-free:23.26.4-slim` container, set up with your committed T0 init script, and a throwaway Docker network. **Flyway 13.13.0** (`flyway/flyway:13.13.0`) ran `migrate` and `info` as `LEDGER`, which is exactly how T5 will apply it. Then, as `LEDGER`, I ran the T1 Verify query and 12 INSERT/UPDATE probes, and rolled everything back. The container and network were removed afterwards. Your file was not changed.

## Summary
**Verdict**: 🟡 Ready after fixes. The schema is correct; only cosmetic fixes are needed, and they must happen **before** you first run Flyway against the dev DB.
**Requirements**: 4/4 met · **Findings**: fix now 🔴 0 · 🟠 0 · 🟡 1 · advanced 🟡 1 · 🔵 1

This is a well-built table. Flyway applies it cleanly (`Success`). The invariant rejects an inconsistent UPDATE with exactly the error DONE WHEN asks for (`ORA-02290 … CK_LEDGER_ACCOUNTS_INVARIANT`), and every other named CHECK, the PK and the unique `account_id` fire as intended. It also settles an open question from the Day 8 plan: **Flyway Community accepts Oracle 23.26**. The only fix-now item is cleaning up editing leftovers (✏️ comments and a 33-space indent) *before* the first `flyway migrate` on your dev DB. Once Flyway has applied a file, any edit changes its checksum and breaks every later `migrate`. The main lesson: **a migration is frozen the moment it's applied, so polish it before then.**

## Earlier findings
None about this file. The T0 reviews (`day-08-t0-review*.md`) cover other files.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 5 | `NUMBER(19,4)`, four balances, invariant + non-negative hold/pending, all proved |
| Architecture & patterns | 5 | Metadata + balances only; DB-enforced invariant; `version` for optimistic locking; soft delete |
| Code quality | 3 | Edit-history comments and huge indent (F1) |
| Naming & structure | 5 | `pk_/uq_/ck_` names matching the Day 7 convention; `V001__create_ledger_accounts.sql` |
| Tests | n/a | Proved manually; automated migration tests are in KAN-194 |
| Security | n/a | No grants in T1 (T4) |
| Infrastructure | n/a | |
| Observability & ops | 5 | Named constraints → error messages say exactly which rule broke |
| Documentation & collaboration | 3 | Comments describe edits, not intent (F1) |
| System architecture | 4 | Two gaps for later (A1, A2); overdraft deferred as planned |

## Findings
Severity: 🔴 Critical · 🟠 Major · 🟡 Minor · 🔵 Suggestion.

### F1. 🟡 Editing leftovers: ✏️ change-log comments and a 33-space indent. Fix them before the first `migrate`
**Where**: `V001__create_ledger_accounts.sql:3`, `:4`, `:11` (comments); `:2-22` (indent)
**Category**: Code quality / Docs

**What's wrong**
```sql
account_id   RAW(16)        NOT NULL,   -- ✏️ removed inline UNIQUE (named one below)
account_type VARCHAR2(20)   NOT NULL,   -- ✏️ VARCHAR → VARCHAR2
status       VARCHAR2(20)  DEFAULT 'active' NOT NULL,   -- ✏️ added DEFAULT + NOT NULL
```
These comments describe *how the file was edited*, not what the schema means, and every column line starts at column 34 (an IDE alignment artifact).

**Why it matters (explained)**
A migration lives forever. It's the permanent record of how the production schema was built, and auditors and new team members read it years later. "VARCHAR → VARCHAR2" means nothing to them; edit history belongs in git. Comments in a migration should explain **why** something is the way it is (business rules, non-obvious choices).

There's also a time limit. Flyway stores a **checksum** of every applied file in `flyway_schema_history`. If you change the file after T5 applies it to your dev DB, the next `migrate` fails with `Validate failed: Migration checksum mismatch for migration version 001`. Then you must run `flyway repair`, or, in a shared environment, write a new migration instead. Today the file has never been applied to your dev DB, so this is the cheapest moment to fix it.

**How to fix**
Indent the columns by 4 spaces, remove the three ✏️ comments, and add intent comments where they help, for example:
```sql
    account_id         RAW(16)       NOT NULL,   -- Account Service id (no FK: different database)
    ...
    -- available is stored for fast reads; this CHECK keeps it equal to total - hold - pending
    CONSTRAINT ck_ledger_accounts_invariant CHECK (available_balance = total_balance - hold_balance - pending_balance)
```

**Learn more**
- Flyway docs: "Validate" and checksums; `flyway repair`
- ADR-009 (Flyway owns the schema; applied migrations are never edited)

## Architecture review (whole application)
The table fits the design well. It is the Ledger's view of an account: balances only, keyed by the Account Service's id with **no foreign key**, because that row lives in another database (ADR-002). Account metadata stays in the Account Service (Day 7), and nothing is duplicated. `account_type` (asset/liability/…) is the accounting classification, which is different from the Account Service's product type (checking/savings), so it's correct that the two don't share values.

Proved but **deliberately out of scope**: a liability account accepted `total_balance = -500, available_balance = -500`. Nothing stops a customer account from going below zero yet. That's the overdraft rule (`available >= -overdraft_limit`), which the plan defers and **KAN-194** already lists, so there's no new ticket. Remember it exists: until it's built, the Ledger code is the only guard against overdrawing.

### A1. 🟡 Advanced (KAN-196): `currency` accepts any 3 characters
**Where**: `V001__create_ledger_accounts.sql:5`
Proved: `'us'` is stored as `'us '` (CHAR pads), and `'1$x'` is accepted. Journal lines will be matched against the account's currency, and an account in `'usd'` never matches a line in `'USD'`. The Day 7 `accounts` table already checks `^[A-Z]{3}$`. Fix in a **new** migration with `REGEXP_LIKE(currency, '^[A-Z]{3}$')`, on `journal_lines.currency` too.

### A2. 🔵 Advanced (KAN-197): `updated_at` never changes after INSERT
**Where**: `:13`
Proved: after an UPDATE, `updated_at = created_at`. `DEFAULT SYSTIMESTAMP` only fires on INSERT. The ledger overview has a `trg_ledger_accounts_updated` trigger for this. Add it (or set the column in every repository UPDATE) before balances are updated by code.

| Issue | Files/docs to change | Ticket | Priority |
|---|---|---|---|
| Currency format unchecked | new migration (ledger_accounts + journal_lines) | KAN-196 | advanced, before Day 26 |
| `updated_at` not maintained | new migration (trigger) | KAN-197 | advanced, before Day 26 |
| No overdraft lower bound | new migration | KAN-194 (deferred list) | advanced |

## Missing tests
Automated migration tests (Testcontainers `oracle-free` running Flyway plus the probes above) are already on the deferred list in **KAN-194**. No separate ticket.

## What you have to correct
1. **F1**: before the first `flyway migrate` on your dev DB, remove the three ✏️ comments, re-indent to 4 spaces, and (optional) add one or two intent comments.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-196 | A1 | ISO 4217 format check on currency columns |
| KAN-197 | A2 | Keep `updated_at` current on UPDATE |

## What you did well
- **The invariant is a plain CHECK, named for the error message** (`:22`). Proved: `ORA-02290: check constraint (LEDGER.CK_LEDGER_ACCOUNTS_INVARIANT) violated`. When this fires in production, the log line tells the on-call engineer exactly which banking rule broke, without anyone reading code.
- **Non-negative hold and pending** (`:20-21`), proved separately (`CK_LEDGER_ACCOUNTS_HOLD_BALANCE`, `…PENDING_BALANCE`). Without them, a negative hold would quietly *increase* available money and still satisfy the invariant. You closed a gap the invariant alone leaves open.
- **All constraints declared out of line and named** (`:16-22`), including the PK and the unique key, so even `ORA-00001` names `UQ_LEDGER_ACCOUNTS_ACCOUNT_ID`. Oracle's generated `SYS_C00…` names would tell nobody anything.
- **No duplicate index**: the UNIQUE constraint created the only index `account_id` needs (`user_indexes` shows just the PK and UQ indexes). That's the Day 7 pitfall avoided.
- **`DEFAULT … NOT NULL` in the right order and `NUMBER(19,4)` everywhere** (`:6-9`): money is exact to 4 decimals, and new accounts start at a consistent zero state that satisfies the invariant.

## Requirements checklist (KAN-188)
- [x] `ledger_accounts`: `RAW(16)` id with `SYS_GUID()`, unique `account_id`, `account_type`, `currency`, four balances `NUMBER(19,4)` default 0, `version`, `status`, `created_at`/`updated_at`, `deleted_at`: `:2-14`, `:16-17`; applied by Flyway (`Success`)
- [x] Named invariant CHECK: `:22` as `ck_ledger_accounts_invariant`. The plan suggested `chk_la_invariant`; your name follows the project's `ck_<table>_<rule>` convention from Day 7, which is equivalent and more consistent. In T5, look for `CK_LEDGER_ACCOUNTS_INVARIANT` in the error.
- [x] Named CHECKs for `account_type`, `status`, `hold_balance >= 0`, `pending_balance >= 0`: `:18-21`, each proved with its own failing statement
- [x] **Verify** (`user_constraints` query): returns the 5 named CHECKs + `PK_LEDGER_ACCOUNTS` + `UQ_LEDGER_ACCOUNTS_ACCOUNT_ID`

Parent DONE WHEN item owned by T1 (proved in T5): "an UPDATE that breaks `available = total - hold - pending` fails with `ORA-02290`". **Already proved** here: `UPDATE … SET available_balance = available_balance + 1` → `ORA-02290 … CK_LEDGER_ACCOUNTS_INVARIANT`.

## Production-readiness gaps
- Overdraft limit / lower bound for customer accounts (KAN-194).
- Currency format and `updated_at` maintenance (KAN-196, KAN-197).
- `status` and `deleted_at` aren't linked: a soft-deleted account can still be `active`. Decide the rule (e.g. only `closed` accounts can be soft-deleted) with the Ledger service design.

## Learning plan from this review
1. **Flyway checksums and the "never edit an applied migration" rule**. Flyway docs, "Validate" / "Repair".
2. **Normal balances in accounting** (why asset accounts grow on debit and liability accounts on credit, and what that means for allowed signs). Martin Fowler, "Accounting Patterns".
3. **Oracle CHAR vs VARCHAR2 semantics** (blank padding, comparison rules). Oracle SQL Language Reference, "Datatype Comparison Rules".

## Questions to reflect on
1. The invariant holds per row. Which rule says that the *sum* of all accounts' balances matches the journal, and where will that be checked?
2. A card authorization arrives: which of the four balances change, and in which direction, so that the invariant still holds?
3. After T5 applies V001, you notice a typo in a comment. What exactly do you do, and why not just edit the file?
4. Should a `frozen` account still be able to *receive* money? Where would that rule live: a CHECK, a trigger, or the Ledger code?
