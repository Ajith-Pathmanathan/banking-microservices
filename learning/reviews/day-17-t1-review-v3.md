# Code Review: Day 17 T1 — Table and entity for verification tokens, re-review 2 (KAN-299)
**Date**: 2026-12-27 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 3
**Previous review**: [day-17-t1-review-v2.md](day-17-t1-review-v2.md)

Scope: the same three uncommitted T1 files. How it was checked, in copies with a throwaway PostgreSQL 15: (1) your exact code, (2) your code with
only the primary key line from F1 corrected. Your own database is still at version 001, so V002 can still be changed.

## Summary
**Verdict**: 🔴 Not ready: one line of SQL still stops the service
**Requirements**: 6/8 met · **Verify**: 0/3 · **Findings**: fix now 🔴 0 · 🟠 1 · 🟡 1 · advanced: no new ones

The Java code now does what the ticket asks. Only the new primary key name is written in a form that PostgreSQL doesn't know. With that one line
corrected, the service context starts, the table is exactly as in the ticket, and all token checks pass.

## Earlier findings
| # (v2) | Finding | Status | Evidence |
|---|---|---|---|
| F1 🟠 | Semicolon in line 10 | ✅ Fixed | Gone. The next error is in line 3: F1 below |
| F2 🟠 | Link valid for one minute | ✅ Fixed | `expiresAt` comes in through the constructor. Saved with 24 hours: `23:59:59.97` |
| F3 🟡 | File name, primary key name | ⚠️ Half fixed | The file name is right. The primary key: F1 below |
| F4 🟡 | Leftovers, staged versions | ⚠️ Mostly fixed | `@JoinColumn` and `KA` are gone. The rest: F2 below |
| F8 (v1) 🟡 | Test docs read the token | Advanced, open | KAN-306 |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 4 | Single use and expiry work |
| Architecture & patterns | 5 | The entity stores the expiry, the service will decide it |
| Code quality | 3 | The migration doesn't run (F1) |
| Naming & structure | 5 | File, classes and constraint names as in the ticket |
| Tests | n/a | T1 asks for none |
| Security | 4 | Only the hash is stored |
| Infrastructure, observability | n/a | Not touched |
| Documentation & collaboration | 3 | Old versions are still staged (F2) |
| System architecture | 4 | Nothing new; KAN-306 is open |

## Findings

### F1. 🟠 The primary key name is in the wrong place (R1, R8)
**Where**: `src/main/resources/db/migration/V002__create_email_verification_tokens.sql:3`
**Category**: Code quality

**What's wrong**
```sql
id  UUID PRIMARY KEY pk_email_verification_tokens NOT NULL DEFAULT gen_random_uuid(),
```
```
ERROR: syntax error at or near "pk_email_verification_tokens"
```

**Why it matters (explained)**
In SQL, a name always comes **after the word `CONSTRAINT`** and **before** the kind of rule: `CONSTRAINT <name> PRIMARY KEY`. Without that word,
PostgreSQL doesn't know what the extra word means. The migration fails, so the service doesn't start.

**How to fix**
Use the same form as in your lines 9 and 10:
```sql
    id UUID NOT NULL DEFAULT gen_random_uuid(),
    ...
    CONSTRAINT pk_email_verification_tokens PRIMARY KEY (id),
    CONSTRAINT fk_email_verification_tokens_user_id FOREIGN KEY (user_id) REFERENCES users(id),
```

**Learn more**
- PostgreSQL docs: "Constraints", part about naming a constraint

### F2. 🟡 Unused import, spacing, and old versions in Git
**Where**: `EmailVerificationToken.java:8,32`; `EmailVerificationTokenRepository.java:13-16`; `V002…sql:3-8`; Git staging area
**Category**: Code quality / Docs & collaboration

**What's wrong**
- `import java.time.Duration;` isn't used any more. The ticket says: no unused imports.
- Spacing: `tokenHash,Instant`, `NOT NULL ,`, `id  UUID`, `evt.expiresAt>:now`, and no blank line before `@Modifying`.
- `git status` still shows `AM` for all three files, so the staged versions are older than your files.

**Why it matters (explained)**
`git commit` takes the staged version. Without a new `git add`, your corrections would be missing from the commit. The SQL file must be formatted
before the first start, because Flyway's checksum covers its content.

**How to fix**
In IntelliJ: Ctrl+Alt+O (remove unused imports), then Ctrl+Alt+L (format). Then run `git add` for the three files and read `git diff --cached`.

**Learn more**
- Pro Git, chapter 2.2: "Staging Modified Files"

## Architecture review (whole application)
Nothing new since the [previous review](day-17-t1-review-v2.md). KAN-304, KAN-305, KAN-306 and KAN-288 cover the open points.

## Missing tests
T1 asks for none. The 12 existing tests pass.

## Structure & naming
Everything is right now, once the primary key name from F1 is accepted by PostgreSQL.

## What you have to correct
1. **F1**: line 3 becomes `id UUID NOT NULL DEFAULT gen_random_uuid(),`, and `CONSTRAINT pk_email_verification_tokens PRIMARY KEY (id),` goes above the foreign key.
2. **F2**: remove the `Duration` import, format the files, and run `git add` again.

Then start the service and run the Verify commands from the ticket.

## Advanced (out of scope, not blocking)
No new tickets. KAN-306 is still open.

## What you did well
- **The expiry comes from outside** (`EmailVerificationToken.java:32`): the entity has no hidden business rule, and tests can choose any time.
- **You left the 24 hours out** and didn't build ahead: they belong to T3.
- **You renamed the file before the first start**, while it is still free to change.
- **`markUsed` still works** in the four cases tested again: valid 1, second time 0, expired 0, unknown 0.

## Requirements checklist
- [ ] **R1** Table as described, names of all constraints, comment — F1; the comment is right
- [x] **R2** No column for the token itself
- [x] **R3** V001 unchanged
- [x] **R4** Six columns, `user_id` as a plain `UUID` — `EmailVerificationToken.java:17-26`
- [x] **R5** `GenerationType.UUID` and `@CreationTimestamp`
- [x] **R6** Getters, no setters
- [x] **R7** One conditional `UPDATE` that returns the count
- [ ] **R8** Service starts with `validate` — F1

**Names**: all match the ticket.

**Verify**: 0/3, because the service doesn't start yet. With F1 corrected, V002 was applied and the table matched the ticket.

**Parent DONE WHEN**: none belongs to T1 alone.

## Production-readiness gaps
Unchanged (KAN-305).

## Learning plan from this review
1. **Column constraints and table constraints in SQL** (F1): the two places where a rule can stand. Resource: PostgreSQL docs, `CREATE TABLE`.
2. **Try SQL before you start the service**: `BEGIN;`, your file, `ROLLBACK;`. It shows such an error in a second.

## Questions to reflect on
1. The rule can stand in the column line or below the columns. When does only the second place work? (Think of a key with two columns.)
2. Why do we name constraints ourselves, although PostgreSQL would choose a name?
