# Code Review: Day 16, re-review of T0 and T1 after fixes (KAN-32)
**Date**: 2026-12-23 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 3
**Previous review**: [day-16-review.md](day-16-review.md)

Scope: the uncommitted work on top of `1e9d28f`: `services/iam-service/pom.xml`, `IamServiceApplication.java`, `application.yml`.

## Summary
**Verdict**: ✅ T0 and T1 are ready to commit · the day itself is not finished (T2–T6 not started)
**DONE WHEN**: 0/4 met (all belong to T3 and T4) · **T1 requirements**: 10/10 met
**Findings**: fix now 🔴 0 · 🟠 0 · 🟡 0 · advanced: 2 open tickets, none blocking

All three fix-now findings are fixed, and there are no new ones. This was checked on the running application, not only in the file.

## Earlier findings
| # | Finding | Status | Evidence |
|---|---|---|---|
| F1 🔴 | Real database password in the file | ✅ Fixed | `application.yml:10` is `${IAM_DB_PASSWORD}`, no default. The value is in no file that Git could commit, and in no commit |
| F2 🟠 | `server` under `spring` | ✅ Fixed | `application.yml:1-3`. The app listens on `127.0.0.1:8001`, and nothing listens on 8080 any more |
| F3 🟡 | Branch name | ✅ Fixed | `feature/KAN-32-day-16-user-registration` |
| F4 🔵 | Two Flyway versions | Advanced | KAN-287 |
| F5 🟡 | Account pre-hijacking | Advanced | KAN-288, read it before Day 17 |

## T1 checklist (KAN-280)
- [x] Port 8001, reachable only from your machine — `ss` shows `127.0.0.1:8001`
- [x] Password from the environment, no default value — `application.yml:10`
- [x] The other eight requirements — unchanged since the first review
- [x] Verify: `curl localhost:8001/actuator/health` answers `"status":"UP"`, and `flyway_schema_history` has version 001, successful

## What you have to correct
Nothing. Commit T1, then continue with T2 (KAN-281).
