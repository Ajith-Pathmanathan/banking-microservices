# Code Review: Day 16 T3 — Validation and Problem Details, re-review (KAN-282)
**Date**: 2026-12-25 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 6
**Previous review**: [day-16-t3-review.md](day-16-t3-review.md)

Scope: the uncommitted files in `services/iam-service/src/main/java/com/banking/iam/common/` and `registration/`.
How it was checked: your exact code was built and started in a copy with a throwaway PostgreSQL 15. All requests of the first review were sent again,
plus the limits of email and names. The fixes below were tried in a second copy.

## Summary
**Verdict**: 🟡 Almost ready, two small changes in one file
**Requirements**: 5/6 met · **Verify**: 2/2 met · **DONE WHEN (T3)**: 1/1 met
**Findings**: fix now 🔴 0 · 🟠 1 · 🟡 1 · advanced 🟡 1 new

The password limits and all the rules are right now. Both open points come from the change to a record.
F2 is the reviewer's mistake: the example in the last review had `boolean acceptTerms`, and you followed it.

## Earlier findings
| # (v1) | Finding | Status | Evidence |
|---|---|---|---|
| F1 🟠 | Password limits off by one | ✅ Fixed | 12 characters and 72 bytes: 200. 11 and 73: 400 |
| F2 🟠 | Missing and too strict rules | ✅ Fixed | 2099, a 255-character email and a 5,000-character name: 400. `+376312345` and `o'brien@example.com`: 200 |
| F3 🟡 | Request as a record | ⚠️ Half | It is a record, but without `toString()`: new F1 |
| F4 🟡 | Constants and messages | ✅ Fixed | `StrongPasswordValidator.java:9-10`, one style in `RegisterRequest` |
| F5–F8 | Advanced | Open | KAN-291 to KAN-294 |

## Findings

### F1. 🟠 The record prints the password
**Where**: `registration/RegisterRequest.java:8-37`
**Category**: Security

**What's wrong**
A record's generated `toString()` contains every field. The old class didn't have this problem. You don't log the request yourself, but Spring does, at DEBUG level:
```
Read "application/json;charset=UTF-8" to [RegisterRequest[email=maria@example.com, password=Correct-Horse-42, firstName=Maria, …
```
At the normal level (INFO), no password was in the log.

**Why it matters (explained)**
Someone switches on DEBUG to look for a fault in production. From that moment, the password of every new customer is in the log, in clear text.
Logs are copied to a central system that many people can read. BCrypt protects the database, but not the log. The bank must then treat all these passwords as stolen.

**How to fix**
```java
        Boolean acceptTerms) {

    @Override
    public String toString() {
        return "RegisterRequest[masked]";
    }
}
```
Tried: Spring then logs `to [RegisterRequest[masked]]`.

**Learn more**
- OWASP Logging Cheat Sheet, "Data to exclude"; the day's pitfall "Passwords in the log"

### F2. 🟡 A missing `accept_terms` hides all other errors
**Where**: `registration/RegisterRequest.java:35-36`
**Category**: Code quality

**What's wrong**
The body `{}` has 7 mistakes. Your service now reports one, and with the wrong reason:
`{"field": "accept_terms", "message": "has the wrong type or format"}`. Before the change to a record, it reported all 7.
The plan asks for one entry per field.

**Why it matters (explained)**
A `boolean` can only be `true` or `false`, never "missing". Jackson creates a record through its constructor, so it needs a value for every parameter.
For the missing one it has only `null`, and that doesn't fit into a `boolean`. So Jackson stops, and Bean Validation never runs.
The customer corrects one field, sends the form again, and only then sees the next six errors.

**How to fix**
```java
@NotNull(message = "is required")
@AssertTrue(message = "must be true")
Boolean acceptTerms
```
`Boolean` can be `null`. `@NotNull` is needed too, because `@AssertTrue` accepts `null`; without it, a request without the terms would pass.
Tried: `{}` reports 7 fields, and a missing `accept_terms` gives "is required".

**Learn more**
- Primitive and wrapper types; how each Bean Validation rule treats `null`
- Rule for this project: use wrapper types in requests, so that "missing" and "false" or "0" stay different. For an amount this is money

### F3. 🟡 Advanced (KAN-295): Spring logs a rejected password at DEBUG level
**Where**: `services/iam-service/src/main/resources/application.yml`
**Category**: Security

**What's wrong**
Also at DEBUG only: when the password is refused, Spring logs `rejected value [...]` for the field. `toString()` can't stop this.

**Why it matters (explained)**
A refused password is often almost the right one, or one that the customer uses somewhere else.

**How to fix**
Three lines in `application.yml`, in the ticket. Tried together with F1: no password in the log at DEBUG.

**Learn more**: KAN-290 has the same topic for database errors

## Structure & naming
Everything is in the right place. Optional small things:
- `RegistrationController.java:5`: the import `HttpStatusCode` isn't used any more (IntelliJ: Ctrl+Alt+O).
- `RegisterRequest.java:19,23`: names have `max = 254`, the column has 255. The rule is met; 254 is the limit for emails, so 255 would be clearer here.
- `StrongPassword.java:18`: the closing `}` belongs on its own line.

## What you have to correct
1. **F1** `RegisterRequest`: add the `toString()` that hides the values.
2. **F2** `RegisterRequest`: `Boolean acceptTerms` with `@NotNull` and `@AssertTrue`.

**Before you commit**: `git add` the six files again. Git still has the first, empty versions staged (`AM` in `git status`).

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-295 | F3 | Rejected passwords in Spring's DEBUG log |

Open from the first review: KAN-291, KAN-292, KAN-293, KAN-294. No new architecture findings.
For KAN-293: the test with a missing field would have found F2.

## What you did well
- **`RegisterRequest.java:10`**: `{max}` in the message takes the number from the annotation, so the text and the rule can't differ.
- **`RegisterRequest.java:12,28,32`**: the messages say what is right and give an example, as in `api-standards.md`.
- **`RegisterRequest.java:27`**: the phone rule now accepts short real numbers and still refuses 16 digits.

## Requirements checklist
- [x] Record with the 7 fields, all required
- [x] Rules for email, phone, date, terms and names — tried at the limits: email 254/255, names 254/255/256, yesterday and a future date
- [x] Password rules — 11/12 characters and 72/73 bytes, and one case for each missing kind of character
- [ ] `400` with one `errors` entry per field — right, except when `accept_terms` is missing or `null` (F2)
- [x] Broken JSON gives the same `type`, no Java class names
- [x] The controller returns a fixed answer (T4 fills it)

**Verify**: [x] first `curl` · [x] ` {bad `

**Parent DONE WHEN (T3)**: [x] a weak password is rejected with 400 and an RFC 7807 body

## Questions to reflect on
1. Why did `{}` report 7 errors with the class, but only 1 with the record?
2. In a transfer request, what could go wrong with `long amount` when the client forgets the field?
