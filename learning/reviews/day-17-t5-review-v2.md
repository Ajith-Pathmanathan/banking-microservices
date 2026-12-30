# Code Review: Day 17 T5 — Build the verify-email endpoint, re-review (KAN-303)
**Date**: 2026-12-31 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 4 (uncommitted)
**Previous review**: [day-17-t5-review.md](day-17-t5-review.md)

How it was checked: `mvn test` in your project, and the ticket's Verify script against a copy of the service with a throwaway PostgreSQL 15, log level DEBUG.

## Summary
**Verdict**: 🟡 Ready after three small fixes
**Requirements**: 8/10 met · **DONE WHEN**: 3/3 of the items tagged T5 · **Findings**: fix now 🔴 0 · 🟠 0 · 🟡 3 · advanced: no new ones

The endpoint works. Every row of the ticket's table gives the expected status and body, and ten requests at once give one `200` and nine `422`.
What is left is inside the code and the log: the reason is in upper case, the trace ID is still made in two places, and some names and formatting are open.

## Earlier findings
| # (v1) | Finding | Status | Evidence |
|---|---|---|---|
| F1 🟠 | `@RequestBody` missing | ✅ Fixed | JSON gives `200`; a token only in the URL gives `400` and stays unused |
| F2 🟠 | `500` instead of `422` | ✅ Fixed | `WebRequest`, a real `422`, no request headers in the answer |
| F3 🟠 | Validation | ✅ Fixed | Exact texts, one message each, 43 × `!` gives `400` |
| F4 🟡 | Reason in the log | ⚠️ Mostly | The reason is there, but in upper case: F1 below |
| F5 🟠 | Token in the DEBUG log | ✅ Fixed | No line with the token of a JSON request |
| F6 🟡 | Copied code | ⚠️ Mostly | `problem(...)` exists, the trace ID is outside it: F2 below |
| F7 🟡 | Names and formatting | ⚠️ Partly | `ivt` is gone. The rest: F3 below |
| F8 🔵 | Handler knows a feature | Open, advanced | KAN-308 |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 5 | Single use holds from outside, also in a race |
| Architecture & patterns | 4 | Thin controller, central handler; KAN-308 is open |
| Code quality | 4 | Trace ID and path twice (F2) |
| Naming & structure | 4 | F3 |
| Tests | n/a | Not asked for (KAN-305) |
| Security | 5 | No token in the log, the answer hides the reason |
| Infrastructure | n/a | Not touched |
| Observability & ops | 4 | Reason in the wrong case (F1) |
| Documentation & collaboration | 3 | Documents follow in T6 |
| System architecture | 4 | Unchanged |

## Findings

### F1. 🟡 The reason is logged in upper case (R5)
**Where**: `ApiExceptionHandler.java:84`
**Category**: Observability

**What's wrong**
The log says `reason=USED`. The ticket asks for `reason=used`.

**Why it matters (explained)**
Log lines are read by programs too. Somebody builds an alarm "more than 100 × `reason=unknown` in 5 minutes" from the documentation. Log searches often distinguish upper and lower case, so the alarm never fires, and nobody notices that it is blind.

**How to fix**
Turn the name into lower case with `Locale.ROOT`, as you already do in `toSnakeCase` (line 98). Without `Locale.ROOT`, Java uses the language of the computer: on a Turkish system, `EXPIRED` becomes `expıred`, with an ı without a dot.

**Learn more**
- Javadoc of `String.toLowerCase(Locale)`, the Turkish example

### F2. 🟡 The trace ID and the path are still made twice (R8)
**Where**: `ApiExceptionHandler.java:71` and `:89` (path), `:72,74` and `:81,83` (trace ID)
**Category**: Code quality

**What's wrong**
`problem(...)` fills `type`, `title` and `instance`. R8 names a fourth value: `trace_id`. Both callers still generate and set it themselves, with the same two lines.

**Why it matters (explained)**
This is the value most likely to change: later it comes from the tracing system instead of `UUID.randomUUID()`. Then somebody must find every copy. And a third caller can forget `setProperty`; the customer then has no number to give to support.

**How to fix**
1. Move the generation and the `setProperty("trace_id", ...)` into `problem(...)`.
2. For the log line, the callers read the value back from the finished problem: `getProperties()` for the trace ID, `getInstance()` for the path. Then log and body can't differ, because there is only one value.

**Learn more**
- Refactoring (Fowler): "Extract Function"

### F3. 🟡 Names and formatting
**Where**: see the table in "Structure & naming"
**Category**: Naming

**What's wrong**
Two names and one return type differ from the ticket or the rest of the class, `@Override` is missing, and the formatting is uneven.

**Why it matters (explained)**
`@Override` is more than decoration: it makes the compiler check that the method really replaces another one. If somebody writes `tostring()` by mistake, the code still compiles without it, and the token is in the log again.

**How to fix**
Shift+F6 for names, Ctrl+Alt+L for the format.

**Learn more**
- Effective Java, Item 40: "Consistently use the Override annotation"

## Architecture review (whole application)
Nothing new. KAN-308 (error handler), KAN-305 (event, new link) and KAN-291 (format of 500 and 405) cover the open points.

## Missing tests
Unchanged: the table in the first review, for KAN-305.

## Structure & naming
| Where | Now | Better | Rule / why |
|---|---|---|---|
| `EmailVerificationController.java:18` | `verifyEmailRequest`, returns `ResponseEntity<VerifyEmailResponse>` | `request`, returns `VerifyEmailResponse` | Signature in the ticket |
| `VerifyEmailRequest.java:8` | `toString()` without `@Override` | with `@Override` | As in `RegisterRequest` |
| `VerifyEmailRequest.java:7` | both constraints and the field on one line | one per line | As in `RegisterRequest` |
| `ApiExceptionHandler.java:80,88` | `httpRequest` | `request` | One word per concept; the other methods say `request` |
| `ApiExceptionHandler.java:66-67,73,82` | no space after commas and before `{` | Ctrl+Alt+L | Formatting |
| `ApiExceptionHandler.java:79-80` | no empty line between methods | one empty line | Formatting |

## What you have to correct
1. **F1**: log the reason in lower case, with `Locale.ROOT`.
2. **F2**: create and set the trace ID only in `problem(...)`.
3. **F3**: names, `@Override`, formatting.

## Advanced (out of scope, not blocking)
No new tickets. KAN-308 stays open.

## What you did well
- **All four 🟠 findings fixed in one round**, without breaking the errors of `/v1/auth/register`.
- **`handleInvalidVerificationTokenException`** (`ApiExceptionHandler.java:66`) now uses the same `WebRequest` as its neighbours.
- **The reason goes to the log and never into the answer** (`ApiExceptionHandler.java:82-85`): three reasons, one text for the caller.
- **`headers` is used correctly** (`:78` and `:85`): Spring's response headers are passed on, the client's headers aren't.

## Requirements checklist
- [x] **R1** Contract — all status codes and bodies
- [x] **R2** Used, expired and unknown give the same `422`; only `trace_id` differs
- [x] **R3** Right message, never two
- [x] **R4** Wrong format is rejected by the validation, before the service
- [ ] **R5** Log line — the reason is in upper case (F1)
- [x] **R6** Same `trace_id`, e.g. `1fd310b4…` in the log and in the body
- [x] **R7** `VerifyEmailRequest[masked]`, no token in the DEBUG log
- [ ] **R8** Code once — `trace_id` twice (F2)
- [x] **R9** 1 × `200`, 9 × `422`
- [x] **R10** `GET` gives `405`, the token still works

**Ready for review**
- [x] All rows of the table · [ ] Log with reason in lower case · [ ] No copied code
- [x] `mvn test`: 19 run, 0 failures · [ ] Names (F3) · [x] No unused imports

**Parent DONE WHEN, tagged T5**
- [x] The token works once, a second attempt gets `422`
- [x] An expired token is rejected with `422` (tried with `expires_at` in the past)
- [x] Verifying sets `active` and `email_verified=true`; a suspended user stays suspended

## Production-readiness gaps
Unchanged: KAN-305.

## Learning plan from this review
1. **Locale in Java**: why `toLowerCase()` alone is a trap. Resource: Javadoc of `String`.
2. **One source for one value**: read it back instead of passing copies around. Resource: refactoring.com, catalogue.

## Questions to reflect on
1. What else can break when a log text changes, although the API stays the same?
2. Why is it safer to read `trace_id` from the finished problem than to pass it to both the log and the body?
