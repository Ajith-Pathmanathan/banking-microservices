# Code Review: Day 14, re-review after fixes (KAN-30)
**Date**: 2026-12-15 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 6
**Previous review**: [day-14-review.md](day-14-review.md)

Scope: the uncommitted fixes for F1–F8 on top of `c7a51f9`.

> **Not an independent review.** The same assistant wrote Day 14, the first review and these fixes.

## Summary
**Verdict**: ✅ Ready to merge, as a design
**DONE WHEN**: 4/4 met · **Findings**: fix now 🔴 0 · 🟠 0 · 🟡 0 · advanced: 3 open tickets, none blocking

All eight fix-now findings are fixed, and no new ones were found. The numbers in all three limit tables were recalculated with a
script, and every internal link was checked. F1 was reproduced in a real Redis. The fixes are **design only**: nothing
proves them until the gateway and IAM code exists. The tests for that are in KAN-268.

## Earlier findings
| # | Finding | Status | Evidence |
|---|---|---|---|
| F1 🟠 | Full Redis: a logged-out session can move money | ✅ Fixed | `rate-limiting.md:371`, `:399` |
| F2 🟠 | Unlisted actions are open | ✅ Fixed | `rate-limiting.md:397`, `jwt-design.md:451` |
| F3 🟠 | 60 refreshes a minute per IP | ✅ Fixed | `rate-limiting.md:104`: 600, burst 120; also in `security-overview.md` and `core-endpoints.md` |
| F4 🟠 | Attacker uses up the reset emails | ✅ Fixed | `rate-limiting.md:162`, event `iam/overview.md:807` |
| F5 🟠 | Spring Boot replaces the client IP | ✅ Fixed | `rate-limiting.md:356` |
| F6 🟡 | Response time shows registered emails | ✅ Fixed | `iam/overview.md:1229` |
| F7 🟡 | Cost of the lock understated | ✅ Fixed | `rate-limiting.md:168` |
| F8 🟡 | Two Redis timeouts | ✅ Fixed | `communication-patterns.md:344` |
| F9 🟡 | Lock used against the customer | Advanced | KAN-266 |
| F10 🟡 | ingress-nginx is retired | Advanced | KAN-267 |
| F11 🟡 | Tests | Advanced | KAN-268 |

## What you have to correct
Nothing.

## Before you merge
Read `rate-limiting.md`, "Memory: `noeviction`" and "When Redis is down", and answer the four questions at the end of the
first review without looking.
