# Code Review: Day 17 T4 — Use up a token once and activate the user, second re-review (KAN-302)
**Date**: 2026-12-31 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 5
**Previous review**: [day-17-t4-review-v2.md](day-17-t4-review-v2.md)

Scope: the uncommitted T4 files. The T5 files are not reviewed here.
How it was checked: `mvn test` in your project; a copy against a throwaway PostgreSQL 15; a second copy without the status check in `verifyEmail()`.

## Summary
**Verdict**: ✅ The behaviour is right. Before the commit: a small clean-up (F1)
**Requirements**: 10/10 met · **Verify**: 3/3 · **Findings**: fix now 🔴 0 · 🟠 0 · 🟡 1 · advanced: no new ones

The fault in `verifyEmail()` is fixed, and the test now really protects the rule: without the status check, exactly the two right cases fail.
What is left is unused code in the test and one constructor that differs from the ticket.

## Earlier findings
| # (v2) | Finding | Status | Evidence |
|---|---|---|---|
| F1 🟠 | `emailVerified` only for pending users | ✅ Fixed | Suspended and closed users: status kept, `email_verified=true` on the database |
| F2 🟡 | Names and clean-ups | ⚠️ Mostly | Test names, AssertJ, `updatedRows`, `static` logger are done. The rest: F1 below |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 5 | Single use, rollback and the status rule all work |
| Architecture & patterns | 5 | The rule is in the entity, the database decides the race |
| Code quality | 4 | Clear; unused code in the test (F1) |
| Naming & structure | 5 | Names as in the ticket |
| Tests | 5 | They fail when the rule is removed |
| Security | 5 | No token or hash in the log or exception |
| Infrastructure | n/a | Not touched |
| Observability & ops | 4 | Log line as in R9 |
| Documentation & collaboration | 3 | T5 files and old versions are staged (F1) |
| System architecture | 4 | Known gap: no outbox yet (KAN-305) |

## Findings

### F1. 🟡 Unused code, an extra constructor parameter, and the staging area
**Where**: `UserTest.java:5,10,12,27-33`; `InvalidVerificationTokenException.java:7`; `EmailVerificationService.java:40,45,51`; `User.java:48-49`; Git
**Category**: Code quality

**What's wrong**
- `getUsers()` and the imports `Arguments` and `Stream` are no longer used. The ticket asks for no unused code or imports.
- `assertThat` comes from `AssertionsForClassTypes`. It works here, but this class has no checks for lists and other interfaces.
  `SecureTokensTest` is the example for the usual import.
- The ticket names the constructor `InvalidVerificationTokenException(Reason reason)`. Yours also takes a message, and it says "token was expired or used"
  for both cases, although the reason is known at that point.
- Formatting: no space after the comma in lines 40 and 45, an empty line before `}`, no empty line before `verifyEmail()`.
- T5 files are staged, and the staged versions of the T4 files are old.

**Why it matters (explained)**
With two parameters, every caller can pass a text that doesn't fit the reason, or by mistake the token itself. If the exception builds its own message
from the reason, text and reason always agree, and R10 can't be broken by a caller. And a commit now would contain nearly empty classes.

**How to fix**
1. Delete `getUsers()`, then Ctrl+Alt+O (optimize imports). Import `assertThat` from `org.assertj.core.api.Assertions`.
2. Take only the reason in the constructor, and build the message from it there.
3. Format with Ctrl+Alt+L.
4. Unstage the T5 files, stage the five T4 files again, and read `git diff --cached`.

**Learn more**
- Pro Git, chapter 2.4, "Unstaging a Staged File"

## Architecture review (whole application)
Nothing new. KAN-305 and KAN-307 cover the open points.

## Missing tests
None for T4. Database tests are in KAN-305.

## Structure & naming
Everything is right.

## What you have to correct
1. **F1**: remove the unused code, let the exception build its own message, format, and stage only the T4 files.

## Advanced (out of scope, not blocking)
No new tickets. KAN-307 stays open.

## What you did well
- **A test that can fail** (`UserTest.java:44-51`): it uses the status as start value and as expected value, and it finds the removed check.
- **`verifyEmail()`** (`User.java:49-54`): two facts, two rules, four lines.
- **`updatedRows == 0`** (`EmailVerificationService.java:38-41`): the line now explains itself.

## Requirements checklist
- [x] **R1** Order and one transaction; a missing user throws
- [x] **R2** 20 races with 8 requests each: 20 successes, 140 times `USED`
- [x] **R3** Three reasons; used and expired gives `USED`
- [x] **R4** Rejected tokens change nothing
- [x] **R5** One "now"; the exact moment is expired (read, not tried)
- [x] **R6** Status and `emailVerified` as in the ticket's table, for all four statuses
- [x] **R7** Second valid token: no error, token used up, user unchanged
- [x] **R8** No setters
- [x] **R9** Log line exactly as in the ticket
- [x] **R10** No token or hash in the message

**Verify**
- [x] `mvn test`: 19 run, 0 failures
- [x] No setter in `User.java`
- [x] Experiment: exactly `SUSPENDED` and `CLOSED` fail

**Parent DONE WHEN**: "Verifying sets `status='active'` and `email_verified=true`": the service part is met. The endpoint follows in T5.

## Production-readiness gaps
Unchanged: KAN-305.

## Learning plan from this review
1. **Make wrong use impossible**: an API with fewer parameters has fewer ways to be used wrongly. Resource: Effective Java, Item 51.

## Questions to reflect on
1. Why is a test that you have seen fail worth more than one that was always green?
