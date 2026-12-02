# Code Review: Day 8 / T3 (KAN-190): reject unbalanced entries with a compound trigger
**Date**: 2026-12-03 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 1 (plus V001, V002, `docs/services/ledger/overview.md`, compose and the Oracle init script for context)

**Scope**: `services/ledger-service/src/main/resources/db/migration/V003__journal_entry_must_balance.sql` (untracked; no `KAN-190` commits yet).
**How it was checked**: I started a throwaway `gvenzl/oracle-free:23.26.4-slim` (the compose image) with the committed T0 init script. **Flyway 13.13.0** applied V001–V003 **as-is**: `Successfully applied … now at version v004`. A V004 file from T4 was also present and applied; it isn't reviewed here. Then I ran 11 INSERT/UPDATE/MERGE probes as `LEDGER` and tried a candidate fix with `CREATE OR REPLACE` in the same container. The container and network were removed afterwards. Your file was not changed.

## Summary
**Verdict**: 🟡 Ready after fixes.
**Requirements**: 5/5 met · parent DONE WHEN (T3 item): partly met (see F1)
**Findings**: fix now 🔴 0 · 🟠 1 · 🟡 1 · 🔵 1 · advanced 🟡 2 · 🔵 1

This is a correct, clean compound trigger on the first try. It compiles `VALID`, Flyway applies it without the `PLS-00103` split, and every case in the plan behaves as specified. Unbalanced → `ORA-20010`. A single line → `ORA-20010`. Two entries in one statement with one bad → the whole statement rolls back. A balanced `INSERT ALL` → accepted. The biggest risk is that the check is **currency-blind**: a debit of 100 USD and a credit of 100 JPY "balance", because 100 = 100. The trigger's whole job is to stop entries that don't balance in value, so that gap has to close before T5 freezes the file. The lesson from this review: **a sum is only meaningful within one unit**. Money is always amount + currency, in SQL just as in Java.

> **Timing**: V003 is untracked and not yet applied to any shared DB. Editing it now is free. Once T5 applies it, Flyway stores its checksum, and any change then needs a *new* migration (`V00x__…` with `CREATE OR REPLACE TRIGGER`). That is why F2 and F3 are fix-now even though they are small.

## Earlier findings
No earlier T3 review. Related earlier finding: day-08-t2-review-v3 **A1 (KAN-198)** said that "T3 will sum amounts per entry regardless of currency". That is now proven (F1). KAN-198 stays the advanced ticket for the *line ↔ account* currency link. F1 below is the smaller, in-scope part: the trigger itself.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 3 | Debits = credits and ≥2 lines enforced and proven; but currency-blind (F1) |
| Architecture & patterns | 5 | The right Oracle pattern for the mutating-table problem; set-style collection for dedupe |
| Code quality | 4 | No `WHEN OTHERS`, exact `NUMBER` comparison, NVL for one-sided entries; layout lost (F3) |
| Naming & structure | 3 | Trigger name breaks the documented `trg_<table>_<purpose>` convention (F2) |
| Tests | n/a | Plan proves it in T5; I pre-ran T5's checks below |
| Security | n/a | Grants are T4 |
| Infrastructure | n/a | |
| Observability & ops | 4 | Error names entry id, both sums and line count; number format depends on session NLS (A1) |
| Documentation & collaboration | 3 | No header comment for a non-obvious trigger and its one-statement contract (F3) |
| System architecture | 4 | Posting contract with the future Ledger code needs writing down (A3) |

## Findings

### F1. 🟠 The balance check ignores currency: 100 USD debit + 100 JPY credit is accepted
**Where**: `V003__journal_entry_must_balance.sql:22-29`
**Category**: Banking correctness

**What's wrong**
```sql
SELECT NVL(SUM(CASE WHEN direction = 'debit'  THEN amount END), 0),
       NVL(SUM(CASE WHEN direction = 'credit' THEN amount END), 0),
       COUNT(*)
...
IF l_lines < 2 OR l_debits <> l_credits THEN
```
The sums add up `amount` across all lines of the entry, whatever their `currency` (`V002:16`). Proof (probe P6):
```
insert all
 into journal_lines(...) values (E6, A1, 'debit',  100, 'USD')
 into journal_lines(...) values (E6, A3, 'credit', 100, 'JPY')
select * from dual;
2 rows created.
Commit complete.
```

**Why it matters (explained)**
Double-entry says *value* out = *value* in. A number without its currency is not a value: 100 JPY is about 0.65 USD. Adding amounts in different currencies is like adding metres and feet. The result is a number, but it means nothing.

Failure scenario: a bug in the future Transfer → Ledger mapping picks the destination account's currency for both legs, or a cross-currency transfer is sent before FX is built. The ledger books 100 USD leaving the customer's USD account and 100 JPY arriving in the JPY account. Your trigger is the last line of defence and lets it through, so ~99.35 USD of value disappears from the books. The global `SUM(debit) − SUM(credit)` that T5 runs still returns **0**, because that query is currency-blind too. Nobody notices until the end-of-day reconciliation per currency (Day 33), and by then statements and events have gone out.

Real ledgers handle it one of two ways:
1. **Single-currency entries** (what most core banking systems start with). Every line of an entry has the same currency. A cross-currency transfer becomes two entries, each balanced in its own currency, joined through an FX position/suspense account.
2. **Balance per currency** inside one entry: `GROUP BY currency`, each group must be zero. That is what you need once FX legs exist. Multi-currency is on your Deferred list (KAN-194).

**How to fix**
Use option 1 now: it matches today's scope and needs one more aggregate. I tested this in the throwaway DB:
```sql
SELECT NVL(SUM(CASE WHEN direction = 'debit'  THEN amount END), 0),
       NVL(SUM(CASE WHEN direction = 'credit' THEN amount END), 0),
       COUNT(*),
       COUNT(DISTINCT currency)
  INTO l_debits, l_credits, l_lines, l_currencies
  FROM journal_lines
 WHERE journal_entry_id = HEXTORAW(l_key);

IF l_lines < 2 OR l_currencies <> 1 OR l_debits <> l_credits THEN
  RAISE_APPLICATION_ERROR(-20010, 'Journal entry ' || l_key || ' does not balance: debits=' || l_debits
    || ', credits=' || l_credits || ', lines=' || l_lines || ', currencies=' || l_currencies);
```
Result: `ORA-20010: Journal entry E8 does not balance: debits=100, credits=100, lines=2, currencies=2`, while a USD/USD entry is still accepted. (Declare `l_currencies PLS_INTEGER;`.) Add a probe like P6 to your T5 script so the proof stays.
Still advanced (KAN-198): an entry whose lines are all EUR but post to USD *accounts* passes. That needs the composite FK, not the trigger.

**Learn more**
- Fowler, *Analysis Patterns*: "Quantity" and "Money" (amount + unit as one value)
- Multi-currency accounting: FX position accounts, per-currency trial balance
- `docs/services/ledger/overview.md` "Double-Entry Bookkeeping"; ISO 4217

### F2. 🟡 Trigger name `double_entry_validation` doesn't follow the documented convention
**Where**: `V003__journal_entry_must_balance.sql:1, 39`
**Category**: Naming

**What's wrong**
The Ledger overview names triggers `trg_<table>_<purpose>`: `trg_ledger_accounts_updated` (`docs/services/ledger/overview.md:210`) and `trg_journal_lines_immutable` (`:219`). This one is `double_entry_validation`: no `trg_` prefix and no table.

**Why it matters (explained)**
On Oracle, object names show up in `user_objects`, error stacks (`ORA-04088: error during execution of trigger 'LEDGER.DOUBLE_ENTRY_VALIDATION'`) and DBA tooling. A prefix tells the on-call engineer at 3 a.m. the object type. The table name tells them where to look, and it keeps all triggers of one table together when sorted. The same reasoning is behind your `pk_/fk_/ck_` constraint names in V001/V002. After T5 applies V003, renaming costs a migration with `DROP TRIGGER` + `CREATE`, and every runbook that quotes the old name goes stale.

**How to fix**
`CREATE OR REPLACE TRIGGER trg_journal_lines_balanced` … `END trg_journal_lines_balanced;`. The name says the invariant it enforces.

**Learn more**: Oracle naming conventions (Trivadis PL/SQL & SQL Coding Guidelines, "Naming Conventions").

### F3. 🔵 Indentation lost and no header comment
**Where**: `:9, :18, :22-33, :36-37` (body at column 0 while the timing points are indented); `:40` no newline after `/`
**Category**: Docs / Code quality

**What's wrong**
`BEGIN`, the `SELECT … INTO`, the `IF` and `END LOOP` start at column 0, inside blocks indented by 2–6 spaces. This looks like an IDE SQL formatter that doesn't understand PL/SQL. The file also has no comment explaining *why* it is a compound trigger, or the rule this creates for the application code.

**Why it matters (explained)**
PL/SQL nesting (`WHILE` → `SELECT` → `IF`) is only readable through indentation. A reviewer can't tell at a glance which `END` closes what. More importantly, this trigger creates a **contract**: all lines of an entry must be in **one statement** (probe P4: two single-row INSERTs both fail). Someone who opens V003 in a year and doesn't know that will "fix" a failing posting by inserting lines one at a time, or by disabling the trigger. Schema files are documentation as well as code. Banks keep the *why* next to every integrity rule, because auditors ask.

**How to fix**
Re-indent consistently (2 spaces per level, like V001). Add 3–4 comment lines at the top:
```sql
-- Every journal entry must balance: >= 2 lines, one currency, SUM(debit) = SUM(credit).
-- Compound trigger: a row trigger may not read journal_lines (ORA-04091), so ids are
-- collected per row and checked once AFTER STATEMENT.
-- Contract: insert ALL lines of an entry in ONE statement (INSERT ALL). Violations: ORA-20010.
```
End the file with a newline after `/`. If your formatter keeps mangling it, exclude `db/migration/*.sql` from it.

**Learn more**: Trivadis PL/SQL & SQL Coding Guidelines; "comments explain why, code explains what".

## Architecture review (whole application)
This is the pattern the overview recommends ("Enforcing every journal entry balances", option 1), and it is built correctly. It works across concurrent sessions: each statement must leave its own view of the entry balanced, and every committed state is balanced, so each statement's own lines must sum to zero. Two sessions can't combine into an imbalance. Earlier system-level findings (day-08-t0/t1/t2 reviews) are unchanged. Known gaps that other work already covers:
- **UPDATE/DELETE**: the trigger fires on INSERT only. P9: as the owner `LEDGER`, `UPDATE journal_lines SET amount = 1` succeeded and unbalanced E1 (rolled back). The app user is covered by T4's grants. The owner is covered by the deferred immutability trigger (KAN-194).
- **Bypass**: an owner can `ALTER TRIGGER … DISABLE`, and direct-path loads skip triggers. A database guard is a *preventive* control. It needs a *detective* one as well: the Day 33 reconciliation, which the overview says to "keep regardless". Make sure it reconciles **per currency** (F1).
- **Entries with zero lines**: not visible to a line trigger (noted in T2 review v3). Commit-time check deferred (KAN-194).

### A1. 🔵 Advanced (KAN-199): the error message format depends on the session locale
**Where**: `:31-32`
**Category**: Observability

**What's wrong**: `'debits=' || l_debits` converts with the session's NLS settings. Proved: with `NLS_NUMERIC_CHARACTERS=',.'` the message is `debits=,5, credits=,25`.
**Why it matters**: a JVM with a German/French locale sets a comma decimal on its JDBC session. Log parsers, alerts and the audit pipeline then see two formats for the same error. Money in logs should have one fixed format (point decimal, full scale).
**How to fix**: `TO_CHAR(l_debits, 'FM999999999999990.0000', 'NLS_NUMERIC_CHARACTERS=''.,''')` → `debits=0.5000`. Cheapest to do now, together with F1/F3. Otherwise later in a new migration.
**Learn more**: Oracle NLS parameters, implicit conversion, number format models.

### A2. 🟡 Advanced (KAN-200): a committed entry can still get new (balanced) lines
**Where**: `:5-10, :29`
**Category**: Banking correctness

**What's wrong**: P8: after E1 (100.0001/100.0001) was committed, a new `INSERT ALL` of 7 debit + 7 credit on E1 was **accepted**. The entry changed from a 100.0001 transfer to 107.0001.
**Why it matters**: a posted entry is the record of one authorised business event. The API response, the Kafka event and the audit trail all say 100.0001. The books still balance, so no balance check will ever catch the change. Real ledgers freeze an entry when it is posted. Corrections are new reversal entries.
**How to fix**: count rows per entry in the collection (`TABLE OF PLS_INTEGER`, `+1` per row). In AFTER STATEMENT, if `l_lines <> g_counts(l_key)` the entry already had lines → `ORA-20011` "entry already posted". Doing it now costs ~5 lines. Later it's a `CREATE OR REPLACE` migration.
**Learn more**: immutable journal design, posting vs pending, reversal entries.

### A3. 🟡 Advanced (KAN-201): the "one statement per entry" posting contract isn't written down for the Ledger code
**Where**: this trigger + the future posting repository + `docs/services/ledger/overview.md:247`
**Category**: Architecture (system)

**What's wrong**: the check runs per *statement* (P4: debit-then-credit as two INSERTs fails; P10: single-row MERGE fails). The obvious Spring JDBC choice, `JdbcTemplate.batchUpdate`, sends one INSERT with many bind sets (array DML). It isn't proven yet whether Oracle runs AFTER STATEMENT once for the whole batch there.
**Why it matters**: if the repository inserts row by row, every posting fails in production. Under pressure, someone then disables the trigger, which is the only guard on the book of record.
**How to fix**: state the rule in the overview/ADR-010 Ledger section ("one `INSERT ALL` per entry"). When the posting repository is built, pin `batchUpdate` behaviour with a Testcontainers test. Map `ORA-20010` to an `UnbalancedJournalEntryException` (domain error, not a 500).
**Learn more**: Oracle bulk/array DML and triggers; Spring JDBC batch operations.

| Issue | Files/docs/ADRs to change | Ticket | Priority |
|---|---|---|---|
| Currency-blind balance | V003 | — (F1) | Fix now |
| Line ↔ account currency | V002 (composite FK) | KAN-198 | Advanced, before Transaction Service posts |
| Locale-dependent message | V003 or new migration | KAN-199 | Advanced |
| Appending to posted entry | new migration | KAN-200 | Advanced, before go-live |
| One-statement posting contract | overview.md, ADR-010, posting repository | KAN-201 | Advanced, before the Ledger posting code |
| Owner UPDATE/DELETE, zero-line entries | new migration / MV | KAN-194 | Advanced |
| Detective control per currency | reconciliation job | Day 33 | Planned |

## Missing tests
The plan proves this manually in T5, so nothing new is required. The Testcontainers migration test is already on the KAN-194 deferred list. Add these cases to your **T5 script** (they cost nothing):

| Probe | Scenario | Expected |
|---|---|---|
| balanced `INSERT ALL` | 100.0001 / 100.0001 | 2 rows created |
| unbalanced `INSERT ALL` | 100 / 99.9999 | ORA-20010 (scale-4 difference caught) |
| single line | 5 debit | ORA-20010, `lines=1` |
| two entries, one bad, one statement | E4 ok + E5 one-sided | ORA-20010, E4 has 0 lines (atomic) |
| mixed currency | 100 USD / 100 JPY | ORA-20010 after F1 |

## What you have to correct
1. **F1**: make the check currency-aware: add `COUNT(DISTINCT currency)` and reject when it is not 1, and add `currencies=` to the message (`:22-32`).
2. **F2**: rename the trigger to `trg_journal_lines_balanced` (`:1`, `:39`).
3. **F3**: re-indent the PL/SQL body, add a short header comment stating the rule and the one-statement contract, and end the file with a newline after `/`.

Then re-apply V001–V003 to a scratch DB and re-run the probes before T5.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-199 | A1 🔵 | Locale-independent number format in ORA-20010 |
| KAN-200 | A2 🟡 | Reject new lines on an already-posted entry |
| KAN-201 | A3 🟡 | One-statement posting contract + JDBC batch proof |
| KAN-198 (existing) | T2 A1 | Line currency must match its ledger account |

## What you did well
- **The right pattern, correctly built** (`:3-37`): you avoided ORA-04091 the way Oracle's docs intend. Ids are collected per row, the table is read once per statement. The compound trigger's state is reset at every statement start, so no stale ids leak between statements. That's the fact many people get wrong when they use package-level collections instead.
- **A set, not a list** (`:5`, `:10`): `TABLE OF BOOLEAN INDEX BY VARCHAR2(32)` keyed by `RAWTOHEX(id)` deduplicates for free. A 2-line entry is checked once, not twice, and `FIRST`/`NEXT` iterate in a stable order.
- **Two explicit sums instead of the hint's single CASE** (`:22-23`): equivalent logic, and it lets the error report *both* sums, as the requirement asks: `debits=100, credits=99.9999, lines=2`. An engineer can read that message and know what went wrong without a query.
- **No precision traps** (`:15-16`, `:29`): unconstrained `NUMBER` and `<>` compare exact decimals, so a 0.0001 difference is caught (P2). No float, no rounding, no tolerance.
- **NVL for one-sided entries** (`:22-23`): without it a debit-only entry gives `credits = NULL`, `100 <> NULL` is *unknown*, and the IF would not fire. The `l_lines < 2` check would catch the single-line case, but not a two-debit entry. You closed that hole.
- **No `WHEN OTHERS`** and a dedicated error number in the application range (`-20010`, distinct from the overview's `-20001` for immutability), so the Java layer can map it reliably.

## Requirements checklist (KAN-190)
- [x] Compound trigger on `journal_lines`, AFTER INSERT. `user_triggers`: `DOUBLE_ENTRY_VALIDATION COMPOUND INSERT ENABLED`, status `VALID`. `FOR INSERT … COMPOUND TRIGGER` with only AFTER timing points is the correct syntax for this.
- [x] Collect `journal_entry_id`s in AFTER EACH ROW: `:8-11`
- [x] AFTER STATEMENT checks debits = credits per entry: `:13-37`; P2 → `ORA-20010 … debits=100, credits=99.9999`
- [x] …and ≥ 2 lines: `:29`; P3 → `ORA-20010 … lines=1`
- [x] `RAISE_APPLICATION_ERROR(-20010, …)` naming entry id and both sums: `:30-32`
- [x] Hint: collection in the declaration section (`:5-6`); `/` on its own line (`:40`). Flyway applied it with no PLS-00103.
- [x] Verify (T5: unbalanced `INSERT ALL` fails with ORA-20010): pre-proved here (P2, P5)

**Parent DONE WHEN item owned by T3**
- [~] "An unbalanced entry is rejected by a constraint or trigger, not by application code": **partly met**. Rejected for single-currency entries (P2, P3, P5, P7), but a mixed-currency entry that doesn't balance in value is accepted (P6, F1).

## Production-readiness gaps
- A detective control (per-currency trial balance, alert on non-zero) next to this preventive one (Day 33).
- An alert when `user_triggers.status` for this trigger is not `ENABLED` (a disabled guard is silent).
- Performance: one index range scan (`idx_journal_lines_entry`) per entry per statement is fine for interactive postings. For bulk loads (end-of-day interest on 1M accounts), measure it, or switch to one set-based query over the collected ids (`TABLE(...)` / `MEMBER OF`).
- Runbook entry: what ORA-20010 means, and that the answer is never "disable the trigger".

## Learning plan from this review
1. **Money = amount + currency, everywhere**: why per-currency balancing and FX position accounts exist. *Resource*: Martin Fowler, "Quantity" and "Money" patterns (*Analysis Patterns*, ch. 3).
2. **Compound triggers in depth**: timing points, state lifetime, bulk DML. *Resource*: Oracle 23ai PL/SQL Language Reference, "Compound DML Triggers".
3. **Preventive vs detective controls**: why banks keep both, and how reconciliation catches what constraints miss. *Resource*: `docs/services/ledger/overview.md` options 1–3; roadmap Day 33.
4. **Immutable journals**: posting, reversal entries, why posted entries are frozen (prepares KAN-200). *Resource*: Modern Treasury, "Accounting for Developers" (parts 1–3).

## Questions to reflect on
1. After the F1 fix, how would you post a customer transfer from a USD account to a EUR account? How many entries, which accounts, and where does the FX rate live?
2. Session A inserts a balanced pair for entry E but hasn't committed. Session B inserts a single debit line for E. What does B's AFTER STATEMENT see, and why can't the two sessions together leave E unbalanced?
3. The Ledger code will use `JdbcTemplate`. Which JDBC call shape guarantees all lines of an entry are one statement, and how would you prove it in a test? (KAN-201)
4. Your T5 check `SUM(debits) − SUM(credits) = 0` over the whole table returned 0 even with the USD/JPY entry inside. What query would have caught it?
5. If an operator disabled this trigger for an hour during an incident, how would you find out afterwards which entries were written without the check?
