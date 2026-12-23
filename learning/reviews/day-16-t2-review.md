# Code Review: Day 16 T2 — Map the users table with a User entity (KAN-281)
**Date**: 2026-12-24 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 4
**Earlier Day 16 reviews**: [day-16-review.md](day-16-review.md), [day-16-review-v2.md](day-16-review-v2.md)

Scope: the uncommitted `User.java`, `UserStatus.java`, `KycLevel.java` and `UserRepository.java` in
`services/iam-service/src/main/java/com/banking/iam/`.

How it was checked: your code was started in a copy against a throwaway PostgreSQL 15. Then the problems were fixed one at a time to
find the next one. A finished version was run too, so the fixes below are tested.

## Summary
**Verdict**: 🔴 Needs rework: the application doesn't start with this entity
**Requirements**: 1/4 met · **Verify**: 0/2 · **Findings**: fix now 🔴 0 · 🟠 4 · 🟡 1 · advanced 🟡 1

This is a good start that isn't finished: the enums are right and `@Version` is there, but the converters, the constructor and the
repository are missing. The most dangerous line is the `@SQLRestriction` (F1), because it is the only mistake that **doesn't**
give an error: the service would run and simply not see any customer. The most important lesson is that an entity is a contract with
the table, and `ddl-auto: validate` checks only a part of it: names and types, not meaning.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 2 | Optimistic locking is there; the filter hides all live customers (F1) |
| Architecture & patterns | 3 | Spring Data JPA planned as in ADR-010; the entity has no behaviour yet (F3) |
| Code quality | 2 | Doesn't start (F2), unused imports (F5) |
| Naming & structure | 2 | Two misspelled fields (F2), wrong package (F5) |
| Tests | n/a | T2 asks for none; database tests are in KAN-286 |
| Security | 4 | Entity isn't exposed anywhere, no `toString()` that prints the hash |
| Infrastructure | n/a | Not touched |
| Observability & ops | n/a | Not touched |
| Documentation & collaboration | 3 | The entity example in the docs is misleading (F6) |
| System architecture | 4 | Fits the design |

## Findings

### F1. 🟠 The filter hides every live customer and shows only deleted ones
**Where**: `User.java:18`
**Category**: Banking correctness

**What's wrong**
```java
@SQLRestriction(value = "deleted_at IS NOT NULL")
```
Hibernate adds this condition to every query on `User`. A live customer has `deleted_at = NULL`, so the condition is the wrong way round.

**Why it matters (explained)**
*Soft delete* means that a row is marked as deleted instead of removed. The filter should then hide the marked rows. Yours hides
all the others. With one live user in the table, I got:

| Call | Result |
|---|---|
| "Does this email exist?" | `false` |
| `repository.count()` | `0` |

No error, no warning. In T4, every known email would look new, and on Day 18 nobody could log in. In a bank, that is a complete login
outage while all health checks are green.

**How to fix**
Delete the annotation and the `deletedAt` field. T2 doesn't ask for them, and **turning the condition round isn't right for
registration either**: the unique index `uq_users_email` also covers deleted users. With `IS NULL`, the lookup would say "free"
for a closed customer's email, and the insert would then fail (tried: `duplicate key value violates unique constraint`). Without a
filter, the lookup and the index agree. How closed users are treated is already on a list in `docs/security/authorization-design.md`
("To fix on the IAM and Account days").

**Learn more**
- Hibernate User Guide, `@SQLRestriction`; ADR-007 in `DECISION.md`

### F2. 🟠 The entity doesn't match the table, so the application doesn't start
**Where**: `User.java:23`, `:29`, `:30`, `:31`, `:35`, `:39`
**Category**: Code quality

**What's wrong**
Hibernate stops at the first difference. Fix one and the next appears:

| Line | Your code | Error at start | Correct |
|---|---|---|---|
| 23 | `emailVarified` | `missing column [email_varified]` | `emailVerified` |
| 39 | `updateAt` | `missing column [update_at]` | `updatedAt` |
| 29 | `java.util.Date` | found `date`, expecting `timestamp(6)` | `java.time.LocalDate` |
| 30, 31 | enums without a converter | found `varchar`, expecting `smallint` | `AttributeConverter` |
| 35 | `String lastLoginIp` | found `inet`, expecting `varchar(255)` | delete it, Day 18 needs it (F5) |

**Why it matters (explained)**
Spring turns the Java name `emailVerified` into the column `email_verified`, so one wrong letter is another column.
- **`Date`** is a moment in time with a time zone, not a birthday. Converted between zones, 23 April can become 22 April. A bank
  compares the birth date in identity checks, so the wrong day means a rejected customer. `LocalDate` is only year, month and day.
- **Enums**: without instructions, Hibernate stores the *position* (0, 1, 2). If someone adds a status in the middle later, every stored
  number changes its meaning. `EnumType.STRING` isn't the answer here: with it the service **starts**, and the first insert
  fails on `ck_users_kyc_level`, because it writes `NONE` instead of `none` (tried).

That it doesn't start is good. `ddl-auto: validate` found these mistakes on your machine and not in production.

**How to fix**
Correct the names and types. Your enums already have `getDbValue()`, so only the converters are missing. Both would contain the same
code, which makes one small generic base class worthwhile:
```java
public interface DbValue { String getDbValue(); }        // implemented by both enums

abstract class DbValueConverter<E extends Enum<E> & DbValue>
        implements AttributeConverter<E, String> {
    protected DbValueConverter(Class<E> type) { /* build a Map: dbValue -> constant */ }
}

@Converter(autoApply = true)
public class UserStatusConverter extends DbValueConverter<UserStatus> {
    public UserStatusConverter() { super(UserStatus.class); }
}
```
- `E extends Enum<E> & DbValue` is a *bounded type*: E must be an enum **and** have `getDbValue()`.
- Why pass `Class<E>`? Java forgets generic types at runtime (*type erasure*), so the class can't find out by itself which enum it is for.
- Return `null` for `null`, and throw an exception for an unknown text. Don't silently return a default.

Two simple converters without the base class also meet the requirement.

**Learn more**
- Jakarta Persistence: `AttributeConverter`; Java Tutorials: "Bounded Type Parameters", "Type Erasure"

### F3. 🟠 Nobody can create a valid user
**Where**: `User.java:19-41`
**Category**: Architecture

**What's wrong**
All fields are private, and there is no constructor with parameters and no getter. So no other class can put an email into a user or
read one. The rule "a new user always starts with `pending_verification`, KYC `none`, both verified fields false" isn't in the code.
Also, nothing creates the `id`: saving fails with `Identifier of entity 'com.banking.iam.User' must be manually assigned`.

**Why it matters (explained)**
An object should protect its own rules (*invariants*). If the constructor doesn't take a status, nobody can pass a wrong one, not even by
mistake. With a public `setStatus`, one careless line can create an `active` user who never proved their email. In a bank, that is
an account opened under someone else's name.

The database defaults (`DEFAULT now()`, `DEFAULT 'none'`) don't help. Hibernate names every mapped column in its INSERT and sends `NULL`
for an empty field. A default applies only when the column is left out, so you would get a NOT NULL error.

**How to fix**
```java
@Id
@GeneratedValue(strategy = GenerationType.UUID)
private UUID id;

protected User() { }                       // for Hibernate only

public User(String email, String passwordHash, String firstName, String lastName,
            String phoneNumber, LocalDate dateOfBirth) {
    // set these six, then:
    this.status = UserStatus.PENDING_VERIFICATION;
    this.kycLevel = KycLevel.NONE;
}
```
- `createdAt` and `updatedAt`: use Hibernate's `@CreationTimestamp` and `@UpdateTimestamp`, or set them in `@PrePersist` and `@PreUpdate`.
- Getters only for what you need. No setters, and no Lombok `@Data`.
- No `toString()` with the email or the hash, because it would end up in a log.

**Learn more**
- "Always-valid domain model"; Hibernate User Guide, "Generated properties"

### F4. 🟠 `UserRepository` is an empty interface
**Where**: `UserRepository.java:3-4`
**Category**: Architecture

**What's wrong**
It doesn't extend `JpaRepository`, so Spring creates no object for it. The question "does this email exist, whatever its upper and
lower case?" is missing.

**Why it matters (explained)**
T4 needs both. There is also a performance trap: an index on `lower(email)` helps only if the query uses exactly `lower(email)`. Measured
with 100,000 users:

| Query | Generated SQL | Plan | Time |
|---|---|---|---|
| `@Query` with `lower(u.email)` | `lower(email) = lower(?)` | Index Scan | 0.09 ms |
| `existsByEmailIgnoreCase` | `upper(email) = upper(?)` | Seq Scan, 100,000 rows read | 79 ms |

The second one gets slower with every new customer. With millions of them, a wave of registrations keeps the database busy reading the
whole table, and the logins of all others wait.

**How to fix**
```java
public interface UserRepository extends JpaRepository<User, UUID> {
    @Query("select count(u) > 0 from User u where lower(u.email) = lower(:email)")
    boolean existsByEmail(@Param("email") String email);
}
```

**Learn more**
- Use The Index, Luke: "Function-based indexes"; PostgreSQL `EXPLAIN ANALYZE`

### F5. 🟡 Wrong package, extra columns, unused imports
**Where**: line 1 of all four files; `User.java:32-35`, `:40`; `User.java:7`, `:8`, `:10`
**Category**: Naming & structure

**What's wrong**
- T2 puts the files in `com.banking.iam.user`. They are in `com.banking.iam`.
- `failedLoginAttempts`, `lockedUntil`, `lastLoginAt` and `lastLoginIp` are login columns, which T2 leaves for Day 18.
- `NotNull`, `DialectOverride` and `SQLUpdate` are imported but not used.

**Why it matters (explained)**
T3 and T4 add `registration`, `common`, `config` and `notification` next to it. *Package by feature* keeps things that change together in
one place, and the root package holds only the main class. A column that is mapped too early is code nobody tests: `lastLoginIp`
already stops the start today.

**How to fix**
In IntelliJ: select the four files, press F6 (Move) and enter `com.banking.iam.user`. Delete the five extra fields (with `deletedAt`
from F1). Ctrl+Alt+O removes unused imports.

**Learn more**
- "Package by feature, not by layer"

### F6. 🟡 Advanced (KAN-289): The `User` example in the IAM overview doesn't fit the table
**Where**: `docs/services/iam/overview.md`, about line 1095
**Category**: Architecture (system) / Docs

**What's wrong**
It uses `EnumType.STRING`, a column `kyc_status` that doesn't exist, setters for everything and no `version`. Not your mistake.

**Why it matters (explained)**
Developers copy from design docs. This one starts without an error and fails at the first registration.

**How to fix**
Link to the real `User.java` once T2 is done. Until then, **don't copy that example**.

**Learn more**
- "Single source of truth" in documentation

## Architecture review (whole application)
Nothing in T2 changes the design from the last review. IAM keeps its own table, Flyway owns the schema, and Hibernate only checks it. The
only system-level finding is F6.

| Issue | Files to change | Ticket | Priority |
|---|---|---|---|
| Outdated entity example | `docs/services/iam/overview.md` | KAN-289 | Advanced, after T2 |

## Missing tests
T2 asks for no automated tests. Tests with a real database are already in KAN-286, so there is no new ticket.

## What you have to correct
1. **F1**: delete `@SQLRestriction` and `deletedAt`.
2. **F2**: fix `emailVerified` and `updatedAt`, use `LocalDate`, add a converter per enum.
3. **F3**: generated `id`, protected empty constructor, public constructor with six values, fixed start values, timestamps, getters.
4. **F4**: extend `JpaRepository<User, UUID>` and add the `lower(...)` query.
5. **F5**: move the files to `com.banking.iam.user`, delete the login columns and unused imports.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-289 | F6 | Entity example in the IAM overview |

## What you did well
- **Enums with a `dbValue`** (`UserStatus.java:5-8`, `KycLevel.java:4-7`): normal Java names in the code, database values next to them. All
  eight values match the CHECK constraints in V001 exactly, and the field is `final`.
- **`@Version`** (`User.java:36-37`): if two people change the same user, the second one gets an error instead of overwriting the first.
- **`Instant` for points in time** (`User.java:38`): UTC, and it fits `TIMESTAMPTZ`.
- **`UUID` as the ID**: it can't be guessed or counted, unlike 1, 2, 3.
- **You didn't touch V001**, which is already applied.

## Requirements checklist
- [ ] Maps the needed columns, without the login columns — F2, F5
- [ ] A new user always has the fixed start values — F3
- [x] `version` has `@Version` — `User.java:36`
- [ ] Repository extends `JpaRepository` and checks an email in any case — F4

**Verify**
- [ ] The application starts — F2. An application may still be running on 8001, but that is the version from before T2
- [ ] Rename a field and read the error — do this once it starts. F2 shows what you will see

**Parent DONE WHEN**: none belongs to T2 alone. T4 needs the `pending_verification` start value from F3.

## Production-readiness gaps
Protection of personal data in `users` (KAN-224), tests with a real database (KAN-286).

## Learning plan from this review
1. **Entity basics: constructor, ID, timestamps** (F3): you need them in every service with JPA. Resource: Hibernate User Guide, "Entity types".
2. **`AttributeConverter` and bounded generics** (F2). Resource: Java Tutorials, "Generics".
3. **`java.time`: `LocalDate` and `Instant`** (F2): when is something a day, when a moment? Resource: Java Tutorials, "Date Time".
4. **Function-based indexes** (F4). Resource: use-the-index-luke.com.

## Questions to reflect on
1. F2 stops the start and F1 doesn't. Why can't `validate` find F1, and what kind of test would?
2. Why does `created_at` need a value from Java although the column has `DEFAULT now()`?
3. Someone adds `BLOCKED` between `ACTIVE` and `SUSPENDED`. What happens to stored rows with positions, and what with your `dbValue`?
4. Two employees open the same user. One changes the phone number, the other the name. What does `@Version` do?
