# Code Review: Day 16 T3 — Validation and Problem Details, final re-review (KAN-282)
**Date**: 2026-12-25 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 6
**Previous review**: [day-16-t3-review-v3.md](day-16-t3-review-v3.md)

Scope: the uncommitted T3 files. Since the last review, only `RegisterRequest.java:37` changed.
How it was checked: your exact code was built and started in a copy with a throwaway PostgreSQL 15, and all 73 requests were sent again.

## Summary
**Verdict**: ✅ T3 is ready to commit
**Requirements**: 6/6 met · **Verify**: 2/2 met · **DONE WHEN (T3)**: 1/1 met
**Findings**: fix now 🔴 0 · 🟠 0 · 🟡 0 · advanced: no new ones

## Earlier findings
| # (v3) | Finding | Status | Evidence |
|---|---|---|---|
| F1 🟡 | `boolean` must be `Boolean` | ✅ Fixed | `{}` reports 7 fields; a missing `accept_terms` gives "is required" |

## Requirements checklist
- [x] Record with the 7 fields, all required
- [x] Rules for email, phone, date, terms and names
- [x] Password rules, at both limits
- [x] `400` with one `errors` entry per field
- [x] Broken JSON gives the same `type`, no Java class names
- [x] The controller returns a fixed answer (T4 fills it)

**Verify**: [x] first `curl` · [x] ` {bad `

**Parent DONE WHEN (T3)**: [x] a weak password is rejected with 400 and an RFC 7807 body

## Structure & naming
Everything is in the right place. Optional: the unused import `HttpStatusCode` in `RegistrationController.java:5`, and 255 instead of 254 for the two names.

## What you have to correct
Nothing. **Before you commit**: `git add` the six files again, because Git still has the first, empty versions staged.

## Advanced (out of scope, not blocking)
Open from earlier: KAN-291 to KAN-295.
