# Code Review: Day 17 T5 — Build the verify-email endpoint (KAN-303)
**Date**: 2026-12-31 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 4 (uncommitted)

How it was checked: `mvn test` in your project, and the ticket's Verify script against a copy of the service with a throwaway PostgreSQL 15.
Because the first fault hides the others, I ran it four times: **(A)** your code as it is, **(B)** with F1 fixed, **(C)** with F1 and half of F2 fixed, **(D)** with everything below fixed.
Copy D gives the expected answer for every row of the ticket's table, so the fixes described here work.

## Summary
**Verdict**: 🔴 Needs rework. The endpoint doesn't work yet
**Requirements**: 1/10 met · **DONE WHEN**: 0/3 of the items tagged T5 · **Findings**: fix now 🔴 0 · 🟠 4 · 🟡 3 · advanced 🟡 0 · 🔵 1

The structure is right: a thin controller, two records, one handler method. But a customer with a correct link gets `400`, because the JSON body is never read.
Behind that are more faults: a rejected token gives `500` instead of `422`, and the validation messages differ from the contract.
All of them are small. The most important lesson is that `mvn test` is green (19 tests) while the endpoint fails on every request: **compiling and green tests say nothing about code that no test calls.** The Verify script finds this in one minute.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 2 | The single-use rule from T4 holds, but nobody can reach it with the documented request |
| Architecture & patterns | 4 | Thin controller, logic in the service |
| Code quality | 2 | Copied code in the handler (F6) |
| Naming & structure | 4 | Files and packages as in the ticket; small things in F7 |
| Tests | n/a | Not asked for in this ticket (KAN-305) |
| Security | 2 | Token accepted in the URL (F1), readable in the DEBUG log (F5) |
| Infrastructure | n/a | Not touched |
| Observability & ops | 2 | The reason is not logged (F4); a used link looks like a server crash (F2) |
| Documentation & collaboration | 3 | Documents follow in T6 |
| System architecture | 4 | One new package cycle (F8) |

## Findings

### F1. 🟠 The JSON body is never read: `@RequestBody` is missing (R1, R9)
**Where**: `EmailVerificationController.java:17`
**Category**: Code quality / Security

**What's wrong**
The parameter is `@Valid VerifyEmailRequest verifyEmailRequest`, without `@RequestBody`. Result of run A:

| Request | Expected | Got |
|---|---|---|
| JSON with a fresh token | `200` | `400`, "token must need" |
| No body | `400`, `errors` empty | `400`, one entry in `errors` |
| 10 at once with one token | 1 × `200`, 9 × `422` | 10 × `400` |
| `POST /v1/auth/verify-email?token=<fresh token>` | `400` | **`200`, the user is `active`** |

**Why it matters (explained)**
Spring must know where a parameter comes from. With `@RequestBody`, it reads the body and lets Jackson turn the JSON into the record.
Without it, Spring treats your own class as a *model attribute*: it fills the fields from the query string or an HTML form. It finds no `token` there, so the field is `null`, and `@NotBlank` answers.
No error at start-up tells you this, because both ways are valid Spring.

The last row of the table is the security side. The story chose POST with the token in the body because a URL ends up in access logs, proxies and the browser history. Now the only way that works is the one that was ruled out.
In a real bank, every new customer would be stuck at "please confirm your email" after this release.

**How to fix**
Add `@RequestBody` next to `@Valid`. `RegistrationController.java:20` is your own example.

**Learn more**
- Spring reference: "@RequestBody" and "@ModelAttribute" (Annotated Controllers, Handler Methods)

### F2. 🟠 A rejected token gives `500`, and the next step would give `400` instead of `422` (R1, R2, R9)
**Where**: `ApiExceptionHandler.java:66` and `:83` (parameter `HttpRequest`), `:92` (`badRequest()` and `headers(...)`)
**Category**: Architecture / API

**What's wrong**
There are two faults, one behind the other.

1. **Wrong type.** `HttpRequest` here is `org.springframework.http.HttpRequest`. Spring uses it for *outgoing* HTTP calls and can't pass it to an exception handler. The handler itself fails, and the caller gets the plain `500`.
   Log of the running service: `Failure in @ExceptionHandler ... Could not resolve parameter [1]`, then an `ERROR` with a stack trace.
2. **Wrong status.** With the type fixed (run C), used, expired and unknown tokens get HTTP status `400`, while the body says `"status": 422`. `ResponseEntity.badRequest()` always means 400, whatever is in the body.

In the same line, `.headers(httpRequest.getHeaders())` copies the *request* headers into the *response*. Response headers are a separate thing. Copying them would send values such as `Cookie` or `Authorization` back.

**Why it matters (explained)**
- A customer who clicks the link twice is completely normal. Here it counts as a server fault: the error rate rises, the alarm wakes the on-call engineer, and the customer reads "Internal Server Error" although their email is already verified.
- Clients and gateways look at the HTTP status, not at the body. If the two differ, each part of the system believes something else.
- **How it happened**: line 6 imports `org.springframework.http.*`. With this wildcard, the name `HttpRequest` compiled without a question from the IDE. An explicit import would have shown you the package.

**How to fix**
1. Use the same request type as the other two handlers in this class: `WebRequest`. Then you also get the path in the same way.
2. Build the response with the status that is in the problem, not with a fixed `badRequest()`.
3. Leave out the request headers.
4. Test it: the second call with the same token must show `422` both in the body and in curl's `%{http_code}`.

**Learn more**
- Spring reference: "Exceptions", table of the method arguments that `@ExceptionHandler` supports
- RFC 9457, section 3.1.2: `status` in the body must match the real status

### F3. 🟠 Validation: wrong messages, two at once, and wrong characters reach the database (R3, R4)
**Where**: `VerifyEmailRequest.java:6`
**Category**: Code quality / API contract

**What's wrong**
`@NotBlank` and `@Size(min = 43, max = 43)` with your own texts. Result of run B:

| `token` | Contract | Got |
|---|---|---|
| missing | `is required` | `token must need` |
| `"abc"` | `must be the 43-character token from the link` | `must br 43 characters` (typo) |
| `""` | only the second message | `must br 43 characters; token must need` |
| 43 times `!` | `400` | passes, and the database is asked |

**Why it matters (explained)**
- `@Size` counts characters but doesn't look at them. The rule has two parts: 43 characters **and** only letters, digits, minus and underscore. *Validate at the boundary* means: what can't be a token never gets into the system. A cheap check then protects the expensive resource, the database.
- Bean Validation runs **all** constraints of a field. An empty text breaks `@NotBlank` and `@Size`, so there are two messages.
- The texts are part of the contract. The web app may show them to the customer.

**How to fix**
Two annotations, one job each: one for "is it there?", one for "does it look right?". The ticket's hint has the pair and the pattern, and explains why it never gives two messages. Copy the texts from the contract, don't retype them.

**Learn more**
- Jakarta Validation: why most constraints accept `null`
- OWASP Input Validation Cheat Sheet, "Allow list"

### F4. 🟡 The log doesn't say why a token was rejected (R5, R6)
**Where**: `ApiExceptionHandler.java:66` (`ivt` is never used), `:91`
**Category**: Observability

**What's wrong**
The line is `Validation failed trace_id=... path=...`. The ticket asks for `Email verification failed trace_id=... reason=used`. The exception carries the reason, but nobody reads it.

**Why it matters (explained)**
The response hides the reason on purpose. So the log is the **only** place where it exists. A customer calls: "my link doesn't work". With `reason=expired`, support sends a new link. With `reason=used`, the email is already verified. Many `reason=unknown` lines mean that somebody is guessing tokens.
Without the reason, all three look the same, and the wrong text puts them among the validation errors.

**How to fix**
Take the reason from the exception and log it in lower case (with `Locale.ROOT`, as in `toSnakeCase`), at INFO. Use the same `trace_id` variable for the log and the body.

**Learn more**
- OWASP Logging Cheat Sheet, "Which events to log"

### F5. 🟠 The token is readable in the DEBUG log (R7)
**Where**: `VerifyEmailRequest.java:6-7`
**Category**: Security

**What's wrong**
The record has no `toString()` of its own. As soon as F1 is fixed, Spring writes this at DEBUG. In run C there were 14 such lines with real tokens:
```
Read "application/json;charset=UTF-8" to [VerifyEmailRequest[token=<the real token>]]
```

**Why it matters (explained)**
A record builds `toString()` from all its fields. That is useful, except for secrets. DEBUG gets switched on when something is broken, and logs are copied to a central system that many people can read. The line is written **before** the token is used, so if the request then fails, there is a working link in the log. On the database side you protected this well with the hash; the log would open it again.

**How to fix**
Override `toString()` as in `RegisterRequest.java:41-44`. In run D there was no line with the token of a JSON request.

**Learn more**
- OWASP Logging Cheat Sheet, "Data to exclude"
- Related and still open: KAN-295 (Spring also logs *rejected* values at DEBUG)

### F6. 🟡 Copied code in the error handler (R8)
**Where**: `ApiExceptionHandler.java:70-82` and `:83-93`
**Category**: Code quality

**What's wrong**
`invalidVerificationLink` is a copy of `badRequest`: the trace ID, `type`, `title`, `instance`, `trace_id` and the response are filled a second time.

**Why it matters (explained)**
This is *DRY* ("don't repeat yourself"): one rule, one place. The proof is already here: the copy got the wrong path type, the wrong headers and the wrong status, while the original is right. Later, `trace_id` will come from real tracing instead of `UUID.randomUUID()`. With two copies, somebody changes only one, and support searches for an ID that is in no log.

**How to fix**
1. Write one private method that gets what differs (status, type, title, detail) plus the request, and returns the finished `ProblemDetail`:
   `private static ProblemDetail problem(HttpStatus status, String type, String title, String detail, WebRequest request)`
2. `badRequest` calls it, adds `errors` and writes its own log line. The new handler calls it and writes the line from F4.
3. Check that the errors of `/v1/auth/register` look the same as before.

If you do this first, F2 and F4 become almost trivial.

**Learn more**
- Refactoring (Fowler): "Extract Function"

### F7. 🟡 Names and formatting
**Where**: see "Structure & naming"
**Category**: Naming

**What's wrong**
Small differences from the ticket's "Names" section, one unclear abbreviation, and formatting.

**Why it matters (explained)**
`ivt` makes the reader stop and think. And because it was easy to overlook, nobody noticed that the parameter isn't used (F4).

**How to fix**
Rename with Shift+F6, format with Ctrl+Alt+L.

## Architecture review (whole application)
The endpoint fits the system: public, under `/v1/auth/**`, no idempotency key because the token is single-use, no customer data in the answer. The gateway limit of 600 requests per minute is no risk here: 256 random bits can't be guessed.

Already known, no new finding: no `user.verified` event yet (KAN-305), the format of 500 and 405 (KAN-291), pre-hijacking (KAN-288), the documents (T6, KAN-304). `system-overview.md` still names Kong as the gateway; `docs/FINTECH_ARCHITECT_REVIEW.md` already lists that.

### F8. 🔵 Advanced (KAN-308): the shared error handler knows a feature
**Where**: `ApiExceptionHandler.java:3`
**Category**: Architecture (system)

**What's wrong**
`verification` uses `common`, and now `common` uses `verification`: a cycle between packages. The ticket asked for this place, so it is **not your mistake**.

**Why it matters (explained)**
Each new business error adds an import here. And KAN-291 plans to move this class to a shared library. A library can't import a class of the IAM service.

**How to fix**
When the second or third business error arrives: an abstract exception in `common` that carries status, type, title and the safe text. Features extend it, and the handler has one method for all. The alternative is one small advice class per feature, but then there are more classes and their order matters. Details are in the ticket.

**Learn more**
- Acyclic Dependencies Principle; ArchUnit

## Missing tests
The ticket leaves them to the advanced pass. KAN-305 already contains "the endpoint's errors", so there is no new ticket. These are the cases for it:

| Test class | Test case | Scenario | Why |
|---|---|---|---|
| `EmailVerificationControllerTest` | `verifyEmail_whenTokenIsValid_thenReturns200` | JSON body | Finds F1 |
| | `verifyEmail_whenTokenIsRejected_thenReturns422` | each `Reason` | Finds F2; same body three times |
| | `verifyEmail_whenFormatIsWrong_thenServiceIsNotCalled` | `abc`, empty, 43 × `!` | Finds F3 |
| | `verifyEmail_whenTokenIsOnlyInUrl_thenReturns400` | `?token=` | Protects the POST decision |
| `EmailVerificationIT` | `verifyEmail_whenSentTenTimesAtOnce_thenOnlyOneSucceeds` | real PostgreSQL | R9 |

## Structure & naming
All four files are in the right package and have the right names.

| Where | Now | Better | Rule / why |
|---|---|---|---|
| `EmailVerificationController.java:17` | `verifyEmailRequest` | `request` | Name in the ticket |
| `EmailVerificationController.java:17` | returns `ResponseEntity<VerifyEmailResponse>` | `VerifyEmailResponse` | Signature in the ticket; the status is always 200, so the wrapper adds nothing |
| `ApiExceptionHandler.java:66` | `ivt` | `ex` | No unclear abbreviations; same as the other handlers |
| `ApiExceptionHandler.java:66,82-83`, `EmailVerificationController.java:17,20-22` | no space after the comma and before `{`, no empty line between methods, extra empty lines | Ctrl+Alt+L | Formatting |

## What you have to correct
1. **F1** 🟠 Add `@RequestBody` in the controller.
2. **F6** 🟡 Build the problem in one shared method. Do this before F2 and F4.
3. **F2** 🟠 Handler with `WebRequest`, a real `422` as HTTP status, no copied request headers.
4. **F3** 🟠 Two constraints as in the contract: exact texts, never two messages, wrong characters rejected.
5. **F5** 🟠 `toString()` without the token.
6. **F4** 🟡 Log line `Email verification failed trace_id=... reason=...`.
7. **F7** 🟡 Names and formatting.
8. Run the whole Verify script of the ticket and compare each line with the expected result, before you ask for the re-review.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-308 | F8 🔵 | Error handler without imports from the features |

## What you did well
- **Thin controller** (`EmailVerificationController.java:17-19`): it takes the request, calls the service and answers. No rule, no try/catch.
- **The error goes through the central handler** (`ApiExceptionHandler.java:65`): the right place, instead of a try/catch in the controller.
- **`type`, `title` and `detail` are exactly the contract's texts** (`ApiExceptionHandler.java:86-88`), with the new name `UNPROCESSABLE_CONTENT` and one text for all three reasons. So the caller can't learn which one it was.
- **T4 pays off**: as soon as the body is read, the race gives exactly one success out of ten, and a suspended user stays suspended. No change was needed in the service.

## Requirements checklist
Run A is your code as it is.
- [ ] **R1** Contract — `400` for a correct request (F1), `500` instead of `422` (F2)
- [ ] **R2** Same `422` three times — `500` (F2)
- [ ] **R3** Messages — other texts, two at once for `""` (F3)
- [ ] **R4** Wrong format before the database — 43 × `!` passes the validation (F3, run B)
- [ ] **R5** Log line with reason — missing (F4)
- [ ] **R6** Same `trace_id` in log and body — the line from R5 doesn't exist yet. For the 400 errors it is right
- [ ] **R7** `toString()` — shows the token (F5, run C)
- [ ] **R8** Code once — copied (F6)
- [ ] **R9** Ten at once — 10 × `400` (F1); with F1 fixed 1 × `200`, 9 × `500` (F2)
- [x] **R10** `GET` gives `405`, and the token still works afterwards (run B)

**Ready for review**
- [ ] All rows of the table · [ ] Log with reason · [ ] No copied code
- [x] `mvn test`: 19 run, 0 failures
- [ ] Names as in the ticket (F7) · [x] No unused imports

**Parent DONE WHEN, tagged T5**
- [ ] The token works once, a second attempt gets `422` — F1, F2
- [ ] A token older than 24 hours is rejected — it is not accepted, but the answer is `400`/`500` instead of `422`
- [ ] Verifying sets `active` and `email_verified=true` — the service does it, the documented request doesn't reach it (F1)

## Production-readiness gaps
Unchanged, all in KAN-305: sending a new link, a real email, metrics for rejected tokens, the `user.verified` event.

## Learning plan from this review
1. **How Spring fills method parameters** (`@RequestBody`, `@RequestParam`, `@ModelAttribute`): the cause of F1 and half of F2. Resource: Spring reference, "Handler Methods".
2. **Testing by hand with a script**: expected result first, then run, then compare. Resource: the Verify section of KAN-303.
3. **Bean Validation in detail**: which constraint accepts `null`, and why. Resource: Jakarta Validation specification, "Built-in constraints".
4. **Extract Function**: Resource: refactoring.com, catalogue.

## Questions to reflect on
1. Why did the service start without a warning, although `@RequestBody` was missing?
2. A customer clicks the link twice. Which answer do they get, and what should the web app show them?
3. Why is `500` for a used token worse than `422`, although the token is rejected both times?
4. Which of the seven findings would one single `@WebMvcTest` have found?
