# Code Review: Day 16 T3 — Validation and Problem Details (KAN-282)
**Date**: 2026-12-24 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 6
**Previous review (T2)**: [day-16-t2-review-v4.md](day-16-t2-review-v4.md)

Scope: the uncommitted files in `services/iam-service/src/main/java/com/banking/iam/`: `common/` (3 files) and `registration/` (3 files).
How it was checked: your exact code was built and started in a copy, with an empty throwaway PostgreSQL 15, and about 65 requests were sent to it.
The fixes for F1, F2 and F3 were tried the same way in a second copy.

## Summary
**Verdict**: 🟡 Ready after fixes
**Requirements**: 3/6 met · **Verify**: 2/2 met · **DONE WHEN (T3)**: 1/1 met
**Findings**: fix now 🔴 0 · 🟠 2 · 🟡 2 · advanced 🟡 4

The error handling is the strong part: the format is right, the field names are the ones the client sent, and the password appears nowhere.
The rules themselves are the weak part. Both password limits are off by one, and three rules from the plan are missing.
The most important lesson: the two `curl` calls of the plan pass, and the mistakes are still there. **Test a rule at its limit**, not only far away from it.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 3 | No money here. A birth date in 2099 is accepted (F2) |
| Architecture & patterns | 4 | DTO separate from the entity, one central error handler |
| Code quality | 3 | Hand-written class where the plan asks for a record (F3) |
| Naming & structure | 3 | Packages are right, constants and messages are not (F4) |
| Tests | – | Not part of T3. T5 tests the password, KAN-293 the rest |
| Security | 4 | No password in the answer or the log. Watch `toString()` with F3 |
| Infrastructure | – | Not in scope |
| Observability & ops | 4 | `trace_id` is in the answer and in the log |
| Documentation & collaboration | 3 | Git has empty versions of your files staged, see "Before you commit" |
| System architecture | 3 | The documents open an account too early (F8) |

## Findings

### F1. 🟠 Both password limits are off by one
**Where**: `common/StrongPasswordValidator.java:18-19`
**Category**: Code quality

**What's wrong**
```java
value.codePointCount(0, value.length()) > MIN_CHARS          // 12 > 12 is false
value.getBytes(StandardCharsets.UTF_8).length < MAX_BYTES    // 72 < 72 is false
```
The plan says "at least 12 characters, at most 72 bytes". The code asks for at least 13 and at most 71.

| Password | Expected | Your service |
|---|---|---|
| 12 characters | 200 | **400** |
| 13 characters, 71 bytes | 200 | 200 |
| 72 bytes | 200 | **400** |
| 73 bytes | 400 | 400 |

**Why it matters (explained)**
This is an *off-by-one error*. "At least" and "at most" include the limit itself, so they are `>=` and `<=`.
A customer types a password with exactly 12 characters and reads "must have at least 12 characters". They did what the bank asked, and it says no.
They call support or leave. The same mistake on a transfer limit ("at most 10,000.00") refuses a legal payment, or lets a forbidden one through.

**How to fix**
Use `>= MIN_CHARS` and `<= MAX_BYTES`. Tried: 12 characters and 72 bytes are accepted, 11 and 73 are refused.
T5 (KAN-284) tests exactly these values. It would have failed.

**Learn more**
- Boundary value analysis: test the limit, one below and one above
- Why 72: BCrypt reads only the first 72 bytes

### F2. 🟠 Three rules are missing, and two are too strict
**Where**: `registration/RegisterRequest.java:10-24`
**Category**: Code quality

**What's wrong**

| Field | Plan | Your service |
|---|---|---|
| `date_of_birth` | in the past | `2099-01-01` and today → **200** |
| `email` | at most 254 characters | 308 characters → **200** |
| `first_name`, `last_name` | not longer than the column (255) | 256 and 5,000 characters → **200** |
| `phone_number` | E.164 | `+376312345`, the format of Andorra → **400**. The pattern wants at least 10 digits, but E.164 sets only a maximum of 15 |
| `email` | valid email | `o'brien@example.com` → **400**. The apostrophe is allowed and is in real names |

`@DateTimeFormat` on line 23 does nothing here. It is for form and query parameters. For JSON, Jackson reads the date, and it expects `yyyy-MM-dd` anyway.

**Why it matters (explained)**
Validation is the gate in front of the database. If the gate is wider than the column, the database refuses:
`ERROR: value too long for type character varying(255)` (tried with V001). From T4 on, a name that is too long becomes a **500**, "our bug", instead of a 400 that names the field.
The birth date is worse, because no layer behind it checks: the user born in 2099 is stored, and the KYC check fails weeks later.
The strict patterns are the opposite mistake: a real customer can't open an account, and you never see it in an error log.

**How to fix**
1. `@Past` on the date, and delete `@DateTimeFormat`. `@Past` also refuses today.
2. `@Size(max = 254)` on the email, `@Size(max = 255)` on both names.
3. Phone: `^\+[1-9]\d{6,14}$`. The minimum of 7 digits is a practical choice, not part of E.164.
4. Email: add `'` to the first character group of the pattern. The real proof of an address is the link in the email, not the pattern.

**Learn more**
- Bean Validation built-in constraints (Jakarta Validation specification)
- ITU-T E.164; OWASP Input Validation Cheat Sheet, "Email Address Validation"

### F3. 🟡 `RegisterRequest` should be a record
**Where**: `registration/RegisterRequest.java:9-83`
**Category**: Code quality

**What's wrong**
The plan asks for a record. The class has 56 lines of getters and setters, and anyone can change the request after it was checked.

**Why it matters (explained)**
A request is a message: it arrives, and it never changes. A *record* says this in the language itself: final fields, and constructor and accessors for free.
With setters, code could change `email` after `@Valid`, and the checked value isn't the stored one.
A record also has a trap: its generated `toString()` prints **all** fields, the password too. One `log.info("{}", request)` puts passwords in the log.
Your class prints only a class name and an address, so this risk is new. Close it in the same step.

**How to fix**
```java
public record RegisterRequest(
        @NotBlank(message = "is required") @Size(max = 254, message = "…") @Email(…) String email,
        @StrongPassword String password,
        // … the other five fields
        @AssertTrue(message = "must be true") boolean acceptTerms) {

    @Override
    public String toString() {
        return "RegisterRequest[masked]";
    }
}
```
Your annotations work on record components without a change, `@StrongPassword` with `@Target(FIELD)` too. Tried.
In T4, read values with `request.email()`, not `getEmail()`.

**Learn more**
- JEP 395 (Records); this day's pitfall "Passwords in the log"

### F4. 🟡 Constants and messages don't follow the conventions
**Where**: see [Structure & naming](#structure--naming)
**Category**: Naming

**What's wrong**
- `int MIN_CHARS = 12;` looks like a constant, but it is a normal field: changeable, visible in the package, one copy per object.
- "FirstName is required" and "PhoneNumber is required" are Java names. The client sent `first_name`.
- The messages have three styles: "FirstName is required", "Enter a valid email address", "must have at least…".

**Why it matters (explained)**
`static final` means one value for the whole program, and the compiler refuses a change. Upper-case letters alone are only a promise.
A validator is one shared object for all requests, so a changed field would change the password rule for everybody.
The messages are part of the public contract. `api-standards.md` shows the style: `field` names the field, and `message` says what it must be ("must be a decimal string").

**How to fix**
`private static final int` for both constants, and message texts like "is required" and "must be a valid email address".

**Learn more**
- `docs/api/api-standards.md`, "Errors (RFC 7807)"

### F5. 🟡 Advanced (KAN-291): Only validation errors have the project's format
**Where**: `common/ApiExceptionHandler.java:20`
**Category**: Architecture

**What's wrong**
404, 405 and 415 come without `type` and `trace_id`. An unexpected exception gives plain JSON with `timestamp` and `error`, not Problem Details.
`api-standards.md` demands both fields in every error.

**Why it matters (explained)**
Support finds a request by its `trace_id`. With a 500, when it matters most, the customer has no number to give.

**How to fix**
Override `handleExceptionInternal`, and add one last handler for `Exception`. T3 asks only for the 400s, so this can wait.

**Learn more**: Spring reference, "Error Responses"

### F6. 🟡 Advanced (KAN-292): Wrong JSON types are converted silently
**Where**: `registration/RegisterRequest.java:24,26`, `application.yml:16`
**Category**: Security

**What's wrong**
`"date_of_birth": 12345` is accepted as a day in 2003. `"accept_terms": 1` counts as `true`.

**Why it matters (explained)**
Jackson tries to be helpful (*coercion*). A client with a bug gets a 200, and the bank stores a wrong birth date.

**How to fix**
Two settings, both tried. The ticket has them, and the one case that they don't cover.

**Learn more**: Jackson coercion configuration

### F7. 🟡 Advanced (KAN-293): No web tests for the endpoint
**Where**: `services/iam-service/src/test/java` (doesn't exist yet)
**Category**: Tests

**What's wrong / why it matters**
F1 and F2 were found by hand. Tests find them after every change. The plan asks only for the password test (T5), so this isn't blocking.

**How to fix**
See [Missing tests](#missing-tests).

**Learn more**: `docs/testing/testing-strategy.md`

## Architecture review (whole application)
T3 fits the design: the path, the status and the error format are those of `core-endpoints.md` and `api-standards.md`, and nothing of the database is visible outside.
One problem in the documents shows up when you follow a registration through the system.

### F8. 🟡 Advanced (KAN-294): The documents open an account before the email is verified
**Where**: `docs/architecture/system-overview.md:229`, `docs/architecture/event-driven-architecture.md:530`
**Category**: Architecture (system)

**What's wrong**
The Account service creates a default account when `user.created` arrives. The API design has `POST /v1/accounts` for that.

**Why it matters (explained)**
Registration is open to everybody. A script with 10,000 invented emails would open 10,000 accounts without a known owner.
Anti-money-laundering rules want the bank to identify the customer first.

**How to fix**
Recommended: no automatic account, only `POST /v1/accounts`, where the KYC level is checked. This needs an ADR; the ticket has the options and an outline.

**Learn more**: Customer due diligence (FATF Recommendation 10)

| Issue | What to change | Ticket | Priority |
|---|---|---|---|
| Error format | `ApiExceptionHandler`, two rows in `api-standards.md` | KAN-291 | Before go-live |
| Early account | Both architecture documents, new ADR | KAN-294 | Before the Account service consumes events |

## Missing tests
Advanced ticket KAN-293, not blocking. The password cases belong to T5 (KAN-284).

| Test class | Test case | Scenario | Why |
|---|---|---|---|
| `RegistrationControllerTest` | `register_whenRequestIsValid_thenReturns200` | Example from the contract | Good input must pass |
| | `register_whenFieldIsMissing_thenNamesTheField` | Each of the 7 fields | All are required |
| | `register_whenValueIsAtLimit_thenAccepts` | Email 254, names 255 | Off-by-one, like F1 |
| | `register_whenValueIsOverLimit_thenReturns400` | Email 255, names 256 | F2 |
| | `register_whenBirthDateIsNotInThePast_thenReturns400` | Today, tomorrow | F2 |
| | `register_whenJsonIsBroken_thenHidesInternals` | ` {bad ` | No class names outside |
| | `register_whenPasswordIsWeak_thenNeverRepeatsIt` | Body and log | Secrets |

## Structure & naming
The packages are right. `StrongPassword` in `common` is a good place, because password reset and password change will need it too.
Then the T5 test belongs in `com/banking/iam/common/` as well, not in `registration/` as its ticket says: a test sits in the package of its class.

| Where | Now | Better | Rule / why |
|---|---|---|---|
| `StrongPasswordValidator.java:9-10` | `int MIN_CHARS`, `int MAX_BYTES` | `private static final int …` | Constants are `static final` |
| `StrongPasswordValidator.java:26` | `isSpecialChar(int i)` | `int codePoint` | Say what the number is |
| `RegisterRequest.java:15-22` | "FirstName is required", "Date Of Birth is required" | "is required" | No Java names; `field` already names it |
| `RegistrationController.java:13` | `"v1/auth/register"` | `"/v1/auth/register"` | Works, but every path in the documents starts with `/` |
| `RegistrationController.java:15` | `new ResponseEntity<>(…, HttpStatusCode.valueOf(200))` | `ResponseEntity.ok(…)` | Shorter, no magic number |

## What you have to correct
1. **F1** `StrongPasswordValidator`: `>=` for 12 characters and `<=` for 72 bytes.
2. **F2** `RegisterRequest`: add `@Past`, `@Size(max = 254)` for the email and `@Size(max = 255)` for both names; allow shorter phone numbers and `'` in the email; delete `@DateTimeFormat`.
3. **F3** Make `RegisterRequest` a record, with a `toString()` that hides the values.
4. **F4** `private static final` for the constants, one style for the messages, and the small points in the naming table.

**Before you commit**: run `git add` on the six files again. Git has the first, empty versions staged (`AM` in `git status`),
so a commit now would save classes without content.

**Covered by T4, not a mistake now**: the controller always answers with the same fixed email, and the status is `pending_verification`.
The contract wants the email of the request and `verification_pending`. The database name and the API name are different on purpose.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-291 | F5 | Problem Details for every error, 500 included |
| KAN-292 | F6 | Refuse wrong JSON types |
| KAN-293 | F7 | Web tests for the validation |
| KAN-294 | F8 | No default account before the email is verified |

Open from earlier: KAN-290 (customer data in database error logs) is recommended together with T4.

## What you did well
- **`ApiExceptionHandler.java:30-36`**: two broken rules on one field become one entry, and the order is always the same. Clients and tests can rely on it.
- **`ApiExceptionHandler.java:72`**: the log has the trace ID and the field *names*, never the values. No password was in the log after all the requests.
- **`ApiExceptionHandler.java:48-56`**: a wrong type in valid JSON names its field (`date_of_birth`), and no Java class name gets out. That is more than the plan asked for.
- **`StrongPasswordValidator.java:18-19`**: characters are counted as code points and the maximum in UTF-8 bytes. 40 characters with "é" and 76 bytes are refused correctly. Many developers miss this.
- **`StrongPassword.java:15`**: one message with all the rules, so the customer doesn't have to guess one after the other.

## Requirements checklist
- [ ] Record with the 7 fields, all required — the 7 fields are there and required, but it is a class (F3)
- [ ] Rules for email, phone, date, terms and names — `accept_terms` and blank names are right, the rest is F2
- [ ] Password rules — the four character rules are right, both limits are wrong (F1)
- [x] Bad input gives `400` with all seven members, one `errors` entry per field — checked with 6 broken fields in one request
- [x] Broken JSON gives the same `type`, no Java class names — also with an empty body, an array and cut-off JSON
- [x] The controller returns a fixed answer

**Verify**
- [x] First `curl`: 400, `errors` has `first_name` and `password`
- [x] ` {bad `: 400 in the same format

**Parent DONE WHEN (T3)**
- [x] A weak password is rejected with 400 and an RFC 7807 body — `short` gives `/problems/validation-error`

## Production-readiness gaps
Already on KAN-286: a real `trace_id` from tracing, a check against leaked passwords, minimum age, bot protection, and which terms were accepted and when.

## Learning plan from this review
1. **Boundary value analysis**: it finds F1 and F2 in minutes. Resource: ISTQB Foundation syllabus, "Boundary Value Analysis"
2. **Records**: the normal form for requests, answers and events in this project. Resource: JEP 395
3. **Bean Validation**: which ready-made rules exist, and when `null` counts as valid. Resource: Jakarta Validation specification, built-in constraints
4. **Spring's error handling**: how an exception becomes an answer; you need it for KAN-291. Resource: Spring reference, "Error Responses"

## Questions to reflect on
1. `@Size`, `@Past` and `@Email` accept `null`. Why is that useful, and which annotation makes the field required?
2. The password has 12 "é". How many characters, how many bytes? Which rule does it break?
3. What does the customer see if a name with 300 characters passes the validation and T4 saves it?
4. Why may the log contain `fields=[password]`, but never the rejected value?
