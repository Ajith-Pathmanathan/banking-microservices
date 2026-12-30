# Code Review: Day 17 T5 — Build the verify-email endpoint, second re-review (KAN-303)
**Date**: 2026-12-31 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 4 (uncommitted)
**Previous review**: [day-17-t5-review-v2.md](day-17-t5-review-v2.md)

How it was checked: `mvn test` in your project, and the ticket's Verify cases against a copy of the service with a throwaway PostgreSQL 15, log level DEBUG.

## Summary
**Verdict**: 🟡 Ready after one small cleanup. The behaviour is finished
**Requirements**: 10/10 met · **DONE WHEN**: 3/3 of the items tagged T5 · **Findings**: fix now 🔴 0 · 🟠 0 · 🟡 1 · advanced: no new ones

Every row of the ticket's table gives the expected answer, and the log now has the reason in lower case with the same trace ID as the body.
What is left is only form: one signature, and long lines in the error handler that were readable before.

## Earlier findings
| # (v2) | Finding | Status | Evidence |
|---|---|---|---|
| F1 🟡 | Reason in upper case | ✅ Fixed | `reason=used`, `expired`, `unknown` in the log |
| F2 🟡 | Trace ID and path made twice | ✅ Fixed | Only in `problem(...)`, `ApiExceptionHandler.java:67-76`; the log reads both back |
| F3 🟡 | Names and formatting | ⚠️ Mostly | `request` and `@Override` are right. The rest: F1 below |
| F8 🔵 (v1) | Handler knows a feature | Open, advanced | KAN-308 |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 5 | Single use holds, also in a race |
| Architecture & patterns | 4 | KAN-308 is open |
| Code quality | 4 | One source for the problem fields; long lines (F1) |
| Naming & structure | 4 | F1 |
| Tests | n/a | Not asked for (KAN-305) |
| Security | 5 | No token in the log, the answer hides the reason |
| Infrastructure | n/a | Not touched |
| Observability & ops | 5 | Reason and trace ID as in the ticket |
| Documentation & collaboration | 3 | Documents follow in T6; formatting changes mixed into the diff (F1) |
| System architecture | 4 | Unchanged |

## Findings

### F1. 🟡 Signature and formatting
**Where**: `EmailVerificationController.java:18`, `VerifyEmailRequest.java:6`, `ApiExceptionHandler.java:29-31,38,40,55,57,62`
**Category**: Naming / Code quality

**What's wrong**
1. The controller still returns `ResponseEntity<VerifyEmailResponse>`. The ticket's signature is `VerifyEmailResponse`.
2. In `VerifyEmailRequest`, both constraints and the field are on one line.
3. In `ApiExceptionHandler`, the wrapped lines from Day 16 were joined. Line 30 now holds the whole stream: sort, collect, merge and map type.

**Why it matters (explained)**
- `ResponseEntity` is for a status or headers that you choose at run time. Here the answer is always `200`, so the wrapper adds nothing.
- A stream with one step per line reads like a list. On one line, a reviewer must scroll sideways, and Git marks the whole line as changed when only one step changes.
- The diff now shows changes in two methods whose behaviour didn't change. A reviewer must check them anyway, and a real change can hide between them. Teams keep pure formatting out of feature commits for this reason.

My last review told you to press Ctrl+Alt+L. If the IDE is set not to keep existing line breaks, that alone joins lines, so this may well come from my advice.

**How to fix**
1. Return the response record directly.
2. One constraint per line, as in `RegisterRequest`.
3. Bring back the old line breaks in `handleMethodArgumentNotValid` and `handleHttpMessageNotReadable`: compare with `git diff` and undo only those blocks in the IDE's diff view. Don't restore the whole file, or your new code is lost.
4. Wrap the long new lines (55, 57, 62) after a comma.
5. In IntelliJ, check Settings → Editor → Code Style → Java → Wrapping and Braces → "Keep when reformatting: Line breaks". Otherwise the next Ctrl+Alt+L joins them again.

**Learn more**
- Google Java Style Guide, "Line-wrapping"

## Architecture review (whole application)
Nothing new. KAN-308 (error handler), KAN-305 (event, new link) and KAN-291 (format of 500 and 405) cover the open points.

## Missing tests
Unchanged: the table in the [first review](day-17-t5-review.md), for KAN-305.

## Structure & naming
Files, packages and class names are right.

| Where | Now | Better | Rule / why |
|---|---|---|---|
| `EmailVerificationController.java:18` | returns `ResponseEntity<VerifyEmailResponse>` | `VerifyEmailResponse` | Signature in the ticket |
| `EmailVerificationController.java:18,22` | no space before `{`, extra empty line at the end | Ctrl+Alt+L, delete the line | Formatting |
| `VerifyEmailRequest.java:6` | everything on one line | one constraint per line | As in `RegisterRequest` |
| `ApiExceptionHandler.java:29-31,38,40,55,57,62` | very long lines | wrapped, one stream step per line | Readability, small diff |

## What you have to correct
1. **F1**: return `VerifyEmailResponse`, wrap the long lines, and bring back the Day 16 line breaks.

## Advanced (out of scope, not blocking)
No new tickets. KAN-308 stays open.

## What you did well
- **`problem(...)` is the only place that knows the trace ID** (`ApiExceptionHandler.java:67-76`). When real tracing arrives, one line changes.
- **The log reads the values back from the finished problem** (`:57`, `:63`), so log and body can't differ.
- **`toSnakeCase` reused for the reason** (`:63`): it already uses `Locale.ROOT`, so no second helper was needed.
- **Nothing broke**: the errors of `/v1/auth/register` still have the Day 16 format.

## Requirements checklist
- [x] **R1** Contract — status codes, bodies and content types
- [x] **R2** Used, expired and unknown give the same `422`; only `trace_id` differs
- [x] **R3** Missing: `is required`. `abc` and empty: the format message. Never two
- [x] **R4** 43 × `!` gives `400` from the validation, before the service
- [x] **R5** `Email verification failed trace_id=c5868270… reason=used`, at INFO
- [x] **R6** The same `c5868270…` is in the body
- [x] **R7** `VerifyEmailRequest[masked]`; 0 log lines with the token used for the race
- [x] **R8** The four fields are filled once; registration errors as before
- [x] **R9** 1 × `200`, 9 × `422`
- [x] **R10** `GET` gives `405`, the token still works

**Ready for review**
- [x] All rows of the table · [x] Log · [x] No copied code
- [x] `mvn test`: 19 run, 0 failures · [ ] Names: the return type (F1) · [x] No unused imports

**Parent DONE WHEN, tagged T5**
- [x] The token works once, a second attempt gets `422`
- [x] An expired token is rejected with `422` (tried with `expires_at` in the past)
- [x] Verifying sets `active` and `email_verified=true`; a suspended user stays suspended

## Production-readiness gaps
Unchanged: KAN-305.

## Learning plan from this review
1. **Small, clean diffs**: read your own `git diff` before you ask for a review. Resource: Google Engineering Practices, "Small CLs".

## Questions to reflect on
1. When would `ResponseEntity` be the right return type?
2. How would a team make sure that everybody's IDE formats the same way?
