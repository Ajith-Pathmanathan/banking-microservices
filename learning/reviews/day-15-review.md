# Code Review: Day 15 — Audit Logging Design (KAN-31, T1–T6)
**Date**: 2026-12-20 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 4

Branch `feature/KAN-31-day-15-audit-logging`: commits `40cb341` … `ab05381`, plus the uncommitted work for T5 and T6. Line numbers
refer to that state, before the fixes.
Files: `docs/security/audit-logging.md` (new), `docs/services/audit/overview.md`, `docs/architecture/event-driven-architecture.md`,
`docs/DOCUMENTATION-MAP.md`.

> **Not an independent review.** The same assistant wrote T5, T6 and this review, and ran T4. Where possible, claims were tested in a
> throwaway `postgres:15-alpine`. Read F1 and F2 yourself before you merge.

## Summary
**Verdict**: 🟡 Ready after fixes
**DONE WHEN**: 4/4 met · **Findings**: fix now 🔴 0 · 🟠 2 · 🟡 2 · advanced 🟡 3 · 🔵 0

The base is strong: one event format, a clear rule for what is audited, honest limits, and rights that were tried out. The two
major findings are in places where a rule meets an unusual case. A staff read can fail to be stored if it covers several customers
(F1), and the job that removes old data can stop new events (F2). The lesson: for every rule, ask "which case doesn't fit?",
and then try it.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 5 | "No event, no change"; money as string with currency; CTR rule corrected |
| Architecture & patterns | 4 | Outbox used well; F1 and F2 |
| Code quality | – | No code today |
| Naming & structure | 4 | One naming rule; `accessor_type` differs (F1) |
| Tests | – | Design day; cases in KAN-278 |
| Security | 4 | Two roles, few personal data; forged events open (KAN-276) |
| Infrastructure | 3 | The init script still has one owner role; planned for Day 61 |
| Observability & ops | 4 | Alerts named for the job, the partitions and lost events |
| Documentation & collaboration | 4 | Reasons everywhere; old TimescaleDB mentions (F3) |
| System architecture | 4 | Fits the event design |

## Findings

### F1. 🟠 A staff read of several customers can't be stored
**Where**: `docs/security/audit-logging.md:238`, `:343`, `:630`; `docs/services/audit/overview.md` (`data_access_log`); `docs/security/authorization-design.md:664`
**Category**: Architecture

**What's wrong**
Successful staff reads go to `data_access_log`, but only `audit_events` has a mapping. Three things don't fit:

- The rule "one request is one event, `resource.owner_id` says whose list it was" assumes **one** customer. The list of held transfers that
  `compliance` works through has many. `data_owner_id` is `NOT NULL`, so the row is refused.
- The event says `staff`, the table and the break-glass doc say `admin`, with an `accessor_role` that the service doesn't know.
- "To fix" links to a section that doesn't exist.

**Why it matters (explained)**
The producer and the consumer of an event need the same contract. If a required column has no source, every service will invent a value.
*Scenario*: a compliance officer opens the list of held transfers, with 20 customers. The service saves its event and returns the data, as
designed. Audit can't insert the row, and the event ends in the dead letter queue. Later a customer asks who looked at their data.
The answer is "nobody", and that is wrong.

**How to fix**
1. Add a mapping table for `data_access_log`, with a source for every column.
2. For a list over several customers, the event carries their IDs, and Audit writes **one row per customer**.
3. Use `staff`, and drop `accessor_role`.

*Alternative*: allow an empty `data_owner_id`. Simpler, but then "who read customer X?" misses these reads. Not recommended.

**Learn more**
- Data contracts between services; `authorization-design.md`, "The test question"

### F2. 🟠 The retention job can stop all new events
**Where**: `docs/security/audit-logging.md:592`
**Category**: Infra / Observability

**What's wrong**
The job drops a partition. `DROP TABLE` on a partition needs the strongest lock on the **whole** table. The doc doesn't limit how long the job may wait for it.

**Why it matters (explained)**
In PostgreSQL, a waiting strong lock also makes everybody *behind* it wait. Tested: a long `SELECT` was open, the `DROP TABLE` waited for it, and an
`INSERT` into *another* month hung until its timeout. With `lock_timeout = '1s'`, the job gave up and the `INSERT` worked at once.
*Scenario*: an auditor's search runs for 20 minutes while the job starts. For 20 minutes no audit event is stored. Nothing is lost (Kafka keeps
them), but alerts about attacks come too late.

**How to fix**
`SET lock_timeout` to a few seconds, try again later, and alert if it fails for 7 days. Run it at a quiet time.

**Learn more**
- PostgreSQL docs: table partitioning (5.11), `lock_timeout`; "lock queue"

### F3. 🟡 Other docs still say that Audit runs on TimescaleDB
**Where**: `docs/architecture/system-overview.md:46`, `:134`; `docs/infrastructure/docker/docker-setup.md:435`; `docs/services/audit/overview.md:13`, `:41`, `:73`
**Category**: Docs

**What's wrong**
T5 decides on normal PostgreSQL partitions for v1. The places above still name TimescaleDB, and `docker-setup.md` would run `CREATE EXTENSION timescaledb`.

**Why it matters (explained)**
A decision is only made when the docs stop contradicting it. *Scenario*: on Day 61 somebody follows `docker-setup.md`. The image doesn't have the
extension, so the init script stops with an error at its last line. The container exits and leaves a half-prepared volume.

**How to fix**
Correct the system overview and the tech stack. Remove the line in `docker-setup.md`.

**Learn more**
- "Single source of truth" in documentation

### F4. 🟡 Two docs disagree about the review columns
**Where**: `docs/security/authorization-design.md:713` and `docs/security/audit-logging.md:627`
**Category**: Docs

**What's wrong**
The break-glass doc says that `reviewed_at`, `reviewed_by` and `review_notes` "stay empty". The new doc says that they go away.

**Why it matters (explained)**
A column that is always empty invites somebody to fill it, and then the service needs an `UPDATE` right on evidence. *Scenario*: a developer sees
the empty columns, writes the review there, gets `permission denied`, and asks for the right.

**How to fix**
Say "go away" in the break-glass doc and link the list.

**Learn more**
- Append-only design: a new fact is a new row

## Architecture review (whole application)
The audit path fits the system: outbox → Kafka → Audit, without a synchronous call. If Audit is down, customers notice nothing.

### F5. 🟡 Advanced (KAN-276): Any service can write false audit events
**Where**: `docs/security/audit-logging.md`, "How events reach Audit"; `docs/architecture/event-driven-architecture.md`, "Topic Design"
**Category**: Architecture (system)

**What's wrong**: no doc says which service may write to which topic. Audit believes `source` and `actor`.
**Why it matters**: whoever takes over the weakest service can write "evidence" against an innocent staff member. Database rights only
protect what is already stored.
**How to fix**: one Kafka identity per service, deny by default, and Audit compares `source` with the sender.
**Learn more**: Kafka documentation, "Authorization and ACLs".

### F6. 🟡 Advanced (KAN-277): The card example skips the outbox
**Where**: `docs/security/security-overview.md:485`
**Category**: Security

**What's wrong**: `getCardDetails` publishes directly to Kafka and returns the card. Saved cards are also missing in the list of audited events.
**Why it matters**: with Kafka down, the read leaves no record. Only a token and the last four digits are stored, so no card number can leak.
**How to fix**: decide whether v1 has saved cards. If yes, add `card.added`, `card.removed` and `card.viewed`, and use the outbox.
**Learn more**: PCI DSS requirement 10.2.

| Issue | To change | Ticket | Priority |
|---|---|---|---|
| Forged events | Event design, Kafka configuration | KAN-276 | Before go-live |
| Card reads without outbox | `security-overview.md`, event list | KAN-277 | Before Payment is built |

## Missing tests
### F7. 🟡 Advanced (KAN-278)
The plan asked for no automated tests. Nine cases are in the ticket. The most important ones:

| Test case | Scenario | Why |
|---|---|---|
| `auditApp_whenUpdatingEvidence_thenPermissionDenied` | All four forbidden commands, on the table and on a partition | The main promise |
| `userCreated_thenNoEmailInLog` | Domain event with an email | Personal data can't be removed later |
| `staffListOfThreeCustomers_thenThreeRows` | One list, three customers | F1 |
| `archive_whenLongSearchRuns_thenInsertsContinue` | Open search, then the job | F2 |

## What you have to correct
1. **F1**: a mapping for `data_access_log`, one row per customer, and `staff` everywhere.
2. **F2**: a `lock_timeout` for the retention job, with a retry and an alert.
3. **F3**: remove TimescaleDB from the system overview, the Audit tech stack and `docker-setup.md`.
4. **F4**: the review columns go away, in both docs.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-276 | F5 | Kafka ACLs |
| KAN-277 | F6 | Audit of saved cards |
| KAN-278 | F7 | Tests |

## What you did well
- **`denied` is not `failed`** (`audit-logging.md:55`). Attacks and normal errors can be counted separately.
- **The producer sets the time** (`:29`). Tested: a second delivery of the same event is stored once, because ID *and* time are the same.
- **A list of allowed fields, not of forbidden ones** (`:97`). A new column with personal data stays out by default.
- **Saying what v1 doesn't protect against** (`:513`). Auditors trust a doc that names its limits.
- **Trying it out** (`:488`). Round 1 shows why the roadmap's `REVOKE` isn't enough.

## DONE WHEN checklist
- [x] The schema includes actor, action, resource, before/after and `trace_id` — "Fields"; both JSON examples are valid
- [x] The list of must-audit events is written down — "What must be audited"
- [x] The immutability approach is chosen — "The choice for v1"; tried out, also with partitions
- [x] Retention is documented per record type — "How long", with the reason and whether it is law or choice

T5 and T6 Verify lines: every row has a number and a reason, and none is below the two fixed points; the login from 4 months ago is
answered; `grep -rnE "≥ ?.?10,000" docs/services/audit/overview.md` finds nothing.

## Production-readiness gaps
Hash chain (Day 62), Object Lock, legal hold, a check that every produced event was stored, and a lawyer's answer on the retention times.

## Learning plan from this review
1. **PostgreSQL locks and the lock queue**: the reason for F2. PostgreSQL docs, chapter 13.3.
2. **Table partitioning**: you build it on Day 61. PostgreSQL docs, chapter 5.11.
3. **Kafka ACLs**: the reason for F5. Kafka docs, "Security".

## Questions to reflect on
1. Why does an `INSERT` into December wait, when the job only drops November of last year?
2. A customer asks who saw their data. Which tables do you search, and which reads would you miss without F1?
3. Why is 5 years from the *filing* of a SAR longer than 5 years from the transfer?
4. Who can still change the audit log in v1 without anybody noticing?
