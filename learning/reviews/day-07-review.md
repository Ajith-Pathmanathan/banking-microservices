# Code Review: Day 7 — Account Service Schema (T0, T1, first draft of T2)
**Date**: 2026-11-28 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 4 · **Story**: KAN-23

**Scope**: `b569df0` (KAN-159, T0), `e21d92d` (KAN-160, T1) and the uncommitted first draft of `V001__create_accounts.sql` (KAN-161, T2).
**How it was checked**: V001 applied as `accounts_user` to a throwaway `postgres:15-alpine` container (same image as `compose.yml`), then probing INSERTs; the container was removed afterwards. `bank_db_pg` was not touched.

> The T2 findings in this file (F1–F7) were re-checked later the same day, and most are already fixed. See [`day-07-t2-review.md`](day-07-t2-review.md) for the current state of the migration.

## Summary
**Verdict**: 🟡 Ready after fixes · **DONE WHEN**: 2/5 met · **Findings**: 🔴 0 · 🟠 4 + 1 architecture · 🟡 4 · 🔵 2 (+3 advanced)

T0 and T1 are good work. The PostgreSQL 15 ownership fix is correct (it closed KAN-156). The status diagram is the strongest design work so far, because every forbidden transition has a written reason. The first draft of the migration didn't apply: `match` isn't PostgreSQL, and `VARCHAR(10)` couldn't hold its own default `pending_activation`. The biggest risk is drift: the CHECK lists already disagreed with the diagram drawn an hour earlier, and the Day 21 roadmap has a third version. **Lesson of the day**: a constraint only protects you once it's tested. Prove that every allowed value inserts, not just that `banana` fails.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 2 | No balance column ✅, closed-iff-closed_at ✅; nullable version, no TIMESTAMPTZ, `closing` missing |
| Architecture & patterns | 4 | Well-reasoned state machine; terminal `closed`; rules enforced in the DB; Day 21 conflict (A1) |
| Code quality | 2 | Migration failed (syntax, lengths); missing indexes |
| Naming & structure | 3 | Flyway `V001__` name and location ✅; constraint names inconsistent |
| Tests | — | T5 not reached yet |
| Security | 4 | Each service user owns its DB (least privilege) ✅; DDL/DML split postponed |
| Infrastructure | 4 | Init-script fix correct; it only runs on an empty volume |
| Observability & ops | — | Not in scope |
| Documentation & collaboration | 3 | Excellent FSM doc; commit format and a mixed commit (F8) |
| System architecture | 3 | FSM conflict across docs (A1); KAN-155, KAN-157 still open |

## Findings

### F1. 🟠 V001 does not apply: invalid `match` operator and `VARCHAR(10)` too short
**Where**: `V001__create_accounts.sql:5,6,20` · **Category**: Code quality (SQL) · **Status**: ✅ fixed in the T2 re-review

**What's wrong**: `CHECK (currency match '^[A-Z]{3}$')` gives `syntax error at or near "match"`. `status VARCHAR(10) DEFAULT 'pending_activation'` (18 characters) and `premium_checking` (16) give `value too long for type character varying(10)`.

**Why it matters**: the column type is checked *before* the CHECK constraint. If the type is narrower than the values the CHECK allows, those values can never be stored. Here the default status of every new account couldn't be stored, so no account could ever be opened: every `POST /v1/accounts` on Day 21 would return a 500.

**How to fix**: use `~` (the POSIX regex operator) and `VARCHAR(20)`. Never edit a migration once it has been applied anywhere; fix forward with a new `V00n`.

**Learn more**: PostgreSQL docs "Pattern Matching" and "Character Types"; Flyway checksums (ADR-009).

### F2. 🟠 CHECK lists don't match the FSM: `closing` missing, `saving` vs `savings`
**Where**: `V001:19,22` vs `docs/services/account/overview.md` "Account status lifecycle" · **Category**: Banking correctness · **Status**: ✅ fixed

**Why it matters**: the state machine has three copies that must agree: the doc, the DB (CHECK + T4 trigger) and later the Java enum. Without `closing`, the path `active → closing → closed` can't happen, so customers couldn't close accounts. Account closure is a regulated customer right (e.g. the EU Payment Accounts Directive).

**How to fix**: copy the list straight from the T1 table. In T5, insert one row per status and per type.

### F3. 🟠 Audit columns couldn't be trusted
**Where**: `V001:9-18` · **Category**: Banking correctness (audit) · **Status**: ✅ fixed

**What was wrong**:
- `TIMESTAMP` stores the clock reading without a time zone.
- `created_at` was nullable and had no default.
- `created_by`/`updated_by VARCHAR(20)` can't hold a 36-character UUID.

**Why it matters**: if a regulator asks whether an account was frozen before or after a 14:00 UTC court order, a zone-less timestamp can't answer it. A row with no creation time breaks the audit trail (ADR-007). Store the immutable user id, not a username that can be renamed or reused.

### F4. 🟠 `version` is nullable, so optimistic locking can be bypassed
**Where**: `V001:13` · **Category**: Banking correctness (concurrency) · **Status**: ❌ **still present** (see the T2 review)

### F5. 🟡 Missing indexes on `user_id` and `status`
**Where**: end of `V001` · **Category**: Performance · **Status**: ❌ **still present**

### F6. 🟡 No `id` default and no `closed_at >= opened_at` check
**Where**: `V001:2` · **Status**: ✅ fixed

### F7. 🟡 Constraint names don't follow one pattern; uneven formatting
**Where**: `V001:19-22` · **Category**: Naming · **Status**: ❌ **still present** (3 of 5 names)

### F8. 🟡 Commit messages copy the sub-task title instead of Conventional Commits
**Where**: `e21d92d`, `b569df0` (same pattern since Day 6) · **Category**: Collaboration

**What's wrong**: `KAN-160 T1. Draw the account status FSM (~10 min)` has no type or scope, and it includes a time estimate. `b569df0` mixes three unrelated changes: the init-script ownership fix, `.idea` in `.gitignore`, and the Jira backup.

**Why it matters**: in a bank, `git log` is change-management evidence (SOX/ITGC). `fix(db)` vs `docs(account)` tells reviewers and release tooling what kind of change each commit is. A mixed commit can't be reverted on its own.

**How to fix**: `KAN-160 docs(account): add account status lifecycle FSM`. Commit the Jira export separately. Don't rewrite pushed history; apply this from the next commit.

**Learn more**: conventionalcommits.org v1.0.0; "atomic commits".

### 🔵 Suggestions
- **S1. `accounts.user_id` and the `account_holders` primary row are two sources of truth.** Nothing forces them to agree, and authorization ("may this user see this account?") will read one or the other. Pick one, or document `accounts.user_id` as "opening customer, never changes". Do this in T6.
- **S2. Free-text `closed_reason`/`status_reason`.** Fine for today; reason codes are an advanced topic.

## Architecture review (whole application)
Today's work fits the design: the Account DB holds metadata only (no balances, ADR-005), each service owns its own database, and Flyway owns the DDL (ADR-009).

### A1. 🟠 The account status FSM contradicts itself across the docs and the roadmap
**Where**: `docs/services/account/overview.md` (Day 7 FSM, and `:127-128`) vs `learning/ENTERPRISE_ROADMAP.md:837` and `:1155-1177` (Day 21) · **Category**: Architecture (system) · **Fix by**: before Day 21

**What's wrong**: Day 7 has `pending_activation, active, frozen, dormant, closing, closed` and no direct `active → closed`. Day 21 has `pending, active, frozen, suspended, closed`, with `active → suspended → closed` and a direct `active → closed`.

**Why it matters**: following Day 21 literally gives a Java enum with `SUSPENDED` that the DB rejects, or a direct close that skips settling the balance. The Transaction and Payment services will decide "can this account move money?" from the status, so a wrong name blocks or allows payments by mistake.

**How to fix**: make the Day 7 FSM in `overview.md` the single source of truth and point Day 21 to it. Decide whether `suspended` (bank-initiated, suspicious activity) is a separate state from `frozen` (legal hold). Write a short ADR, "Account lifecycle states".

| Issue | Files/docs to change | Priority |
|---|---|---|
| A1 FSM conflict | `ENTERPRISE_ROADMAP.md:837,1155-1177`, `overview.md`, new ADR | before Day 21 |
| KAN-155 Oracle XE vs 23ai docs | compose / ledger docs | existing ticket |
| KAN-157 ADR-008 | `DECISION.md` | existing ticket |

## What you did well
- **`ck_accounts_closed_consistency` (`V001:21`)**: `(status = 'closed') = (closed_at IS NOT NULL)` makes both half-states impossible in one line. Many production schemas only check one direction.
- **No balance column**: Account holds metadata only, and the Ledger is the source of truth.
- **UNIQUE on `account_number` is not partial**: numbers stay unique even after soft delete, so they're never reused. You also avoided the duplicate-index pitfall.
- **FSM "Design decisions"**: every forbidden transition has a reason (e.g. `frozen → closing` would pay out held funds).
- **T0**: you fixed it with database ownership instead of the tempting superuser shortcut, consistently for all seven services.
- **No FK from `user_id` to IAM**: correct database-per-service thinking.

## DONE WHEN checklist
- [ ] Flyway migrations apply cleanly to an empty `accounts_db`: V001 applies now (T2 re-review); `flyway info` is T5
- [x] `accounts` has `version` and `deleted_at`: met (`version` must become NOT NULL)
- [ ] Invalid status rejected by a CHECK, proved by a failing INSERT: the constraint works; the proof belongs to T5
- [x] Balances are not stored here: met (`grep -ci balance` → 0)
- [ ] closed → anything rejected, unknown transitions rejected: T4 not started

## Advanced findings (out of scope)
Out of scope for the 2-hour plan; tracked as advanced tickets (never in a sprint):
- **D1** → KAN-177: `account_number VARCHAR(20)` vs IBAN (up to 34 characters, ISO 13616)
- **D2** → KAN-178: no path to close a frozen account by order of an authority (sanctions/forfeiture)
- **D3** `updated_at` only set on INSERT: already on KAN-167's deferred list, no new ticket

## Questions to reflect on
1. Your Java enum will have `CLOSING`. Where will the one test live that proves the enum, the CHECK and the trigger contain the same values?
2. Two Compliance officers freeze and unfreeze the same account within 5 ms. Which column stops a lost update, and what HTTP status should the loser get?
3. If the JVM default zone is Asia/Colombo and the DB session is UTC, what does a `TIMESTAMP` column store for `LocalDateTime.now()`? What does a `TIMESTAMPTZ` column store?
4. Who decides that an account is `dormant`: the Account Service, a scheduler, or the Ledger (which knows the last transaction)?
