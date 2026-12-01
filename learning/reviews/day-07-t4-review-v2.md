# Code Review: Day 7 / T4 (KAN-163): account status transition trigger, re-review
**Date**: 2026-11-29 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 1 · **Previous review**: [`day-07-t4-review.md`](day-07-t4-review.md)

**Scope**: `services/account-service/src/main/resources/db/migration/V003__account_status_transitions.sql` (untracked; no commits under KAN-163).
**How it was checked**: V001 → V003 applied as written to a throwaway `postgres:15-alpine` with `ON_ERROR_STOP=1`. Then a script tried **all 36 `(from, to)` pairs** on fresh rows and recorded success or SQLSTATE and message. The container was removed afterwards and your file was not changed.

## Summary
**Verdict**: 🟡 Ready after fixes (one small fix, nothing blocking) · **Requirements**: 7/7 met · **Findings**: fix now 🔴 0 · 🟠 0 · 🟡 1 · advanced: none new

That's a big jump from v1. The migration applies cleanly, and the trigger now accepts **exactly** the 12 transitions of the T1 table and rejects the other 18 real changes with SQLSTATE 23514. That was proved over every pair, not just a sample. You also did two of the advanced items early: the `CONSTRAINT` name on both `RAISE`s (KAN-183) and the trigger `WHEN` clause (half of KAN-184). The only thing left is the traceability part of F3: a header comment pointing to the FSM table, plus consistent indentation. The lesson of this round: once the trigger was a literal copy of the table, it was right on the first run. **Keeping the spec and the code in the same shape makes bugs visible.**

## Earlier findings
| Finding (day-07-t4-review) | Status |
|---|---|
| F1 🔴 reversed pairs / list ≠ T1 | ✅ fixed: `(OLD.status, NEW.status)` + 12 rows in T1 order (`:13-26`). 36-pair test: 12 allowed = T1, 18 rejected, 6 no-ops allowed |
| F2 🟠 does not apply | ✅ fixed: `V001-V003 APPLY OK` |
| F3 🟡 readable / traceable | ⚠️ partly: pairs aligned ✅, "cannot" ✅; **header comment missing**, indentation mixed (F1 below) |
| F4 🟡 Advanced (KAN-183) constraint name | ✅ done early: `:10,28`, verified `CONSTRAINT NAME: ck_accounts_status_transition`. KAN-183 can go to Done (see chat) |
| F5 🔵 Advanced (KAN-184) | ⚠️ half: `WHEN (NEW.status IS DISTINCT FROM OLD.status)` ✅ (`:38`); `status_changed_at` on INSERT still undecided. KAN-184 stays open |
| A1 / A2 (KAN-181, KAN-182) | ⏳ advanced, not due yet |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 5 | FSM enforced exactly: legal-hold bypass and settlement skip are rejected |
| Architecture & patterns | 5 | DB-enforced FSM, terminal-state guard, named constraint for error mapping |
| Code quality | 4 | Correct; indentation of `END IF`/`RETURN` inconsistent (F1) |
| Naming & structure | 5 | `V003__…`, `trg_…`, `ck_accounts_status_transition` |
| Tests | n/a | Manual probes are T5; automated tests are KAN-181 |
| Security | 5 | No dynamic SQL, not `SECURITY DEFINER` |
| Infrastructure | n/a | |
| Observability & ops | 5 | Error names both states + SQLSTATE + constraint name |
| Documentation & collaboration | 3 | No pointer from the trigger to the FSM doc (F1) |
| System architecture | 4 | Open items are advanced (KAN-181, KAN-182) |

## Findings

### F1. 🟡 Still no link from the trigger to the FSM table; indentation mixed
**Where**: `V003__account_status_transitions.sql:1` (no header), `:6,11,29,32` (`END IF;` / `RETURN NEW;` at column 0)
**Category**: Docs / Code quality

**What's wrong**
The list is now perfectly aligned. But nothing in the file says it is a copy of `docs/services/account/overview.md` "Allowed transitions", or that both must change together. Four lines also sit at column 0 while their `IF` is indented by 4 (probably the IDE formatter):
```sql
    IF NEW.status = OLD.status THEN
        RETURN NEW;
END IF;
```

**Why it matters (explained)**
The trigger and the doc table are two copies of one rule (A1 / KAN-181 adds the Java enum as a third). The next person to add a state, say `escheated` for unclaimed funds handed to the state, will open this file, not the doc. Without a pointer, they'll update one copy, which is exactly how v1's F1 happened. Auditors also ask "where is this policy enforced?" A comment answers that both ways. Misaligned `END IF` makes the block structure harder to read when the next condition is added.

**How to fix**
```sql
-- Enforces the account status FSM (Day 7, KAN-163).
-- Source of truth: docs/services/account/overview.md, "Allowed transitions" (12 rows).
-- Change that table, this list and the Java AccountStatus enum in the same commit.
CREATE FUNCTION enforce_account_status_transition()
```
Indent `END IF;` and the final `RETURN NEW;` to match their block (4 spaces). If IntelliJ keeps undoing it, set *Settings → Editor → Code Style → SQL → PostgreSQL* or wrap the body in `-- @formatter:off/on`.
Optional, same edit: `'closed accounts cannot be reopened (closed -> %)', NEW.status` so the log says what was attempted.

**Learn more**
- "Docs as code": keeping specs and enforcement side by side
- PostgreSQL `COMMENT ON FUNCTION`, which stores the pointer in the catalog too, visible in `\df+`

## Architecture review (whole application)
Nothing new. The trigger now does its job in the system design: the database enforces which moves exist, and the business preconditions (zero balance before `closed`) stay with the closure saga (KAN-182). One note to remember for Day 21: with the `WHEN` clause, a Hibernate update that doesn't change `status` never calls the function. So the early `IF NEW.status = OLD.status THEN RETURN NEW` is now a pure safety net. Keep it, because it protects the function if someone recreates the trigger without `WHEN`.

| Issue | Files / docs / ADRs to change | Ticket | Priority |
|---|---|---|---|
| FSM copies drift (A1) | Day 21 test class | KAN-181 | advanced; before Day 21 |
| Closure precondition in Ledger (A2) | `docs/patterns/saga-pattern.md` | KAN-182 | advanced; before closure flow |

## Missing tests
Unchanged: see [v1](day-07-t4-review.md#missing-tests), advanced **KAN-181**. Today's 36-pair run is the manual version of `allPairs_matchDomainFsm`, so reuse the script for T5.

## What you have to correct
1. **F1**: add the 3-line header comment pointing to the FSM table, and indent `END IF;` / the final `RETURN NEW;` to their block (`:6,11,29,32`).
2. Then T5: run Flyway (`migrate` + `info`) and paste the probe errors on KAN-164.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Status |
|---|---|---|
| KAN-180 | Closed accounts read-only at DB level | open |
| KAN-181 | Trigger tests + FSM equality with Java enum | open |
| KAN-182 | Closure saga with Ledger zero-balance check | open |
| KAN-183 | Constraint name on trigger errors | **done in this change**, ready to close |
| KAN-184 | `WHEN` clause ✅ · `status_changed_at` on INSERT ⏳ | open (half done) |

## What you did well
- **Exact copy of the spec** (`:13-26`): same 12 rows, same order as `overview.md:2226-2237`, aligned in two columns. The 36-pair run matched the table with zero differences.
- **Fixed the root cause, not the symptom.** You switched to `(OLD.status, NEW.status)` instead of reversing every pair, so the code now reads the way people talk: "from → to".
- **Named constraint on both errors** (`:10,28`). Day 21 can map `ck_accounts_status_transition` → 409 without parsing messages. That's ahead of plan.
- **`WHEN (NEW.status IS DISTINCT FROM OLD.status)`** (`:38`). It uses `IS DISTINCT FROM` (NULL-safe) rather than `<>`. That's the right habit even though `status` is `NOT NULL`.
- **`status_changed_at` set only on real changes**: verified set on all 12 allowed moves and untouched on the 6 no-op updates.

## Requirements checklist (KAN-163)
- [x] PL/pgSQL function + `BEFORE UPDATE OF status ON accounts` trigger: `:1-39`, applies cleanly
- [x] Status unchanged → allow: 6/6 no-op updates succeed (`WHEN` clause + early return)
- [x] `OLD.status = 'closed'` → reject: 5/5 `closed → x` give `23514 closed accounts cannot be reopened`
- [x] Pair not in T1 → reject: 13/13 other illegal pairs give `23514 illegal account status transition <from> -> <to>`, incl. `frozen -> closed`, `active -> closed`
- [x] Error names both states: e.g. `illegal account status transition pending_activation -> frozen`
- [x] `status_changed_at = now()` on real change: set on all 12 allowed transitions
- [x] Applies: V001–V003 apply with `ON_ERROR_STOP=1` (Flyway run itself is T5)

**Parent DONE WHEN item owned by T4**
- [x] "closed → anything is rejected; unknown transitions are rejected" (T4/T5): proved over all 36 pairs. T5 repeats it via Flyway on `accounts_db`.

## Production-readiness gaps
Unchanged from v1: status history (who / why), closed-row immutability (KAN-180), automated migration tests in CI (KAN-181).

## Learning plan from this review
1. **Exhaustive testing of small state spaces.** 6 states = 36 pairs, so test them all rather than sampling. Property-based / table-driven tests (JUnit 5 `@ParameterizedTest`).
2. **PostgreSQL trigger `WHEN` conditions vs logic in the function.** Docs: `CREATE TRIGGER`, "WHEN condition".

## Questions to reflect on
1. Your 36-pair check passed today. What would catch it if someone adds a 7th state to the CHECK constraint but forgets the trigger?
2. With the `WHEN` clause in place, can the early `RETURN NEW` ever run? When would you be glad it's there?
3. A frozen account is under a court order and the customer dies. Which transitions does your FSM allow, and who needs KAN-178?
