# Code Review: Day 17 T4 — Use up a token once and activate the user (KAN-302)
**Date**: 2026-12-30 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 4
**Previous review**: none for T4 ([T3, v2](day-17-t3-review-v2.md))

Scope: the uncommitted changes to `User`, `EmailVerificationService`, `InvalidVerificationTokenException` and `UserTest`.
How it was checked: `mvn test` in your project, and a copy of your main code against a throwaway PostgreSQL 15 (removed afterwards).

## Summary
**Verdict**: 🟡 Ready after fixes
**Requirements**: 8/10 met (R1 partly, R9 missing) · **Verify**: 1/3 · **Findings**: fix now 🔴 0 · 🟠 1 · 🟡 3 · advanced 🔵 1

The hard part is right: a token works exactly once, also with 8 requests at the same moment, and a suspended user stays suspended.
The biggest problem is `UserTest`: 3 of 4 tests fail, and the mistake is in the tests, not in `User`.
The most important lesson: a test must put the object into the state it talks about, and then check that same object.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 4 | Atomic single use and rollback work; a missing user is silently ignored (F2) |
| Architecture & patterns | 5 | The rule is in the entity, the database decides the race |
| Code quality | 3 | Hard-to-read reason line, exception without a message (F4) |
| Naming & structure | 3 | Main code is good, test names break the convention (F1) |
| Tests | 1 | 3 of 4 fail (F1) |
| Security | 5 | No token or hash in the exception or in the log |
| Infrastructure | n/a | Not touched |
| Observability & ops | 2 | The success line is missing (F3) |
| Documentation & collaboration | 3 | Old versions of two files are staged (F4) |
| System architecture | 4 | Known gap: no outbox yet (KAN-305) |

## Findings

### F1. 🟠 Three of the four tests fail because they check the wrong user
**Where**: `services/iam-service/src/test/java/com/banking/iam/user/UserTest.java:11-68`
**Category**: Tests · **Requirements**: R6, R7, Names, Verify

**What's wrong**
`mvn test` says `Tests run: 19, Failures: 3`. There are two separate mistakes, and fixing only one is not enough:
1. **Wrong object.** The closed, suspended and active tests call `verifyEmail()` on their own user, but then read the status of `pendingUser`.
2. **Wrong starting state.** `suspendedUser`, `activeUser` and `colsedUser` are only variable names. The constructor makes every user
   `PENDING_VERIFICATION`. After fixing mistake 1, the suspended and closed tests would still fail, because those users really become `ACTIVE`.
   The active test would pass for the wrong reason.

Also different from the ticket:
- No test checks `emailVerified`. If somebody deletes that line from `verifyEmail()`, no test notices.
- The ticket names two tests, one of them parameterized. You have four with other names.
- The ticket asks for AssertJ, as in `SecureTokensTest`. You use the JUnit assertion.
- `colsedUser` is misspelled, and the four users are nearly the same block of code.

**Why it matters (explained)**
A test has three parts: *given* a state, *when* something happens, *then* check the result. Your *given* is missing and your *then* looks at another object.
Failure scenario: somebody removes the check for `PENDING_VERIFICATION` during a refactoring. Now a fraudster whose account was suspended clicks an
old link and is active again. The suspended test is the only thing that stops this change before production. Banks treat such state rules as controls,
and auditors ask for the test that proves them.

**How to fix**
1. Write one small private method that creates a pending user, and delete the four fields.
2. Keep one test for the pending user, with the name from the ticket.
3. Replace the other three with one parameterized test over the three statuses, with the name from the ticket.
4. In it, set the status first. The ticket's Hint names the Spring helper for this. Don't add a setter to `User`.
5. In both tests, check the status **and** `emailVerified`, on the user that you changed.
6. Do the experiment from Verify: remove the check in `verifyEmail()`. Exactly `SUSPENDED` and `CLOSED` must fail. Put it back.

**Learn more**
- Given/When/Then (also called Arrange/Act/Assert), mutation testing
- JUnit User Guide, "Parameterized Tests", the part about `@EnumSource`

### F2. 🟡 If the user is missing, `verify` reports success and does nothing
**Where**: `services/iam-service/src/main/java/com/banking/iam/verification/EmailVerificationService.java:40-43`
**Category**: Banking correctness · **Requirement**: R1

**What's wrong**
The user is loaded with `orElse(null)`, followed by `if (user != null)`. Without a user, the method simply ends: the token is used up, nobody is
activated, and the caller believes that all went well.

**Why it matters (explained)**
Today the foreign key makes this case impossible, so it is minor. But the `if` tells the next reader that a missing user is normal, and hides the
problem if the impossible happens, for example after a data migration. The customer would get "email verified", could not log in, and the link would be
used up. Nothing in the log would explain it. The rule is **fail fast**: an impossible state must stop loudly. Here it also protects the
data, because an unchecked exception rolls the transaction back, and the link still works afterwards.

**How to fix**
- Let the `Optional` throw when it is empty, and drop the `if`. Use an exception that means "bug in our system", such as `IllegalStateException`.
  `InvalidVerificationTokenException` would be wrong: the customer's link is fine.
- Do the same for the token row after a successful `markUsed`.
- The ticket doesn't mention this case. That is a gap in the ticket.

**Learn more**
- Fail fast; `Optional.orElseThrow`; which exceptions roll back a Spring transaction

### F3. 🟡 The success log line is missing
**Where**: `services/iam-service/src/main/java/com/banking/iam/verification/EmailVerificationService.java:44`
**Category**: Observability · **Requirement**: R9

**What's wrong**
R9 asks for one INFO line with the user ID after success. The class has no logger. In the test run, the log contained no `Email verified`.

**Why it matters (explained)**
A customer calls: "I clicked the link and still can't log in." With the line, support finds out in seconds whether the click arrived. T5 also
searches for this line in its Verify step, so it would fail there.

**How to fix**
- Add a logger as in `ApiExceptionHandler`, and write the line as the last step. Copy the text exactly from R9.
- Use the `{}` placeholder. Only the user ID: no email, token or hash.

**Learn more**
- SLF4J parameterized logging; `docs/security/audit-logging.md` for the difference between a log and an audit record

### F4. 🟡 The reason is hard to read, and small clean-ups before the commit
**Where**: `EmailVerificationService.java:6,34,37,41,44`; `InvalidVerificationTokenException.java:3-14`; `User.java:49-54`; Git staging area
**Category**: Code quality

**What's wrong**
- Line 37 is a condition inside a condition, more than 250 characters long. The order is right, but a reader needs a minute to see it.
- The exception has no message: `getMessage()` is `null`. R10 is met, but a stack trace doesn't say what happened.
- `reason` in the exception is not `final`, although it never changes.
- `@Transactional` comes from `jakarta.transaction`. It works: the rollback was tested. Spring's own annotation is the usual choice in a Spring
  service, because it also offers `readOnly`, isolation and a timeout in seconds.
- `used` is a number of rows, but reads like yes or no.
- Formatting: `user!= null`, `RuntimeException{`, `UNKNOWN,USED`, the empty line before `}`, no empty line before `verifyEmail()`.
- `InvalidVerificationTokenException` and `UserTest` are `AM` in Git: the staged versions are older than your files.

**Why it matters (explained)**
The three reasons end up in the log and decide what support tells the customer. If the next developer misreads the line and swaps the order, a token
that is both used and expired gets the wrong reason. And a plain `git commit` would take the old staged versions.

**How to fix**
1. Move the reason into a small private method that asks one question per step: no row, used, otherwise expired. A static import of `Reason` or an
   ordinary import of the nested enum shortens the names.
2. Give the exception a message with the reason only, and make the field `final`.
3. Change the import of `@Transactional` and rename `used`, for example to `updatedRows`.
4. Format with Ctrl+Alt+L, run `git add` on the four files again, and read `git diff --cached`.

**Learn more**
- "Extract Method" refactoring (IntelliJ: Ctrl+Alt+M); Spring reference, "Using @Transactional"

### F5. 🔵 Advanced (KAN-307): the success line is written before the commit
**Where**: `EmailVerificationService.java`, method `verify` (a gap in R9, not your mistake)
**Category**: Observability

**What's wrong**
Inside the `@Transactional` method, "after success" is still before the commit.

**Why it matters (explained)**
Hibernate sends the change of the user at the commit. If somebody else changed the user at that moment, the commit fails and all is rolled back, but the
log already says "Email verified".

**How to fix**
Write the line after the commit: in the caller, or in a listener bound to the commit. The ticket compares both. For T4, follow R9 as it is.

**Learn more**
- Spring reference, "Transaction-bound Events"

## Architecture review (whole application)
T4 fits the design: IAM owns its two tables, no other service is called inside the transaction, and no money is involved. Refresh tokens (Day 19) can use
the same "conditional `UPDATE`, then count the rows" pattern. The missing `user.verified` event is known and must be solved before go-live (KAN-305).
The IAM overview still shows another table (`verification_tokens`); the T1 review already noted it. No new system finding.

| Issue | To change | Ticket | Priority |
|---|---|---|---|
| No `user.verified` event, no outbox | `iam-service` | KAN-305 | before go-live |
| 500 when the user is changed at the same moment | `verify` | KAN-305 | before go-live |

## Missing tests
The unit tests from the ticket are in F1. Database tests (race, expiry, rollback) are already in KAN-305, so there is no new ticket.

## Structure & naming
Files and packages are right.

| Where | Now | Better | Rule / why |
|---|---|---|---|
| `UserTest.java:46` | `pending_user_verify_email_test` | `verifyEmail_whenPending_thenActivatesUser` | Name from the ticket |
| `UserTest.java:52,58,64` | three test methods | `verifyEmail_whenNotPending_thenKeepsStatus` | Name from the ticket |
| `UserTest.java:36` | `colsedUser` | not needed after F1 | Spelling |
| `EmailVerificationService.java:34` | `used` | `updatedRows` | It is a number, not yes or no |

## What you have to correct
1. **F1**: repair `UserTest`: right starting status, right object, both values checked, names from the ticket. `mvn test` must show 19 tests, 0 failures.
2. **F2**: throw when the user or the token row is missing, instead of ignoring it.
3. **F3**: add the INFO line from R9.
4. **F4**: move the reason into its own method, complete the exception, clean up, and stage the files again.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-307 | F5 | Log only after the commit |

## What you did well
- **`markUsed` decides first** (`EmailVerificationService.java:34`): in 20 races with 8 requests each, exactly 20 succeeded and 140 got `USED`.
  This is the same technique that prevents a double payment.
- **"Now" is read once** (`EmailVerificationService.java:33`): one call has one time, so its checks can't contradict each other.
- **`USED` is checked before `EXPIRED`** (`EmailVerificationService.java:37`): a token that is both gets the reason that helps support.
- **The rule is in `User.verifyEmail()`** (`User.java:49-54`), without setters: no other code can activate a suspended user by accident.
- **No `save()` needed**: you trusted dirty checking, and `version` went from 0 to 1 by itself.

## Requirements checklist
- [ ] **R1** Order and one transaction are right; a missing user is skipped (F2)
- [x] **R2** `markUsed` decides alone: 20 races, 20 winners
- [x] **R3** `UNKNOWN`, `USED`, `EXPIRED`, and `USED` for used and expired: all tried
- [x] **R4** Used and expired tokens: the user and `used_at` are unchanged. Unknown tokens match no row
- [x] **R5** One `Instant.now()`; the query uses `expiresAt > :now`, so the exact moment is expired (read, not tried)
- [x] **R6** Pending becomes active; suspended and closed keep their status, `email_verified` is true
- [x] **R7** Second valid token of a verified user: no error, token used up, user unchanged (`version` stays 1)
- [x] **R8** No `void set` in `User.java`
- [ ] **R9** No log line (F3)
- [x] **R10** The message is `null`, so it contains no token (improve it in F4)

**Verify**
- [ ] `mvn test`: 19 run, 3 failures
- [x] `grep` for setters: nothing
- [ ] Experiment without the check: only makes sense after F1

**Also tried**: when the change of the user fails in the database, the token stays unused, and the same link works afterwards.

**Parent DONE WHEN**: "Verifying sets `status='active'` and `email_verified=true`" works in the service; the endpoint follows in T5.

## Production-readiness gaps
Known and in KAN-305: outbox event, a new link for expired ones, database tests, metrics, clean-up of old tokens.

## Learning plan from this review
1. **Given/When/Then**: the cause of F1. Resource: Martin Fowler, "GivenWhenThen".
2. **Parameterized tests**: you will test many state rules in the Account Service. Resource: JUnit User Guide.
3. **Fail fast and `Optional`**: the cause of F2. Resource: Javadoc of `java.util.Optional`.
4. **When Hibernate flushes**: explains F5. Resource: Hibernate User Guide, "Flushing".

## Questions to reflect on
1. If you only correct the object in the assertions, which tests still fail, and why?
2. Why is it good that the token becomes free again when saving the user fails?
3. The second request waits for the first. What does it see if the first one is rolled back?
4. Why is `InvalidVerificationTokenException` the wrong exception for a missing user?
