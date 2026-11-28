# Code Review: Day 7 / T4 (KAN-163): account status transition trigger
**Date**: 2026-11-29 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 1 (+ V001, V002, the T1 FSM table as context)

**Scope**: `services/account-service/src/main/resources/db/migration/V003__account_status_transitions.sql` (untracked; no commits under KAN-163).
**How it was checked**: V001 + V002 applied as written to a throwaway `postgres:15-alpine` (same image as compose). V003 applied as written, then *copies* were patched one error at a time, followed by probing UPDATEs. The container was removed afterwards and your file was not changed.

## Summary
**Verdict**: 🔴 Needs rework · **Requirements**: 5/7 met (7/7 once F1 + F2 are fixed) · **Findings**: fix now 🔴 1 · 🟠 1 · 🟡 1 · advanced (out of scope) 🟡 3 · 🔵 1 → KAN-181…184

The structure is right. It's a `BEFORE UPDATE OF status` row trigger with an early return for "no change", a separate terminal-state check for `closed`, a `NOT IN` list of pairs, a real SQLSTATE and `status_changed_at` set in the trigger. That is the textbook shape. But the file doesn't run (four kinds of syntax error), and once it does, **the logic is backwards**. The pairs are compared as `(NEW, OLD)` but written as `(from, to)`. So the one legal move you tested, `pending_activation → active`, is rejected, and the illegal `active → pending_activation` goes through. The list also isn't your T1 table: it has 5 pairs instead of 12, and two of them (`active → closed`, `frozen → closed`) are exactly what T1 forbids. The main lesson: **the trigger *is* the FSM. Copy it from the table one row at a time, in the same order, and test one allowed and one forbidden move before you call it done.**

## Earlier findings
No earlier review covered V003. Day-review item "FSM needs `closing`" (`day-07-review.md`) was fixed in T1 (`docs/services/account/overview.md:2195,2207`), but the trigger doesn't use `closing` yet (F1).

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 1 | Reversed pairs; allows closing a frozen account and skipping settlement (F1) |
| Architecture & patterns | 4 | Right pattern: DB-enforced FSM, terminal-state guard, SQLSTATE |
| Code quality | 2 | Does not compile (F2); formatting (F3) |
| Naming & structure | 4 | `V003__…`, `trg_` prefix, verb-first function name |
| Tests | n/a | Owned by T5. Required cases are listed below |
| Security | 4 | No dynamic SQL, not `SECURITY DEFINER`, correct |
| Infrastructure | n/a | |
| Observability & ops | 3 | Error names both states; no constraint name for the app to map (A1) |
| Documentation & collaboration | 3 | No comment linking the list to the T1 table (F3) |
| System architecture | 3 | FSM exists in 3 copies; trigger can't check Ledger preconditions (A1, A2) |

## Findings

### F1. 🔴 The transition list is reversed and does not match the T1 FSM
**Where**: `V003__account_status_transitions.sql:13-19`
**Category**: Banking correctness

**What's wrong**
```sql
IF (NEW.status, OLD.status) NOT (       -- (to, from)
 ('pending_activation', 'active'),      -- written as (from, to)
 ('active', 'frozen'), ('frozen', 'active'),
 ('active', 'closed'), ('frozen', 'closed')
```
Two separate problems:
1. **Order.** The tuple on the left is `(NEW, OLD)` = *(to, from)*. Every pair in the list is written *(from, to)*. Row-value comparison is positional, so each pair is read backwards. Proved on a patched copy:
   ```
   UPDATE … SET status='active'   (pending_activation → active, legal)
   ERROR:  illegal account status transition pending_activation -> active
   UPDATE … SET status='pending_activation'   (active → pending_activation, illegal)
   UPDATE 1
   ```
   `active ↔ frozen` only "works" because it's in the list in both directions.
2. **Content.** Your T1 table (`docs/services/account/overview.md:2224-2237`) has 12 rows. The list has 5:
   - **Missing (9):** `pending_activation → closed`, `active → dormant`, `active → closing`, `dormant → active`, `dormant → frozen`, `dormant → closing`, `closing → active`, `closing → frozen`, `closing → closed`. Proved: `active → dormant` and `active → closing` are rejected, so with this trigger **no customer could ever close an account**, because the only way into `closed` is through `closing`.
   - **Present but forbidden by T1 (2):** `active → closed` skips the settlement step. `frozen → closed` closes an account under a legal hold. Your own design decision (`overview.md:2243`) says "During a legal hold the funds must not move."

**Why it matters (explained)**
A database trigger is the last line of defence. It's there to stop the bug in the application, so a trigger with the wrong list is worse than no trigger, because everyone trusts it. Real failure scenarios with this list (after the syntax fix):
- A back-office tool closes a frozen account (`frozen → closed`). A court order says those funds must stay put. The settlement job sees `closed` and the balance is paid out or written off. That's a breach of the hold, and the bank is liable for the amount.
- `active → closed` skips `closing`, so pending card authorisations and incoming transfers are still in flight when the account is closed. Money then arrives at a closed account and has to be manually returned or suspended. That's an operations incident, and in some places a regulatory complaint.
- Every new account is stuck in `pending_activation` forever, because `pending_activation → active` is rejected. Onboarding is down.

The FSM is the spec. The doc, the trigger and later the Java enum are three copies of the same table, and they must agree row for row (A1 below).

**How to fix**
Write the pairs as `(OLD, NEW)` and copy them from the T1 table, one row per line, in the same order:
```sql
IF (OLD.status, NEW.status) NOT IN (
    ('pending_activation', 'active'),
    ('pending_activation', 'closed'),
    ('active',             'frozen'),
    ('active',             'dormant'),
    ('active',             'closing'),
    ('dormant',            'active'),
    ('dormant',            'frozen'),
    ('dormant',            'closing'),
    ('frozen',             'active'),
    ('closing',            'active'),
    ('closing',            'frozen'),
    ('closing',            'closed')
) THEN
```
Then check by counting: 12 rows in the doc table, 12 lines here, no line starts with `'closed'`.

**Learn more**
- PostgreSQL row constructor comparison (`(a, b) IN ((…), …)` is positional): docs §9.24 "Row and Array Comparisons"
- Finite state machines as *data* (transition tables), not scattered `if`s
- Legal holds / garnishment and why frozen funds must not move

### F2. 🟠 V003 does not apply: four kinds of syntax error
**Where**: `V003__account_status_transitions.sql:5,6,10,11,13,21,22,24,25`
**Category**: Code quality (SQL)

**What's wrong**
As written:
```
ERROR:  syntax error at or near "IF"
LINE 6:  END IF
```
Patching a copy one error at a time showed:
1. **Missing `;`** after every PL/pgSQL statement: `RETURN NEW` (`:5,25`), `END IF` (`:6,11,22`), the `RAISE … USING …` statements (`:10,21`), `NEW.status_changed_at := now()` (`:24`). In PL/pgSQL (unlike plain SQL in psql) every statement inside `BEGIN … END` ends with `;`.
2. **`NOT (`** (`:13`) should be **`NOT IN (`**:
   `ERROR: syntax error at or near "(" LINE 13: IF (NEW.status, OLD.status) NOT (`
3. **`USING ERRCODE 'check_violation'`** (`:21`) is missing `=`. Line 10 has it right:
   `ERROR: syntax error, expected "=" at or near "'check_violation'"`

With those three patched, the function and trigger are created (and then F1 shows up).

**Why it matters (explained)**
This is the third migration in a row that went to review without running (T2 and T3 had the same problem). Flyway runs at service startup. A migration that doesn't parse means the Account Service won't start in any environment, and someone has to hotfix it under pressure. PL/pgSQL has an extra trap: the function body is a string (`$$ … $$`), so most IDEs don't check it. **Only running it tells you.**

**How to fix**
Fix the three issues above, then run all three files against an empty database (30 seconds) before asking for review:
```bash
docker run -d --rm --name pg-check -e POSTGRES_PASSWORD=x postgres:15-alpine && sleep 5
cat services/account-service/src/main/resources/db/migration/V00*.sql \
  | docker exec -i pg-check psql -U postgres -v ON_ERROR_STOP=1
docker rm -f pg-check
```
No `ERROR` line means it's ready. Better still, add one allowed and one forbidden UPDATE to that check (see "Missing tests").

**Learn more**
- PostgreSQL 15 docs: PL/pgSQL "Structure of PL/pgSQL", "Errors and Messages" (`RAISE … USING`)
- `plpgsql_check` extension: static checking for PL/pgSQL bodies

### F3. 🟡 Make the FSM readable and traceable
**Where**: `V003__account_status_transitions.sql:1-32`
**Category**: Docs / Code quality

**What's wrong**
- No header comment saying what this enforces or where the source of truth is. In six months someone will "just add" a pair here and not update the doc.
- Indentation is mixed (1, 4, 6, 7 spaces). The pairs aren't aligned, so you can't scan "from" and "to" as columns. That's how F1 slipped through.
- `:=now()` without spaces; blank lines inside `$$ … $$` at the end.
- Message wording: `'closed accounts can not be reopened'`. The plan says "cannot", and the message doesn't say what was attempted. On-call engineers search logs for these strings, so make them consistent and complete.

**Why it matters (explained)**
A migration is read many more times than it is written: in reviews, incidents and audits. An auditor asking "where is it enforced that a closed account can't be reactivated?" should be able to open one file and see the rule, with a pointer to the documented policy.

**How to fix**
```sql
-- Enforces the account status FSM.
-- Source of truth: docs/services/account/overview.md, "Allowed transitions".
-- Any change here must change that table (and the Java enum) in the same commit.
CREATE FUNCTION enforce_account_status_transition() …
    IF OLD.status = 'closed' THEN
        RAISE EXCEPTION 'closed accounts cannot be reopened (closed -> %)', NEW.status
            USING ERRCODE = 'check_violation';
```
Use 4-space indentation throughout and the aligned list from F1.

### F4. 🟡 Advanced (**KAN-183**): The application won't be able to tell an illegal transition apart from any other CHECK violation
**Where**: `V003__account_status_transitions.sql:10,21`
**Category**: Architecture / Observability

**What's wrong**
`ERRCODE = 'check_violation'` (SQLSTATE 23514) is correct, as the hint asked. But every CHECK in V001 (`ck_accounts_status`, `ck_accounts_closed_consistency`, `ck_accounts_currency`, …) raises the same 23514. On Day 21 your `@RestControllerAdvice` will get a Hibernate `ConstraintViolationException` and has to decide between 409 Conflict ("account is frozen, you can't do that now", a business-state conflict) and 500 (a bug that sent an invalid value). With SQLSTATE alone, it can't.

**Why it matters (explained)**
Clients and support depend on precise errors. "409: illegal account status transition frozen -> closing" tells the caller to release the hold first. A generic 500 sends a ticket to on-call. PostgreSQL lets a `RAISE` carry a constraint name, which JDBC exposes (`ServerErrorMessage.getConstraint()`) and Hibernate puts in `ConstraintViolationException.getConstraintName()`. Verified on PostgreSQL 15:
```
ERROR:  23514: illegal account status transition frozen -> closed
CONSTRAINT NAME:  ck_accounts_status_transition
```

**How to fix**
```sql
RAISE EXCEPTION 'illegal account status transition % -> %', OLD.status, NEW.status
    USING ERRCODE = 'check_violation', CONSTRAINT = 'ck_accounts_status_transition';
```
Use the same `CONSTRAINT` on the `closed` branch (or `ck_accounts_closed_terminal`). Day 21 then maps by constraint name: `ck_accounts_status_transition` → 409 `ProblemDetail`.

**Learn more**
- PostgreSQL 15 `RAISE … USING` options (`ERRCODE`, `CONSTRAINT`, `DETAIL`, `HINT`)
- RFC 9457 (formerly RFC 7807) Problem Details, `type` per error kind

### F5. 🔵 Advanced (**KAN-184**): Small polish on the trigger
**Where**: `V003__account_status_transitions.sql:4,24,30-32`
**Category**: Code quality

- **`WHEN` clause.** `CREATE TRIGGER … FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status) EXECUTE FUNCTION …` skips calling the function at all for a no-op `SET status = status`, which Hibernate does when it updates all columns. Your early `RETURN NEW` stays as a second guard. Optional.
- **`status_changed_at` on INSERT is NULL.** Probe: a new account has `status_changed_at = NULL`. Either document "NULL = never changed since opening" or set `DEFAULT now()` in a later migration. Decide once, so the Day 21 mapping and reports agree.
- **`now()` is the transaction start time**, not the wall clock. That's good: `status_changed_at`, `closed_at` and `updated_at` set in one transaction get the same instant. Keep it; just know why.

## What you have to correct
1. **F2**: add the missing `;` after every PL/pgSQL statement, change `NOT (` to `NOT IN (` and `USING ERRCODE 'check_violation'` to `USING ERRCODE = 'check_violation'`.
2. **F1**: compare `(OLD.status, NEW.status)` and replace the list with the 12 rows of the T1 table (remove `active → closed` and `frozen → closed`).
3. **F3**: add the header comment pointing to the T1 table, use 4-space indentation, align the pairs, and change the message to `closed accounts cannot be reopened (closed -> %)`.
4. Run V001–V003 against an empty `postgres:15-alpine` with at least `pending_activation → active` (must succeed) and `frozen → closed` (must fail) **before** the re-review.

## Advanced (out of scope, not blocking T4)
These go beyond the day plan, so they are tickets on the Advanced Pass epic (no sprint), linked to KAN-167:

| Ticket | Finding | Topic |
|---|---|---|
| KAN-181 | A1 + Missing tests | Testcontainers trigger tests + 36-pair FSM equality with the Java enum |
| KAN-182 | A2 | Account closure saga: Ledger confirms zero balance before `closing → closed` |
| KAN-183 | F4 | `CONSTRAINT = …` on the trigger's `RAISE` for 409 mapping |
| KAN-184 | F5 | Trigger `WHEN` clause; meaning/default of `status_changed_at` on INSERT |
| KAN-180 | Production gaps | Closed accounts read-only at DB level |

## Architecture review (whole application)

The trigger fits the design well. The database enforces the *shape* of the lifecycle (which moves exist), so no application bug, batch job or psql session can break it. Row locking makes it race-safe: under READ COMMITTED a concurrent `UPDATE` waits for the row lock and the trigger sees the latest committed `OLD`, so two operators can't both "win" (e.g. freeze and close at once). Two system-level points:

### A1. 🟡 Advanced (**KAN-181**): The FSM exists in three copies with nothing keeping them equal
**Where**: `docs/services/account/overview.md:2224-2237`, `V003…sql:13-19`, `V001…sql:24` (`ck_accounts_status`), and the future Java `AccountStatus` enum (T6 / Day 21)
**Category**: Architecture (system)

**What's wrong / why it matters**: F1 is exactly this failure. The doc and the trigger already disagree on day one. When the Java domain model gets `canTransitionTo()` on Day 21 there will be a fourth copy. If the Java FSM allows a move the trigger rejects, users get a 500. If the trigger allows a move Java forbids, ops scripts can do it.
**Recommended design**: keep the trigger as the authority. On Day 21 add **one parameterised Testcontainers test** that loops over all 36 `(from, to)` pairs and asserts that the DB result (success / 23514) equals `AccountStatus.canTransitionTo()`. One test, every disagreement caught. An alternative is a reference table `account_status_transitions(from_status, to_status)` that the trigger queries, with Java loading it. That's more flexible, but it makes the FSM *data* that can be changed without a migration review, which is usually not what a bank wants. Recommend the test.
**When**: before the Account Service domain code (Day 21).

### A2. 🟡 Advanced (**KAN-182**): `closing → closed` is a Ledger precondition the trigger cannot check
**Where**: `V003…sql` (`closing → closed`), `docs/services/account/overview.md:2237` ("Balance paid out and all pending transactions finished")
**Category**: Architecture (system)

**What's wrong / why it matters**: the trigger can only see the `accounts` row. "Balance is zero and nothing is pending" lives in the Ledger (Oracle, another service, ADR-005/ADR-010). So the DB will happily accept `closing → closed` with €500 still on the account. That's correct for database-per-service, but it means the *closure saga* must own that guarantee, and the docs don't say so yet.
**Recommended design**: document in `docs/patterns/saga-pattern.md` (or the account overview) an `AccountClosure` saga: `closing` → Ledger confirms zero total/pending/hold (gRPC, with idempotency key) → Account sets `closed` + `closed_at` in one transaction → outbox `AccountClosed` event. If the Ledger check fails or times out, stay in `closing`. Never guess.
**When**: before the Transaction/Ledger closure flow is built.

| Issue | Files / docs / ADRs to change | Priority |
|---|---|---|
| A1 FSM copies drift (KAN-181) | Day 21 test class; `overview.md` note "trigger is authoritative" | advanced; before Account Service domain code (Day 21) |
| A2 closure precondition in Ledger (KAN-182) | `docs/patterns/saga-pattern.md`, `docs/services/account/overview.md` | advanced; before closure flow is built |

## Missing tests
Advanced: **KAN-181** (automated tests are not in the day plan). For T5, the first five rows double as the manual psql probes.

| Test class | Test case | Scenario | Why |
|---|---|---|---|
| `AccountStatusTriggerIT` | `update_whenPendingToActive_thenSucceedsAndSetsStatusChangedAt` | `pending_activation → active` | Would have caught F1 (reversed pairs) |
| `AccountStatusTriggerIT` | `update_whenActiveToPending_thenRejected23514` | reverse of a legal move | Proves direction matters |
| `AccountStatusTriggerIT` | `update_whenFrozenToClosed_thenRejected` | legal-hold bypass | The money-loss case in F1 |
| `AccountStatusTriggerIT` | `update_whenActiveToClosingToClosed_thenSucceeds` | normal closure path (with `closed_at`) | Customers must be able to close |
| `AccountStatusTriggerIT` | `update_whenClosedToAnything_thenRejectedWithTerminalMessage` | `closed → active` | Terminal state |
| `AccountStatusTriggerIT` | `update_whenStatusUnchanged_thenAllowedAndStatusChangedAtUntouched` | `SET status = status` | Hibernate full-row updates |
| `AccountStatusTriggerIT` | `allPairs_matchDomainFsm` (parameterised, 36 cases) | every from/to | A1 |

## What you did well
- **Terminal state checked first, separately** (`:8-11`). `closed` gets its own clear message instead of a generic "illegal transition". That's exactly how support wants it.
- **Early return for "no change"** (`:4-6`). Without it, Hibernate's full-row updates would fail on every save of a non-status field. You handled a real ORM interaction before writing any Java.
- **Real SQLSTATE** (`USING ERRCODE = 'check_violation'`, `:10`). Errors become machine-mappable, not just text. Verified: `ERROR: 23514`.
- **`BEFORE UPDATE OF status … FOR EACH ROW`** (`:30-32`). It's the right timing (BEFORE, so `NEW.status_changed_at` can be modified) and the right granularity (row, so `OLD`/`NEW` exist), and it only fires when `status` is touched.
- **`status_changed_at` set by the DB** (`:24`), not trusted from the app. The timestamp can't be faked or forgotten.
- **Plain `CREATE FUNCTION`, not `CREATE OR REPLACE`.** In a versioned migration, failing loudly if the function exists is correct. Changes come in a new V-file.

## Requirements checklist (KAN-163)
- [x] PL/pgSQL trigger function + `BEFORE UPDATE OF status ON accounts` trigger: `:1-3,29-32` (after F2 fix)
- [x] Status unchanged → allow: `:4-6`, probe "same status, other column" → `UPDATE 1`
- [x] `OLD.status = 'closed'` → reject: probe `closed → active` → `ERROR: 23514: closed accounts can not be reopened`
- [ ] Pair not in T1 table → reject: **not met** (F1: reversed, 5 of 12 pairs, 2 forbidden pairs allowed)
- [x] Error names both states: `illegal account status transition pending_activation -> frozen` (closed branch: see F3)
- [x] Sets `status_changed_at = now()` on a real change: probe showed it set on ACC2/ACC3, NULL where no change
- [ ] **Applies cleanly**: not met (F2), which blocks T5's "Verify: applied and exercised"

**Parent DONE WHEN items owned by T4**
- [ ] "closed → anything is rejected; unknown transitions are rejected" (T4/T5): closed ✅, unknown ❌ (F1). Re-check in T5.

## Production-readiness gaps
- Closed accounts are only protected on `status`; other columns can still change. Tracked as advanced **KAN-180**.
- No status history (who / why / when for each transition). Deferred; reason codes and maker-checker for unfreeze are on the Deferred list.
- No automated migration test in CI (Testcontainers). Deferred.

## Learning plan from this review
1. **PL/pgSQL basics: statements, `;`, `RAISE … USING`.** Every DB rule you write this project depends on it. PostgreSQL 15 docs ch. 43 "PL/pgSQL".
2. **Row constructor comparisons.** `(a,b) IN (…)` is positional; that's the bug in F1. Docs §9.24.
3. **Mapping DB errors to HTTP.** SQLSTATE + constraint name → RFC 9457 `ProblemDetail`. Spring `ProblemDetail` docs + PostgreSQL `RAISE … CONSTRAINT`.
4. **Sagas for account closure.** Why the DB can't check another service's balance. `docs/patterns/saga-pattern.md`; Chris Richardson, *Microservices Patterns*, ch. 4.

## Questions to reflect on
1. If you'd tested just one UPDATE, `pending_activation → active`, which of F1's problems would it have caught? What's the smallest set of probes that catches all of them?
2. An ops engineer runs `UPDATE accounts SET status = 'active' WHERE status = 'frozen'` for 10,000 rows, and row 9,999 is actually `closed`. What happens to the other 9,999 updates, and why is that good?
3. Two operators, at the same moment: one sets `active → frozen`, the other `active → closing`. Walk through what the trigger sees for the second one. Does the result match your FSM?
4. `closing → closed` succeeds while the Ledger still shows a balance. Whose bug is that, and where should the check live?
