# Code Review: Day 17 T4 — Use up a token once and activate the user, re-review (KAN-302)
**Date**: 2026-12-31 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 5
**Previous review**: [day-17-t4-review.md](day-17-t4-review.md)

Scope: the uncommitted T4 files, plus the new `ServiceException`. The files for T5 (controller, request, response, error handler) are not reviewed here.
How it was checked: `mvn test` in your project; a copy against a throwaway PostgreSQL 15; a second copy without the status check in `verifyEmail()`.

## Summary
**Verdict**: 🟡 Ready after fixes: one new fault in `User`
**Requirements**: 8/10 met (R6 broken, R7 only partly checked by tests) · **Findings**: fix now 🔴 0 · 🟠 1 · 🟡 1 · advanced: no new ones

The service is good now: missing users are no longer ignored, the reason is readable and the log line is there. But `User.verifyEmail()` was right in the
last version and has changed: `emailVerified` is now set only for pending users. All 19 tests are green because the test expects the wrong value.
The most important lesson: the expected value of a test comes from the requirement, never from what the code does now.

## Earlier findings
| # (v1) | Finding | Status | Evidence |
|---|---|---|---|
| F1 🟠 | `UserTest` checks the wrong user | ⚠️ Partly | Right object and right starting status. New: wrong expected value, status not checked (F1). Names: F2 |
| F2 🟡 | Missing user ignored | ✅ Fixed | `orElseThrow`, `EmailVerificationService.java:47-48` |
| F3 🟡 | No success log line | ✅ Fixed | `Email verified user_id=e13df5ac-...` in the test run |
| F4 🟡 | Readability and clean-up | ⚠️ Mostly | Reason readable, `final` field, Spring's `@Transactional`. The rest: F2 |
| F5 🔵 | Log line before the commit | Advanced | KAN-307 |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 3 | Single use is right; `email_verified` is wrong for suspended and closed users (F1) |
| Architecture & patterns | 5 | The rule is in the entity, the database decides the race |
| Code quality | 4 | Much easier to read |
| Naming & structure | 3 | Test names (F2) |
| Tests | 2 | Green, but they protect the fault (F1) |
| Security | 5 | No token or hash in the log or exception |
| Infrastructure | n/a | Not touched |
| Observability & ops | 4 | Log line as in R9 |
| Documentation & collaboration | 3 | T4 and T5 are mixed in the working tree (F2) |
| System architecture | 4 | Known gap: no outbox yet (KAN-305) |

## Findings

### F1. 🟠 `emailVerified` is set only for pending users, and the test expects it
**Where**: `services/iam-service/src/main/java/com/banking/iam/user/User.java:49-54`; `services/iam-service/src/test/java/com/banking/iam/user/UserTest.java:43-48`
**Category**: Banking correctness, Tests · **Requirement**: R6

**What's wrong**
`this.emailVerified = true` moved into the `if`. R6 says: always set it to `true`, and change **only the status** under the condition.
Tried on the database with a valid token:

| Status before | `email_verified` after: R6 | `email_verified` after: your code |
|---|---|---|
| `suspended` | true | **false** |
| `closed` | true | **false** |

The token is used up, and the log says "Email verified", but the database says the opposite.

The test can't find this, for two reasons:
- It uses `assertFalse(user.isEmailVerified())`. The ticket's table says `true` in every row.
- It doesn't check the status, which is its main purpose ("then keeps status").

**Why it matters (explained)**
There are two separate facts. "This person can read this mailbox" is true after the click, whoever they are. "This person may use the bank" is a decision
of the bank, and the click must not change it.
Failure scenario: a customer is suspended during a check and clicks the link. Later the bank lifts the suspension and sets the status to active. Now the
account is active, but its email counts as unverified, and the link is already used up. There is no way to get a new link yet (KAN-305), so support must
repair the data by hand.

A test that copies the current behaviour is worse than no test: it is green, gives false safety, and fails for the person who repairs the code.

**How to fix**
1. In `verifyEmail()`, move the line for `emailVerified` out of the `if`, as in your first version.
2. In the parameterized test, expect `true` for `emailVerified`.
3. Also check that the status is the same as before. The test needs the expected status for that, so pass the **status** as the parameter instead of a
   finished user. `@EnumSource` does it, and `getUsers()` is no longer needed.
4. Run the experiment again: without the check, exactly `SUSPENDED` and `CLOSED` must fail. Today all three fail, `ACTIVE` too, which shows that the
   test checks the wrong thing.

**Learn more**
- Test oracle: where does the expected value come from?
- The table "Examples to check against" in KAN-302: each row is one test case

### F2. 🟡 Names and small clean-ups that are left
**Where**: `UserTest.java:12,37,45`; `InvalidVerificationTokenException.java:3-14`; `EmailVerificationService.java:20,38,51`; Git
**Category**: Naming, code quality

**What's wrong**
- The test names are not those of the ticket, and the assertions are from JUnit instead of AssertJ. The wildcard import `Assertions.*` goes with them.
- The exception still has no message (`null`).
- `used` is a number of rows. The logger is not `static`, as it is in `ApiExceptionHandler`.
- Formatting: `RuntimeException{`, `UNKNOWN,USED,EXPIRED`, missing and extra empty lines.
- The T5 files are staged too, and the staged versions of the T4 files are old. `ServiceException` belongs to T4, because `verify` needs it.

**Why it matters (explained)**
When a test fails in the build, its name is the first thing you read. `verifyEmail_whenNotPending_thenKeepsStatus` states the rule, and it would also have
reminded you to check the status. One commit per ticket lets the team undo T5 without losing T4.

**How to fix**
1. Take both test names from the ticket and use `assertThat`, as in `SecureTokensTest`.
2. Pass a message with the reason to `super(...)`, without token or hash.
3. Rename `used`, make the logger `static`, format with Ctrl+Alt+L.
4. Stage only the five T4 files: `User`, `EmailVerificationService`, `InvalidVerificationTokenException`, `ServiceException`, `UserTest`. Check with
   `git diff --cached`.

**Learn more**
- `docs/testing/testing-strategy.md`; Pro Git, chapter 7.2, "Interactive Staging"

## Architecture review (whole application)
Nothing new since the [previous review](day-17-t4-review.md). KAN-305 and KAN-307 cover the open points.

## Missing tests
Nothing besides F1. Database tests are in KAN-305.

## Structure & naming
| Where | Now | Better | Rule / why |
|---|---|---|---|
| `UserTest.java:37` | `pending_user_verify_email_test` | `verifyEmail_whenPending_thenActivatesUser` | Name from the ticket |
| `UserTest.java:45` | `non_pending_user_verify_email_test` | `verifyEmail_whenNotPending_thenKeepsStatus` | Name from the ticket |
| `EmailVerificationService.java:38` | `used` | `updatedRows` | It is a number |

## What you have to correct
1. **F1**: always set `emailVerified`; in the test, expect `true` and check that the status stays the same.
2. **F2**: test names and AssertJ, exception message, small clean-ups, stage only the T4 files.

## Advanced (out of scope, not blocking)
No new tickets. KAN-307 stays open.

## What you did well
- **`orElseThrow` for the unknown token** (`EmailVerificationService.java:39-40`): it removed the nested condition, and `USED` still comes before `EXPIRED`.
- **A separate exception for the missing user** (`EmailVerificationService.java:48`): a fault in our system is not reported as a bad link.
- **One `createUser` method with the status** (`UserTest.java:15-25`): the four copies are gone, without a setter in `User`.
- **Single use is still safe**: 20 races with 8 requests each, 20 successes, 140 times `USED`.

## Requirements checklist
- [x] **R1** Order and one transaction
- [x] **R2** `markUsed` decides alone
- [x] **R3** Three reasons; used and expired gives `USED`
- [x] **R4** Rejected tokens change nothing
- [x] **R5** One "now"; the exact moment is expired (read, not tried)
- [ ] **R6** Status is right, `emailVerified` stays `false` for suspended and closed users (F1)
- [ ] **R7** Works for a verified user on the database; `UserTest` doesn't check the status and expects `false` (F1)
- [x] **R8** No setters
- [x] **R9** Log line exactly as in the ticket
- [x] **R10** No token in the exception

**Verify**
- [x] `mvn test`: 19 run, 0 failures, but the test expects the wrong value
- [x] `grep` for setters: nothing
- [ ] Experiment: 3 cases fail instead of exactly 2 (F1)

**Parent DONE WHEN**: "Verifying sets `status='active'` and `email_verified=true`" works for a pending user.

## Production-readiness gaps
Unchanged: KAN-305.

## Learning plan from this review
1. **Expected values from the requirement**: write the test from the ticket's table before you look at the code. Resource: Kent Beck, "Test-Driven Development".
2. **`@EnumSource`**: shorter than `@MethodSource` when only an enum changes. Resource: JUnit User Guide.

## Questions to reflect on
1. All tests were green and the code was wrong. How could you have noticed it yourself?
2. Why are "email verified" and "account active" two columns and not one?
