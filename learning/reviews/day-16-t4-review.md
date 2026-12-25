# Code Review: Day 16 T4 — Register users without revealing known emails (KAN-283)
**Date**: 2026-12-25 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 6 (plus the entity, repository, V001 and the related docs)

Scope: the uncommitted T4 files: `PasswordConfig`, `EmailSender`, `LoggingEmailSender`, `RegistrationService`, `RegisterResponse`, `RegistrationController`.
How it was checked: your exact code was built and started in a copy, with a throwaway PostgreSQL 15. All fixes below were tried in a second copy.
There are no earlier T4 reviews.

## Summary
**Verdict**: 🔴 Needs rework before the commit
**Requirements**: 1/7 met · **Verify**: 1/3 met · **DONE WHEN (T4)**: 1/3 met
**Findings**: fix now 🔴 0 · 🟠 4 · 🟡 3 · advanced 🟡 2

The structure is right: you hash first, let the database decide the race, and check the constraint name. But one annotation, `@Transactional`,
undoes the race handling: some callers get a 500. The hash also has cost 10, not 12, and the owner of a known email is never told.
Most fixes are one to five lines. The most important lesson is F1: catching an exception doesn't save a transaction that is already broken.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 3 | Never two users for one email; the race gives a 500 (F1) |
| Architecture & patterns | 4 | Controller → service → repository; the email sender is behind an interface |
| Code quality | 3 | Constructor injection, precise exception check; leftovers (F7) |
| Naming & structure | 4 | All files in the right package; one method name is too vague (F6) |
| Tests | n/a | T4 asks for none: KAN-286, KAN-297 |
| Security | 2 | BCrypt too weak (F2), no warning to the owner (F3) |
| Infrastructure | n/a | Nothing changed |
| Observability & ops | 2 | The log line says nothing useful (F6) |
| Documentation & collaboration | 3 | Old versions are still staged in Git, see the end |
| System architecture | 3 | No event for the two registration emails (F8) |

## Findings

### F1. 🟠 Two registrations at the same moment: some callers get a 500
**Where**: `registration/RegistrationService.java:28` (`@Transactional`), `:34-42`
**Category**: Banking correctness

**What's wrong**
You catch the `DataIntegrityViolationException` correctly, but *inside* the transaction. Measured with 15 rounds of 6 requests at once:

| Version | 200 | 500 |
|---|---|---|
| Your code | 78 | **12** |
| Same code without `@Transactional` | 90 | 0 (13 clashes were caught correctly) |

There was always only one row per email, so the data is safe. It depends on timing: one of my runs with 20 requests had no 500 at all. So one good try proves nothing.

**Why it matters (explained)**
`saveAndFlush` has its own `@Transactional`. Because `register` already started a transaction, it joins that one. When the insert fails, this happens:
1. Spring marks the *whole* transaction as "rollback-only": it can only be undone.
2. Your `catch` handles the exception, and `register` returns normally.
3. Now Spring tries to commit, sees the mark, and throws `UnexpectedRollbackException: Transaction silently rolled back`. This is after your `catch`, so nobody handles it.

Scenario: Maria taps "Register" twice on a slow phone. One request succeeds, the other shows "Internal Server Error". She thinks it failed and calls support.
The 500 also breaks the rule of this endpoint: it tells the caller that the email exists.

There is a second cost. The transaction starts *before* the hash, so each request holds a database connection while BCrypt runs.
With a pool of 2 connections, 8 registrations at once took about 350 ms with the annotation and 150 ms without. At cost 12 the hash is about
four times slower, so the effect grows. A wave of registrations could block every other request in IAM, login included.

**How to fix**
Remove `@Transactional` and its import. `saveAndFlush` then opens a short transaction of its own, which is finished before your `catch` runs. This is the hint in the ticket.
It is enough because there is only one write. When `user.created` must be saved together with the user (KAN-286), move the writes into a second class with
`@Transactional`, and keep the `catch` outside.

Also remember for later: this was `jakarta.transaction.Transactional`. In a Spring project use `org.springframework.transaction.annotation.Transactional`,
which has more options, such as `readOnly` and `timeout`.

**Learn more**
- Transaction propagation `REQUIRED` and "rollback-only" (Spring reference, "Transaction Propagation")
- Never do slow work inside a database transaction

### F2. 🟠 The password hash has cost 10, not 12
**Where**: `config/PasswordConfig.java:12`
**Category**: Security

**What's wrong**
`new BCryptPasswordEncoder()` uses Spring's default, 10. The stored hash starts with `$2a$10$`, and the plan, `CLAUDE.md` and DONE WHEN ask for 12.

**Why it matters (explained)**
The cost is an exponent: 10 means 1,024 rounds, 12 means 4,096. If the table is stolen, your version lets an attacker test four times as many passwords
in the same time. The cost is also stored inside each hash, so changing it later doesn't improve old hashes; each user would have to log in again first.

**How to fix**
```java
private static final int BCRYPT_COST = 12;

@Bean
public PasswordEncoder passwordEncoder() {
    return new BCryptPasswordEncoder(BCRYPT_COST);
}
```
In the test copy, a request went from about 0.14 s to 0.5 s. That is on purpose: it is slow for the attacker too.

**Learn more**
- OWASP Password Storage Cheat Sheet, "Work factors"

### F3. 🟠 The owner of a known email is never told
**Where**: `registration/RegistrationService.java:31-33` and `:38-40`
**Category**: Security

**What's wrong**
For a known email the method returns at once. No stub is called, neither here nor when the race is lost. `EmailSender` has no method for it.

**Why it matters (explained)**
You hide the known email from the *caller*, which is right. But then the email is the only way to tell the *owner*. Two people need it:
- Maria, who forgot that she has an account. She waits for a verification email that never comes.
- Maria, whose address an attacker is trying. She gets no warning.

**How to fix**
1. The stub needs the user ID, and `existsByEmail` gives only yes or no. Replace it with a query for the ID (`user/UserRepository.java`):
   ```java
   @Query("SELECT u.id FROM User u WHERE lower(u.email) = lower(:email)")
   Optional<UUID> findIdByEmail(@Param("email") String email);
   ```
   It loads one column, not the whole user with the hash, and still uses the index.
2. Known email: call `emailSender.sendDuplicateRegistrationNotice(userId)`.
3. In the `catch`, look up the ID again and call the same method. The other request has saved the user by then. This works only after F1 is fixed.

**Learn more**
- OWASP Authentication Cheat Sheet, "Account creation"

### F4. 🟠 The response has the wrong status name
**Where**: `registration/RegisterResponse.java:7`
**Category**: Architecture (API contract)

**What's wrong**
The answer says `"status": "pending_verification"`. The contract (`docs/api/core-endpoints.md`, endpoint 1) and the ticket say `"verification_pending"`.
The two names look alike, but they are different on purpose:

| Name | Where | Meaning |
|---|---|---|
| `pending_verification` | Database column `status` | State of the *user* |
| `verification_pending` | API response | State of the *registration* |

**Why it matters (explained)**
A mobile app written from the contract checks for `verification_pending`. It gets something else and shows an error, although the registration worked.
Reading the value from `UserStatus` also ties the public API to the database: whoever renames the database value later breaks every client without noticing.
And for a known user who is `active`, the answer isn't the user's status at all.

**How to fix**
Use a constant in `RegisterResponse` and remove the `UserStatus` import:
```java
private static final String VERIFICATION_PENDING = "verification_pending";
```
Your factory method `pending(email)` is good. Keep it.

**Learn more**
- API contract versus internal model; `docs/api/api-standards.md`, breaking changes

### F5. 🟡 The email is saved as typed, not in lower case
**Where**: `registration/RegistrationService.java:35`
**Category**: Code quality

**What's wrong**
`New.Person@Example.com` is stored exactly like that. The ticket asks for lower case.

**Why it matters (explained)**
Duplicates are still impossible, because the index uses `lower(email)`. But every later query must remember `lower(...)`. One forgotten place, for example the login on Day 18 with
`email = ?`, and this customer can't log in. Bringing data into one form before saving is called *normalising*.

**How to fix**
```java
String email = registerRequest.email().toLowerCase(Locale.ROOT);
```
Use `email` for the lookup and for `new User(...)`, but `registerRequest.email()` for the response: the caller gets back what they sent.
`Locale.ROOT` matters: with a Turkish server setting, `toLowerCase()` turns `I` into `ı`, which is another letter.

**Learn more**
- Normalising input; Javadoc of `String.toLowerCase(Locale)`

### F6. 🟡 The email stub doesn't say which email, or for whom
**Where**: `notification/LoggingEmailSender.java:12`, `notification/EmailSender.java:4`
**Category**: Observability

**What's wrong**
Every call logs the same text: `Hi %s , have been registered , waiting for verification`. The `%s` is printed as it is, because SLF4J uses `{}`, and no value is passed.
The kind of email and the user ID are missing. The interface asks for `email` and `name`, which the log must never contain.

**Why it matters (explained)**
A log line is for the person on call. "Did Maria get her email?" can't be answered from this one. The user ID answers it and is no personal data that others can read directly.
If the interface doesn't hand over the address, nobody can log it by mistake.

**How to fix**
Two methods, one for each kind of email, both with the user ID only:
```java
void sendEmailVerification(UUID userId);
void sendDuplicateRegistrationNotice(UUID userId);
```
```java
log.info("Email stub kind=email_verification user_id={}", userId);
```
The ID of a new user is in `user.getId()` after `saveAndFlush`, so keep the `User` in a variable.

**Learn more**
- SLF4J manual, parameterized messages; OWASP Logging Cheat Sheet, "Data to exclude"

### F7. 🟡 Small leftovers
**Where**: see the list
**Category**: Code quality

- `RegistrationService.java:15-17`, `RegistrationController.java:12`: make the fields `final`. They are set once, and the compiler then guarantees it. This matters because all requests share the same object.
- `RegistrationService.java:29`: `@Valid` does nothing here. On a service it works only if the class has `@Validated`. The controller already checks the request, so remove it and its import.
- `RegistrationController.java:3`: unused import `UserStatus`.
- `RegistrationService.java:35`: about 200 characters in one line. Put the user in a variable first (needed for F6 anyway).

IntelliJ helps: Ctrl+Alt+O removes unused imports, Ctrl+Alt+L formats the file.

## Architecture review (whole application)
Letting the unique index decide is the right design: it also works when several copies of IAM run at the same time, which a lock in Java can't do.
Skipping the event is fine today; `user.created` through an outbox is planned in KAN-286.

### F8. 🟡 Advanced (KAN-296): The two registration emails have no event
**Where**: `docs/services/notification/overview.md` ("Kafka Events Consumed"), `docs/security/audit-logging.md` ("How events reach Audit")
**Category**: Architecture (system)

**What's wrong**
In the documents, `user.created` leads only to a welcome email. A registration with a known email changes nothing, so its event goes to `banking.audit.events`,
which only Audit reads. So nothing tells the Notification service to send "someone tried to register with your address".

**Why it matters (explained)**
When the stub is replaced, the warning from F3 would disappear again, and no error would show it.
There is also a trap: if a real mail server is called during the request, and one of the two cases is slower, the response time reveals the customer.

**How to fix**
Recommended: IAM publishes `notification.requested` for both emails through its outbox. The verification token must not be readable in Kafka. This needs an ADR; the options and an outline are in the ticket.

**Learn more**
- Transactional outbox; the difference between an event ("this happened") and a command ("do this")

| Issue | Files to change | Ticket | Priority |
|---|---|---|---|
| No event for the registration emails | Notification overview, event document, new ADR | KAN-296 | Advanced, before the Notification service is built |

## Missing tests
### F9. 🟡 Advanced (KAN-297): Unit tests for `RegistrationService`
T4 asks for no automated tests, so this doesn't block. Without them, F2 to F5 can come back unnoticed.

| Test class | Test | Why |
|---|---|---|
| `RegistrationServiceTest` | `register_whenEmailIsNew_thenSavesLowerCaseEmailAndSendsVerification` | F5, F6 |
| | `register_whenEmailIsKnown_thenSavesNothingAndNotifiesOwner` | F3 |
| | `register_whenEmailIsKnown_thenHashesAnyway` | Protects the equal response time |
| | `register_whenEmailIsNewOrKnown_thenReturnsSameBody` | F4 |
| | `register_whenInsertLosesRace_thenReturnsSameBodyAndNotifiesOwner` | F3 |
| | `register_whenOtherConstraintFails_thenRethrows` | A real bug must stay visible |
| | `passwordEncoder_usesCost12` | F2 |
| Database test (KAN-286) | Two registrations at once | F1. A mock can't find it, because it has no real transaction |

## Structure & naming
All files are in the right place. Rename with Shift+F6 in IntelliJ, not with find-and-replace.

| Where | Now | Better | Rule / why |
|---|---|---|---|
| `EmailSender.java:4` | `sendRegistrationNotification` | `sendEmailVerification` and `sendDuplicateRegistrationNotice` | The name must say which email (F6) |
| `UserRepository.java:11` | `existsByEmail` returns `boolean` | `findIdByEmail` returns `Optional<UUID>` | The stub needs the ID (F3) |

## What you have to correct
1. **F1** `RegistrationService.java:28`: remove `@Transactional` and its import.
2. **F2** `PasswordConfig.java:12`: cost 12.
3. **F3** `RegistrationService.java:31` and `:38`: tell the owner of a known email, also when the race is lost.
4. **F4** `RegisterResponse.java:7`: `verification_pending`.
5. **F5** `RegistrationService.java:35`: save the email in lower case; the response keeps the caller's spelling.
6. **F6** `EmailSender`, `LoggingEmailSender`: two methods with the user ID; log the kind and the ID with `{}`.
7. **F7** `final` fields, unused `@Valid` and import, the long line.

All of these together were tried in a copy: 20 of 20 requests in the race got 200, with one row per email, `$2a$12$`, and one verification plus three notices for each group of four.
New and known emails took the same time (0.53 s and 0.54 s on average, 15 of each). Another violated constraint still gave a 500, as the ticket asks.

**Check the race yourself**, several times and with a new email each time (`$BODY` as in the ticket):
```bash
for r in 1 2 3 4 5; do
  B=${BODY/maria@/race$r-$RANDOM@}
  for i in 1 2 3 4 5 6; do curl -s -o /dev/null -w '%{http_code}\n' localhost:8001/v1/auth/register -H 'Content-Type: application/json' -d "$B" & done; wait
done | grep -E '^[0-9]{3}$' | sort | uniq -c
```
Only `200` may appear. Before that, delete your old test users or use new emails: their hashes keep cost 10.

**Before you commit**: `git add` the six files again. Git still has the first, almost empty versions staged (`AM` in `git status`). In the staged `PasswordConfig.java`,
the class even has another name, so that commit wouldn't compile.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-296 | F8 | An event for the two registration emails |
| KAN-297 | F9 | Unit tests for `RegistrationService` |

Open from earlier, and visible now: **KAN-290**. Each lost race writes `Key (lower(email::text))=(race1@example.com) already exists` to the log, with the
customer's address. The fix is one setting in the database URL, so it is worth doing together with T4. KAN-291 covers the format of the 500 answer.

## What you did well
- **Hash first** (`RegistrationService.java:30`). New and known emails take the same time: 0.14 s and 0.14 to 0.16 s. Many real systems get this wrong.
- **Precise exception check** (`:48-50`). Only `uq_users_email` counts as "known". I added another constraint for a test, and it correctly stayed a 500.
- **`saveAndFlush`** (`:35`). The error comes at once, at a place where you can handle it.
- **One factory method for the answer** (`RegisterResponse.java:6`). All paths use it, so the bodies can't become different.
- **No password and no hash in the log**, checked over all requests.

## Requirements checklist
- [ ] One `PasswordEncoder` bean with cost 12 — one bean, but cost 10 (F2)
- [x] Hash first, then look up, then save — `RegistrationService.java:30-35`
- [ ] New email: saved in lower case, then the "verify" stub — the stub is called, but the email isn't in lower case (F5)
- [ ] Known email: nothing changes, "someone tried" stub — nothing changes, but no stub (F3)
- [ ] `200` with `verification_pending` and the email as sent — wrong status name (F4)
- [ ] Two requests at once: one row, both `200` — one row, but 12 of 90 got a 500 (F1)
- [ ] The stub logs kind and user ID, no email, no password — nothing secret, but kind and ID are missing (F6)

**Verify**
- [x] Three equal bodies with 200 and similar times (the status name is F4)
- [ ] One row, `pending_verification`, `$2a$12$` — the hash starts with `$2a$10$` (F2)
- [ ] The race never gives a 500 (F1)

**Parent DONE WHEN (T4)**
- [x] Returns 200 and creates a user with `pending_verification`
- [ ] BCrypt hash at cost 12 (F2)
- [ ] An existing email gets the *same* response as a new one — yes one after the other, not in a race (F1)

## Production-readiness gaps
Event and audit record through an outbox, bot protection and a limit on parallel hashes (KAN-286) · taking over an email before its owner registers (KAN-288) ·
customer data in database errors (KAN-290) · Problem Details for the 500 (KAN-291).

## Learning plan from this review
1. **Transaction propagation and rollback-only**: the reason for F1, and it returns in every service that moves money. Spring reference, "Transaction Propagation".
2. **What belongs in a transaction**: short, only database work. The same rule protects the Ledger's row locks later.
3. **BCrypt work factor**: OWASP Password Storage Cheat Sheet.
4. **Contract versus internal model**: `docs/api/api-standards.md`.

## Questions to reflect on
1. Your `catch` ran and returned a normal answer. Who threw the exception that became the 500, and when?
2. Why does the unique index still protect you when three copies of IAM run, but `synchronized` doesn't?
3. All old hashes have cost 10. How could you raise them to 12 without asking users for a new password?
4. A real email takes 300 ms to send. How could that reveal who is a customer?
