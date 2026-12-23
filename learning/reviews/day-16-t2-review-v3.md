# Code Review: Day 16 T2 — User entity, second re-review (KAN-281)
**Date**: 2026-12-24 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 8
**Previous review**: [day-16-t2-review-v2.md](day-16-t2-review-v2.md)

Scope: the uncommitted files in `services/iam-service/src/main/java/com/banking/iam/user/`, as saved at 02:07.
How it was checked: your exact code was built in a copy. Then the three getters from F1 were removed in the copy, and that version ran against a
throwaway PostgreSQL 15.

## Summary
**Verdict**: 🟡 Ready after one small fix
**Requirements**: 4/4 met in the code, but it can't run until F1 is fixed · **Verify**: 0/2 with your code, 2/2 in the copy without the three getters
**Findings**: fix now 🔴 0 · 🟠 1 · 🟡 1 · advanced: no new ones

Everything from the last review is done, except for leftovers in `User.java`. Three getters still read fields that you deleted, so the project doesn't
compile. Without them, everything works: the application starts, saves a user and finds an email in any case. The lesson is the same as last time, only
smaller: build once after each change.

## Earlier findings
| # (v2) | Finding | Status | Evidence |
|---|---|---|---|
| F1 🟠 | Converter constructors | ✅ Fixed | `KycLevelConverter.java:7`, `UserStatusConverter.java:7`; the application starts (copy) |
| F2 🟠 | `==` in the query | ✅ Fixed | `UserRepository.java:10`; `NEW@example.com` finds `new@example.com` |
| F3 🟠 | No ID, no timestamps | ✅ Fixed | `User.java:15`, `:29`, `:32`; the row is saved |
| F4 🟡 | Filter and login columns | 🟡 Partly | Filter and login fields are gone. Leftovers: F1 and F2 below |
| F5 🟡 | Setters, public empty constructor | ✅ Fixed | No setters; `User.java:47` is `protected` |
| F6 🟡 | Names and leftovers | ✅ Fixed | `enumType`, `constantsByDbValue`, `abstract`, `@Override`; `@Repository` removed |
| F7 🟡 | Customer data in error logs | Advanced | KAN-290, recommended with T4 |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 5 | Safe start values, and no way around them |
| Architecture & patterns | 5 | The entity protects itself; one shared converter |
| Code quality | 3 | Doesn't compile (F1); otherwise clean |
| Naming & structure | 5 | Names and folders follow the rules |
| Tests | n/a | T2 asks for none; see KAN-286 |
| Security | 4 | Nobody can change the hash or status from outside; KAN-290 is open |
| Infrastructure | n/a | Not touched |
| Observability & ops | n/a | Not touched |
| Documentation & collaboration | 4 | Easy to read |
| System architecture | 4 | Fits the design |

## Findings

### F1. 🟠 The project doesn't compile: three getters without fields
**Where**: `User.java:95-105`
**Category**: Code quality

**What's wrong**
You deleted `failedLoginAttempts`, `lockedUntil` and `lastLoginAt`, but their getters are still there:
```
User.java:[96,16] cannot find symbol
User.java:[100,16] cannot find symbol
User.java:[104,16] cannot find symbol
```

**Why it matters (explained)**
Code that doesn't compile stops everybody who gets it: colleagues after a `git pull`, and the CI server. That is why teams have the rule "never commit a
broken build". The application on port 8001 hides the problem, because it has been running since 23:22, before T2.

**How to fix**
Delete `getFailedLoginAttempts()`, `getLockedUntil()` and `getLastLoginAt()`. In IntelliJ, they are red. Then run `mvn -q compile`: no output means that it worked.

**Learn more**
- IntelliJ: "Safe Delete" (Alt+Delete) on a field shows where it is still used, before you delete it

### F2. 🟡 `deletedAt` is still there, but nothing uses it
**Where**: `User.java:34`, `:119-121`
**Category**: Code quality

**What's wrong**
The field and its getter remain. It isn't in the T2 column list, and without a setter or a filter it does nothing.

**Why it matters (explained)**
A reader sees `deletedAt` and assumes that soft delete works for users. It isn't built yet. Someone could rely on it and show a closed customer as active.
The column stays in the database, and the field comes back with the day that closes users.

**How to fix**
Delete the field and the getter. While you are there, rename the loop variable `attribute` to `constant` in `DbValueConverter.java:14-15`, as in line 29.

**Learn more**
- YAGNI, "You Aren't Gonna Need It"

## Architecture review (whole application)
No change to the system design and no new system-level finding.

## Missing tests
T2 asks for none. Tests with a real database are in KAN-286.

## Structure & naming
Folder structure and names follow the rules. The one leftover is the loop variable in F2.

## What you have to correct
1. **F1**: delete the three getters (`User.java:95-105`).
2. **F2**: delete `deletedAt` and its getter; rename the loop variable.

## Advanced (out of scope, not blocking)
No new tickets. Open from earlier: KAN-289 (example in the docs), KAN-290 (customer data in logs).

## What you did well
- **The entity protects itself** (`User.java:36-49`): there is one public way to create a user, and it always gives `PENDING_VERIFICATION` and `NONE`.
- **Annotations instead of own code** (`User.java:15`, `:29`, `:32`): three lines replace code that is easy to forget.
- **`DbValueConverter` is now `abstract` and only visible in its package** (`DbValueConverter.java:8`): nobody can use it in the wrong way.
- **The email query fits the index** (`UserRepository.java:10`). It stays fast with millions of customers.
- **All points from the review worked through**, including the small ones.

## Requirements checklist
- [x] Maps the needed columns, without the login columns — `User.java:14-33`; leftovers in F1 and F2
- [x] A new user always has the fixed start values, and the caller can't choose them — `User.java:43-44`. The saved row has `pending_verification`, `none`, `false`
- [x] `version` has `@Version` — `User.java:27`
- [x] Repository extends `JpaRepository` and checks an email in any case — `UserRepository.java:9-11`

**Verify**
- [ ] The application starts — not with your code (F1). In the copy without the getters: yes
- [ ] Rename a field, read the error, change it back — tried in the copy: `missing column [email_varified] in table [users]`. Do it once yourself

**Also tried in the copy**: a second user with the same email in other letters is refused by `uq_users_email`, and the lookup now also finds a closed customer's
email. T4 needs both.

**Parent DONE WHEN**: none belongs to T2 alone.

## Production-readiness gaps
KAN-290 (logs), KAN-224 (protection of personal data), KAN-286 (tests with a real database).

## Learning plan from this review
1. **Work in small steps: change, compile, start**. Resource: IntelliJ, "Build Project" (Ctrl+F9).
2. **Bean Validation**: you need it next, in T3. Resource: Hibernate Validator Reference Guide, chapters 1, 2 and 6 (own constraints).

## Questions to reflect on
1. Why did port 8001 still answer `UP` although the code doesn't compile?
2. `existsByEmail` said "free", and the insert still fails with `uq_users_email`. How can that happen without a bug in your code? T4 is about this.
