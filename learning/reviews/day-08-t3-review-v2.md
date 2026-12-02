# Code Review: Day 8 / T3 (KAN-190): reject unbalanced entries with a compound trigger, re-review 1
**Date**: 2026-12-03 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 1 · **Previous review**: [`day-08-t3-review.md`](day-08-t3-review.md)

**Scope**: `services/ledger-service/src/main/resources/db/migration/V003__journal_entry_must_balance.sql` (untracked).
**Who changed what**: the author made F1 (currency check) and F2 (rename). At the author's request, the reviewer then did F3 (indentation, header comment, final newline). The reviewer also fixed 4 typos in the author's edit that stopped the trigger compiling: missing `;` after `l_currency NUMBER`, a stray `R ` before `RAISE_APPLICATION_ERROR`, `l_currencies` vs `l_currency`, and `END double_entry_validation;` after the rename.
**How it was checked**: throwaway `gvenzl/oracle-free:23.26.4-slim` with the T0 init script. **Flyway 13.13.0** applied V001–V003 (this exact file) → `Successfully applied 3 migrations … now at version v003`. The trigger is `TRG_JOURNAL_LINES_BALANCED`, `ENABLED`, `VALID`. Probes as `LEDGER`, then the container was removed.

## Summary
**Verdict**: ✅ Ready (for T3's scope).
**Requirements**: 5/5 met · parent DONE WHEN (T3 item): met · **Findings**: fix now 🔴 0 · 🟠 0 · 🟡 0 · 🔵 0 · advanced: none new (KAN-199, KAN-200, KAN-201 remain)

The trigger now enforces the whole rule: at least two lines, one currency, debits equal credits. The mixed-currency hole from the first review is closed and proven. The file reads as documentation too: the header states the rule and the one-statement contract the Ledger code must follow.

One lesson from this round: the edit had four compile errors that one Flyway run would have shown in seconds. Run each migration against a scratch DB before asking for review. You'll need T5's command for that anyway.

## Earlier findings
| Finding (day-08-t3-review) | Status |
|---|---|
| F1 🟠 currency-blind balance | ✅ fixed: `COUNT(DISTINCT currency)` at `:31`, `l_currency <> 1` at `:36`, `currencies=` in the message. Proof: 100 USD / 100 JPY → `ORA-20010: Journal entry E3 does not balance: debits=100, credits=100, lines=2, currencies=2` |
| F2 🟡 trigger name | ✅ fixed: `trg_journal_lines_balanced` at `:5` and `:47`; `user_triggers` shows `TRG_JOURNAL_LINES_BALANCED` |
| F3 🔵 layout / header comment | ✅ fixed: 4-line header (`:1-4`), 2-space nesting, comment on the collection (`:9`), newline after `/` |
| A1 🔵 KAN-199 NLS number format | ⏳ advanced (message still uses implicit conversion, `:38-40`) |
| A2 🟡 KAN-200 lines added to a posted entry | ⏳ advanced |
| A3 🟡 KAN-201 one-statement posting contract | ⏳ advanced (contract now stated in the header, `:4`; the doc/ADR and the JDBC proof are still open) |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 5 | ≥2 lines, one currency, exact debit = credit; proven |
| Architecture & patterns | 5 | Compound trigger, the right fix for ORA-04091 |
| Code quality | 5 | Clean nesting, typed counters, no `WHEN OTHERS` |
| Naming & structure | 5 | Matches the `trg_<table>_<purpose>` convention |
| Tests | n/a | Proved manually; T5 formalises |
| Security | n/a | T4 |
| Infrastructure | n/a | |
| Observability & ops | 4 | Message names id, both sums, lines, currencies; NLS format is KAN-199 |
| Documentation & collaboration | 5 | Header explains the why and the contract |
| System architecture | 4 | Unchanged; see first review |

## Findings
None new.

## Architecture review (whole application)
No change from the first review. Same gaps, same owners: owner UPDATE/DELETE and zero-line entries (KAN-194), line ↔ account currency (KAN-198), detective per-currency reconciliation (Day 33). Single-currency entries are now the rule. When FX arrives, a cross-currency transfer becomes two entries via an FX position account, or the trigger changes to balance per currency (`GROUP BY currency`). That decision belongs in the multi-currency item on KAN-194.

## Missing tests
Unchanged: put the probes from the first review into the T5 script. The mixed-currency probe is now part of the set.

## What you have to correct
Nothing.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-199 | A1 🔵 | Locale-independent number format in ORA-20010 |
| KAN-200 | A2 🟡 | Reject new lines on an already-posted entry |
| KAN-201 | A3 🟡 | One-statement posting contract + JDBC batch proof |
| KAN-198 | T2 A1 | Line currency must match its ledger account |

## What you did well
- **Chose the right currency rule for today** (`:31`, `:36`): single-currency entries instead of jumping to per-currency balancing. It's the simpler invariant, it matches the deferred multi-currency scope, and it fails closed.
- **The new failure is visible in the error** (`:40`): `currencies=2` tells an engineer straight away why `debits=100, credits=100` was still rejected. Without it, that message would look like a bug in the trigger.

## Requirements checklist (KAN-190)
- [x] Compound trigger on `journal_lines`, AFTER INSERT: `:5-7`; `ENABLED`, `VALID`
- [x] Collect entry ids in AFTER EACH ROW: `:13-16`
- [x] AFTER STATEMENT: debits = credits and ≥ 2 lines per entry: `:18-45`; balanced 100/100 → `2 rows created`
- [x] `RAISE_APPLICATION_ERROR(-20010, …)` naming entry id and both sums: `:37-40`; `debits=100, credits=99.9999, lines=2, currencies=1`
- [x] PL/SQL ends with `/` on its own line; Flyway applies it: `:48`

**Parent DONE WHEN item owned by T3**
- [x] "An unbalanced entry is rejected by a constraint or trigger, not by application code": met, including mixed-currency entries. The formal proof is T5.

## Questions to reflect on
1. Before FX exists, what should the Transaction Service do when a customer asks to move money between a USD and a JPY account: reject at the API, or post two entries? Which service decides?
2. Which of your T5 probes would have caught the four typos, and how long would that run have taken compared with a review cycle?
