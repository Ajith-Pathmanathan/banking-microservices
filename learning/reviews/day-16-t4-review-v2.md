# Code Review: Day 16 T4 — Register users without revealing known emails, re-review (KAN-283)
**Date**: 2026-12-26 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 7
**Previous review**: [day-16-t4-review.md](day-16-t4-review.md)

Scope: the uncommitted T4 files, now also `UserRepository.java`.
How it was checked: your exact code was built and started in a copy with a throwaway PostgreSQL 15, and the requests were sent again.

## Summary
**Verdict**: 🟡 Ready after two small fixes
**Requirements**: 6/7 met · **Verify**: 3/3 met · **DONE WHEN (T4)**: 3/3 met
**Findings**: fix now 🔴 0 · 🟠 0 · 🟡 2 · advanced: no new ones

All four 🟠 findings are fixed, and the endpoint now behaves correctly, also in the race. What is left is one log line without the user ID,
and a few names and leftovers. The lesson this time: a parameter that is never used is often a forgotten step.

## Earlier findings
| # (v1) | Finding | Status | Evidence |
|---|---|---|---|
| F1 🟠 | 500 in the race | ✅ Fixed | 60 of 60 requests got 200, one row per email. Two real clashes happened and were caught |
| F2 🟠 | BCrypt cost 10 | ✅ Fixed | Stored hashes start with `$2a$12$` |
| F3 🟠 | Owner of a known email not told | ✅ Fixed | The notice is called for a known email and after a lost race |
| F4 🟠 | Wrong status name | ✅ Fixed | The response says `verification_pending` |
| F5 🟡 | Email not in lower case | ✅ Fixed | `New.Person@Example.com` is stored as `new.person@example.com`; the response keeps the caller's spelling |
| F6 🟡 | Stub without kind and user ID | ⚠️ Half fixed | Right for the verification email, missing for the notice: F1 below |
| F7 🟡 | Leftovers | ⚠️ Mostly fixed | Fields are `final`, unused import is gone; `@Valid` moved: F2 below |
| F8, F9 🟡 | Event for the emails, unit tests | Advanced, open | KAN-296, KAN-297 |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 5 | One user per email, same answer for all callers |
| Architecture & patterns | 4 | Clean layers, short transactions |
| Code quality | 4 | Clear flow; small leftovers (F2) |
| Naming & structure | 3 | Two names say something else than the method does (F2) |
| Tests | n/a | T4 asks for none: KAN-286, KAN-297 |
| Security | 4 | Cost 12, equal times, no secrets in the stub's log; KAN-290 is open |
| Infrastructure | n/a | Nothing changed |
| Observability & ops | 3 | One of two log lines can't be used (F1) |
| Documentation & collaboration | 3 | Old versions are still staged in Git |
| System architecture | 3 | KAN-296 is open |

## Findings

### F1. 🟡 The notice doesn't log the kind of email and the user ID
**Where**: `notification/LoggingEmailSender.java:20`
**Category**: Observability

**What's wrong**
```java
public void sendDuplicateRegistrationNotice(UUID id) {
    log.info("some one trying to register with your email");   // id is never used
}
```
The ticket asks for the kind and the user ID in both cases. The test run wrote this same line 53 times, and nothing shows which customers it was about.

**Why it matters (explained)**
Of the two emails, this is the security warning. Many notices for *one* user mean that somebody is trying this customer's address. Many notices for *different*
users mean that somebody is testing a list of stolen emails. Without the ID, the person on call can't tell the difference.
The text is also written to the customer ("your email"), but only the bank's staff read the log.

**How to fix**
Use the same form as in line 15, so that one search finds both:
```java
log.info("Email stub kind=duplicate_registration user_id={}", userId);
```

**Learn more**
- Structured logging: fixed `key=value` pairs instead of sentences

### F2. 🟡 Two misleading names, and leftovers
**Where**: `user/UserRepository.java:12,15`, `notification/EmailSender.java:6`, `registration/RegistrationService.java:32,38,41`
**Category**: Naming / Code quality

**What's wrong**

| Where | Now | Better | Why |
|---|---|---|---|
| `UserRepository.java:15` | `findByEmail` returns a `UUID` | `findIdByEmail` | In Spring Data, `findByEmail` means "give me the user" |
| `EmailSender.java:6` | `verifyEmail` | `sendEmailVerification` | It *sends* an email. Verifying happens on Day 17, when the customer clicks the link |
| `EmailSender.java:6,8` and `LoggingEmailSender.java` | `id` | `userId` | An email sender could also have an email ID |
| `UserRepository.java:11-12` | `existsByEmail` | delete it | Nobody calls it any more |
| `RegistrationService.java:38` | `@Valid` on a parameter | delete it and the import | It does nothing on a `private` method. The controller has already checked the request |
| `RegistrationService.java:32,41` | Lines of 160 and 168 characters | break them (Ctrl+Alt+L doesn't always do it) | Easier to read and to compare in Git |

**Why it matters (explained)**
A name is a promise. The login on Day 18 needs the whole user by email, so it needs the name `findByEmail`. Java doesn't allow two methods that differ only in what they return,
so you would have to rename it then, in code that is already in use.
`verifyEmail` is more dangerous: on Day 17 there will be a real method that marks an email as verified. Somebody who mixes them up either sends an email or activates a user by mistake.
And an annotation without effect looks like protection that isn't there.

**How to fix**
Rename with Shift+F6 in IntelliJ: it changes the interface, the implementation and all callers together.

**Learn more**
- Spring Data JPA, "Query Methods"; proxies in Spring, and why they can't see `private` methods

## Architecture review (whole application)
No new findings. Open from earlier: the two registration emails have no event yet (KAN-296).

## Missing tests
Unchanged: KAN-297 (unit tests), KAN-286 (the race with a real database).

## Structure & naming
All files are in the right place. The names are in F2.

## What you have to correct
1. **F1** `LoggingEmailSender.java:20`: log `kind=duplicate_registration` and the user ID.
2. **F2** Rename `findByEmail` → `findIdByEmail`, `verifyEmail` → `sendEmailVerification`, `id` → `userId`; delete `existsByEmail` and the `@Valid` with its import; break the two long lines.

**Before you commit**: `git add` all seven files again, `UserRepository.java` included. Git still has the first, almost empty versions of four of them staged (`AM` in `git status`).
Suggested message: `KAN-283 feat(iam): register users without revealing known emails`

## Advanced (out of scope, not blocking)
No new tickets. Open from T4: KAN-296, KAN-297. **KAN-290** is still worth doing now: each caught clash writes the customer's address to the log, and one setting in the database URL stops it.

## What you did well
- **The race is solved in the right place** (`RegistrationService.java:40-49`). The `catch` is now outside the transaction, and after a lost race the owner is told as well.
- **`ifPresentOrElse`** (`:32`). Both cases stand next to each other, so nobody can forget one.
- **The status is a constant of the response** (`RegisterResponse.java:4`). The API no longer depends on the database value.
- **Only the ID is loaded** (`UserRepository.java:14`). The password hash stays in the database.
- **Equal response times**: 0.308 s for new and 0.304 s for known emails, on average over 12 of each.

## Requirements checklist
- [x] One `PasswordEncoder` bean with cost 12 — `PasswordConfig.java:12`
- [x] Hash first, then look up, then save — `RegistrationService.java:30-32`
- [x] New email: saved in lower case, then the "verify" stub
- [x] Known email: nothing changes, "someone tried" stub
- [x] `200` with `verification_pending` and the email as sent
- [x] Two requests at once: one row, both `200` — 60 of 60
- [ ] The stub logs kind and user ID, no email, no password — kind and ID are missing in the notice (F1)

**Verify**
- [x] Three equal bodies with 200 and similar times
- [x] One row, `pending_verification`, `$2a$12$`
- [x] Never a 500 in the race. Another violated constraint still gives a 500, as the ticket asks

**Parent DONE WHEN (T4)**
- [x] Returns 200 and creates a user with `pending_verification`
- [x] BCrypt hash at cost 12
- [x] An existing email gets the same response as a new one

## Production-readiness gaps
Unchanged, see the [first review](day-16-t4-review.md#production-readiness-gaps).

## Learning plan from this review
1. **Structured logging**: you need it on Day 17 and 18, when logins and lockouts are logged. OWASP Logging Cheat Sheet.
2. **Spring proxies**: why `@Valid`, `@Transactional` and `@Retry` have no effect on private methods. Spring reference, "Understanding AOP Proxies".

## Questions to reflect on
1. You see 500 duplicate notices in one minute. Which question can you answer with the user ID that you can't answer today?
2. Why is it safe that the lookup and the insert are in two separate transactions?
