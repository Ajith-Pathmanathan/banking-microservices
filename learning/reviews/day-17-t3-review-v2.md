# Code Review: Day 17 T3 — Issue a token at registration, re-review (KAN-301)
**Date**: 2026-12-28 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 6
**Previous review**: [day-17-t3-review.md](day-17-t3-review.md)

Scope: the same uncommitted T3 files. How it was checked: your exact code was built and started twice in a copy, once with the profile `local` and once
without a profile, against a throwaway PostgreSQL 15. Your own database was only read: it is still at version 001.

## Summary
**Verdict**: ✅ The code is ready. Before the commit: format one file and run `git add` again (F1)
**Requirements**: 11/11 met · **Verify**: all checks pass in the copy, still to run on your own database
**Findings**: fix now 🔴 0 · 🟠 0 · 🟡 1 · advanced: no new ones

All three findings are fixed. Without a setting, the service now takes the safe sender, and tokens are only written to files when you ask for it.

## Earlier findings
| # (v1) | Finding | Status | Evidence |
|---|---|---|---|
| F1 🟠 | Profile `local` always on | ✅ Fixed | `application.yml` is as before. Start without a setting: `No active profile set`, log line, no file |
| F2 🟡 | `DURATION = 24` | ✅ Fixed | `Duration TOKEN_LIFETIME = Duration.ofHours(24)`, `EmailVerificationService.java:13` |
| F3 🟡 | Too much `public`, formatting | ⚠️ Mostly fixed | The record and `log` are private. The rest: F1 below |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 5 | User and token together or not at all |
| Architecture & patterns | 5 | One class issues, one saves, one sends |
| Code quality | 4 | Clear; formatting in one file (F1) |
| Naming & structure | 5 | Names say what they are |
| Tests | n/a | T3 asks for none; database tests are in KAN-305 |
| Security | 5 | Safe default, token in no log and no column |
| Infrastructure | n/a | Not touched |
| Observability & ops | 4 | Fixed log lines with kind and user ID |
| Documentation & collaboration | 3 | Old versions are still staged (F1) |
| System architecture | 4 | Known gap: no outbox yet (KAN-305) |

## Findings

### F1. 🟡 One file isn't formatted, and Git has old versions of two files
**Where**: `LoggingEmailSender.java:16,22`; Git staging area
**Category**: Docs & collaboration

**What's wrong**
- `LoggingEmailSender`: `userId,String token` without a space, and the closing `}` stands behind the `log.info` line.
- `LocalFileEmailSender` and `EmailVerificationService` are `AM`: the staged versions are the first, empty ones. The other three files are not staged.

**Why it matters (explained)**
A plain `git commit` would take only the two empty classes and leave out the rest. Git tells you this only in the small status output.

**How to fix**
Format the file with Ctrl+Alt+L. Then:
```bash
git add services/iam-service/src/main
git diff --cached
```

**Learn more**
- Pro Git, chapter 2.2: "Staging Modified Files"

## Architecture review (whole application)
Nothing new since the [previous review](day-17-t3-review.md). KAN-305 and KAN-296 cover the open points.

## Missing tests
T3 asks for none. The 15 existing tests pass.

## Structure & naming
Everything is right.

## What you have to correct
1. **F1**: format `LoggingEmailSender`, run `git add` again, and read `git diff --cached`.

## Advanced (out of scope, not blocking)
No new tickets.

## What you did well
- **Safe by default**: a forgotten setting can no longer write tokens to a disk.
- **`private record NewRegistration`** (`RegistrationService.java`, at the end): the object with the token can't leave the class.
- **`Duration` with a clear name**: nobody can mistake 24 hours for 24 minutes.

## Requirements checklist
- [x] **R1** Order: hash, look up, begin, user, token, commit, email
- [x] **R2** Token insert broken: 500, 0 users
- [x] **R3** BCrypt and email outside the transaction
- [x] **R4** Email conflict caught outside, other violations stay a 500
- [x] **R5** Known email: same answer, no new token
- [x] **R6** 5 races with 8 requests each: 40 times 200, 5 users, 5 tokens
- [x] **R7** Answer unchanged, without the token
- [x] **R8** `TOKEN_LIFETIME` of the type `Duration`; saved with `23:59:59.98`
- [x] **R9** 0 hits for the token in the log; the log line is as in the ticket
- [x] **R10** File with 43 characters, its hash equals `token_hash`
- [x] **R11** One sender per profile, the logging one is the default

**Verify**: all checks pass in the copy; not yet run on your own database.

**Parent DONE WHEN**: none belongs to T3 alone.

## Production-readiness gaps
Unchanged: a real email provider, an outbox and a way to send a new link (KAN-305).

## Learning plan from this review
1. **Conditional `UPDATE` and row count**: you use `markUsed` in T4. Resource: PostgreSQL docs, "Transaction Isolation".
2. **Dirty checking in Hibernate**: in T4 you change a loaded user without calling `save`. Resource: Hibernate User Guide, "Modifying managed/persistent state".

## Questions to reflect on
1. Why is `@Profile("!local")` safer than `@Profile("prod")` for the logging sender?
2. In T4, why must `markUsed` run before you load the token?
