# Code Review: Day 8 / T4 (KAN-191): grant LEDGER_APP only SELECT and INSERT on the journal
**Date**: 2026-12-03 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 1 (plus V001–V003, the T0 init script, `docs/services/ledger/overview.md` "Grants")

**Scope**: `services/ledger-service/src/main/resources/db/migration/V004__grants_ledger_app.sql` (untracked; no `KAN-191` commits). Jira status: **Done**.
**How it was checked**: throwaway `gvenzl/oracle-free:23.26.4-slim` with the committed T0 init script. **Flyway 13.13.0** applied V001–V004 **as-is**. Then `flyway repair` and a copy of V004 with **only the table-name typo fixed**, followed by 14 probes as `LEDGER` and `LEDGER_APP`. The container and network were removed. Your file was not changed.

## Summary
**Verdict**: 🟡 Ready after fixes.
**Requirements**: 1/4 met as-is (3/4 with the typo fixed; the comment requirement is still open)
**Findings**: fix now 🔴 0 · 🟠 1 · 🟡 1 · 🔵 1 · advanced 🟡 1 · 🔵 1

The grant *design* is exactly right. With the typo fixed, `LEDGER_APP` can SELECT and INSERT the journal, and every UPDATE or DELETE on `journal_entries` and `journal_lines` is refused by Oracle itself. But the file as written **does not apply**. `ledger_acounts` (one `c`) on line 2 fails with `ORA-00942`, Flyway marks V004 `Failed`, and `LEDGER_APP` ends up with **no grants at all**. The ticket is marked Done, but its first command fails. The lesson from T2/T3 again: **run the migration before you call it done**. A grant you haven't seen in `user_tab_privs` doesn't exist.

## Earlier findings
No earlier T4 review. The T3 reviews applied an earlier V004 as a side effect ("Successfully applied 4 migrations"). The file has been edited since, and the typo came in with that edit.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 4 | Journal append-only for the app (proven); table-wide UPDATE on accounts (A1) |
| Architecture & patterns | 5 | Owner/app split, grants in a migration run by the owner |
| Code quality | 2 | Migration doesn't apply (F1) |
| Naming & structure | 4 | File name follows `V{n}__…`; layout nits (F3) |
| Tests | n/a | Proved in T5 |
| Security | 4 | Least privilege on the journal; column scope and roles are advanced (A1, A2) |
| Infrastructure | n/a | |
| Observability & ops | n/a | |
| Documentation & collaboration | 2 | Comment doesn't answer the question asked, and overstates the protection (F2) |
| System architecture | 4 | Fits the overview's Grants section for today's three tables |

## Findings

### F1. 🟠 `ledger_acounts` typo: V004 fails and LEDGER_APP gets no privileges
**Where**: `V004__grants_ledger_app.sql:2`
**Category**: Code quality

**What's wrong**
```sql
GRANT SELECT, INSERT,UPDATE ON ledger_acounts TO ledger_app;
```
Proof (as-is):
```
Migrating schema "LEDGER" to version "004 - grants ledger app"
Message    : ORA-00942: table or view "LEDGER"."LEDGER_ACOUNTS" does not exist
| Versioned | 004     | grants ledger app          | SQL  | … | Failed  | No       |
```
As `LEDGER_APP` afterwards, every statement fails, including the SELECT and INSERT the service needs:
```
select count(*) from ledger.journal_lines
ORA-00942: table or view "LEDGER"."JOURNAL_LINES" does not exist
```

**Why it matters (explained)**
A Flyway script runs top to bottom and stops at the first error. Line 2 is the first statement, so lines 3–4 never run either. On Oracle, each GRANT commits on its own. If the typo had been on line 4, lines 2–3 *would* have been applied, and the history would still say `Failed`. That "half-applied" state is why you need `flyway repair` plus manual cleanup (the T5 hint).

Failure scenario: you deploy, the Ledger service starts as `LEDGER_APP`, and the first posting fails with ORA-00942 ("table does not exist"). That message makes the on-call engineer look for a missing table, not a missing grant. Oracle deliberately hides objects you have no privilege on, so a missing grant and a missing table look the same.

**How to fix**
`ledger_accounts`. With only that change: `Successfully applied 1 migration … now at version v004`, and all 4 rows are `Success`. If you already ran it against a dev DB: fix the file, `flyway repair`, `flyway migrate`.

**Learn more**: Flyway `repair` and failed-migration handling on databases without transactional DDL; Oracle ORA-00942 vs ORA-01031 (object hiding).

### F2. 🟡 The comment doesn't answer the question asked, and overstates what grants protect
**Where**: `:1`
**Category**: Docs

**What's wrong**
```sql
-- we dont allow any one  to delete or edi journal entrie or journal lines if it modified manually we cant track all the thingss
```
The requirement is *"why grants were chosen over an immutability trigger (or both)"*. The comment explains why immutability matters, but not why grants rather than a trigger. And "we don't allow anyone" is not true: the schema owner `LEDGER` can still UPDATE and DELETE (proved in day-08-t3-review, probe P9). Grants only restrict `LEDGER_APP`. There are also typos ("edi", "entrie", "thingss", "any one").

**Why it matters (explained)**
A migration's comment is the design record auditors and future engineers read. Saying "nobody can edit the journal" when the owner can is a false control statement. In a bank audit, a claimed control that isn't real is a finding against the team. A precise comment states the scope (*who* is blocked) and the trade-off. Grants are enforced by Oracle with zero runtime cost, give a clear error, and can't be skipped by app code, but they don't bind the owner. A trigger binds the owner too, but the owner can disable it. That's why the overview plans both (immutability trigger = KAN-194).

**How to fix**
```sql
-- Least privilege for the application user: the journal is append-only for LEDGER_APP
-- (SELECT, INSERT; no UPDATE/DELETE), enforced by Oracle, not by code. Grants chosen
-- over a trigger: no runtime cost and nothing to disable. They don't bind the owner
-- LEDGER; an owner-level immutability trigger is deferred (KAN-194).
```

**Learn more**: preventive controls and their scope; "segregation of duties" between schema owner and application user.

### F3. 🔵 Layout
**Where**: `:2` (`INSERT,UPDATE` without a space), `:4` (no newline at end of file)
**Category**: Code quality

Small, but it's the same nit as T2/T3. Fix it now, together with F1, before the checksum is frozen.

## Architecture review (whole application)
With the typo fixed, the privileges are exactly what the overview's "Grants" section specifies for today's three tables:
```
JOURNAL_ENTRIES  INSERT, SELECT
JOURNAL_LINES    INSERT, SELECT
LEDGER_ACCOUNTS  INSERT, SELECT, UPDATE
session_privs:   CREATE SESSION      (nothing else; T0)
```
The rest checks out as well. Grants and the T3 trigger work together: an unbalanced INSERT *as `LEDGER_APP`* still gets `ORA-20010`. `LEDGER_APP` can't `TRUNCATE` the journal, disable the trigger (`ORA-01031`), or see `flyway_schema_history` (`ORA-00942`).

**Note for T5 (finding against the plan, not you).** On Oracle 23ai the denied UPDATE/DELETE return **`ORA-41900: missing UPDATE privilege on "LEDGER"."JOURNAL_LINES"`** (and `missing DELETE privilege …`), not the `ORA-01031` that KAN-192 requirement (c) expects. 23ai reports the specific missing privilege when the user can see the object (it has SELECT). `ORA-01031` still appears for DDL such as `TRUNCATE`. Expect ORA-41900 in T5. It proves the same rule. Requirement (b) also names `chk_la_invariant`, but your constraint is `CK_LEDGER_ACCOUNTS_INVARIANT`.

Gaps already covered elsewhere: owner can still UPDATE/DELETE (KAN-194), synonyms so `LEDGER_APP` needs no `LEDGER.` prefix (KAN-194). The app can also set `ledger_accounts` balances directly, without journal lines. The balance columns are a cache of the journal, so they need the per-account reconciliation on Day 33.

### A1. 🟡 Advanced (KAN-202): UPDATE on `ledger_accounts` covers every column
**Where**: `:2`
**Category**: Security

**What's wrong**: table-level UPDATE. The plan asks for exactly that, so this is against the plan, not you. Proved as `LEDGER_APP`: `UPDATE ledger.ledger_accounts SET currency = 'JPY', account_type = 'asset', account_id = SYS_GUID()` → `1 row updated`.
**Why it matters**: the app only needs to move balances, `version`, `status` and timestamps. A bug or SQL injection could re-denominate a USD account to JPY with the same number, turn a liability into an asset, or re-point it to another customer, and the balance CHECK still passes.
**How to fix**: `REVOKE UPDATE …; GRANT UPDATE (total_balance, hold_balance, pending_balance, available_balance, version, status, updated_at, deleted_at) ON ledger_accounts TO ledger_app;` in a new migration. Check `user_col_privs`.
**Learn more**: Oracle column-level object privileges; PCI DSS 4.0 requirement 7 (least privilege).

### A2. 🔵 Advanced (KAN-203): role-based grants in a repeatable migration
**Where**: `:2-4`
**Category**: Security / Infra

**What's wrong**: grants go straight to the user, in a versioned migration. Every new table needs a new GRANT migration, and a second consumer (read-only reporting, reconciliation) needs every grant copied.
**Why it matters**: banks review access per role (quarterly access reviews). "What can the ledger app do?" should be one role and one file, and hand-made emergency grants should be overwritten.
**How to fix**: roles `ledger_app_rw` / `ledger_read`, objects granted to roles, roles to users. Keep it in `R__ledger_grants.sql`, which Flyway re-runs whenever it changes. `LEDGER` needs `CREATE ROLE` from the init script.
**Learn more**: Oracle roles vs direct grants (definer's-rights PL/SQL ignores role privileges); Flyway repeatable migrations.

| Issue | Files/docs/ADRs to change | Ticket | Priority |
|---|---|---|---|
| Typo, migration fails | V004 | — (F1) | Fix now |
| Column-scoped UPDATE | new migration | KAN-202 | Advanced, before go-live |
| Roles + repeatable grants | init script, `R__` migration | KAN-203 | Advanced |
| T5 expects ORA-01031 / `chk_la_invariant` | KAN-192 description | — | Update the plan before T5 |
| Owner can modify journal | trigger migration | KAN-194 | Advanced |

## Missing tests
Proved in T5 by plan. The Testcontainers migration test is on the KAN-194 deferred list. For your T5 script, as `LEDGER_APP`:

| Probe | Expected (23ai) |
|---|---|
| `SELECT` / balanced `INSERT ALL` on the journal | rows returned / `2 rows created` |
| `UPDATE ledger.journal_lines …` | `ORA-41900: missing UPDATE privilege` |
| `DELETE FROM ledger.journal_lines` | `ORA-41900: missing DELETE privilege` |
| same on `journal_entries` | `ORA-41900` |
| `DELETE FROM ledger.ledger_accounts` | `ORA-41900` |
| `TRUNCATE TABLE ledger.journal_lines` | `ORA-01031` |

## What you have to correct
1. **F1**: `ledger_acounts` → `ledger_accounts` (`:2`). Then run Flyway against a scratch DB and check `flyway info` shows V004 `Success`.
2. **F2**: rewrite the comment (`:1`): why grants over a trigger, and that it binds `LEDGER_APP` only, not the owner.
3. **F3**: space after `INSERT,` (`:2`) and a newline at the end of the file.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-202 | A1 🟡 | Column-level UPDATE grant on `ledger_accounts` |
| KAN-203 | A2 🔵 | Roles + repeatable grants migration |

## What you did well
- **Exactly the right privilege set** (`:2-4`): SELECT/INSERT only on both journal tables, matching the overview's Grants section. No DELETE anywhere, not even on `ledger_accounts`. Many first attempts grant `ALL` "to make it work".
- **Grants in a migration run by the owner**: the privilege model is versioned, reviewed and repeatable, not a one-off command typed into SQL*Plus. That's the pitfall the plan warned about ("granting as the wrong user"), and you avoided it.
- **Only three tables**: you didn't copy grants for `balance_holds`/`idempotency_keys`/`ledger_outbox` from the overview, which don't exist yet and would have failed. You read the scope correctly.

## Requirements checklist (KAN-191)
- [ ] `GRANT SELECT, INSERT, UPDATE ON ledger_accounts TO ledger_app`: **not met as-is** (ORA-00942, F1). Met with the typo fixed: `LEDGER_ACCOUNTS INSERT/SELECT/UPDATE`.
- [ ] `GRANT SELECT, INSERT` on `journal_entries` and `journal_lines`, no UPDATE/DELETE: **not met as-is** (never runs, because line 2 fails first). With the fix: proved, UPDATE/DELETE → `ORA-41900`.
- [ ] One comment line on grants vs immutability trigger: **not met** (F2).
- [x] Hint: runs as `LEDGER` through Flyway, `LEDGER_APP` exists from T0: met (with the fix, no `ORA-01917 user does not exist`).
- Verify `user_tab_privs` query: as-is → `no rows selected`. With the fix → the 7 rows above.

**Parent DONE WHEN item owned by T0 + T4**
- [ ] "The application user has no UPDATE or DELETE privilege on `journal_lines` (… granted only SELECT, INSERT)": **not met as-is**. The app has no privileges at all, so it also can't SELECT/INSERT. Met with F1 fixed; formal proof in T5.

## Production-readiness gaps
- Periodic access review: a scheduled report of `dba_tab_privs`/`dba_col_privs` for `LEDGER_APP`, compared against the migration (drift alert).
- Owner account `LEDGER` locked or used only by the deploy pipeline. No human or app logs in as the owner in production.
- Auditing of privilege use (`CREATE AUDIT POLICY` on UPDATE/DELETE of `journal_lines`), so a denied attempt also leaves a trace.

## Learning plan from this review
1. **Oracle privilege model**: system vs object vs column privileges, roles, why missing privileges look like missing tables. *Resource*: Oracle 23ai Security Guide, "Configuring Privilege and Role Authorization".
2. **Flyway on non-transactional DDL**: what a `Failed` row means, `repair`, cleanup. *Resource*: Flyway docs, "Repair" and "Migrations: Transactions".
3. **Preventive control scope**: who a control binds, who it doesn't, and why banks layer grants + triggers + reconciliation. *Resource*: `docs/services/ledger/overview.md` "Grants" and "Enforcing every journal entry balances".

## Questions to reflect on
1. Why did Oracle say "table does not exist" to `LEDGER_APP` rather than "insufficient privileges"? Who does that protect, and what does it cost the on-call engineer?
2. If the typo had been on line 4 instead of line 2, which grants would exist after the failed run, and what would `flyway info` show?
3. `LEDGER_APP` can't UPDATE `journal_lines`, but it can UPDATE `ledger_accounts.total_balance`. How would you detect a balance changed without matching journal lines?
4. What does a reversal look like under these grants, given that `journal_entries.status` can't be updated? (Overview: column grant vs `reversal_of`.)
