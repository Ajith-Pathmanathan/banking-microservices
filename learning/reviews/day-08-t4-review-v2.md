# Code Review: Day 8 / T4 (KAN-191): grant LEDGER_APP only SELECT and INSERT on the journal, re-review 1
**Date**: 2026-12-03 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 1 · **Previous review**: [`day-08-t4-review.md`](day-08-t4-review.md)

**Scope**: `services/ledger-service/src/main/resources/db/migration/V004__grants_ledger_app.sql` (untracked).
**How it was checked**: throwaway `gvenzl/oracle-free:23.26.4-slim` with the committed T0 init script. **Flyway 13.13.0** applied the repo's V001–V004 **as-is** (mounted read-only). Then I ran the T4 Verify query as `LEDGER` and 8 probes as `LEDGER_APP`. The container and network were removed. Your file was not changed.

## Summary
**Verdict**: ✅ Ready (for T4's scope).
**Requirements**: 4/4 met · parent DONE WHEN (T0 + T4 item): met · **Findings**: fix now 🔴 0 · 🟠 0 · 🟡 0 · 🔵 1 · advanced: none new (KAN-202, KAN-203 remain)

The migration applies, and every rule T4 asks for is now enforced by Oracle. `LEDGER_APP` can read and append to the journal, and any UPDATE or DELETE on it is refused with `ORA-41900`. The comment now states the control precisely: who it binds, why grants were chosen, and what is deferred. That's the kind of comment an auditor can rely on. One cosmetic comma is left (F1). Fix it before you commit, because once the file is applied anywhere its checksum is frozen.

## Earlier findings
| Finding (day-08-t4-review) | Status |
|---|---|
| F1 🟠 `ledger_acounts` typo, migration fails | ✅ fixed: `:5` `ledger_accounts`; `flyway info` → V004 `Success` |
| F2 🟡 comment doesn't answer "grants vs trigger", overstates scope | ✅ fixed: `:1-4` names the control, its scope (`LEDGER_APP` only, not the owner), the reason (no runtime cost, nothing to disable) and the deferred owner trigger (KAN-194) |
| F3 🔵 `INSERT,UPDATE` spacing, no final newline | ⚠️ partly: final newline ✅; the space moved to the wrong side of the comma: `INSERT ,UPDATE` (`:5`). See F1 below |
| A1 🟡 KAN-202 column-level UPDATE | ⏳ advanced |
| A2 🔵 KAN-203 roles + repeatable grants | ⏳ advanced |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 5 | Journal append-only for the app; proven |
| Architecture & patterns | 5 | Owner/app split, grants versioned in a migration |
| Code quality | 4 | Applies cleanly; one comma (F1) |
| Naming & structure | 5 | |
| Tests | n/a | Proved in T5 |
| Security | 4 | Least privilege on the journal; column scope is KAN-202 |
| Infrastructure | n/a | |
| Observability & ops | n/a | |
| Documentation & collaboration | 5 | Comment is precise and honest about scope |
| System architecture | 4 | Unchanged |

## Findings

### F1. 🔵 `INSERT ,UPDATE`: the space is on the wrong side of the comma
**Where**: `V004__grants_ledger_app.sql:5`
**Category**: Code quality

**What's wrong**: `GRANT SELECT, INSERT ,UPDATE ON ledger_accounts TO ledger_app;`. Lines 6–7 use `SELECT, INSERT`.
**Why it matters**: no effect on Oracle. But a migration is permanent: after T5 applies it, any edit breaks Flyway's checksum (`Validate failed: Migration checksum mismatch`). Cosmetic fixes are free only *before* the first apply. Consistent formatting also makes the next `git diff` of a grant line easy to read.
**How to fix**: `GRANT SELECT, INSERT, UPDATE ON ledger_accounts TO ledger_app;`
**Learn more**: Flyway checksums and `validate`.

## Architecture review (whole application)
No change from the first review. Grants match the overview's "Grants" section for today's three tables. They work with the T3 trigger: `LEDGER_APP` gets `ORA-20010` for an unbalanced INSERT. Open items stay advanced: column-scoped UPDATE (KAN-202), roles + repeatable grants (KAN-203), owner immutability and synonyms (KAN-194), per-account balance reconciliation (Day 33). The KAN-192 plan now expects `ORA-41900` and `CK_LEDGER_ACCOUNTS_INVARIANT` (updated 2026-12-03).

## Missing tests
Unchanged: T5 proves it manually. Testcontainers migration test is on the KAN-194 deferred list.

## What you have to correct
1. **F1** (🔵, optional but free now): `INSERT ,UPDATE` → `INSERT, UPDATE` (`:5`).

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-202 | first review A1 🟡 | Column-level UPDATE grant on `ledger_accounts` |
| KAN-203 | first review A2 🔵 | Roles + repeatable grants migration |

## What you did well
- **You ran into the failure and fixed the cause, not the symptom** (`:5`): the table name is right and nothing else changed. The other grants weren't touched "to be safe".
- **An honest control statement** (`:1-4`): it says who the control binds and who it doesn't. That is the difference between a control an auditor accepts and one they write up.

## Requirements checklist (KAN-191)
- [x] `GRANT SELECT, INSERT, UPDATE ON ledger_accounts TO ledger_app`: `:5`; `user_tab_privs` → `LEDGER_ACCOUNTS INSERT, SELECT, UPDATE`; UPDATE as app → `1 row updated`
- [x] `GRANT SELECT, INSERT` on `journal_entries` and `journal_lines`, no UPDATE/DELETE: `:6-7`; as app SELECT → `2`, balanced INSERT ALL → `2 rows created`; UPDATE/DELETE on both → `ORA-41900: missing UPDATE/DELETE privilege`
- [x] Comment on grants vs immutability trigger: `:1-4`
- [x] Runs as `LEDGER` through Flyway, `LEDGER_APP` exists from T0: `Successfully applied 4 migrations … now at version v004`
- Verify query output (as `LEDGER`):
  ```
  JOURNAL_ENTRIES  INSERT
  JOURNAL_ENTRIES  SELECT
  JOURNAL_LINES    INSERT
  JOURNAL_LINES    SELECT
  LEDGER_ACCOUNTS  INSERT
  LEDGER_ACCOUNTS  SELECT
  LEDGER_ACCOUNTS  UPDATE
  ```

**Parent DONE WHEN item owned by T0 + T4**
- [x] "The application user has no UPDATE or DELETE privilege on `journal_lines` (owner `LEDGER`, app user `LEDGER_APP` granted only SELECT, INSERT)": met. Formal proof in T5.

## Questions to reflect on
1. After T5 applies V004 to your dev DB, how would you change these grants (e.g. KAN-202's column-level UPDATE) without editing V004?
2. `DELETE FROM ledger.ledger_accounts` as the app gives `ORA-41900`. Which existing design rule (from `CLAUDE.md`) makes "no DELETE" correct for that table too?
