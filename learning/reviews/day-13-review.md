# Code Review: Day 13 — Authorization Design, RBAC vs ABAC (KAN-29, T1–T7)
**Date**: 2026-12-14 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 10

Branch `feature/KAN-29-day-13-authorization-design`, commits `f19967a` … `c78cfb7`. Line numbers refer to `c78cfb7`.
Files: `docs/security/authorization-design.md` (new), `DECISION.md`, `docs/security/jwt-design.md`,
`docs/security/security-overview.md`, `docs/api/api-standards.md`, `docs/api/core-endpoints.md`,
`docs/services/iam/overview.md`, `docs/services/audit/overview.md`, `docs/architecture/system-overview.md`,
`docs/DOCUMENTATION-MAP.md`.

> **Not an independent review.** Sections T4–T7 were drafted by the same assistant that wrote this review.
> Read F1–F4 yourself with extra care before you merge.

## Summary
**Verdict**: 🟡 Ready after fixes
**DONE WHEN**: 4/4 met · **Findings**: fix now 🔴 0 · 🟠 4 · 🟡 5 · advanced 🟡 5 · 🔵 1

The base is strong: deny by default, ownership inside the SQL query, separate names for "own" and "any", and
an audit rule that can actually be enforced. The four major findings have one thing in common: **a decision is
made once, and the world changes before it is used.** A transfer is approved after its owner was suspended (F2);
two people decide at once (F3); an approved break-glass request is used days later (F4). The biggest
risk is F1: an `admin` can't read customer data, but could create a `support` user and read everything with it.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 4 | Money stays on hold during a review; F2 and F3 were gaps in the decision itself |
| Architecture & patterns | 4 | Right layer for each check; one runtime cycle (F11) |
| Code quality | n/a | Design day |
| Naming & structure | 5 | `resource:action`; `read` / `read-any` / `read-granted` say exactly what they allow |
| Tests | n/a | Not in the plan; listed in KAN-258 |
| Security | 3 | Excellent customer side; F1 opened the staff side. 5 after the fixes |
| Infrastructure | n/a | Nothing changed |
| Observability & ops | 4 | Audit entries are mapped column by column and tested with a real query |
| Documentation & collaboration | 4 | One source, good links; F8 and F9 |
| System architecture | 4 | See F10–F13 |

## Findings

### F1. 🟠 One admin alone can give themselves any staff access
**Where**: `docs/security/authorization-design.md:42` (rule 4), `:28`, `:681` (known gap); `DECISION.md:508`
**Category**: Security

**What's wrong**
An `admin` creates staff users and assigns their role, and nobody else is involved. The document lists only a small
part of the problem: a fake `compliance` user who approves the admin's own break-glass request. The real hole is
bigger. The admin can create a `support` user, log in as that user, and read **every** customer, with no
break-glass at all.

**Why it matters (explained)**
This is *privilege escalation*: using a right you have to obtain one you don't. The rule "you can't change your own
role" doesn't help when you can create a second self. Scenario: an admin is phished on Friday evening. The attacker creates
"J. Smith, support", logs in and copies all profiles and balances. Every check in this design says yes. Banks stop this
with *maker-checker*: the person who prepares a sensitive change can't be the one who activates it.

**How to fix**
A new or changed role is only a **proposal** until a second person, with a different role, approves it: a
`staff:approve` permission for `compliance`. Before that, the user gets no staff scopes. Disabling a staff user needs no approval,
because stopping someone must be fast.

**Learn more**
- Separation of duties, maker-checker; OWASP API5:2023 Broken Function Level Authorization

### F2. 🟠 A held transfer can be approved after its owner was suspended for fraud
**Where**: `docs/security/authorization-design.md:423`
**Category**: Banking correctness / Security

**What's wrong**
On approval, "account status and holder role are checked again". The **user's** status isn't. A fraud lock sets
`users.status = 'suspended'` and ends the sessions, but the account stays `active` and the holder row stays live.

**Why it matters (explained)**
A check is true only at the moment it runs. This is *time of check to time of use* (TOCTOU). Scenario:
Saturday, a thief with a hijacked session sends 15,000 → `pending_review`. Sunday, compliance suspends the user.
Monday, another officer works through the queue and approves. Both re-checks pass and the money leaves, two days
*after* the bank knew about the fraud.

**How to fix**
Also ask IAM (gRPC `GetUser`) whether the user who started it is still `active`. If not → `failed`, hold released. Add
Transaction to the callers of `GetUser` in the matrix.

**Learn more**
- TOCTOU; KAN-241 covers the related gap for requests already running

### F3. 🟠 Nothing says what happens when two decisions arrive together
**Where**: `docs/security/authorization-design.md:421-425`
**Category**: Banking correctness

**What's wrong**
There are three ways to end a review: approve, reject, expire after 72 h. The document doesn't say that only one of them may win.

**Why it matters (explained)**
Scenario: at 71:59 an officer clicks Approve while the expiry job runs. Both read `pending_review`. The job releases the
hold and marks the transfer `failed`; the approval continues the saga and debits the account. The customer was told
"failed", and the money is gone. This is the same lost update that Day 7's `version` column prevents.

**How to fix**
One conditional update decides, and its row count is checked:
```sql
UPDATE transfer_reviews SET status = :decision, decided_by = :sub, decided_at = now()
WHERE transfer_id = :id AND status = 'open';   -- 1 row: you decided. 0 rows: someone else did → 409
```
The hold is released or used only after that update succeeded.

**Learn more**
- Optimistic locking, compare-and-set; Day 7 notes on lost updates

### F4. 🟠 An approved break-glass request doesn't really expire
**Where**: `docs/security/authorization-design.md:532` (rule) and `:600-601` (SQL)
**Category**: Security

**What's wrong**
The steps say "an unused request dies 30 min after it was made". The SQL that starts the access only checks
`status = 'approved'`. Nothing enforces the 30 minutes.

**Why it matters (explained)**
An approval that stays valid is *standing access*, exactly what break-glass should avoid. Scenario: an admin gets an
approval on Saturday, doesn't need it, and uses it on Thursday. A cleanup job alone isn't enough: if it is late, the
rule is off. Security rules belong in the statement that grants access; a job only tidies up.

**How to fix**
Add `AND requested_at > now() - interval '30 minutes'` to the `WHERE`, and the same condition to the approval.

**Learn more**
- Just-in-time access; "fail closed" for background jobs

### F5. 🟡 "Staff always need `aal2`" has no owner
**Where**: `docs/security/authorization-design.md:40`
**Category**: Security

**What's wrong**
The rule is there, but not who checks it. A staff user who logs in with only a password still gets an `aal1` token with
`accounts:read-any` in it. Then each of about 15 staff endpoints must remember to check `acr`.

**Why it matters (explained)**
A rule that every endpoint must repeat will be forgotten once. With a stolen support password, that one endpoint exposes all customers.

**How to fix**
Enforce it where the token is made: IAM puts **no staff permission** in a token below `aal2`. Services check `acr` too, as a second barrier.

### F6. 🟡 Limits and splitting are described too optimistically
**Where**: `docs/security/authorization-design.md:392-393`, `:414-425`
**Category**: Banking correctness / Docs

**What's wrong**
1. "The daily limit is what bounds" splitting. But AR-1 matters only for `premium_checking` (daily limit 50,000) and `business`
   (100,000). There, five transfers of 10,000.00 move 50,000 with no review.
2. It isn't said whether a waiting transfer counts toward the daily limit, and on which day.

**Why it matters (explained)**
Splitting to stay under a limit is called *structuring*, and it is the first thing a fraudster tries. And if a waiting transfer doesn't
count, a customer can queue far more than their limit over a weekend.

**How to fix**
Say honestly that splitting up to the daily limit is possible until Day 53. Count a transfer on the day it was **created**, and
give the amount back if it fails.

### F7. 🟡 "A live holder row helps nobody" isn't true for the first 5 seconds
**Where**: `docs/security/authorization-design.md:733-735`
**Category**: Docs

**What's wrong**
After a user is closed, an access token that was already issued works for up to 5 s (16 min for reads if Redis is down; see
`jwt-design.md`). In that time the live holder row does allow calls.

**Why it matters (explained)**
It's harmless here, because it's the customer's own access, but the stated reason is wrong. Someone could reuse it for a case where it isn't harmless.

**How to fix**
State the real window and why it is acceptable, and that Account refuses new accounts for a user who isn't `active`.

### F8. 🟡 Two system docs don't know the new calls yet
**Where**: `docs/architecture/communication-patterns.md:318-328`; `docs/api/api-standards.md:238-246`
**Category**: Docs

**What's wrong**
- The communication matrix has no Payment → IAM, Payment → Account or IAM → Transaction/Payment. The new design needs all of them.
- The table of error-body fields doesn't list the extensions `required_acr` (Day 12) and `blockers` (T6).

**Why it matters (explained)**
Network policies and mTLS rules will be written from that matrix. A missing arrow means the first payment in Kubernetes fails with a timeout.

**How to fix**
Add the calls and the two fields.

### F9. 🟡 Two commit subjects start with spaces, again
**Where**: `f794985` (`"  KAN-249 …"`), `c78cfb7` (`" KAN-251 …"`)
**Category**: Collaboration

**What's wrong**
Same as F6 in the Day 12 review. `git log --grep='^KAN-249'` finds nothing, and neither do tools that link commits to tickets.

**How to fix**
Neither commit is pushed, so rewriting them is still free. The command is in "Fixes applied" below.

## Architecture review (whole application)
The design fits the system: IAM decides *what kind* of call, Account decides *whose*, and the service that owns the money
action decides *under which conditions*. The Ledger stays unaware of people. No service gained data it shouldn't own. The weak
spots are at the edges: where staff come in, how a user leaves, and what happens to money afterwards.

### F10. 🟡 Advanced (KAN-253): Staff APIs have no entry point of their own
**Where**: `authorization-design.md` ("separate back-office endpoints"), `jwt-design.md` (`aud`, "Fraud lock")
**Category**: Architecture (system)
**What's wrong**: three places hint at separate endpoints, another audience or gRPC only. Nothing is decided.
**Why it matters**: on the public gateway, a stolen support token works from anywhere in the world.
**How to fix**: own host behind the bank's network, own `aud`, shorter sessions; write an ADR before the first staff endpoint.
**Learn more**: NIST SP 800-207 (zero trust)

### F11. 🟡 Advanced (KAN-254): Closing a user is check-then-act across four services
**Where**: `authorization-design.md`, "The steps, in order"
**Category**: Architecture (system)
**What's wrong**: IAM calls Account, and Account calls IAM: a runtime cycle. The gap between check and close is detected, not
prevented. And nobody has to agree to become `primary`.
**Why it matters**: an unlucky moment leaves a closed user with an open account that staff must repair.
**How to fix**: a `closing` status that refuses new business first, then the check, then `closed`; run it as a saga.
**Learn more**: semantic locks in sagas; KAN-182

### F12. 🟡 Advanced (KAN-255): Money can arrive for an account that no longer exists
**Where**: `core-endpoints.md`, endpoint 10 (a return changes the status days later)
**Category**: Architecture (system) / Banking correctness
**What's wrong**: a payment returned after its account was closed has nowhere to go.
**Why it matters**: the posting fails, the ledger no longer matches the provider's file, and the customer's money is stuck.
**How to fix**: a ledger account for unclaimed funds, paid out by compliance and included in reconciliation.
**Learn more**: suspense accounts; ACH returns

### F13. 🟡 Advanced (KAN-256): `audit_events` can't be created as written
**Where**: `docs/services/audit/overview.md` (`event_id … UNIQUE` + `create_hypertable`)
**Category**: Architecture (system)
**What's wrong**: TimescaleDB requires the partitioning column in every unique index, so `UNIQUE (event_id)` is refused. Existed before Day 13.
**Why it matters**: the quick fix `(event_id, event_time)` removes duplicates only if `event_time` comes from the producer.
**How to fix**: take the time from the event, drop `DEFAULT NOW()`, use `ON CONFLICT DO NOTHING`.
**Learn more**: [Tiger Data: hypertables and unique indexes](https://www.tigerdata.com/docs/use-timescale/latest/hypertables/hypertables-and-unique-indexes)

### F14. 🔵 Advanced (KAN-257): Normal staff reads need no reason
**Where**: `authorization-design.md`, `…:read-any`
**Category**: Security
**What's wrong**: break-glass needs a reason and a ticket; daily support reads need neither.
**Why it matters**: looking up a neighbour is the most common insider abuse, and the log couldn't show it.
**How to fix**: a case number on every staff read, and alerts on unusual patterns.

| Issue | What to change | Ticket | Priority |
|---|---|---|---|
| F10 staff entry point | new ADR, gateway overview, `jwt-design.md` | KAN-253 | before the first staff endpoint |
| F11 user closure saga | `authorization-design.md`, IAM V-next (`closing`) | KAN-254 | before the closure flow is built |
| F12 money for a closed account | Ledger and Payment overviews | KAN-255 | before go-live of payments |
| F13 audit uniqueness | Audit overview | KAN-256 | before the Audit Service is built |
| F14 reason for staff reads | `authorization-design.md` | KAN-257 | before go-live |

## Missing tests
The plan asked for documents only, so these are KAN-258 and not blocking. The most important ones:

| Test class | Case | Why |
|---|---|---|
| `AccountOwnershipIT` | `getAccount_whenStranger_then404SameBodyAsUnknownId` | The object-level rule |
| `PermissionMatrixTest` | `everyEndpoint_matchesMatrix` | Deny by default |
| `TransferReviewRulesTest` | `weekend_boundariesInNewYork` | Time zone and summer time |
| `TransferReviewIT` | `approve_whenUserSuspended_thenFailedAndHoldReleased` | F2 |
| `TransferReviewIT` | `approveAndReject_whenConcurrent_thenOneWins` | F3 |
| `BreakGlassIT` | `start_whenRequestOlderThan30Min_thenRefused` | F4 |

## What you have to correct
1. **F1**: a new or changed staff role needs approval by a second person (`staff:approve`, `compliance`).
2. **F2**: on approval, also check that the user is still `active`.
3. **F3**: one conditional update decides a review; the hold follows it.
4. **F4**: put the 30 minutes into the SQL that starts break-glass access.
5. **F5**: IAM issues no staff permissions below `aal2`.
6. **F6**: say what splitting still allows, and when a waiting transfer counts toward the limit.
7. **F7**: correct the reason why the late holder-row removal is safe.
8. **F8**: update the communication matrix and the error-body field table.
9. **F9**: remove the leading spaces from two commit subjects.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-253 | F10 | Separate entry point and audience for staff APIs |
| KAN-254 | F11 | User closure as a saga, `primary` handover with consent |
| KAN-255 | F12 | Money that arrives for a closed account |
| KAN-256 | F13 | Event deduplication on the `audit_events` hypertable |
| KAN-257 | F14 | Reason and audit-first rule for normal staff reads |
| KAN-258 | Missing tests | Tests for the whole design |

All are linked to KAN-252 (Day 13 advanced), under the Advanced Pass epic (KAN-145).

## What you did well
- **Ownership is part of the query** (`authorization-design.md:286-296`). "Not found" and "not yours" become the same result, and there is no `if` to forget.
- **One source for "who holds this account"** (`:268-278`): `account_holders` decides, and the document says why `accounts.user_id` must not.
- **Different names for different reach** (`:108-121`). `read` and `read-any` make a missing ownership check easy to find with a search.
- **Old roles tested with one question** (`:45-54`): "a different kind of action, or only a different number?" That removed `premium` and `business`.
- **The idempotency claim has a reasoned place** (`:454-466`), with the concrete failure if it were later.
- **Honest negative consequences in ADR-013** (`DECISION.md:503-509`).

## DONE WHEN checklist
- [x] A role → permission matrix covers all 8 services. Script check: 55 rows, 8 services, 0 empty cells, all 10 endpoints, every Day 12 scope spelled the same, every permission used is declared or listed as planned.
- [x] The RBAC/ABAC decision is in `DECISION.md` with alternatives. `DECISION.md:467`, three rejected and one deferred.
- [x] The object-level rule is explicit. `authorization-design.md:252-253`, with the owner / stranger / removed holder cases.
- [x] The break-glass path is designed and requires an audit entry. `:494-684`; "no audit entry, no access" at `:576`.
- [x] Also covered: attribute rules (`:360`), closing a user (`:689`).

## Production-readiness gaps
- A compliance rota for nights and weekends: reviews and break-glass approvals depend on a person being there.
- Regular access reviews (PCI DSS asks for at least every six months) and the evidence for them (KAN-252).
- Metrics: open reviews and their age, reviews expired, break-glass grants per week, `403`/`404` per user (someone trying IDs).

## Learning plan from this review
1. **TOCTOU and compare-and-set** (F2, F3, F4): the most common bug in approval flows. PostgreSQL docs, chapter 13.
2. **Separation of duties** (F1): who can create the person who approves? NIST SP 800-53, control AC-5.
3. **Broken function level authorization** (F5): OWASP API5:2023.
4. **Suspense accounts and reconciliation** (F12): prepares for Days 33 and 51.

## Questions to reflect on
1. An admin and a compliance officer work together dishonestly. Which checks still hold, and who would notice?
2. Why must the hold be released *after* the review update, and not before?
3. The expiry job is down for a week. Which rules in this design still work, and which don't?
4. A customer is removed from a joint account while their own transfer from it waits for review. What happens on approval?

## Fixes applied (2026-12-14, after this review)
| Finding | Status | Evidence |
|---|---|---|
| F1 staff role needs two people | ✅ Fixed | "Rules for staff" rule 4, `staff:approve` in the permissions and the matrix, `user_roles` status for the IAM days, ADR-013 |
| F2 user checked again on approval | ✅ Fixed | "While a transfer waits for review"; Transaction may call `GetUser` |
| F3 one decision per review | ✅ Fixed | "Only one decision counts". Two parallel updates on PostgreSQL 15: first `UPDATE 1`, second `UPDATE 0`; an approval after 73 h: `UPDATE 0` |
| F4 the 30 minutes are enforced | ✅ Fixed | Condition in the start statement. Tested: fresh request `UPDATE 1`, five days old `UPDATE 0`; an approver who reviews their own approval is refused by the `CHECK` |
| F5 `aal2` enforced by IAM | ✅ Fixed | "Rules for staff" rule 3 |
| F6 splitting and limits | ✅ Fixed | AR-1 notes; "Does it count toward the daily limit?" |
| F7 closure wording | ✅ Fixed | "The steps, in order" |
| F8 system docs | ✅ Fixed | `communication-patterns.md` matrix, `api-standards.md` field table |
| F9 commit subjects | ⏳ Author | `git filter-branch --msg-filter 'sed "1s/^ *//"' d1e8ac5..HEAD`, before the push |

These fixes were made by the reviewer, so a second look by the author is still needed before Day 13 is moved to Done.
