# Code Review: Day 16 T3 — Validation and Problem Details, second re-review (KAN-282)
**Date**: 2026-12-25 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 6
**Previous review**: [day-16-t3-review-v2.md](day-16-t3-review-v2.md)

Scope: the uncommitted T3 files. Since the last review, only `RegisterRequest.java` changed.
How it was checked: your exact code was built and started in a copy with a throwaway PostgreSQL 15, and all requests were sent again, at the normal and at the DEBUG log level.

## Summary
**Verdict**: 🟡 One letter is missing
**Requirements**: 5/6 met · **Verify**: 2/2 met · **DONE WHEN (T3)**: 1/1 met
**Findings**: fix now 🔴 0 · 🟠 0 · 🟡 1 · advanced: no new ones

The password is hidden now. For `accept_terms`, `@NotNull` was added, but the type is still `boolean` with a small `b`, so nothing changed for the client.

## Earlier findings
| # (v2) | Finding | Status | Evidence |
|---|---|---|---|
| F1 🟠 | The record prints the password | ✅ Fixed | At DEBUG, Spring logs `to [RegisterRequest[masked]]` |
| F2 🟡 | A missing `accept_terms` hides all other errors | ❌ Still present | `{}` still reports 1 field, not 7: F1 below |
| F3 🟡 | Rejected passwords at DEBUG | Advanced, open | KAN-295 |

## Findings

### F1. 🟡 `boolean` must be `Boolean`
**Where**: `registration/RegisterRequest.java:37`
**Category**: Code quality

**What's wrong**
```java
@NotNull(message = "is required")
@AssertTrue(message = "must be true")
boolean acceptTerms        // small b: can never be null
```
`{}` and a request without `accept_terms` still answer only "accept_terms has the wrong type or format".

**Why it matters (explained)**
`boolean` is a *primitive* type: it is `true` or `false`, never `null`. So `@NotNull` on it can never fail; it is an annotation without effect.
Jackson fails earlier, when it has no value for the constructor, and the other six rules never run.
`Boolean` is the *wrapper* class. It can be `null`, so Jackson can create the record, and then `@NotNull` reports the missing field together with all the others.

**How to fix**
Change `boolean` to `Boolean` on line 37. Nothing else. Tried in a copy: `{}` reports 7 fields.

Check it yourself:
```bash
curl -s localhost:8001/v1/auth/register -H 'Content-Type: application/json' -d '{}'
```
`detail` must be "7 fields are invalid."

**Learn more**
- Primitive and wrapper types, autoboxing (Java Tutorials, "Autoboxing and Unboxing")

## Structure & naming
Everything is in the right place. Still open and optional: the unused import `HttpStatusCode` in `RegistrationController.java:5`,
255 instead of 254 for the two names, and the indentation of `toString()` (IntelliJ: Ctrl+Alt+L).

## What you have to correct
1. **F1** `RegisterRequest.java:37`: `Boolean` instead of `boolean`.

**Before you commit**: `git add` the six files again. Git still has the first, empty versions staged (`AM` in `git status`).

## Advanced (out of scope, not blocking)
Open from earlier: KAN-291 to KAN-295. No new ones.

## Requirements checklist
- [x] Record with the 7 fields, all required
- [x] Rules for email, phone, date, terms and names
- [x] Password rules
- [ ] `400` with one `errors` entry per field — not when `accept_terms` is missing or `null` (F1)
- [x] Broken JSON gives the same `type`, no Java class names
- [x] The controller returns a fixed answer (T4 fills it)

**Verify**: [x] first `curl` · [x] ` {bad `

**Parent DONE WHEN (T3)**: [x] a weak password is rejected with 400 and an RFC 7807 body
