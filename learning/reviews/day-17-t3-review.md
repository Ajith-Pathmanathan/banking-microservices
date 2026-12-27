# Code Review: Day 17 T3 — Issue a token at registration (KAN-301)
**Date**: 2026-12-28 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 7
**Previous review**: none for T3. T2: [day-17-t2-review.md](day-17-t2-review.md)

Scope: the uncommitted changes in `services/iam-service/src/main/`: `EmailVerificationService`, `RegistrationService`, `NewRegistration`, `EmailSender`,
`LoggingEmailSender`, `LocalFileEmailSender` and `application.yml`.

How it was checked: your exact code was built and started in a copy, against a throwaway PostgreSQL 15, once as it is and once without the profile
`local`. The requests from the ticket were sent, and the race was repeated 10 times. Your own database was only read: it is still at version 001.

## Summary
**Verdict**: 🟡 Ready after small fixes: the logic is right, one setting is dangerous
**Requirements**: 9/11 met · **Verify**: all checks pass, except the start without a profile · **Findings**: fix now 🔴 0 · 🟠 1 · 🟡 2 · advanced: no new ones

The hard part works: user and token are saved together or not at all, also when eight requests arrive at once. The biggest risk is
three lines in `application.yml`: they make "write tokens to a file" the normal case for every environment. The lesson this time: the default
must be the safe choice, and the risky choice must be switched on by hand.

## Earlier findings
| Finding | Status | Evidence |
|---|---|---|
| T2 F1 🟡 `final` class and private constructor | ✅ Fixed | `SecureTokens.java:10,14`, in commit `57711b5` |
| T2 F2 🟡 Empty classes staged | ✅ Fixed for T2 | The commit has the right code. Some T3 files are `AM` again: F3 below |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 5 | No user without a token, one token per user in the race |
| Architecture & patterns | 4 | Clear jobs: one class issues, one saves, one sends |
| Code quality | 4 | Short transaction, easy to read |
| Naming & structure | 3 | `DURATION` without a unit (F2) |
| Tests | n/a | T3 asks for none; database tests are in KAN-305 |
| Security | 3 | The token is in no log and no column, but the file sender is the default (F1) |
| Infrastructure | n/a | Not touched |
| Observability & ops | 4 | Fixed log lines with kind and user ID |
| Documentation & collaboration | 3 | Formatting (F3) |
| System architecture | 4 | Known gap: no outbox yet (KAN-305) |

## Findings

### F1. 🟠 The profile `local` is always on, so tokens are written to files everywhere (R11)
**Where**: `src/main/resources/application.yml:7-9`
**Category**: Security

**What's wrong**
```yaml
spring:
  profiles:
    active:
      - local
```
I started the service without any setting. The log says `The following 1 profile is active: "local"`, and the token was written to `target/local-mail/`.
R11 asks for the opposite: without a profile, `LoggingEmailSender` is active.

**Why it matters (explained)**
`application.yml` is packed into the JAR and goes to every environment. An environment variable `SPRING_PROFILES_ACTIVE` would replace the
value, but only if somebody sets it. If it is forgotten once on a server:
- Every token is on the disk in plain text. Whoever can read the folder can verify other people's email addresses. We store only the hash to avoid exactly this.
- The customers get no email, and there is not even a log line for it.

The rule is called *secure by default*: a forgotten setting may cost comfort, but never security.

**How to fix**
Delete the three lines. Switch the profile on only when you start the service on your computer:
```bash
SPRING_PROFILES_ACTIVE=local mvn spring-boot:run
```
In IntelliJ: *Run → Edit Configurations → Active profiles* → `local`. I checked your code without the profile `local`: the log line from R9 appears, and no file is written.

**Learn more**
- Spring Boot docs: "Profiles"; "Externalized Configuration" (which setting wins)
- OWASP: "Security by default"

### F2. 🟡 `DURATION = 24` doesn't say what it is (R8)
**Where**: `EmailVerificationService.java:13,21`
**Category**: Naming

**What's wrong**
```java
private static final int DURATION = 24;
... Duration.ofHours(DURATION)
```
The ticket asks for a constant with a name, of the type `Duration`. Here it is an `int`, and the name says neither "of what" nor "hours".

**Why it matters (explained)**
A number without a unit is a common cause of security mistakes. On Day 19, refresh tokens come with other lifetimes. If somebody thinks that 24 means
minutes or days, links are dead at once or valid for weeks, and nothing reports an error. The type `Duration` carries the unit itself.

**How to fix**
```java
private static final Duration TOKEN_LIFETIME = Duration.ofHours(24);
...
Instant.now().plus(TOKEN_LIFETIME)
```
Put the constant above the other fields.

**Learn more**
- `java.time.Duration`

### F3. 🟡 Two things are more public than needed, and formatting
**Where**: `NewRegistration.java:5`; `LocalFileEmailSender.java:16`; formatting in the changed files; Git staging area
**Category**: Code quality / Docs & collaboration

**What's wrong**
- `NewRegistration` is a `public` record in its own file, but only `RegistrationService` uses it. It also contains the **token**, and a record's
  automatic `toString()` prints all its fields. Nobody logs it today.
- `log` in `LocalFileEmailSender` is `public`. In your other classes it is `private`.
- Formatting: `userId,String token`, `issueToken(UUID userId){`, a `}` behind the `log.info` line in `LoggingEmailSender.java:22`, no empty line before
  `@Component` in `LocalFileEmailSender`, empty lines inside `RegistrationService`.
- `git status` shows `AM` for the three new files.

**Why it matters (explained)**
What is `public` gets used. One `log.info("created {}", created)` by a colleague, and the token is in the log. If the record is private, this
can only happen inside one class, and it is easy to see in a review.

**How to fix**
- Move the record into `RegistrationService` and delete the file:
```java
private record NewRegistration(UUID userId, String token) {
}
```
- Make `log` `private`, format with Ctrl+Alt+L, then run `git add` again and read `git diff --cached`.

**Learn more**
- *Effective Java*, item 15: "Minimize the accessibility of classes and members"

## Architecture review (whole application)
T3 fits the design. The email goes out after the commit, so nobody gets a link for a user who doesn't exist. One gap stays, and it is known: if the
service stops between the commit and the email, the user has a token but no email. The outbox and "send a new link" in KAN-305 solve it, and the two emails as
events are in KAN-296. No new system findings.

## Missing tests
T3 asks for none. Tests with a real database (race, rollback) are in KAN-305. The 15 existing tests pass.

## Structure & naming
| Where | Now | Better | Rule / why |
|---|---|---|---|
| `EmailVerificationService.java:13` | `int DURATION` | `Duration TOKEN_LIFETIME` | Name and unit (F2) |
| `registration/NewRegistration.java` | public, own file | private record in `RegistrationService` | Used in one class only (F3) |

## What you have to correct
1. **F1**: delete the three `profiles` lines in `application.yml`. Set the profile only when you start the service on your computer.
2. **F2**: `private static final Duration TOKEN_LIFETIME = Duration.ofHours(24);`
3. **F3**: move `NewRegistration` into `RegistrationService` as a private record, make `log` private, format, and run `git add` again.

## Advanced (out of scope, not blocking)
No new tickets.

## What you did well
- **`TransactionTemplate` around exactly two saves** (`RegistrationService.java:50-54`): I broke the token insert on purpose. The answer was 500, and no user
  was left behind.
- **The `catch` is outside the transaction** (`:55`): 80 requests in 10 races all got 200, although the database rejected 27 duplicates. The result was 10 users
  and 10 tokens.
- **BCrypt before and the email after the transaction** (`:35`, `:62`): the database connection is free during the slow work.
- **You moved the token out of `LoggingEmailSender`** into its own service: each class has one job now.
- **The log never shows the token** (`LoggingEmailSender.java:17`), although the method receives it.
- **`Files.writeString`** (`LocalFileEmailSender.java:23`): no line break, so the file's hash is the same as `token_hash`.

## Requirements checklist
- [x] **R1** Order: hash, look up, begin, user, token, commit, email — `RegistrationService.java:34-62`
- [x] **R2** No token, no user — broken insert: 500, 0 users, no file
- [x] **R3** BCrypt and email outside the transaction
- [x] **R4** Email conflict caught outside, everything else stays a 500 — both tested
- [x] **R5** A known email gets no new token — still 1 token
- [x] **R6** Eight requests at once: one user, one token, 200 for all — 10 rounds
- [x] **R7** Same answer as before, without the token
- [ ] **R8** Named constant of the type `Duration` — F2; the 24 hours themselves are right (`23:59:59.98`)
- [x] **R9** Token in no log line and no column — 0 hits in the log
- [x] **R10** `LocalFileEmailSender`: 43 characters, right path, right log line
- [ ] **R11** Exactly one sender, without a profile the logging one — one sender is active, but the default is the wrong one, F1

**Verify** (in the copy; not yet run on your own database)
- [x] Two equal answers, 1 token, 43 characters, same hash, about 24 hours, 0 log hits
- [x] Race and broken insert
- [ ] Start without `SPRING_PROFILES_ACTIVE`: log line and no file — F1

**Parent DONE WHEN**: none belongs to T3 alone. T5 can now test "older than 24 hours".

## Production-readiness gaps
A real email provider, an outbox and a way to send a new link (KAN-305).

## Learning plan from this review
1. **Secure by default** (F1): the most important rule for configuration. Resource: Spring Boot docs, "Externalized Configuration".
2. **Transactions in Spring**: you used `TransactionTemplate` correctly; now read how `@Transactional` does the same with a proxy. Resource: Spring docs, "Transaction Management".
3. **Transactional outbox**: what is missing between the commit and the email. Resource: microservices.io, "Transactional outbox".

## Questions to reflect on
1. You use `save` and no longer `saveAndFlush`. When does the database now see the `INSERT`, and why does the `catch` still work?
2. Eight requests are in the race. What happens to the tokens of the seven that lose?
3. The service stops exactly after the commit. What does the customer see, and how can they go on?
