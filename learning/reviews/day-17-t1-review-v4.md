# Code Review: Day 17 T1 — Table and entity for verification tokens, re-review 3 (KAN-299)
**Date**: 2026-12-27 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 3
**Previous review**: [day-17-t1-review-v3.md](day-17-t1-review-v3.md)

Scope: the same three uncommitted T1 files. How it was checked: your exact code, without any change, ran in a copy against a throwaway PostgreSQL 15.
Your own database was only read: it is still at version 001.

## Summary
**Verdict**: ✅ The code is ready. Before the commit, run `git add` again (F1)
**Requirements**: 8/8 met · **Verify**: 3/3 in the copy, still to run on your own database · **Findings**: fix now 🔴 0 · 🟠 0 · 🟡 1 · advanced: no new ones

The service starts, the table is exactly as in the ticket, and a token works once and only until it expires. The only thing left is Git: the staged
versions are still old and don't compile.

## Earlier findings
| # (v3) | Finding | Status | Evidence |
|---|---|---|---|
| F1 🟠 | Primary key name in the wrong place | ✅ Fixed | `CONSTRAINT pk_email_verification_tokens PRIMARY KEY (id)`, line 11. V002 was applied |
| F2 🟡 | Unused import, spacing, staged versions | ⚠️ Mostly fixed | Import gone, Java formatted. Staging: F1 below |
| F8 (v1) 🟡 | Test docs read the token | Advanced, open | KAN-306 |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 5 | Single use and expiry in one atomic `UPDATE` |
| Architecture & patterns | 5 | Spring Data JPA as in ADR-010, no link to `User` |
| Code quality | 4 | Small and clear; uneven spaces in the SQL |
| Naming & structure | 5 | All names and paths as in the ticket |
| Tests | n/a | T1 asks for none |
| Security | 5 | Only the hash is stored |
| Infrastructure, observability | n/a | Not touched |
| Documentation & collaboration | 3 | Old versions are still staged (F1) |
| System architecture | 4 | Nothing new; KAN-306 is open |

## Findings

### F1. 🟡 Git would commit the old versions
**Where**: Git staging area, all three T1 files
**Category**: Docs & collaboration

**What's wrong**
`git status` still shows `AM`. The staged entity is a class `VerificationToken` in the file `EmailVerificationToken.java`, the staged repository is an
empty class, and the staged SQL has the stray `KA` and the primary key without a name.

**Why it matters (explained)**
`git add` takes a copy of the file at that moment. Later changes are not in it. `git commit` saves the copy, so this commit wouldn't compile, although
everything works on your machine. In a team, the build would fail for everybody who pulls it.

**How to fix**
```bash
git add services/iam-service/src/main
git diff --cached -- services/iam-service     # must show your current code
git status                                    # "A" instead of "AM"
```
Optional, but only **before** the first start: the SQL has uneven spaces (`id  UUID   NOT NULL`, `NOT NULL ,`). Afterwards the checksum is
fixed, and the file must stay as it is.

**Learn more**
- Pro Git, chapter 2.2: "Staging Modified Files"

## Architecture review (whole application)
Nothing new. KAN-304, KAN-305, KAN-306 and KAN-288 cover the open points.

## Missing tests
T1 asks for none. The 12 existing tests pass.

## Structure & naming
Everything is right.

## What you have to correct
1. **F1**: run `git add` again, and check with `git diff --cached`.

Then start the service on your own database and run the Verify commands from the ticket.

## Advanced (out of scope, not blocking)
No new tickets. KAN-306 is still open.

## What you did well
- **All constraints have names and stand together** (migration, lines 9-11): easy to read, and easy to find in an error message.
- **One atomic `UPDATE`** (`EmailVerificationTokenRepository.java:16`): the database decides who may use the token, also when two requests come at once.
- **A constructor that asks for everything** (`EmailVerificationToken.java:31`): nobody can create a token without an expiry.
- **You fixed the cause each time** and didn't change the table to make an error go away.

## Requirements checklist
- [x] **R1** Table as described, names of all constraints, comment with `KAN-33` — compared with `\d email_verification_tokens`
- [x] **R2** No column for the token itself
- [x] **R3** V001 unchanged — no difference in Git
- [x] **R4** Six columns, `user_id` as a plain `UUID` — `EmailVerificationToken.java:16-25`
- [x] **R5** `GenerationType.UUID` and `@CreationTimestamp` — `:15`, `:23`
- [x] **R6** Getters, no setters
- [x] **R7** One conditional `UPDATE` — valid 1, second time 0, expired 0, exactly at the expiry 0, unknown 0
- [x] **R8** Service starts with `validate`

**Names**: all match the ticket.

**Verify** (in the copy; not yet run on your own database)
- [x] Health answers `"status":"UP"`
- [x] `\d email_verification_tokens` is as in the ticket; a duplicate hash is rejected
- [x] Flyway applied 001 and 002

**Parent DONE WHEN**: none belongs to T1 alone. T1 is a good base for "works once" and "older than 24 hours is rejected" (T5).

## Production-readiness gaps
Unchanged (KAN-305).

## Learning plan from this review
1. **The three places of a file in Git** (F1): working folder, staging area, commit. Resource: Pro Git, chapter 2.2.
2. **Atomic conditional updates**: you use `markUsed` in T4, and the same idea later for balances. Resource: PostgreSQL docs, "Transaction Isolation".

## Questions to reflect on
1. What does `git diff` show, and what does `git diff --cached` show?
2. T4 will call `markUsed`. What must happen there when it returns 0?
