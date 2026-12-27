# Code Review: Day 17 T1 — Table and entity for verification tokens, re-review (KAN-299)
**Date**: 2026-12-27 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 3
**Previous review**: [day-17-t1-review.md](day-17-t1-review.md)

Scope: the uncommitted migration, `EmailVerificationToken.java` and `EmailVerificationTokenRepository.java` in `services/iam-service/src/main/`.

How it was checked, always in a copy with a throwaway PostgreSQL 15: (1) your exact code, (2) your code with only the semicolon from F1 removed,
(3) a version with all fixes. Your own database was only read: it is still at version 001, so you can still change V002 freely.

## Summary
**Verdict**: 🔴 Needs rework, but it is close: one character stops the service from starting
**Requirements**: 6/8 met · **Verify**: 0/3 · **Findings**: fix now 🔴 0 · 🟠 2 · 🟡 2 · advanced: no new ones

Most of the first review is done, and `markUsed` is now right in all cases, also for expired tokens. Two real problems are left: a semicolon in
the SQL, and a link that is valid for one minute instead of 24 hours. The second is the more dangerous one, because nothing reports it.
The lesson this time: start the service once before you ask for a review. The first problem shows up in seconds.

## Earlier findings
| # (v1) | Finding | Status | Evidence |
|---|---|---|---|
| F1 🟠 | File name | ⚠️ Half fixed | Two underscores now, so Flyway finds the file. The description is still wrong: F3 below |
| F2 🟠 | Four SQL errors | ⚠️ All four fixed, one new | New semicolon in line 10: F1 below |
| F3 🟠 | No primary key, no unique hash | ⚠️ Mostly fixed | Both exist, and a duplicate hash is rejected. The primary key has the wrong name: F3 below |
| F4 🟠 | Expired token can be used | ✅ Fixed | Expired: 0 rows. Exactly at `expires_at`: 0 rows |
| F5 🟠 | Entity doesn't match the table | ✅ Fixed | `validate` passes once the SQL runs |
| F6 🟠 | Link to `User`, no `expiresAt` in the constructor | ⚠️ Half fixed | `UUID userId` is right. The expiry isn't passed in: F2 below |
| F7 🟡 | Comment, staged version, format | ⚠️ Half fixed | There is a comment. The rest: F4 below |
| F8 🟡 | Test docs read the token | Advanced, open | KAN-306 |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 3 | Single use and expiry check work; the lifetime is wrong (F2) |
| Architecture & patterns | 4 | Spring Data JPA as in ADR-010, no link to `User` any more |
| Code quality | 3 | The migration doesn't run (F1) |
| Naming & structure | 3 | Right package and classes; file and primary key names differ from the ticket (F3) |
| Tests | n/a | T1 asks for none; T5 tests `markUsed`, database tests are in KAN-305 |
| Security | 4 | Only the hash is stored, the expiry is checked in the same `UPDATE` |
| Infrastructure | n/a | Not touched |
| Observability & ops | n/a | Not touched |
| Documentation & collaboration | 2 | Old, broken versions are still staged (F4) |
| System architecture | 4 | Fits the design; KAN-306 is open |

## Findings

### F1. 🟠 A semicolon inside `CREATE TABLE` stops the service (R1, R8)
**Where**: `src/main/resources/db/migration/V002__create_email_verification_email_tokens.sql:10`
**Category**: Code quality

**What's wrong**
```sql
    CONSTRAINT uq_email_verification_tokens_token_hash UNIQUE (token_hash);
);
```
The service stops with:
```
Migration of schema "public" to version "002 - create email verification email tokens" failed! Changes successfully rolled back.
ERROR: syntax error at or near ";"
```

**Why it matters (explained)**
A semicolon ends a statement. PostgreSQL gets a `CREATE TABLE` whose bracket is never closed. Inside the brackets, commas separate the
entries, and the last entry has nothing after it.

Migrations run when the service starts. In production, no new instance would come up and the release would stop.

**How to fix**
Delete the semicolon at the end of line 10. With only this change, V002 was applied and the application started.

**Learn more**
- Try a migration between `BEGIN;` and `ROLLBACK;` first (first review, F2)

### F2. 🟠 Every link expires after one minute (Names; story: 24 hours)
**Where**: `EmailVerificationToken.java:33-37`
**Category**: Banking correctness

**What's wrong**
```java
public EmailVerificationToken(UUID userId, String tokenHash) {
    ...
    this.expiresAt = Instant.now().plus(Duration.ofMinutes(1));
```
The ticket gives this constructor: `(UUID userId, String tokenHash, Instant expiresAt)`. In the test, a saved token had a lifetime of
`00:00:59.92`. The story asks for 24 hours.

**Why it matters (explained)**
An email often needs more than a minute to arrive, and the customer has to open it too. By then the link is dead. Sending a new link doesn't
exist yet (KAN-305), so the customer is stuck with a `pending_verification` account and calls the bank. There is **no error** at the start and
none in the log, because an expired link is a normal case.

If the one minute was meant for testing: such values are easily forgotten. To test an expired token, change `expires_at` of one row
in the database.

There is also a design reason for the parameter. How long a link is valid is a *business rule*. T3 puts it into `EmailVerificationService` as a
named constant (KAN-301, R8). The entity only stores the result. If the entity calls `Instant.now()` itself, the rule is hidden, and a test can't choose the time.

**How to fix**
```java
public EmailVerificationToken(UUID userId, String tokenHash, Instant expiresAt) {
    this.userId = userId;
    this.tokenHash = tokenHash;
    this.expiresAt = expiresAt;
}
```
Delete the import of `Duration`. Don't add the 24 hours here: that is T3.

**Learn more**
- Passing time in from outside: `java.time.Clock`

### F3. 🟡 File name and primary key name differ from the ticket (R1)
**Where**: `V002__create_email_verification_tokens.sql` (file name) and `:3`
**Category**: Naming

**What's wrong**
- The file name says `email_verification_email_tokens`. The ticket says `V002__create_email_verification_tokens.sql`.
- `id UUID PRIMARY KEY` has no name, so PostgreSQL chose `email_verification_tokens_pkey`. The ticket asks for `pk_email_verification_tokens`.

`V001` also has a primary key without a name (`users_pkey`), so you probably copied the style. V001 is applied and stays as it is. New
tables follow `docs/patterns/database-migrations.md`: name every constraint.

**Why it matters (explained)**
You need the name when an error message shows it, or when a later migration changes the constraint. Predictable names save searching.

**This can't wait.** Flyway stores the description and a *checksum* (a fingerprint of the content) of each applied file. If you start the
service first and rename later, Flyway refuses to start because the two no longer match.

**How to fix**
Rename the file with Shift+F6. In the SQL, take `PRIMARY KEY` out of line 3 and add it below with the other constraints:
```sql
    id UUID NOT NULL DEFAULT gen_random_uuid(),
    ...
    CONSTRAINT pk_email_verification_tokens PRIMARY KEY (id),
```

**Learn more**
- `docs/patterns/database-migrations.md`, section 1

### F4. 🟡 Leftovers, and Git still has the old versions ready
**Where**: `EmailVerificationToken.java:18`; `V002…sql:1`; `EmailVerificationTokenRepository.java:13-16`; Git staging area
**Category**: Code quality / Docs & collaboration

**What's wrong**
- `@JoinColumn` on `userId` is left over from `@ManyToOne` and does nothing. As a test I wrote `name = "no_such_column"`: everything still
  worked. The column is found only because Spring turns `userId` into `user_id`.
- The comment in the migration ends with a stray `KA`: `(KAN-33).KA`.
- `git status` still shows `AM` for all three files. The *staged* SQL has the old errors, and the staged entity is a class `VerificationToken` in a
  file with another name.
- Formatting: `NOT NULL ,`, `NOT NULL  ,`, `id  UUID`, `tokenHash,@Param`, `evt.expiresAt>:now`, and no blank line before `@Modifying`.

**Why it matters (explained)**
An annotation without effect is worse than none: the next developer trusts `nullable = false` and changes the wrong place. And `git commit` takes the
staged version, so a commit now would not compile.

**How to fix**
- Delete line 18. `userId` needs no annotation.
- Delete `KA`, and format with Ctrl+Alt+L. Do this **before** the first start: later, even one space changes the checksum.
- Run `git add` again for these files, and read `git diff --cached` before you commit. After the rename, the old SQL file name must be gone.

**Learn more**
- `@Column` is for values, `@JoinColumn` for relations such as `@ManyToOne`

## Architecture review (whole application)
Nothing new. The table belongs to IAM, no other service reads it, and no money is involved. The different table in `docs/services/iam/overview.md:194` is
covered by T6 (KAN-304). Still open from before: KAN-306 (test docs), KAN-305 (`user.verified` event, new link, deleting old tokens) and KAN-288
(registration with another person's email).

## Missing tests
T1 asks for none. T5 checks `markUsed` through the endpoint, and tests with a real database are in KAN-305.

## Structure & naming
Packages, class names and variable names are right.

| Where | Now | Better | Rule / why |
|---|---|---|---|
| `db/migration/` | `V002__create_email_verification_tokens.sql` | `V002__create_email_verification_tokens.sql` | Name from the ticket (F3) |
| `V002…sql:3` | `email_verification_tokens_pkey` (automatic) | `pk_email_verification_tokens` | Name every constraint (F3) |

## What you have to correct
Do all of this **before** the first start:
1. **F1**: delete the semicolon at the end of line 10 in the migration.
2. **F2**: add `Instant expiresAt` to the constructor, and remove `Duration.ofMinutes(1)` and its import.
3. **F3**: rename the file to `V002__create_email_verification_tokens.sql`, and name the primary key `pk_email_verification_tokens`.
4. **F4**: delete `@JoinColumn` and the `KA`, format the files, and run `git add` again.

Then start the service and run the Verify commands from the ticket.

## Advanced (out of scope, not blocking)
No new tickets. KAN-306 from the first review is still open.

## What you did well
- **`markUsed` is right** (`EmailVerificationTokenRepository.java:15`): one `UPDATE` with all three conditions. Valid 1, second time 0, expired 0,
  exactly at the expiry 0, unknown 0.
- **`UUID userId` instead of `User`** (`EmailVerificationToken.java:19`): a token needs only the ID, and the foreign key still protects the link.
- **`@JdbcTypeCode(SqlTypes.CHAR)`** (`:20`): you kept `CHAR(64)` and told Hibernate about it, instead of changing the table to please the tool.
- **Unique hash** (migration, line 10): the database rejects a duplicate, and the search by hash gets its index.
- **No setters**: a used token can't be made new again by mistake.

## Requirements checklist
- [ ] **R1** Table exactly as described, names of all constraints, comment — F1, F3
- [x] **R2** No column for the token itself — only `token_hash`; the comment suggests none
- [x] **R3** V001 unchanged — no difference in Git
- [x] **R4** Six columns mapped, `user_id` as a plain `UUID` — saved and read back; the extra `@JoinColumn` has no effect (F4)
- [x] **R5** `GenerationType.UUID` and `@CreationTimestamp` — `EmailVerificationToken.java:16`, `:25`
- [x] **R6** Getters, no setters
- [x] **R7** One conditional `UPDATE` that returns the count — five cases tested
- [ ] **R8** Service starts with `validate` — F1

**Names**: the constructor differs from the ticket (F2). `findByTokenHash` and `markUsed` match.

**Verify**
- [ ] Health is `UP` — your version doesn't start. The version with all fixes answers `"status":"UP"`
- [ ] `\d email_verification_tokens` — the table doesn't exist yet
- [ ] `flyway_schema_history` has 001 and 002 — only 001. With all fixes, both are `t`

**Parent DONE WHEN**: none belongs to T1 alone. "Older than 24 hours is rejected" (T5) needs F2.

## Production-readiness gaps
Unchanged: deleting old tokens, metrics and tests with a real database (all KAN-305).

## Learning plan from this review
1. **Flyway checksums** (F3, F4): why a file is free before the first run and fixed after it. Resource: `docs/patterns/database-migrations.md`, section 1.
2. **Time as an input** (F2): you need it for every rule with a deadline, such as holds and refresh tokens. Resource: Javadoc of `java.time.Clock`.
3. **`@Column` and `@JoinColumn`** (F4). Resource: Hibernate User Guide, chapter "Associations".

## Questions to reflect on
1. The one-minute expiry gives no error anywhere. Which check would have found it?
2. Flyway rolled back the failed migration. Why is that not possible on Oracle?
3. Why does the service still start if `@JoinColumn` names a column that doesn't exist, although `validate` is on?
