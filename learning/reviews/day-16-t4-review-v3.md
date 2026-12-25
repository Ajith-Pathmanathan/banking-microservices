# Code Review: Day 16 T4 — Register users without revealing known emails, final re-review (KAN-283)
**Date**: 2026-12-26 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 7
**Previous review**: [day-16-t4-review-v2.md](day-16-t4-review-v2.md)

Scope: the uncommitted T4 files. Since the last review, `EmailSender`, `LoggingEmailSender`, `RegistrationService` and `UserRepository` changed.
How it was checked: your exact code was built and started in a copy with a throwaway PostgreSQL 15, and all requests were sent again.

## Summary
**Verdict**: ✅ T4 is ready to commit
**Requirements**: 7/7 met · **Verify**: 3/3 met · **DONE WHEN (T4)**: 3/3 met
**Findings**: fix now 🔴 0 · 🟠 0 · 🟡 0 · advanced: no new ones

## Earlier findings
| # (v2) | Finding | Status | Evidence |
|---|---|---|---|
| F1 🟡 | Notice without kind and user ID | ✅ Fixed | `Email stub kind=duplicate_registration user_id=...`, 53 times in the test run |
| F2 🟡 | Misleading names and leftovers | ✅ Fixed | `findIdByEmail`, `sendEmailVerification`; `existsByEmail` and `@Valid` are gone; long lines are broken |
| F2 🟡 | Parameter `id` → `userId` in the email sender | Open, optional | The log text says `user_id`, so it is clear enough |

## Requirements checklist
- [x] One `PasswordEncoder` bean with cost 12 — `PasswordConfig.java:12`
- [x] Hash first, then look up, then save — `RegistrationService.java:29-33`
- [x] New email: saved in lower case, then the "verify" stub — 12 new users, 12 log lines
- [x] Known email: nothing changes, "someone tried" stub
- [x] `200` with `verification_pending` and the email as sent
- [x] Two requests at once: one row, both `200` — 60 of 60, with 5 real clashes caught
- [x] The stub logs kind and user ID, no email, no password — `LoggingEmailSender.java:15,20`

**Verify**
- [x] Three equal bodies with 200 and similar times — 0.299 s for new and 0.296 s for known emails, on average over 8 of each
- [x] One row, `pending_verification`, `$2a$12$`
- [x] Never a 500 in the race. Another violated constraint still gives a 500, as the ticket asks

**Parent DONE WHEN (T4)**
- [x] Returns 200 and creates a user with `pending_verification`
- [x] BCrypt hash at cost 12
- [x] An existing email gets the same response as a new one

## Structure & naming
Everything is in the right place. Optional: the closing brace in `LoggingEmailSender.java:20` belongs on its own line (Ctrl+Alt+L).

## What you have to correct
Nothing. **Before you commit**: `git add` all seven files again, because Git still has the first, almost empty versions of four of them staged.

## Advanced (out of scope, not blocking)
No new tickets. Open from T4: KAN-296 (event for the emails), KAN-297 (unit tests).
**KAN-290** is worth doing soon: the 5 clashes in this run wrote 5 customer addresses to the log. One setting in the database URL stops it.
