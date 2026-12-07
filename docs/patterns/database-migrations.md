# Database Migrations

How every service changes its schema: Flyway, plain SQL, forward-only, zero downtime.
Decision record: ADR-009 in `DECISION.md`. Written on Day 10 (KAN-220).

---

## 1. Conventions

### Files and naming

- Location: `services/<service>/src/main/resources/db/migration/`. The Flyway Maven plugin reads it with `filesystem:src/main/resources/db/migration`.
- Name: `V<version>__<description>.sql`: capital `V`, **three-digit** version (`V001`, `V002`, …), **two** underscores, a lower-case description in snake_case that says what changes (`V005__add_accounts_status_note.sql`).
- Versions are per service and only go up. Never reuse or renumber a version.
- **One change per file**: one table, one column change, one index, or one grant set. Small files are easy to review and, on Oracle, easy to recover (section 3.2).
- Start the file with a short comment: what it does, the ticket, and anything a reader must not "simplify" (for example, why an index uses `lower(email)`).

### Content

- **Plain SQL only.** No Java migrations, no YAML/XML changelogs. You write the dialect yourself: PostgreSQL for Account, IAM and the others, Oracle for Ledger.
- Name every constraint and index: `pk_`, `uq_`, `fk_`, `ck_`, `idx_` + table + column(s), e.g. `uq_users_email`, `ck_accounts_status`.
- Time columns are `TIMESTAMPTZ` (PostgreSQL) or `TIMESTAMP WITH TIME ZONE` (Oracle). Money is `DECIMAL(19,4)` / `NUMBER(19,4)`.
- Financial records get `version` (optimistic locking) and `deleted_at` (soft delete). No `ON DELETE CASCADE` on them.
- On PostgreSQL, start any migration that alters an existing, busy table with `SET lock_timeout = '5s';`. It then fails fast instead of queueing behind a long transaction and blocking every query behind it.

### Rules

- **Never edit an applied migration.** Flyway stores a checksum of each applied file. Any change, even whitespace, makes `validate` and `migrate` fail on every database that already ran it. Write a new migration instead.
  Polish a file (layout, comments, final newline) **before** its first apply anywhere.
- **The schema owner runs migrations**, never a superuser and never the app's runtime user:

  | Service | Database / schema | Migrates as | Never as |
  |---|---|---|---|
  | Account | `accounts_db` | `accounts_user` | `postgres` |
  | IAM | `iam_db` | `iam_user` | `postgres` |
  | Ledger | Oracle `FREEPDB1`, schema `LEDGER` | `LEDGER` | `SYSTEM`, `LEDGER_APP` |

  Objects created by the wrong user are owned by that user, and the app then can't use or change them.
- **Hibernate only validates.** `hibernate.hbm2ddl.auto=validate` (Account, native Hibernate) or `spring.jpa.hibernate.ddl-auto=validate` (Spring Data JPA services). Ledger has no ORM. Hibernate never creates or alters a table.
- **`cleanDisabled=true`** in every pom. `flyway clean` drops every object in the schema and must be impossible to run by accident.
- **No credentials in the pom.** The plugin reads `FLYWAY_URL`, `FLYWAY_USER` and `FLYWAY_PASSWORD` from the environment (loaded from `infrastructure/docker/.env`).
- **Every change must work with the app version that is already running.** Breaking changes (rename, drop, type change, `NOT NULL` without a default) go through expand/contract (section 2).

### Commands

From the service folder, with the three `FLYWAY_*` variables exported:

```bash
mvn flyway:info       # what is applied, pending or failed
mvn flyway:validate   # applied files still match their checksums
mvn flyway:migrate    # apply pending migrations; a second run is a no-op
mvn flyway:repair     # only after a failed migration on Oracle (section 3.2)
```

---

## 2. Expand / contract: renaming `accounts.status_reason` → `status_note`

### Why not just rename?

`ALTER TABLE accounts RENAME COLUMN status_reason TO status_note` takes a second. But during a rolling deploy, old and new app instances run side by side. The moment the rename commits, every old instance fails on `status_reason`, and the new ones would have failed before it. Account changes fail and customers see errors. With Hibernate `validate`, any instance that restarts at the wrong moment won't even start.

Expand/contract splits the change into steps where **every running app version always finds the columns it uses**. Each release below is deployed and fully rolled out before the next one starts.

Starting point: `accounts.status_reason VARCHAR(200)`, nullable (`V001__create_accounts.sql`). The app is **v1.0**: it reads and writes `status_reason`.

### Release 1: expand (add the new column)

**Migration** `V005__add_accounts_status_note.sql`

```sql
-- Expand step of the status_reason -> status_note rename (docs/patterns/database-migrations.md).
SET lock_timeout = '5s';
ALTER TABLE accounts ADD COLUMN status_note VARCHAR(200);
```

A nullable column with no default only changes the catalog in PostgreSQL (no table rewrite), so it's instant even on a big table. Same type and length as the old column, so every old value fits.

**App v1.1**: writes **both** `status_reason` and `status_note` with the same value. Reads `status_reason` (the only column that's complete).
In the entity, map both columns (`statusReason`, `statusNote`) and set both in the one method that changes the reason.

Deploy order: migration first, then app. v1.0 ignores the new column, so it keeps working.

### Release 2: backfill (copy old rows)

Rows written before v1.1 still have `status_note = NULL`. Start the backfill **only after v1.1 is on every instance**, so no new row can appear without `status_note`.

Don't run it as one `UPDATE` over the whole table: on millions of rows that is one huge transaction that holds row locks for minutes, bloats the table and floods replication. Run it in batches, each in its own short transaction, as a one-off operational script (`infrastructure/scripts/backfills/backfill_accounts_status_note.sql`, reviewed like a migration). Not as a Flyway migration: Flyway runs a PostgreSQL migration in one transaction, which is exactly what we're avoiding.

```sql
-- Run repeatedly (e.g. psql in a loop) until it reports UPDATE 0.
SET lock_timeout = '2s';
UPDATE accounts
SET    status_note = status_reason
WHERE  id IN (SELECT id
              FROM   accounts
              WHERE  status_note IS NULL
                AND  status_reason IS NOT NULL
              ORDER  BY id
              LIMIT  5000
              FOR UPDATE SKIP LOCKED);
```

```bash
# One batch per psql call (= one short transaction), until a batch updates 0 rows.
# psql prints "SET" and then "UPDATE <n>"; keep only the UPDATE count.
SQL_FILE=infrastructure/scripts/backfills/backfill_accounts_status_note.sql
while :; do
  n=$(psql "$URL" -v ON_ERROR_STOP=1 -f "$SQL_FILE" | sed -n 's/^UPDATE //p') || exit 1
  echo "updated ${n:-?}"
  [ "$n" = 0 ] && break
  sleep 0.5
done
```

Notes:
- `SKIP LOCKED` skips rows the app is updating right now. The next batch picks them up, and by then v1.1 has already written both columns.
- Don't change `version` in the backfill. It copies a value that's already in the row; bumping `version` would make every in-flight app update fail with an optimistic-lock error for no reason.
- `updated_at` stays as is: this isn't a business change.
- The V003 status trigger fires on each row, but `status` doesn't change, so it returns at once.
- Resumable: if it stops halfway, run it again. It only touches rows still `NULL`.

**Check before moving on** (must return 0):

```sql
SELECT count(*) FROM accounts WHERE status_note IS DISTINCT FROM status_reason;
```

**App**: still v1.1, no change.

### Release 3: switch reads

**Migration**: none.

**App v1.2**: reads `status_note`. Still writes **both** columns.

Writing both keeps rollback safe: if v1.2 has a bug, you redeploy v1.1 and it still finds a complete `status_reason`.

### Release 4: stop writing the old column

**Migration**: none.

**App v1.3**: reads and writes only `status_note`. Remove `statusReason` from the entity. Hibernate `validate` only checks that mapped columns exist, so an unmapped `status_reason` in the table is fine.

From now on `status_reason` goes stale. Rolling back to v1.2 is still safe (it reads `status_note`). Rolling back to v1.1 is **not** safe (it reads the stale `status_reason`), so v1.1 must be retired from the rollback plan.

### Release 5: contract (drop the old column)

Wait at least one full release cycle after v1.3, and make sure no other reader still uses `status_reason`: reports, the audit/CDC pipeline, ad-hoc SQL, the data warehouse.

**Migration** `V006__drop_accounts_status_reason.sql`

```sql
-- Contract step of the status_reason -> status_note rename. Point of no return.
SET lock_timeout = '5s';
ALTER TABLE accounts DROP COLUMN status_reason;
```

**App v1.4** (or v1.3 unchanged): reads and writes `status_note`.

This is the **only destructive step**, so it ships last. After it, the data in `status_reason` exists only in backups.

### Summary

| Release | Migration | App reads | App writes | Safe rollback to |
|---|---|---|---|---|
| 1 expand | `V005__add_accounts_status_note.sql` | `status_reason` | both | v1.0 |
| 2 backfill | batched script (not Flyway) | `status_reason` | both | v1.0 |
| 3 switch reads | — | `status_note` | both | v1.1 |
| 4 stop old writes | — | `status_note` | `status_note` | v1.2 |
| 5 contract | `V006__drop_accounts_status_reason.sql` | `status_note` | `status_note` | v1.3 (schema can't go back) |

### Alternative: keep the columns in sync with a trigger

If the app can't write both columns (another system writes the table, or you can't change v1.0), add a trigger in Release 1 that copies whichever column was set into the other one on every `INSERT`/`UPDATE`. Then the app switches columns without dual writes, and the trigger is dropped in Release 5 together with the old column.

The cost: hidden logic in the database, extra work on every write, and a trigger that's easy to forget to remove. Prefer dual writes in the app; use the trigger only when you must.

### On Oracle (Ledger)

The same five releases apply. Differences:
- Each DDL statement commits on its own, so keep each Oracle migration to **one** DDL statement.
- `ADD` of a nullable column with no default is metadata-only in Oracle too.
- For the contract step on a large table, `ALTER TABLE … SET UNUSED (old_col)` is instant. `ALTER TABLE … DROP UNUSED COLUMNS` reclaims the space later, in a quiet window.
- The Ledger's journal tables are append-only; a rename there means changing the posting code, so plan it with the Ledger owner.

---

## 3. Rollback strategy: forward-only

**We never run "down" scripts in any environment.** A migration is undone by a **new** migration that moves the schema forward to the state you want.

### 3.1 Undoing a change that applied successfully

| Situation | What to do |
|---|---|
| The app release is bad, the schema is fine | Redeploy the previous app version. Expand/contract guarantees that the previous version works with the current schema. This is the normal "rollback". |
| The migration itself is wrong (wrong type, wrong index) | Write `V<next>__fix_….sql` that corrects it. Never edit or delete the applied file. |
| A migration added something that must go | `V<next>__drop_….sql`, but only after no running app version uses it (that's a contract step). |
| Data was destroyed (a dropped column or table, a bad `UPDATE`) | Restore the affected data from a backup / point-in-time recovery into a side table, then copy it back with a new migration or script. Last resort, slow, and possibly lossy. That's why destructive steps ship last. |

### 3.2 When a migration fails halfway

**PostgreSQL**: DDL is transactional. Flyway runs each migration in one transaction, so a failure rolls back **the whole file**. No history row is written, and `flyway:info` still shows the version as `Pending`. Proved on Day 10 T4: a broken `V900` with a valid `CREATE TABLE` followed by a typo failed with `42601`, and the table didn't exist afterwards.
Fix: correct the file (it was never applied, so editing it is allowed) and run `migrate` again.

**Oracle**: every DDL statement commits immediately. A file that fails at statement 3 leaves statements 1–2 applied, and Flyway records the version as **failed** in `flyway_schema_history`. The next `migrate` refuses to run until you clean up:
1. Find out which statements ran (`user_tables`, `user_tab_columns`, `user_constraints`, `user_tab_privs_made`).
2. Undo them by hand as `LEDGER`, or finish them by hand, so the schema matches "before the file" (or "after").
3. `mvn flyway:repair`: removes the failed row from the history (and realigns checksums).
4. Fix the file and run `mvn flyway:migrate` again.

This is why Oracle migrations hold **one DDL statement each**: then a failure leaves nothing half-done to clean up. Write the manual undo for each Oracle migration in its PR description.

### 3.3 Why not Flyway `undo`?

- **Paid feature**: `undo` (`U<version>__….sql`) only exists in Flyway Teams/Enterprise. We use the free Community edition.
- **Undo scripts are rarely tested**: they only run on a bad day, and that's when you find out they're broken.
- **Undo can't bring data back**: an "undo" of `DROP COLUMN` recreates an empty column. An undo after the new version has already written rows can delete real customer data.
- **The app rollback already works**: with expand/contract the schema is always compatible with the previous app version, so there's nothing to undo in the schema.

### 3.4 Destructive steps are the point of no return

`DROP COLUMN`, `DROP TABLE`, a narrowing type change and a data-deleting `UPDATE`/`DELETE` can't be reversed by any migration. They:
- ship **last**, in their own release, after a soak period;
- need a confirmed backup / PITR window before they run;
- never ship in the same release as the code change that stops using the column.

---

## 4. Testing a migration on production-sized data

Restore a recent, **masked** production snapshot (no real PII) into staging and run the migration there, timing it. Watch `pg_locks` (or `v$lock` on Oracle) for `ACCESS EXCLUSIVE` locks and long table rewrites. Anything that rewrites or locks a big table for more than a few seconds is redesigned (batching, `CREATE INDEX CONCURRENTLY`, expand/contract) before it reaches production.

---

## References

- ADR-009 (`DECISION.md`): Flyway with plain SQL
- Day 10 plan: KAN-26 (Part 1 concepts, Part 4 pitfalls)
- Flyway docs: Migrations, Maven plugin, `repair`
- PostgreSQL 15 docs: `ALTER TABLE` lock levels
- Martin Fowler: *Parallel Change* (expand/contract)
