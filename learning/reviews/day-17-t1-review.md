# Code Review: Day 17 T1 — Table and entity for verification tokens (KAN-299)
**Date**: 2026-12-27 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 3
**Previous review**: none for Day 17

Scope: the uncommitted migration `V002__create_email_verification_tokens.sql`, `EmailVerificationToken.java` and
`EmailVerificationTokenRepository.java` in `services/iam-service/src/main/`.

How it was checked: your code ran in a copy against a throwaway PostgreSQL 15. Then the problems were fixed one at a time to find the
next one. A finished version was run too, so the fixes below are tested. Your own database was only read: it is still at version 001.

## Summary
**Verdict**: 🔴 Needs rework: the migration doesn't run and the service doesn't start
**Requirements**: 4/8 met · **Verify**: 0/3 · **Findings**: fix now 🔴 0 · 🟠 6 · 🟡 1 · advanced 🟡 1

The structure is right: one table, one entity, one repository with a single `UPDATE`. But the SQL has never been run, and most errors
would have shown up at the first start. The most dangerous mistake is F4, because it is the only one that gives **no** error: an
expired link would still work. The most important lesson: run every migration once on a throwaway database before you go on.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 2 | Single use works, the expiry isn't checked (F4) |
| Architecture & patterns | 3 | Spring Data JPA as in ADR-010; an unneeded link to `User` (F6) |
| Code quality | 2 | SQL doesn't run (F2), the service doesn't start (F5) |
| Naming & structure | 3 | Right package and class names, wrong migration file name (F1) |
| Tests | n/a | T1 asks for none; T5 tests `markUsed`, database tests are in KAN-305 |
| Security | 3 | Only the hash is stored, but the expiry is missing (F4) |
| Infrastructure | n/a | Not touched |
| Observability & ops | n/a | Not touched |
| Documentation & collaboration | 2 | The migration has no comment, and an old version is staged (F7) |
| System architecture | 4 | Fits the design; one wrong example in the test docs (F8) |

## Findings

### F1. 🟠 Flyway ignores the migration because of its file name (R1)
**Where**: `src/main/resources/db/migration/V002_create_email_verification_email_tokens.sql`
**Category**: Naming

**What's wrong**
There is only **one** underscore after `V002`, and the description says `email_verification_email_tokens`. The ticket asks for
`V002__create_email_verification_tokens.sql`.

**Why it matters (explained)**
Flyway reads the version and the description from the file name. Two underscores separate them. If the pattern doesn't fit, Flyway
doesn't stop. It writes one INFO line and goes on:

```
1 SQL migrations were detected but not run because they did not follow the filename convention.
Successfully applied 1 migration to schema "public", now at version v001
```
This also hides F2: your SQL errors never appear, because the file is never run. Here the entity makes the start fail afterwards. A
migration that only adds an index or a CHECK would be missing in production, and nobody would notice until it is needed.

**How to fix**
Rename the file with Shift+F6. This is safe, because no database has applied it yet. After the first start, the name is fixed.

**Learn more**
- `docs/patterns/database-migrations.md`, section 1
- Flyway setting `validateMigrationNaming`: turns this INFO line into an error

### F2. 🟠 The migration has four SQL errors (R1)
**Where**: `V002_create_email_verification_email_tokens.sql:2`, `:3`, `:8`
**Category**: Code quality

**What's wrong**
PostgreSQL stops at the first error. Fix one and the next appears:

| Line | Your code | Error | Correct |
|---|---|---|---|
| 2 | `NOT NULL gen_random_uuid()` | `syntax error at or near "gen_random_uuid"` | `NOT NULL DEFAULT gen_random_uuid()` |
| 3 | `user_id NOT NULL` | `syntax error at or near "NOT"` | `user_id UUID NOT NULL` |
| 8 | `FOREIGN KEY user_id` | `syntax error at or near "user_id"` | `FOREIGN KEY (user_id)` |
| 8 | `REFRENCES` | `syntax error at or near "REFRENCES"` | `REFERENCES` |

**Why it matters (explained)**
A migration runs at every deployment. If it fails, the new version doesn't start and the release stops. On PostgreSQL the damage is
small, because Flyway runs the file in one transaction and takes everything back. Oracle, which the Ledger uses, can't do that: each
`CREATE` is final, and somebody has to clean up by hand.

**How to fix**
Correct the four places. Then run the file on a throwaway database first. The last line takes everything back:
```sql
BEGIN;
-- users table and your migration here
\d email_verification_tokens
ROLLBACK;
```

**Learn more**
- PostgreSQL docs: `CREATE TABLE`, column and table constraints
- `docs/patterns/database-migrations.md`, section 3 (failed migrations)

### F3. 🟠 The table has no primary key and no unique hash (R1)
**Where**: `V002_create_email_verification_email_tokens.sql:2`, `:4`
**Category**: Banking correctness

**What's wrong**
`pk_email_verification_tokens` and `uq_email_verification_tokens_token_hash` are missing. `NOT NULL` with a default doesn't make a
column a primary key.

**Why it matters (explained)**
A *constraint* is a rule that the database enforces, whatever the code does. After fixing only F2, I inserted the same row twice, with
the same `id` and the same hash. PostgreSQL accepted both. The consequences:
- `findByTokenHash` returns an `Optional`. With two rows it throws an exception, and the customer gets a 500.
- `markUsed` changes 2 rows. T4 treats 1 as yes and 0 as no, so 2 is a case that nobody planned.
- There is no index on `token_hash`. Every click on a link reads the whole table, and this gets slower with every customer. A unique
  constraint creates the index for free.

Hibernate doesn't warn you: `ddl-auto: validate` compares tables, columns and types, not keys. **The service starts without both.**

**How to fix**
```sql
CONSTRAINT pk_email_verification_tokens PRIMARY KEY (id),
CONSTRAINT uq_email_verification_tokens_token_hash UNIQUE (token_hash),
```
You don't need another index on `token_hash`.

**Learn more**
- PostgreSQL docs: "Unique Constraints"
- `docs/security/jwt-design.md`, table `refresh_tokens`: the same rule, needed on Day 19

### F4. 🟠 An expired token can still be used (R7)
**Where**: `EmailVerificationTokenRepository.java:15`
**Category**: Security

**What's wrong**
```java
WHERE evt.tokenHash=:tokenHash AND evt.usedAt IS NULL
```
The condition on `expiresAt` is missing. I tested four tokens:

| Token | `markUsed` now | Expected |
|---|---|---|
| valid, first time | 1 | 1 |
| valid, second time | 0 | 0 |
| **expired one hour ago** | **1** | **0** |
| unknown | 0 | 0 |

**Why it matters (explained)**
In T4, `markUsed` decides **alone** who may continue. There is no second check that could catch this. A link from last year would
still activate the account.

A link stays in the mailbox, in backups and in forwarded mails. The 24 hours limit how long a found link is worth something. If somebody
gets into an old mailbox, they could confirm an address and activate an account under another person's name. "A token older than 24 hours is
rejected" is also a DONE WHEN item of the day.

Why not check the expiry in Java first? Then time passes between checking and changing. One `UPDATE` with all conditions does both in one
step (*atomic*).

**How to fix**
```java
@Query("""
        UPDATE EmailVerificationToken t SET t.usedAt = :now
        WHERE t.tokenHash = :tokenHash AND t.usedAt IS NULL AND t.expiresAt > :now
        """)
```
Use `>`, not `>=`: at `expires_at` exactly, the token is already worthless. With this version, all four tokens give the expected result.

**Learn more**
- "Check-then-act" race conditions; OWASP Forgot Password Cheat Sheet

### F5. 🟠 The entity doesn't match the table, so the service doesn't start (R4, R8)
**Where**: `EmailVerificationToken.java:11`, `:19`
**Category**: Code quality

**What's wrong**
With a correct migration, two errors remain:

| Line | Your code | Error at start | Correct |
|---|---|---|---|
| 11 | `@Table(schema = "email_verification_tokens")` | `missing table [email_verification_tokens.email_verification_token]` | `@Table(name = "email_verification_tokens")` |
| 19 | `String tokenHash` | `found [bpchar], but expecting [varchar(255)]` | add `@JdbcTypeCode(SqlTypes.CHAR)` |

**Why it matters (explained)**
- A *schema* is a folder for tables in the database. In PostgreSQL the default is `public`. You named the folder, not the table.
  Hibernate then made the table name from the class name: `email_verification_token`, without the s.
- For a `String`, Hibernate expects `varchar`. PostgreSQL calls `CHAR` internally `bpchar` (*blank-padded char*). The annotation tells
  Hibernate that the column really is `CHAR`. This was the hint in the ticket.

That the service doesn't start is good: `validate` finds the mistake on your machine and not in production.

**How to fix**
Change both lines. The imports are `org.hibernate.annotations.JdbcTypeCode` and `org.hibernate.type.SqlTypes`.

**Learn more**
- Hibernate User Guide: "Basic types", `@JdbcTypeCode`

### F6. 🟠 The entity links to `User`, and no token can be saved (R4, Names)
**Where**: `EmailVerificationToken.java:16-18`, `:30-33`, `:39-41`
**Category**: Architecture

**What's wrong**
- The ticket asks for a plain `UUID userId`. You have `@ManyToOne User user`.
- The constructor has no `expiresAt`, and there is no setter (which is right). So the field always stays empty. Saving fails:
  `null value in column "expires_at" ... violates not-null constraint`.

**Why it matters (explained)**
A constructor should ask for everything without which the object makes no sense. Then nobody can create a token that never expires.
Here the `NOT NULL` in the table catches the mistake, but only at runtime: with this constructor, T3 couldn't save a single token.

`@ManyToOne` isn't wrong in general, but here it brings only disadvantages:
- To create a token, you need a complete `User` object instead of only its ID.
- `LAZY` means that Hibernate loads the user only when you use it. Outside a transaction, that gives a `LazyInitializationException`.
- The packages `verification` and `user` are tied together more than needed.

The database still protects the link: the foreign key stays.

**How to fix**
```java
private UUID userId;

public EmailVerificationToken(UUID userId, String tokenHash, Instant expiresAt) {
```
Replace `getUser()` with `getUserId()`, and delete the import of `User`. Spring turns `userId` into `user_id` by itself.

**Learn more**
- "Reference other aggregates by identity" (Domain-Driven Design); Hibernate: lazy loading

### F7. 🟡 No comment in the migration, and Git has an old version ready (R1)
**Where**: `V002_create_email_verification_email_tokens.sql:1`; Git staging area; formatting in all three files
**Category**: Docs & collaboration

**What's wrong**
- The migration doesn't start with a comment that says what it does and names `KAN-33`.
- `git status` shows `AM` for all three files. The *staged* version is older than your files: the SQL is empty, the repository is an
  empty class, and the entity is still called `VerificationToken`.
- Spaces are uneven: `NOT NULL ,`, `id  UUID`, `tokenHash,@Param`, `evt.tokenHash=:tokenHash`. In the entity, blank lines between the
  fields are missing.

**Why it matters (explained)**
`git commit` takes the staged version, not the one in your editor. That commit wouldn't compile, because a public class
must have the same name as its file. In a team, this breaks the build for everybody.

The comment helps the person who finds this table in two years. The ticket key leads them to the reason.

**How to fix**
- First line: `-- Creates email_verification_tokens: one row per issued verification link (KAN-33).` It must not suggest that the token
  itself is stored.
- Format with Ctrl+Alt+L in IntelliJ.
- After all fixes, run `git add` again, and check with `git diff --cached` what will be committed.

**Learn more**
- Pro Git, chapter 2.2: "Staging Modified Files"

### F8. 🟡 Advanced (KAN-306): The test docs read a token that isn't stored
**Where**: `docs/testing/testing-strategy.md:768`
**Category**: Architecture (system) / Docs

**What's wrong**
The example runs `SELECT token FROM email_verification_tokens`. This column doesn't exist, on purpose. Not your mistake.

**Why it matters (explained)**
A hash can't be turned back into the token, so the example can never work. The danger is the wrong repair: somebody adds a `token` column
"for the tests", and then everybody who can read a backup holds working links.

**How to fix**
In tests, replace `EmailSender` with a fake that remembers the token. For expired tokens, insert a row with a known hash. Until
then, **don't copy that example**.

**Learn more**
- Test doubles: fake, stub, mock

## Architecture review (whole application)
T1 fits the design. IAM keeps the tokens in its own database, Flyway owns the schema, and only hashes are stored, like the refresh tokens
in `jwt-design.md`. No money and no other service is involved. The different table in the IAM overview (`verification_tokens` with `type`) is
covered by T6. The missing `user.verified` event, deleting old tokens and sending a new link are in KAN-305. Registration with another
person's email is KAN-288.

| Issue | Files to change | Ticket | Priority |
|---|---|---|---|
| Example reads a token from the database | `docs/testing/testing-strategy.md` | KAN-306 | Advanced, before the end-to-end tests are built |

## Missing tests
T1 asks for no automated tests. T5 checks `markUsed` through the endpoint, and tests with a real database are in KAN-305. No new ticket.

## Structure & naming
The package `com.banking.iam.verification` and both class names are right.

| Where | Now | Better | Rule / why |
|---|---|---|---|
| `db/migration/` | `V002__create_email_verification_tokens.sql` | `V002__create_email_verification_tokens.sql` | Two underscores, name from the ticket (F1) |
| `EmailVerificationToken.java:18` | `user` | `userId` | Holds only the ID (F6) |

## What you have to correct
1. **F1**: rename the file to `V002__create_email_verification_tokens.sql`.
2. **F2**: fix the four SQL errors in lines 2, 3 and 8.
3. **F3**: add `pk_email_verification_tokens` and `uq_email_verification_tokens_token_hash`.
4. **F4**: add `expiresAt > :now` to `markUsed`.
5. **F5**: `@Table(name = ...)`, and `@JdbcTypeCode(SqlTypes.CHAR)` on `tokenHash`.
6. **F6**: `UUID userId` instead of `User user`, and `expiresAt` in the constructor.
7. **F7**: comment at the top of the migration, format the files, `git add` again.

Fix F1 to F3 **before** the first start. After that, V002 is applied and must not change any more.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-306 | F8 | Test example reads the token from the database |

## What you did well
- **One `UPDATE` with a condition** (`EmailVerificationTokenRepository.java:14-16`): `usedAt IS NULL` is in the same statement, and
  the method returns the row count. If two requests come at once, only one gets 1. This is the hardest idea of the day.
- **Only the hash is stored** (migration, line 4): a stolen backup contains no working links.
- **No setters** (`EmailVerificationToken.java`): nobody can make a used token new again by mistake.
- **`TIMESTAMPTZ` and `Instant`** for all times: a clear moment, whatever the time zone of the server.
- **No `ON DELETE CASCADE`** (migration, line 8): deleting a user can't silently delete the history.
- **You didn't touch V001**, which is already applied.

## Requirements checklist
- [ ] **R1** Table exactly as described, all constraint names, comment — F1, F2, F3, F7
- [x] **R2** No column for the token itself — only `token_hash`
- [x] **R3** V001 unchanged — no difference in Git, and V001 is applied successfully
- [ ] **R4** All six columns, `user_id` as a plain `UUID` — F5, F6
- [x] **R5** `GenerationType.UUID` and `@CreationTimestamp` — `EmailVerificationToken.java:14`, `:22`
- [x] **R6** Getters, no setters — `EmailVerificationToken.java:35-57`
- [ ] **R7** `markUsed` checks hash, unused and expiry — the expiry is missing, F4
- [ ] **R8** Service starts with `validate` — F1, F2, F5

**Verify**
- [ ] Health is `UP` — your version doesn't start. With all fixes it does
- [ ] `\d email_verification_tokens` — the table doesn't exist yet
- [ ] `flyway_schema_history` has 001 and 002 — only 001

**Parent DONE WHEN**: none belongs to T1 alone. "Works once" and "older than 24 hours" (T5) need F4.

## Production-readiness gaps
Deleting old tokens, metrics and tests with a real database (all KAN-305).

## Learning plan from this review
1. **Constraints in PostgreSQL** (F2, F3): the last protection when the code is wrong. Resource: PostgreSQL docs, chapter "Constraints".
2. **Atomic conditional updates** (F4): you need the same idea for balances and refresh tokens. Resource: PostgreSQL docs, "Transaction Isolation".
3. **How Hibernate finds tables and columns** (F5). Resource: Hibernate User Guide, "Naming strategies".
4. **Git staging area** (F7). Resource: Pro Git, chapter 2.2.

## Questions to reflect on
1. The service starts without a primary key, but not with a wrong column type. What does `validate` check, and what doesn't it?
2. Two requests with the same valid token arrive in the same millisecond. What does PostgreSQL do with the second `UPDATE`?
3. Why is the expiry checked against a `now` from Java and not against `now()` in the database? What happens if the clocks differ?
4. The token is random and has 256 bits. Why does the hash still need a unique constraint?
