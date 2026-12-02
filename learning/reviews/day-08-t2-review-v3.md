# Code Review: Day 8 / T2 (KAN-189): `journal_entries` and `journal_lines`, re-review 2
**Date**: 2026-12-02 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 1 · **Previous review**: [`day-08-t2-review-v2.md`](day-08-t2-review-v2.md)

**Scope**: `services/ledger-service/src/main/resources/db/migration/V002__create_journal.sql` (untracked).
**How it was checked**: on a throwaway `gvenzl/oracle-free:23.26.4-slim` with the committed T0 init script, **Flyway 13.13.0** applied committed V001 plus your V002 **as-is**. I then reset the schema and applied a copy with **only the `:20` typo fixed**, and ran constraint-name and INSERT probes against it. The container was removed afterwards, and your file was not changed.

## Summary
**Verdict**: 🟡 Ready after one fix: a single typo on line 20.
**Requirements**: 3/4 met (the 4th, "applies", needs that typo fixed) · **Findings**: fix now 🔴 0 · 🟠 1 · 🟡 0 · 🔵 2 · advanced: none new

Almost there. Every constraint now has a proper name: `user_constraints` shows **zero** `SYS_C…` names for the PK, UNIQUE and FK constraints. A duplicate request now fails with a stable, readable name: `ORA-00001: unique constraint (LEDGER.UK_JOURNAL_ENTRIES_IDEMPOTENCY_KEY)`. That's exactly what the idempotency handling in the Ledger code needs. The only thing stopping Flyway is `jornal_entries` on line 20, and as-is it once more leaves `journal_entries` created and V002 `Failed`. Fix that one word and the file is done.

## Earlier findings
| Finding (day-08-t2-review-v2) | Status |
|---|---|
| F1 🟠 `:9` `PRIMARY KEY DEFAULT` | ✅ fixed: the PK moved out of line (`:7`, `:22`); `:2`/`:11` have only `DEFAULT SYS_GUID()` |
| F1 🟠 `:18` `jornal_entries` | ❌ **still present**, now `:20` (F1 below) |
| F2 🟡 unnamed PK/UNIQUE | ✅ fixed: `PK_JOURNAL_ENTRIES`, `UK_JOURNAL_ENTRIES_IDEMPOTENCY_KEY`, `PK_JOURNAL_LINES`; proved, 0 unnamed P/U/R |
| F2 🟡 final `;` / layout | ⚠️ final `;` and newline still missing (`:25`), leading spaces on `:24-25` (F3 below) |
| First review: F1, F3, F4, F5 | ✅ stay fixed (unchanged lines) |
| A1 🟡 KAN-198 | ⏳ advanced |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 5 | Amount required and positive, idempotency key correct, FKs enforced |
| Architecture & patterns | 5 | Entry/line model with the right indexes |
| Code quality | 3 | One typo stops the migration (F1) |
| Naming & structure | 4 | All constraints named; `uk_` vs V001's `uq_` (F2) |
| Tests | n/a | Proved manually |
| Security | n/a | Grants are T4 |
| Infrastructure | n/a | |
| Observability & ops | 5 | Every error now names its rule |
| Documentation & collaboration | 4 | Layout still differs from V001 (F3) |
| System architecture | 4 | Unchanged |

## Findings

### F1. 🟠 `REFERENCES jornal_entries(id)`: the migration still doesn't apply
**Where**: `V002__create_journal.sql:20`
**Category**: Code quality

**What's wrong / proof**
```
ERROR: Migration of schema "LEDGER" to version "002 - create journal" failed!
Message    : ORA-00942: table or view "PUBLIC"."JORNAL_ENTRIES" does not exist
tables left: JOURNAL_ENTRIES, LEDGER_ACCOUNTS, flyway_schema_history
| Versioned | 002 | create journal | Failed |
```
This is the third run where the same leftover appears. On Oracle, the first `CREATE TABLE` commits on its own, so a failed V002 always leaves `journal_entries` behind and needs manual cleanup plus `flyway repair`.

**How to fix**
`REFERENCES journal_entries (id)`. With only this change: `Successfully applied 2 migrations … now at version v002`.

**Tip**: to catch a typo like this yourself, run the file before asking for a review. For example:
`docker run --rm --network <net> -v "$PWD/services/ledger-service/src/main/resources/db/migration:/flyway/sql:ro" -e FLYWAY_URL=… -e FLYWAY_USER=ledger -e FLYWAY_PASSWORD=… flyway/flyway:13.13.0 migrate` against a scratch DB. That's T5's command, so you'll need it anyway.

### F2. 🔵 `uk_` here, `uq_` in V001
**Where**: `:8` (`uk_journal_entries_idempotency_key`) vs `V001__create_ledger_accounts.sql:17` (`uq_ledger_accounts_account_id`)
**Category**: Naming

Both prefixes are common (the review checklist even lists `uk_`). What matters is choosing **one** per codebase, so that a search for "all unique constraints" or an error-mapping rule (`UQ_%`) finds them all. V001 is already committed, so the cheap fix is to use `uq_` here. Optional; nothing breaks.

### F3. 🔵 Final `;`, newline and layout
**Where**: `:24-25` (leading space; no `;` and no newline after `:25`); `:2-17` (columns not aligned like V001)
**Category**: Docs

Flyway accepts the last statement without `;` (proved), but every other statement in the project ends with one. A tool that concatenates scripts, or someone pasting the file into SQL\*Plus, would merge it with the next statement. Add `;` and a newline, remove the leading spaces, and align the columns like V001 so the two Ledger migrations read the same.

## Architecture review (whole application)
Unchanged. KAN-198 (line/account currency) and "entry with no lines" (KAN-194) remain advanced. No new findings.

## Missing tests
Automated migration tests: KAN-194 (deferred).

## What you have to correct
1. **F1**: `:20` `jornal_entries` → `journal_entries (id)`.

Optional (🔵): `uq_` instead of `uk_` (F2), and final `;`, newline and layout (F3).

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-198 | first review A1 | Journal line currency must match its ledger account |

## What you did well
- **Every constraint named, proved**: 7 named constraints and 0 `SYS_C…` for P/U/R. The idempotency duplicate now reads `ORA-00001: unique constraint (LEDGER.UK_JOURNAL_ENTRIES_IDEMPOTENCY_KEY)`, a name the Ledger code can rely on in every environment.
- **You chose out-of-line constraints and moved the PK down** (`:7`, `:22`). That cleanly fixed the `DEFAULT` ordering error as well, since the column lines now only carry type, default and NOT NULL.
- **You understood the PostgreSQL vs Oracle naming difference** and applied it here without changing the Day 7 files, which don't need it.

## Requirements checklist (KAN-189)
- [x] `journal_entries` columns, unique NOT NULL `idempotency_key`: `:1-9`; proved (string key stored, duplicate refused)
- [x] `journal_lines` columns, both FKs, `amount NUMBER(19,4) NOT NULL` CHECK > 0, `direction`: `:10-23`; proved in v2, and the orphan line is again refused here (`ORA-02291 FK_JOURNAL_LINES_LEDGER_ACCOUNT_ID`)
- [x] Indexes `(journal_entry_id)` and `(ledger_account_id, created_at)`: `:24-25` (proved in v2; unchanged)
- [ ] **The migration applies**: ❌ as-is (`ORA-00942 JORNAL_ENTRIES`); ✅ with the one-word fix

Parent DONE WHEN item owned by T2: "`journal_entries` and `journal_lines` exist; a line cannot exist without its entry". It's met as soon as `:20` is fixed.

## Production-readiness gaps
Unchanged from the first review.

## Learning plan from this review
1. **Make running the migration part of "done"**: T5's Flyway command against a scratch container. Flyway docs, "Docker" quick start.

## Questions to reflect on
1. Your dev DB has never run V002, but a teammate's might have run the failed version. What would they have to do after you push the fix?
2. If you had to rename `uk_journal_entries_idempotency_key` *after* V002 was applied in production, how would you do it without editing V002?
