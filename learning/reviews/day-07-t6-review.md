# Code Review: Day 7 / T6 (KAN-165): Hibernate mapping sketch
**Date**: 2026-12-01 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 1 (+ V001, V002, V003 as reference)

**Scope**: the new section "Hibernate mapping (ADR-010)" in `docs/services/account/overview.md:2247-2319` (uncommitted; no commits under KAN-165).
**Checked against**: the KAN-165 Requirements / Verify lines, `V001__create_accounts.sql`, `V002__create_account_holders.sql`, ADR-009, ADR-010 and the KAN-23 Pitfalls ("Lowercase status vs Java enum").

## Summary
**Verdict**: 🔴 Needs rework. It's a small doc and quick to fix, but 4 of the 6 requirements are not met yet.
**Requirements**: 2/7 met, 1 partial · **Findings**: fix now 🔴 0 · 🟠 5 · 🟡 3 · advanced 🟡 2

You mapped every column of both tables. That is the hard part of the Verify line, and the field names and types are mostly right: `UUID userId` and not an entity, `Long version`, and `Account account` on the holder. The sketch would break in production in two ways. First, `@SQLRestriction(deleted_at = null)` makes **every** account invisible, because `= NULL` is never true in SQL. Second, `@Enum` on `status`/`account_type`/`role` writes `ACTIVE`, and your own CHECK constraint rejects it. Both mistakes are things the T6 ticket and the KAN-23 Pitfalls warned about. The main lesson: **a mapping sketch is a contract with the schema.** Every annotation must produce exactly the SQL and values the migration accepts.

## Earlier findings
None. This is the first review of T6.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 2 | Soft-delete filter hides all accounts (F1); enum values break every INSERT (F2) |
| Architecture & patterns | 2 | Spring Data annotations in the Account Service break ADR-010 (F5); `hbm2ddl` value invalid (F3) |
| Code quality | 2 | Annotations that don't exist (`@update`, `@Enum`, `@UpdateBy`); EAGER default not overridden (F4) |
| Naming & structure | 3 | Good camelCase in most places; `opened_at`/`closed_at` fields, `Status`/`Role` too generic (F7, F8) |
| Tests | n/a | No code yet |
| Security | 4 | `user_id` kept as a plain id, not an entity relation (good); see A2 for removed holders |
| Infrastructure | n/a | |
| Observability & ops | n/a | |
| Documentation & collaboration | 2 | `_TODO_` left next to answers, summary table empty, many typos (F8) |
| System architecture | 3 | Older Java example in the same file contradicts the schema (A1) |

## Findings
Severity: 🔴 Critical · 🟠 Major · 🟡 Minor · 🔵 Suggestion.

### F1. 🟠 The soft-delete filter `deleted_at = null` hides every row
**Where**: `docs/services/account/overview.md:2301-2302` (also `:2274`, where it's written on the column row)
**Category**: Banking correctness

**What's wrong**
```
- **`Account`:** @SqlRistriction(deleted_at = null)
- **Holders collection:** @sqlRistriction(removed_at= null)
```
The ticket asks for `@SQLRestriction("deleted_at is null")`. There are three problems: `= null` instead of `is null`, no quotes (the annotation takes a SQL **string**), and the annotation name is misspelt.

**Why it matters (explained)**
SQL uses *three-valued logic*: a comparison with `NULL` is neither true nor false, it is `UNKNOWN`, and `WHERE` keeps only rows that are `TRUE`. So `deleted_at = NULL` is `UNKNOWN` for **every** row, live or deleted. Hibernate pastes the restriction text verbatim into every `SELECT` on `Account`. Scenario: on Day 21 someone copies the sketch, `findById` returns nothing, and every customer gets "account not found". No exception is thrown, and that kind of bug can take hours to trace. `IS NULL` is the operator that tests for missing values.

Placement also matters. `@SQLRestriction` on the `Account` **class** filters every query on accounts. On the `holders` **field** of `Account` it filters only that collection. It is never written on the `deleted_at` column (`:2274`).

**How to fix**
```
- **`Account`:** `@SQLRestriction("deleted_at is null")` on the class — every query on Account skips soft-deleted rows.
- **Holders collection:** `@SQLRestriction("removed_at is null")` on the `holders` field of `Account` — only live holders are loaded.
```
In the `deleted_at` row, write something like "plain `Instant` field; filtered by the class-level restriction".

**Learn more**
- PostgreSQL docs: "Comparison Functions and Operators" (`IS NULL`, `IS DISTINCT FROM`)
- Hibernate 6 User Guide: `@SQLRestriction` (6.3+, replaces `@Where`)

### F2. 🟠 `@Enum` writes `ACTIVE`; the CHECK only accepts `active`. The converter section is empty
**Where**: `:2265` (`account_type`), `:2266` (`status`), `:2267` (`currency`), `:2287` (`role`), `:2304-2306` (section still `_TODO_`)
**Category**: Banking correctness / Code quality

**What's wrong**
The status, account type and role rows say `@Enum`. That annotation doesn't exist; the closest real one is `@Enumerated(EnumType.STRING)`, which stores the enum constant's **name**: `ACTIVE`, `PREMIUM_CHECKING`, `AUTHORIZED_USER`. Your V001/V002 CHECKs only allow lowercase values (`'active'`, `'premium_checking'`, `'authorized_user'`). The section the ticket asks for ("Java enum + an `AttributeConverter` that writes the lowercase DB value") is still `_TODO_`. `currency` is marked `@enum`, but `java.util.Currency` is a class, not an enum.

**Why it matters (explained)**
An `AttributeConverter<X, Y>` is a small class that Hibernate calls on every read and write to translate a Java value (`AccountStatus.ACTIVE`) into a column value (`"active"`) and back. Without one, the first `session.persist(account)` fails with `ck_accounts_status` violated, and so does every one after it. No account can be opened. `EnumType.ORDINAL` is worse: it stores `0, 1, 2…`, and reordering the enum silently changes the meaning of stored data. KAN-23's Pitfalls section warns about exactly this.

**How to fix**
Fill in the section, for example:
```
- `AccountStatus` enum (PENDING_ACTIVATION … CLOSED), each constant holds its DB code ("pending_activation").
- `AccountStatusConverter implements AttributeConverter<AccountStatus, String>`, `@Converter(autoApply = true)`:
  toDatabaseColumn → status.code(); toEntityAttribute → AccountStatus.fromCode(db) (unknown code → exception).
- Same pattern for `AccountType` (account_type) and `HolderRole` (role).
- `currency` → `java.util.Currency`, no annotation: Hibernate maps it to its ISO code natively.
```
In the column table, replace `@Enum` with `converter: AccountStatusConverter` (and the same for the other two).

**Learn more**
- Hibernate 6 User Guide: "AttributeConverter", "Enums"
- Thorben Janssen, "Hibernate enum mappings" (why ORDINAL is dangerous)

### F3. 🟠 `hbm2ddl.auto: false` is not a valid setting, and the "why" is missing
**Where**: `:2313`
**Category**: Architecture (ADR-009)

**What's wrong**
The valid values are `none`, `validate`, `update`, `create`, `create-drop`, `create-only` and `drop`. `false` isn't one of them. The ticket asks for `validate` plus one sentence on why.

**Why it matters (explained)**
ADR-009 says Flyway owns the schema, so Hibernate must never run DDL. `validate` makes Hibernate compare the mapping with the real tables at startup and refuse to start if a mapped column or table is missing or has an incompatible type. A wrong mapping then fails the deployment, not a customer's request at 2 a.m. `update` is the dangerous one: it would quietly `ALTER` the production schema without review or history.

**How to fix**
```
- **`hibernate.hbm2ddl.auto`:** `validate` — Flyway (ADR-009) owns the schema; Hibernate only checks at startup that
  the entities match the tables and fails fast if they don't. It never creates or alters anything.
```

**Learn more**
- Hibernate 6 User Guide: "Schema generation" (`hibernate.hbm2ddl.auto` values)
- ADR-009 in `DECISION.md`

### F4. 🟠 Relationships don't say LAZY or `mappedBy`; `account_id` is listed as "not mapped"
**Where**: `:2285`, `:2296-2297`, `:2319`
**Category**: Code quality (performance)

**What's wrong**
`@manytoone` / `@oneToMany`, with `_TODO_` still in the lines. The ticket asks for `@ManyToOne(fetch = LAZY)` and `@OneToMany(mappedBy = "account")`, and its Hint says *"`@ManyToOne` is EAGER by default — you must say LAZY"*. `account_id` **is** mapped: it's the foreign-key column of the `account` relation (`@JoinColumn(name = "account_id")`). It doesn't belong in "Not mapped".

**Why it matters (explained)**
*EAGER* means "always load the related entity right away". Loading 50 holders for a user's dashboard then also loads 50 accounts, by join or by extra `SELECT`s. That is the *N+1 problem*, and it gets worse with every relation added later. With *LAZY*, Hibernate puts in a proxy and only queries when you actually touch it.

`mappedBy = "account"` tells Hibernate the relation is **owned** by `AccountHolder.account`, so `account_holders.account_id` is written from one side only. Without it, Hibernate treats the `@OneToMany` as a second, independent relation and expects a join table `account_holders_accounts`. `validate` would then fail on startup because that table doesn't exist.

**How to fix**
```
- **`AccountHolder` → `Account`:** `@ManyToOne(fetch = FetchType.LAZY, optional = false)` + `@JoinColumn(name = "account_id")`.
  Owning side: writes account_holders.account_id.
- **`Account` → holders collection:** `@OneToMany(mappedBy = "account")` (LAZY by default) on `Set<AccountHolder> holders`;
  inverse side, writes nothing.
```
In the column table, `account_id` → `Account account`, note `@ManyToOne(LAZY) @JoinColumn(name = "account_id")`. In "Not mapped", write "none: every column of V001/V002 is mapped".

**Learn more**
- Vlad Mihalcea, "The best way to map a @OneToMany relationship with JPA and Hibernate"
- Hibernate 6 User Guide: "Associations", "Fetching"

### F5. 🟠 `@CreatedBy` / `@UpdateBy` are Spring Data annotations, which ADR-010 bans in the Account Service
**Where**: `:2275` (`@update(value=false)`), `:2277` (`@CreatedBy`), `:2278` (`@UpdateBy`)
**Category**: Architecture (ADR-010)

**What's wrong**
`@CreatedBy` is `org.springframework.data.annotation.CreatedBy`. It only works with Spring Data's `AuditingEntityListener` and `@EnableJpaAuditing`. ADR-010 says the Account Service has **no Spring Data**. `@UpdateBy` doesn't exist (the Spring Data one is `@LastModifiedBy`). `@update(value=false)` doesn't exist either; you mean `@Column(updatable = false)`. `updated_at` has no note at all.

**Why it matters (explained)**
`created_by`/`updated_by`/`created_at`/`updated_at` are your **audit trail**: who changed an account and when. Auditors ask for exactly that. If the annotations are copied without Spring Data, nothing fills the fields, and the first INSERT fails on `created_by NOT NULL`. If someone adds Spring Data to make them work, the learning goal of ADR-010 is gone.

**How to fix**
```
| created_at | Instant createdAt | @CreationTimestamp + @Column(updatable = false)  (Hibernate native) |
| updated_at | Instant updatedAt | @UpdateTimestamp (Hibernate native) |
| created_by | UUID createdBy    | @Column(updatable = false); set by the service from the authenticated user (JWT sub) |
| updated_by | UUID updatedBy    | set by the service on every change |
```
Same idea for `added_by`/`removed_by` on holders.

**Learn more**
- Hibernate 6 User Guide: `@CreationTimestamp`, `@UpdateTimestamp`, entity listeners (`@PrePersist`/`@PreUpdate`)
- ADR-010 in `DECISION.md`

### F6. 🟡 The id strategy is not stated
**Where**: `:2255-2256` (`_TODO_`), `:2262`, `:2284` (only `@Id`)
**Category**: Code quality

**What's wrong**
The ticket asks for the "id strategy for a DB-generated UUID". Plain `@Id` means *you* must set the id before `persist`. If you forget, Hibernate throws `IdentifierGenerationException`.

**Why it matters (explained)**
For UUIDs, the usual choice is to let Hibernate generate the id in Java (`@UuidGenerator`, Hibernate 6.2+). The entity has its id immediately, before any INSERT. That helps with equality in a `Set`, with logs, and with the outbox event that needs the id in the same transaction. The column's `DEFAULT gen_random_uuid()` stays as a fallback for rows inserted by hand in SQL. Letting only the DB generate it forces Hibernate to read the id back after the INSERT, which is awkward for UUIDs.

**How to fix**
`| id | UUID id | @Id @UuidGenerator (generated in Java; DB default gen_random_uuid() is the fallback for manual SQL) |`. Fill in the "Entities at a glance" table to match.

**Learn more**
- Hibernate 6 User Guide: "Identifier generators" → `@UuidGenerator`

### F7. 🟡 `TimeStamp` is not a type; use `Instant`. Two fields use snake_case
**Where**: `:2269-2271`, `:2274-2276`, `:2288`, `:2291`
**Category**: Code quality / Naming

**What's wrong**
`TimeStamp` / `TImeStamp` isn't a Java type. The nearest, `java.sql.Timestamp`, is legacy and time-zone-confusing. `opened_at` and `closed_at` are written in snake_case as Java field names.

**Why it matters (explained)**
`TIMESTAMPTZ` stores an exact instant in UTC. `java.time.Instant` is exactly that, and Hibernate 6 maps it natively. A bank has customers and servers in different time zones, and statements and interest cut-offs depend on the exact moment. With `LocalDateTime`, which has no zone, a server in another zone shifts every time.

**How to fix**
`Instant statusChangedAt`, `Instant openedAt`, `Instant closedAt`, `Instant deletedAt`, and so on.

**Learn more**
- Hibernate 6 User Guide: "Date/time types"; Java `java.time` tutorial

### F8. 🟡 Doc hygiene: leftover `_TODO_`, empty summary table, typos, generic enum names
**Where**: `:2255-2256`, `:2296-2297`, `:2306`; typos `:2273` `@Versioon`, `:2274` `@SqlRESTRICTion`, `:2292` `verion`, `:2278` `UUId`, `:2301-2302` `Ristriction`, `:2319` "diresct cla"; names `:2266` `Status`, `:2287` `Role`; `:2310` missing bullet/blank line
**Category**: Docs / Naming

**What's wrong / why it matters**
This section is the spec that Day 21's code is written from. Leftover `_TODO_` next to an answer makes the reader ask whether it's finished. Misspelt annotations get copied, and then the code won't compile. Generic names like `Status` and `Role` collide quickly, since Payment and IAM have statuses and roles too. The older example in this same file already uses `AccountStatus`.

**How to fix**
Remove every `_TODO_` you've answered, fill in "Entities at a glance", fix the spellings (`@Version`, `@SQLRestriction`), and rename to `AccountStatus`, `AccountType` and `HolderRole`. Expand the `user_id` line into a sentence such as: "`UUID userId`, plain column, no `@ManyToOne`: users live in IAM's database (ADR-002), so there is no entity and no FK to join."

## Architecture review (whole application)
The sketch fits the plan: Flyway owns the DDL, Hibernate maps it, and the Account Service holds metadata only, with no balance field (good). Two system-level issues are outside T6's scope:

### A1. 🟡 Advanced (KAN-185): the older "Account Entity" example in the same doc contradicts the Day 7 schema
**Where**: `docs/services/account/overview.md:781-885`, `:887-901`
It maps `account_type_id` → `AccountType` entity, plus `nickname`, `is_primary`, `overdraft_*`, `settings` (jsonb) and `last_activity_at`. None of these exist in V001. It omits `closed_reason`/`created_by`/`updated_by` and uses `@Enumerated(EnumType.STRING)`. With `validate`, that class would stop the service starting. Without `validate`, every INSERT fails the CHECK. Two specs in one file is how a team builds the wrong one. **Fix before Day 21**: rewrite the example from the T6 table, or replace it with a link to T6.

### A2. 🟡 Advanced (KAN-186): removed holders are only filtered on the collection, not in direct `AccountHolder` queries
**Where**: `:2302`
`@SQLRestriction` on `Account.holders` filters that collection only. A query such as `from AccountHolder where userId = :me`, the natural way to list "my accounts", still returns removed joint holders. A removed co-owner would keep seeing the account: a *Broken Object Level Authorization* bug (OWASP API1). Options: put the restriction on the `AccountHolder` class too, use an explicit `removed_at is null` in every repository query plus a test, or use a Hibernate `@Filter`.

| Issue | Files/docs to change | Ticket | Priority |
|---|---|---|---|
| A1 old entity example ≠ schema | `docs/services/account/overview.md` Java examples | KAN-185 | advanced, before Day 21 |
| A2 removed holders visible in direct queries | T6 section + future `AccountHolderRepository` | KAN-186 | advanced, before Day 21 |

## Missing tests
Not applicable: T6 is a doc-only sketch. Mapping tests (Testcontainers + `validate` at startup, converter round-trip) belong to the Day 21+ code.

## What you have to correct
1. **F1**: `@SQLRestriction("deleted_at is null")` on the `Account` class and `@SQLRestriction("removed_at is null")` on the `holders` field (quoted strings, `is null`, correct spelling). Remove it from the `deleted_at` column row.
2. **F2**: write the "Status enum and converter" section (`AccountStatus` + `AttributeConverter` writing the lowercase code). Use the same converter for `account_type` and `role`, and change `currency` to `java.util.Currency` with no annotation.
3. **F3**: `hibernate.hbm2ddl.auto` = `validate`, plus one sentence on why (Flyway owns the schema; fail fast at startup).
4. **F4**: `@ManyToOne(fetch = LAZY)` + `@JoinColumn(name = "account_id")` on `AccountHolder.account`, `@OneToMany(mappedBy = "account")` on `Account.holders`. Remove `account_id` from "Not mapped" and write "none".
5. **F5**: replace `@CreatedBy`/`@UpdateBy`/`@update` with `@CreationTimestamp`/`@UpdateTimestamp`/`@Column(updatable = false)` and "set by the service" for the `*_by` columns.
6. **F6**: state the id strategy (`@UuidGenerator`, DB default as fallback) and fill in "Entities at a glance".
7. **F7**: `Instant` for every `TIMESTAMPTZ`, camelCase field names.
8. **F8**: remove the answered `_TODO_` markers, fix typos, rename to `AccountStatus`/`AccountType`/`HolderRole`, and expand the `user_id` sentence.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-185 | A1 | Align the old Account entity example with V001–V003 |
| KAN-186 | A2 | Hide removed joint holders from direct `AccountHolder` queries |

## What you did well
- **Every column is accounted for** (`:2262-2278`, `:2284-2292`). That meets the Verify line, and with `validate` that's exactly what stops startup surprises.
- **`user_id` stays a plain `UUID`** (`:2264`, `:2286`, `:2310`). You didn't make an entity relation across a service boundary. That's database-per-service (ADR-002) done right.
- **`Long version` on both tables** (`:2273`, `:2292`), including the holders table. Optimistic locking on the join table too is a good instinct: two operators adding/removing holders at once is a real lost-update case.
- **`Account account` instead of `UUID accountId`** (`:2285`). You recognised that the FK column becomes an object reference in Hibernate.
- **No balance field anywhere.** The Ledger stays the single source of truth.

## Requirements checklist (KAN-165)
- [~] `Account` ↔ `accounts`: `@Version Long version`, id strategy for a DB-generated UUID: version ✅ (`:2273`, misspelt); id strategy ❌ (`:2255`, `:2262`) (F6)
- [ ] `AccountHolder` `@ManyToOne(fetch = LAZY)`; `Account` `@OneToMany(mappedBy = "account")`: neither LAZY nor `mappedBy` (`:2296-2297`) (F4)
- [ ] Soft delete `@SQLRestriction("deleted_at is null")` / `("removed_at is null")`: written as `= null`, unquoted (`:2301-2302`) (F1)
- [ ] Status: Java enum + `AttributeConverter` writing lowercase: section `_TODO_` (`:2306`), `@Enum` in table (F2)
- [x] `user_id` stays a plain `UUID`, not an entity relation: `:2264`, `:2310` (could be one clearer sentence, F8)
- [ ] `hbm2ddl.auto=validate` + why: says `false`, no reason (`:2313`) (F3)
- [x] **Verify**: every column in V001/V002 is mapped or listed: all 17 + 9 columns have a row (but `account_id` is wrongly under "Not mapped", F4)

Parent DONE WHEN items owned by T6: none (T6 only feeds the Pitfall "Lowercase status vs Java enum", which F2 covers).

## Production-readiness gaps
- Mapping verified by starting the service with `validate` against a Flyway-migrated Testcontainers PostgreSQL (Day 21+).
- Converter round-trip tests for every enum value, plus a test that the Java enum and the DB CHECK list are equal (KAN-181 already covers the FSM part).
- A decision on how the authenticated user id reaches `created_by`/`updated_by` (request context → service), so the audit columns can never be blank.

## Learning plan from this review
1. **SQL NULL semantics** (`IS NULL`, three-valued logic). It causes silent "no rows" bugs everywhere. PostgreSQL docs, "Comparison Functions and Operators".
2. **Hibernate enum mapping and `AttributeConverter`**. You'll need it for every status column in every service. Hibernate 6 User Guide, "AttributeConverter".
3. **Association ownership and fetching** (`mappedBy`, LAZY, N+1). These are the most common Hibernate performance bugs. Vlad Mihalcea's `@OneToMany` article.
4. **Hibernate native features vs Spring Data features**: which annotation comes from which library. This is what ADR-010 is about. Hibernate 6 User Guide index of `org.hibernate.annotations`.
5. **Identifier generation for UUIDs** (`@UuidGenerator`, v4 vs v7/time-ordered). Hibernate 6 User Guide, "Identifier generators".

## Questions to reflect on
1. If `@SQLRestriction` filters out soft-deleted accounts, how will an auditor's "show me closed and deleted accounts" report read them?
2. A teller freezes an account while the customer renames it at the same moment. Which entity's `version` changes, and who gets the 409?
3. Why must `toEntityAttribute` in your converter throw on an unknown code instead of returning `null`?
4. If `Account.holders` is LAZY and the session is closed when the controller builds the JSON response, what happens, and where should the loading happen instead?
