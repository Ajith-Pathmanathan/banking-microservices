# Code Review: Day 16 T2 — User entity, re-review (KAN-281)
**Date**: 2026-12-24 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 8
**Previous review**: [day-16-t2-review.md](day-16-t2-review.md)

Scope: the uncommitted files in `services/iam-service/src/main/java/com/banking/iam/user/`.
How it was checked: your code was started in a copy against a throwaway PostgreSQL 15, first unchanged, then with one fix added at
a time. A version with all fixes from F1–F3 starts, saves and updates a user correctly.

## Summary
**Verdict**: 🔴 Needs rework: the application still doesn't start, but the remaining fixes are small
**Requirements**: 2/4 met · **Verify**: 0/2 · **Findings**: fix now 🔴 0 · 🟠 3 · 🟡 3 · advanced 🟡 1

A big step forward: the package, field names, types and enums are right, and the generic converter is well built. Two small mistakes stop
the start (F1, F2) and two missing annotations stop saving (F3). All three would have shown up by starting the application once. That
is the most important lesson: **code that compiles isn't finished until it has run**.

## Earlier findings
| # | Finding | Status | Evidence |
|---|---|---|---|
| F1 🟠 | Filter hides live customers | 🟡 Partly | Live users are found again. The filter should go: see F4 |
| F2 🟠 | Entity doesn't match the table | ✅ Fixed | Names and `LocalDate` are right, and the table check passes. The converters have a new problem: F1 |
| F3 🟠 | Nobody can create a valid user | 🟠 Partly | Constructor and start values are there (`User.java:36-45`). ID and timestamps are missing (F3); setters (F5) |
| F4 🟠 | Empty repository | 🟠 Partly | Right interface and right idea, but the query has a typo (F2) |
| F5 🟡 | Package, extra columns, imports | 🟡 Partly | Package and imports fixed. Login columns are still there: F4 |
| F6 🟡 | Entity example in the docs | Advanced | KAN-289 |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 3 | Safe start values, but setters can bypass them (F5) |
| Architecture & patterns | 4 | Package by feature, Spring Data JPA, one shared converter |
| Code quality | 3 | Doesn't start yet (F1, F2) |
| Naming & structure | 4 | Tree is right; three unclear names (F6) |
| Tests | n/a | T2 asks for none; see KAN-286 |
| Security | 3 | `setPasswordHash` and `setStatus` are open to all code (F5); database errors log customer data (F7) |
| Infrastructure | n/a | Not touched |
| Observability & ops | n/a | Not touched |
| Documentation & collaboration | 4 | Code is easy to read without comments |
| System architecture | 4 | Fits the design |

## Findings

### F1. 🟠 The converters ask Spring for a `Class`, so the application doesn't start
**Where**: `KycLevelConverter.java:7`, `UserStatusConverter.java:7`
**Category**: Code quality

**What's wrong**
```java
public KycLevelConverter(Class<KycLevel> e) { super(e); }
```
Error at start: `Parameter 0 of constructor in ...KycLevelConverter required a bean of type 'java.lang.Class' that could not be found.`

**Why it matters (explained)**
You never write `new KycLevelConverter(...)`. Hibernate and Spring create it. For each constructor parameter, Spring looks for a
matching object (*dependency injection*), and there is no `Class` object to find. The subclass exists exactly to give this answer: it
**knows** that it is for `KycLevel`.

Don't follow the hint in the log ("Consider defining a bean of type 'java.lang.Class'"). It describes the symptom, not the cause.

**How to fix**
```java
public KycLevelConverter() {
    super(KycLevel.class);
}
```
Do the same in `UserStatusConverter` with `UserStatus.class`.

**Learn more**
- Spring Framework: "Constructor-based Dependency Injection"

### F2. 🟠 `==` isn't valid in a JPA query
**Where**: `UserRepository.java:12`
**Category**: Code quality

**What's wrong**
`lower(u.email)==lower(:email)`. Error at start, after F1 is fixed: `extraneous input '='`.

**Why it matters (explained)**
The text in `@Query` is JPQL, a language like SQL. It compares with a single `=`. The Java compiler sees only a text and can't check it. Spring
checks it at start, which is good: the mistake stops the start and not a customer's registration.

**How to fix**
```java
@Query("select count(u) > 0 from User u where lower(u.email) = lower(:email)")
```
This version was tried: `NEW@example.com` finds `new@example.com`, and the query uses the index.

**Learn more**
- Hibernate Query Language guide; Spring Data JPA, "Using `@Query`"

### F3. 🟠 A user can't be saved: no ID and no timestamps
**Where**: `User.java:14-15`, `:31-33`
**Category**: Banking correctness

**What's wrong**
With F1 and F2 fixed, the application starts, and the first save fails. Twice, one after the other:
1. `Identifier of entity ... must be manually assigned before calling 'persist()'`
2. `null value in column "created_at" ... violates not-null constraint`

**Why it matters (explained)**
V001 has `DEFAULT gen_random_uuid()` and `DEFAULT now()`, so it looks as if the database takes care of it. But a default applies only if the
column is **left out** of the INSERT. Hibernate names every mapped column and sends `NULL`. In T4, every registration would end in a 500.

**How to fix**
Two standard annotations each do the work, without code of your own:
```java
@Id
@GeneratedValue(strategy = GenerationType.UUID)
private UUID id;

@CreationTimestamp
@Column(updatable = false)
private Instant createdAt;

@UpdateTimestamp
private Instant updatedAt;
```
Tried: the row is saved with `pending_verification`, `none` and version 0. After a change, the version is 1 and `updated_at` is newer.

**Learn more**
- Hibernate User Guide: "Generated properties", `@CreationTimestamp`

### F4. 🟡 Remove the soft-delete filter and the login columns
**Where**: `User.java:12`, `:26-28`, `:34`, and their getters and setters
**Category**: Banking correctness

**What's wrong**
`deleted_at IS NULL` now shows the right customers. But the unique index `uq_users_email` also covers deleted ones, so the two disagree:

| Email of a closed customer | Answer |
|---|---|
| `existsByEmail(...)` | `false`, "free" |
| Save | `duplicate key value violates unique constraint "uq_users_email"` |

`failedLoginAttempts`, `lockedUntil` and `lastLoginAt` are still mapped. T2 says to leave out the login columns.

**Why it matters (explained)**
A check before an action must follow the same rule as the action itself. Otherwise it says "yes" and the action fails. In T4, a closed customer
would go the way of the rare race instead of the "known email" way, and someone debugging it sees database errors for a normal case.

**How to fix**
Delete `@SQLRestriction`, `deletedAt` and the three login fields. This also removes about 30 lines of getters and setters. How closed users are handled is
planned in `docs/security/authorization-design.md` ("To fix on the IAM and Account days").

**Learn more**
- ADR-007 in `DECISION.md`; PostgreSQL "Partial Indexes"

### F5. 🟡 The setters undo the protection of your constructor
**Where**: `User.java:47` and all setters, above all `:67`, `:75`, `:123`, `:131`, `:163`, `:171`
**Category**: Architecture

**What's wrong**
Your constructor sets safe start values. But `new User()` is public and creates a user without status, email or hash. And every other class can do this:
```java
user.setStatus(UserStatus.ACTIVE);      // email never verified
user.setKycLevel(KycLevel.FULL);        // identity never checked
user.setVersion(0);                     // interferes with optimistic locking
```

**Why it matters (explained)**
*Encapsulation* means that an object decides itself how it may change. With a setter for everything, the rule "active only after the email is
confirmed" exists nowhere. It must be remembered at each call, and one day somebody forgets it. KYC (*know your customer*, the identity check) is required
by law. A bank must be able to show the one place in the code where the level changes.

**How to fix**
- Make the empty constructor `protected`. Hibernate can still use it.
- Delete **all** setters. Hibernate doesn't need them, because your `@Id` is on a field, so it reads and writes the fields directly.
- When a later day needs a change, add a method with a business name. Day 17, for example:
```java
public void verifyEmail() {
    if (status != UserStatus.PENDING_VERIFICATION) throw new IllegalStateException("...");
    this.emailVerified = true;
    this.status = UserStatus.ACTIVE;
}
```
Don't write that one today.

**Learn more**
- Martin Fowler: "Anemic Domain Model"; "Tell, don't ask"

### F6. 🟡 Three unclear names and small leftovers
**Where**: see [Structure & naming](#structure--naming)
**Category**: Naming

**What's wrong / how to fix**
The names are in the table below. Also:
- `DbValueConverter` should be `abstract`: it makes sense only through a subclass.
- `getDbValue()` in both enums needs `@Override`. The compiler then reports it if the interface changes.
- `@Repository` on `UserRepository` isn't needed. Spring Data finds the interface through `JpaRepository`.
- Format the files with Ctrl+Alt+L.

**Why it matters (explained)**
`e` could be an element, an exception or an enum. The reader has to look it up each time, and this class is one that every new enum will use.

**Learn more**
- "Clean Code", chapter 2, "Meaningful Names"

### F7. 🟡 Advanced (KAN-290): Failed inserts write customer data to the log
**Where**: `services/iam-service/src/main/resources/application.yml:8`
**Category**: Security

**What's wrong**
When an insert fails, Hibernate logs the PostgreSQL message with the whole row: email, name, birth date and **password hash**. That happens even if your code
catches the exception. I saw it while testing F3.

**Why it matters (explained)**
Many more people can read logs than the database. In T4, each registration race would write the customer's email to the log.

**How to fix**
Add `?logServerErrorDetail=false` to the JDBC URL. Tried: 4 log lines with row data before, 0 after. It doesn't block T2, but it is one line, so I
recommend doing it **with T4**.

**Learn more**
- OWASP Logging Cheat Sheet, "Data to exclude"

## Architecture review (whole application)
No change to the system design, and no new system-level finding. F7 later also concerns every other service that stores personal data.

| Issue | Files to change | Ticket | Priority |
|---|---|---|---|
| Customer data in error logs | `application.yml` | KAN-290 | Before go-live, recommended with T4 |

## Missing tests
T2 asks for none. Tests with a real database are in KAN-286.

## Structure & naming
The structure is right, nothing to move:
```
com/banking/iam/
├── IamServiceApplication.java
└── user/
    ├── DbValue.java            ├── User.java
    ├── DbValueConverter.java   ├── UserRepository.java
    ├── KycLevel.java           ├── UserStatus.java
    └── KycLevelConverter.java  └── UserStatusConverter.java
```

| Where | Now | Better | Rule / why |
|---|---|---|---|
| `DbValueConverter.java:11` | `Class<E> e` | `Class<E> enumType` | One letter isn't enough for a parameter |
| `DbValueConverter.java:9` | `dbValueMap` | `constantsByDbValue` | A map is named by value and key, not by its type |
| `DbValueConverter.java:13`, `:28` | `attribute`, `entityAttribute` | `constant` | It is an enum constant, and one thing should have one name |

Rename with Shift+F6 in IntelliJ, so that all uses change too. None of these names is part of the database or the API.

## What you have to correct
1. **F1**: constructors without parameters in both converters, with `super(KycLevel.class)` and `super(UserStatus.class)`.
2. **F2**: `=` instead of `==` in the query.
3. **F3**: `@GeneratedValue`, `@CreationTimestamp`, `@UpdateTimestamp`.
4. **F4**: delete `@SQLRestriction`, `deletedAt` and the three login fields.
5. **F5**: `protected User()`, and delete all setters.
6. **F6**: three names, `abstract`, `@Override`, no `@Repository`.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-290 | F7 | Customer data in database error logs |

## What you did well
- **A real generic converter** (`DbValueConverter.java:8`): `E extends Enum<E> & DbValue` is correct, and a third enum will need only a five-line class.
- **Unknown values throw an exception** (`:29-31`), with type and value in the message. Returning `null` would hide broken data.
- **A map built once** (`:13-15`) instead of a loop for every row that is read.
- **`autoApply = true`**: nobody can forget the converter on a field.
- **The constructor doesn't accept status or KYC level** (`User.java:36`), exactly as the plan asks.
- **`@Column(updatable = false)` on `createdAt`** (`:31`): the creation date can never change later. Nobody asked for it, and it is right.

## Requirements checklist
- [ ] Maps the needed columns, without the login columns — all needed ones are there; the login columns must go (F4)
- [x] A new user always has the fixed start values, and the caller can't choose them — `User.java:36-45`. F5 closes the way around it
- [x] `version` has `@Version` — `User.java:29`
- [ ] Repository answers "does this email exist" in any case — F2, F4

**Verify**
- [ ] The application starts — F1, F2
- [ ] Rename a field, read the error, change it back — after F1 and F2

**Parent DONE WHEN**: none belongs to T2 alone.

## Production-readiness gaps
KAN-290 (logs), KAN-224 (protection of personal data), KAN-286 (tests with a real database).

## Learning plan from this review
1. **How Spring creates objects** (F1): the base of everything else in Spring. Resource: Spring Framework, "The IoC Container".
2. **Reading a stack trace** (F1–F3): look for "APPLICATION FAILED TO START" or the last `Caused by`. All errors here name the file or column.
3. **Encapsulation in entities** (F5). Resource: Martin Fowler, "Anemic Domain Model".

## Questions to reflect on
1. Why does Hibernate need an empty constructor, and why is `protected` enough?
2. The compiler accepted `==` in the query. Which other mistakes in your code are found only at start, and which only at the first insert?
3. After you delete `setStatus`, how will Day 17 activate a user? Why is that better?
