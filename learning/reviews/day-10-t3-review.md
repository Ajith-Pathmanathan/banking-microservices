# Code Review: Day 10 / T3 (KAN-218): write the IAM users migration
**Date**: 2026-12-08 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 2

**Scope**: `services/iam-service/src/main/resources/db/migration/V001__create_users.sql` and `services/iam-service/pom.xml` (both untracked; no `KAN-218` commits yet).
**How it was checked**: the file was applied to a throwaway `postgres:15-alpine` container (same tag as `compose.yml`), as-is and then with each error corrected in a copy, followed by 10 probe INSERTs. The container was removed. Your dev `iam_db` was only read: no `users` table and no `flyway_schema_history` yet. Your files were not changed.

## Summary
**Verdict**: 🟡 Ready after fixes
**Requirements**: 6/9 met · Verify: 1/3 met · **Findings**: fix now 🔴 0 · 🟠 2 · 🟡 0 · 🔵 0 · advanced 🟡 2 (+ missing-tests ticket)

The table design is good: every column the plan asks for is there, every time column is `TIMESTAMPTZ`, the CHECK lists are right, and all names follow the `uq_/ck_/idx_users_*` style. With two lines corrected, the Verify step's key test passes: `A@x.com` then `a@x.com` fails with `23505` on `uq_users_email`. But **as written, the migration does not apply** (two errors, F1), and **`pom.xml` is an empty file**, so `mvn flyway:migrate` can't run at all (F2). The main lesson is the same one Day 8 taught: **run the migration before you call it done.** One `mvn flyway:migrate` would have shown both problems in seconds.

## Earlier findings
None: this is the first review of Day 10 / T3.

## Probe results
Run on the scratch DB after correcting F1 in a copy of the file.

| # | Probe | Expected | Result |
|---|---|---|---|
| — | File as written | applies | ❌ `syntax error at or near "("` at `:21` |
| — | `:21` fixed, `:2` kept | applies | ❌ `function gen_randon_uuid() does not exist` |
| — | Both fixed | applies | ✅ |
| P1 | Insert `A@x.com` with only required columns | defaults applied | ✅ `pending_verification · none · version 0` |
| P2 | Insert `a@x.com` | `23505` | ✅ `23505 duplicate key … "uq_users_email"` |
| P3 | `status = 'ACTIVE'` | rejected | ✅ `ck_users_status` |
| P4 | `kyc_level = 'gold'` | rejected | ✅ `ck_users_kyc_level` |
| P5 | `failed_login_attempts = -1` | rejected | ✅ `ck_users_failed_login_attempts` |
| P6 | Empty strings for email, hash, names, phone | rejected (ideally) | ⚠️ accepted → F3 (advanced) |
| P7 | `date_of_birth = 2999-01-01` | rejected (ideally) | ⚠️ accepted → F3 (advanced) |
| P8 | Same phone on two users | design choice | accepted (index is non-unique) |
| P9 | Soft-delete `A@x.com`, register `a@X.com` | design choice | rejected `23505` (see Questions) |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 4 | Case-insensitive email, lifecycle and KYC CHECKs, optimistic-lock `version`, soft delete |
| Architecture & patterns | 4 | Database-per-service respected; no FKs out of `iam_db`; no `ON DELETE CASCADE` copied |
| Code quality | 2 | Doesn't apply (F1); `NOT NULL ,` spacing, no final newline |
| Naming & structure | 5 | `V001__create_users.sql`, `uq_/ck_/idx_users_*` exactly as asked |
| Tests | 2 | None (not asked today) → KAN-223 |
| Security | 3 | Lockout fields present; PII plaintext, no classification → KAN-224 |
| Infrastructure | 1 | `pom.xml` empty (F2) |
| Observability & ops | n/a | Schema only |
| Documentation & collaboration | 3 | Nothing committed yet; no comments on the less obvious rules |
| System architecture | 3 | PII handling not designed anywhere yet (F4) |

## Findings
Severity: 🔴 Critical (money loss, data corruption, security breach, compliance breach) ·
🟠 Major (production incident likely, rule/ADR violation, missing tests on money paths) ·
🟡 Minor (maintainability, naming, docs) · 🔵 Suggestion (polish, alternatives).

### F1. 🟠 The migration does not apply: two errors
**Where**: `services/iam-service/src/main/resources/db/migration/V001__create_users.sql:21` and `:2`
**Category**: Code quality

**What's wrong**
1. `:21` `CONSTRAINT uq_users_email UNIQUE (lower(email)),`: a table constraint `UNIQUE (…)` accepts **column names only**, never an expression. PostgreSQL stops parsing: `syntax error at or near "("`.
2. `:2` `DEFAULT gen_randon_uuid()`: typo (`randon` → `random`). Hidden behind error 1, it fails next with `function gen_randon_uuid() does not exist`.

**Why it matters (explained)**
A **unique constraint** and a **unique index** are related but not the same thing. A constraint is a rule in the SQL standard and works on plain columns. Behind the scenes PostgreSQL enforces it with a unique index. An **expression index** (`lower(email)`) is a PostgreSQL feature that exists only as an index, so you must write it as `CREATE UNIQUE INDEX`. It enforces uniqueness just as strictly: probe P2 got `23505` from it.

PostgreSQL reports only the *first* error of a statement, so errors hide behind each other. That's why you run the file, fix, and run again until it applies.

Failure scenario: you commit this, a teammate or CI runs `mvn flyway:migrate` on a fresh database, and IAM has no `users` table. Every service that depends on login stops on the first deploy. On PostgreSQL the failed migration rolls back completely (transactional DDL), so the fix is easy. On Oracle it would leave a half-applied file and a failed history row.

**How to fix**
```sql
-- :2
id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
-- delete line :21 entirely (the remaining constraint lines keep valid commas),
-- then add after the CREATE TABLE:
CREATE UNIQUE INDEX uq_users_email ON users (lower(email));
```
While you're editing, and *before* the first apply (once Flyway has applied a file, even a whitespace edit changes its checksum and breaks every later `migrate`), optionally:
- align columns like `V001__create_accounts.sql` and remove the space in `NOT NULL ,` (`:3`, `:5–8`, `:10`) and the double space at `:23`;
- end the file with a newline;
- add a one-line comment above `uq_users_email`: *"case-insensitive: A@x.com and a@x.com are the same user"*. Future readers then don't "simplify" it into `UNIQUE (email)`.

**Learn more**
- PostgreSQL docs: *Unique Indexes* and *Indexes on Expressions* (11.6, 11.7)
- Flyway checksum rule: Day 10 Part 1 "Checksum"; `learning/reviews/day-08-t1-review.md` F1 (the same "polish before the first migrate" lesson)

### F2. 🟠 `pom.xml` is empty, so nothing can be applied with Maven
**Where**: `services/iam-service/pom.xml` (0 bytes)
**Category**: Infra

**What's wrong**
The file exists but has no content. `mvn flyway:info` gives `The build could not read 1 project`. The requirements "`pom.xml` as in T1 (`artifactId iam-service`)" and "Apply with `mvn flyway:migrate` as `iam_user`" and both Verify steps that depend on it are not met.

**Why it matters (explained)**
Today's goal (KAN-26) is that **every service's schema runs through Flyway from the build**, reproducibly, without anyone typing SQL by hand. A migration file that only works when someone pipes it into psql is not part of that process: CI can't run it, and nobody can tell from `flyway_schema_history` what version `iam_db` is on.

**How to fix**
Copy `services/account-service/pom.xml` (T1, already verified) and change only `<artifactId>account-service</artifactId>` → `iam-service`. Same Flyway 13.13.0 plugin, `flyway-database-postgresql`, PostgreSQL driver 42.7.15, `filesystem:` location, `cleanDisabled`. Then, from `services/iam-service`:
```bash
set -a; source ../../infrastructure/docker/.env; set +a
export FLYWAY_URL=jdbc:postgresql://127.0.0.1:5433/iam_db FLYWAY_USER=iam_user FLYWAY_PASSWORD="$IAM_DB_PASSWORD"
mvn flyway:migrate && mvn flyway:info          # V001 Success
```
Optional but good: put the two Flyway versions into a shared parent pom later, so three services can't drift apart (out of scope today).

**Learn more**
- Flyway Maven plugin docs (linked in KAN-26)
- Maven: *Introduction to the POM*, inheritance vs aggregation (useful when you add a parent pom)

### F3. 🟡 Advanced (KAN-222): blank strings and impossible dates are accepted
**Where**: `V001__create_users.sql:3–10`
**Category**: Banking correctness

**What's wrong**
`NOT NULL` rejects NULL, but `''` is not NULL. P6 inserted a user with an empty email, empty password hash, empty names and empty phone; P7 a date of birth in 2999. Both were accepted.

**Why it matters (explained)**
Bean Validation in the app is the first line of defence; the database is the **last** one, and it's the only one that also protects you from backfills, scripts and manual support fixes. An empty `password_hash` is a user who can never log in, or, with a buggy comparator, logs in with anything. A future date of birth breaks the KYC minimum-age check that a bank must enforce.

**How to fix**
In a later migration (V002, never by editing V001 once applied): `CHECK (btrim(email) <> '')`, names likewise, E.164 format for the phone, a bcrypt-format CHECK for the hash if you want it, and a lower bound on `date_of_birth`. "Not in the future" and "minimum age" stay in the app: a CHECK can't use `now()`, because CHECK expressions must give the same answer every time. Full SQL in KAN-222.

**Learn more**
- PostgreSQL CHECK constraints (why they must be immutable)
- OWASP Password Storage Cheat Sheet; E.164 number format
- Same pattern for Account: KAN-213

## Architecture review (whole application)
The IAM schema fits the system well. It lives in its own `iam_db`, owned by `iam_user` (init script `01-create-databases.sh:20–23`, `CONNECT` revoked from `public`). It has no foreign keys to other services' data, and `accounts.user_id` references it only by value. That's correct database-per-service design. The doc's `ON DELETE CASCADE` and `TIMESTAMP` were not copied, as the hint asked.

### F4. 🟡 Advanced (KAN-224): PII in `users` has no classification or protection plan
**Where**: `V001__create_users.sql:5–16`; `docs/security/security-overview.md` (field-encryption section lists only `users.ssn_encrypted` and `accounts.account_number_encrypted`)
**Category**: Architecture (system)

**What's wrong**
`users` now holds the most sensitive personal data in the platform: full name, date of birth, phone number, email and last login IP, all in plaintext. The security doc plans encryption for an SSN column that doesn't exist, and nothing for these columns. There is no data classification, no retention or anonymisation rule, and no log-masking rule.

**Why it matters (explained)**
**PII** (personally identifiable information) is data that identifies a person. Name + date of birth + phone is exactly the set criminals use for identity theft, and to pass a bank's phone-support security questions. A leaked backup or an over-broad read replica exposes every customer. GDPR asks for data minimisation, protection suited to the risk, and deletion when the purpose ends. Soft delete alone keeps the data forever. Real banks classify each column, encrypt the "restricted" ones in the application (envelope encryption, keys in Vault/KMS), use an HMAC "blind index" where they still need to search, and anonymise closed customers after the AML retention period ends.

**How to fix**
An ADR, "PII classification and protection in IAM", before IAM goes live. The outline (Context / Decision / Consequences) and the alternatives (pgcrypto, disk-only TDE) are in KAN-224. Not today: this is a design decision for the IAM days.

**Learn more**
- GDPR Art. 5, 17, 32; OWASP Cryptographic Storage Cheat Sheet
- Envelope encryption (Vault Transit), blind indexing

| Issue | Files / docs / ADRs to change | Ticket | Priority |
|---|---|---|---|
| PII classification & protection | new ADR; `docs/security/security-overview.md`; `docs/services/iam/overview.md`; a later IAM migration | KAN-224 | advanced: before IAM goes live |

## Missing tests
Not asked for today; tracked in **KAN-223** (same pattern as KAN-214 for Account and KAN-212 for Ledger).

| Test class | Test case | Scenario | Why |
|---|---|---|---|
| `IamMigrationIT` | `migrate_whenEmptyDatabase_thenV001Success` | Flyway migrate on Testcontainers `postgres:15-alpine` | DONE WHEN: applies on an empty DB |
| `IamMigrationIT` | `migrate_whenRunTwice_thenNoOp` | second migrate | DONE WHEN: no-op |
| `UsersConstraintsIT` | `insert_whenEmailDiffersOnlyByCase_then23505` | `A@x.com` then `a@x.com` | case-insensitive uniqueness |
| `UsersConstraintsIT` | `insert_whenStatusUnknown_thenCheckViolation` | `'ACTIVE'` | `ck_users_status` |
| `UsersConstraintsIT` | `insert_whenKycLevelUnknown_thenCheckViolation` | `'gold'` | `ck_users_kyc_level` |
| `UsersConstraintsIT` | `insert_whenFailedAttemptsNegative_thenCheckViolation` | `-1` | `ck_users_failed_login_attempts` |
| `UsersConstraintsIT` | `insert_whenDefaultsOmitted_thenDefaultsApplied` | required columns only | defaults, `version = 0` |
| `UsersConstraintsIT` | `insert_whenEmailOfSoftDeletedUser_then23505` | re-register a soft-deleted email | documents the re-registration rule |

## What you have to correct
1. **F1**: `:2` `gen_randon_uuid` → `gen_random_uuid`; replace the `:21` table constraint with `CREATE UNIQUE INDEX uq_users_email ON users (lower(email));` after the `CREATE TABLE`. Tidy spacing, add the final newline and the one-line comment **before** the first apply.
2. **F2**: fill `services/iam-service/pom.xml`: copy T1's pom, `artifactId` → `iam-service`.
3. Run the Verify: `mvn flyway:migrate` + `mvn flyway:info` (V001 `Success`) as `iam_user`; in psql as `iam_user`: `\d users`, then insert `A@x.com` and `a@x.com` and see `23505`.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-222 | F3 | Non-blank and format CHECKs on IAM users |
| KAN-223 | Missing tests | IAM users migration tests with Testcontainers PostgreSQL |
| KAN-224 | F4 | PII classification and protection for IAM users |

## What you did well
- **Case-insensitive email uniqueness** (`:21`, once in index form). You followed the hint instead of `UNIQUE (email)`. That stops `A@x.com` and `a@x.com` from being two customers, a real source of duplicate-KYC and account-takeover bugs.
- **Every time column is `TIMESTAMPTZ`** (`:14–15`, `:18–20`). The doc's `TIMESTAMP` would store login and lockout times without a zone; you avoided that. In a bank, a lockout that ends an hour early or late is a support ticket.
- **CHECK lists match the documented lifecycle** (`:22–23`), and you added `failed_login_attempts >= 0` (`:24`) without being asked. A negative counter would quietly give an attacker extra password guesses.
- **Optimistic locking and soft delete are in from V001** (`:17`, `:20`), and `ON DELETE CASCADE` was not copied. Adding `version` or `deleted_at` to a live table later is exactly the kind of change that needs expand/contract.
- **Naming is exactly the project's** (`uq_users_email`, `ck_users_*`, `idx_users_phone_number`; file `V001__create_users.sql`). Consistent names make constraint errors readable in logs and alerts.
- **Scope discipline**: only `users`, as asked. `password_history` and `refresh_tokens` wait for the IAM days.

## Requirements checklist (KAN-218)
- [ ] `users` table with UUID id via `gen_random_uuid()`: typo `gen_randon_uuid` (`:2`) → F1
- [x] `email` unique: case-insensitive, P2 `23505` (once written as an index, F1)
- [x] `password_hash`, names (`:5–7`)
- [x] `status` and `kyc_level` with CHECK lists (`:11–12`, `:22–23`); P3, P4 rejected
- [x] `failed_login_attempts NOT NULL DEFAULT 0` (`:13`), plus `>= 0`
- [x] Every time column `TIMESTAMPTZ`; `version BIGINT NOT NULL DEFAULT 0`; `deleted_at`; `created_at`/`updated_at NOT NULL DEFAULT now()` (`:14–20`)
- [x] Constraint and index names in the `uq_/ck_/idx_users_*` style
- [ ] `pom.xml` as in T1, `artifactId iam-service`, applied with `mvn flyway:migrate` as `iam_user`: file empty → F2
- [x] Only `users` today

Note: `phone_number` and `date_of_birth` are `NOT NULL` here but nullable in the doc. That's a reasonable choice for a bank (KYC needs both before an account opens), but it means sign-up must collect them up front. Write that down when the IAM API is designed.

**Verify**
- [ ] `mvn flyway:info` → V001 `Success`: can't run (F2), and the file doesn't apply (F1)
- [ ] `\d users` as `iam_user` shows the constraints: not applied yet (scratch DB shows them, see probes)
- [x] `A@x.com` then `a@x.com` fails with `23505`: proven on the scratch DB after F1 (P2)

**Parent DONE WHEN (KAN-26) item owned by T1–T4**
- [ ] `mvn flyway:migrate` applies every migration in order on an empty database (PostgreSQL account **and IAM**, Oracle ledger): IAM part not met (F1, F2)

## Production-readiness gaps
- Migration tests in CI against a real PostgreSQL (KAN-223, and Deferred list in KAN-221).
- PII classification, encryption and retention (KAN-224).
- A separate migration user vs runtime user for `iam_db` (Deferred list): today `iam_user` owns the schema *and* will run the app, so an SQL-injection bug in IAM could `DROP TABLE users`.
- `updated_at` is only set on INSERT; something (app or trigger) must keep it current on UPDATE.

## Learning plan from this review
1. **Constraints vs indexes in PostgreSQL**: why expression uniqueness needs an index. Resource: PostgreSQL docs 11.6 and 11.7.
2. **The "run it before you call it done" loop**: migrate → read the first error → fix → repeat. Resource: Day 10 Pitfalls in KAN-26.
3. **Maven POM basics and parent poms**: you now have three nearly identical poms. Resource: Maven *Introduction to the POM*.
4. **PII and GDPR for engineers**: classification, minimisation, retention. Resource: OWASP Cryptographic Storage Cheat Sheet.

## Questions to reflect on
1. A customer closes their account (soft delete), and two years later wants to come back with the same email. P9 shows the unique index blocks that. Is that what the bank wants? What would change with `CREATE UNIQUE INDEX … ON users (lower(email)) WHERE deleted_at IS NULL`, and what new risks would it bring for AML and audit?
2. Why can't `CHECK (date_of_birth < current_date)` be a database constraint, and where should the minimum-age rule live?
3. If two password-reset requests for the same user arrive in the same millisecond, which column in this table lets the app detect that one of them overwrote the other?
4. Why does this migration roll back cleanly on PostgreSQL when it fails, and what would the same failure leave behind on Oracle?
