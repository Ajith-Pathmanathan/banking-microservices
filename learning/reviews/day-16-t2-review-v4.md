# Code Review: Day 16 T2 — User entity, final re-review (KAN-281)
**Date**: 2026-12-24 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 8
**Previous review**: [day-16-t2-review-v3.md](day-16-t2-review-v3.md)

Scope: the uncommitted files in `services/iam-service/src/main/java/com/banking/iam/user/`.
How it was checked: your exact code was built and started in a copy, against an empty throwaway PostgreSQL 15. A second copy with a small test class
saved and read users.

## Summary
**Verdict**: ✅ T2 is ready to commit
**Requirements**: 4/4 met · **Verify**: 1/2 confirmed, 1 to do yourself · **Findings**: fix now 🔴 0 · 🟠 0 · 🟡 0 · advanced: no new ones

The leftovers are gone. The project compiles, starts on an empty database, and saves and reads users correctly.

## Earlier findings
| # (v3) | Finding | Status | Evidence |
|---|---|---|---|
| F1 🟠 | Three getters without fields | ✅ Fixed | `mvn package` succeeds |
| F2 🟡 | `deletedAt` | ✅ Fixed | Field and getter are gone |
| F2 🟡 | Loop variable `attribute` | Open, optional | `DbValueConverter.java:14`. The name is clear enough; not worth another round |

## Requirements checklist
- [x] Maps the needed columns, without the login columns — the table check at start passes
- [x] A new user always has the fixed start values — saved row: `pending_verification`, `none`, `email_verified = false`, version 0
- [x] `version` has `@Version`
- [x] Repository checks an email in any case — `NEW@example.com` finds `new@example.com`; an unknown email gives `false`

**Verify**
- [x] The application starts — "Started IamServiceApplication", health is `UP`, Flyway applied version 001
- [ ] Rename a field, read the error, change it back — it worked in a copy during the last review; do it once yourself

**Also tried**: all four status values and all four KYC levels are read correctly. A second user with the same email in other letters is refused by
`uq_users_email`.

**Parent DONE WHEN**: none belongs to T2 alone.

## Structure & naming
Everything is in the right place and follows the rules.

## What you have to correct
Nothing.

## Advanced (out of scope, not blocking)
Open from earlier: KAN-289 (example in the docs), KAN-290 (customer data in logs, recommended with T4).
