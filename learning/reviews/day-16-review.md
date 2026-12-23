# Code Review: Day 16 — IAM User Registration (KAN-32), work in progress
**Date**: 2026-12-23 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 3 (plus V001, compose and the related docs)

Scope: the uncommitted work on top of `1e9d28f`: `services/iam-service/pom.xml`, `IamServiceApplication.java`, `application.yml`.
Only **T0 and T1** have been started. T2–T6 (entity, validation, registration, test, docs) have no files yet, so this review can't
judge them. There are no earlier Day 16 reviews.

## Summary
**Verdict**: 🔴 Needs rework before the first commit; the day is not finished
**DONE WHEN**: 0/4 met (T2–T6 not started) · **T1 requirements**: 7/10 met
**Findings**: fix now 🔴 1 · 🟠 1 · 🟡 1 · advanced 🟡 1 · 🔵 1

The project setup is right: correct Spring Boot 4 starters, correct scopes, and it builds and starts. All T1 problems are in
one 17-line file, `application.yml`. The biggest risk is the real database password in it: the repo is public, so one
`git add .` and a push would publish it. **It has not been committed**, so this is still cheap to fix. The most important
lesson is F2: Spring silently ignores a setting it doesn't know, so "it starts" doesn't mean "it uses my settings".

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | n/a | No business code yet |
| Architecture & patterns | 4 | Spring Data JPA for IAM and Flyway as the only owner of the schema, as in ADR-009 and ADR-010 |
| Code quality | 3 | Good pom; settings under the wrong key (F2) |
| Naming & structure | 4 | Package `com.banking.iam` fits the plan; the branch name is broken (F3) |
| Tests | n/a | T5 not started |
| Security | 1 | Real password in a file about to be committed (F1); listens on every network interface (F2) |
| Infrastructure | 4 | Nothing changed; Postgres itself is bound to 127.0.0.1 |
| Observability & ops | 3 | Health endpoint works; metrics are deferred |
| Documentation & collaboration | 3 | T6 not started; unrelated files in the working tree |
| System architecture | 4 | Fits the design; one gap in the registration flow (F5) |

## Findings

### F1. 🔴 The real database password is in `application.yml`
**Where**: `services/iam-service/src/main/resources/application.yml:10`
**Category**: Security

**What's wrong**
`password:` holds a literal 48-character value. It is identical to `IAM_DB_PASSWORD` in your `infrastructure/docker/.env`, so it
is a working credential. T1 asks for "password from the environment with no default value", and `CLAUDE.md` says never to hardcode
secrets. I searched the whole Git history: the value is **not** in any commit.

**Why it matters (explained)**
A secret and the code have different readers. Code is copied to every laptop, CI server and, here, a public GitHub page. Once a
secret is pushed, deleting the line doesn't help: it stays in the history, and bots scan public repos all the time.
Scenario in a bank: the same habit with a production password → someone finds it → they can read every customer's name, birth
date and password hash → the bank must report a data breach. The file is also packed into the JAR, so everyone who gets the
artifact gets the password. Your Postgres listens only on 127.0.0.1, which limits the damage today, but the rule is the same.

**How to fix**
```yaml
    password: ${IAM_DB_PASSWORD}
```
1. Load the variable before starting: `set -a; source infrastructure/docker/.env; set +a`. In IntelliJ, put it in the run
   configuration's environment variables and don't share that configuration.
2. Before you commit, look at `git diff --staged` for the value.
3. You don't have to change the password, because it was never committed. If it ever is: **change the password first**, then clean the history.

Good to know: if the variable is missing, Spring doesn't say so. It sends the text `${IAM_DB_PASSWORD}` as the password, and you
see `password authentication failed for user "iam_user"` (tried). If you get that error, check the variable first. Don't
"fix" it with a default like `${IAM_DB_PASSWORD:secret}`.

**Learn more**
- The Twelve-Factor App, "Config"; OWASP Secrets Management Cheat Sheet
- ADR-008 in `DECISION.md`

### F2. 🟠 `server` is under `spring`, so port 8001 and the localhost limit are ignored
**Where**: `services/iam-service/src/main/resources/application.yml:3-5`
**Category**: Code quality / Security

**What's wrong**
```yaml
spring:
  server:            # becomes spring.server.port, which Spring doesn't know
    address: ...
    port: 8001
```
In YAML, the indentation is part of the name. The keys are `server.port` and `server.address`, at the top level.

**Why it matters (explained)**
Spring ignores unknown keys without a warning and uses its defaults: port **8080** on **all** network interfaces. I checked it twice:
- Your own running application listens on `*:8080` and answers `/actuator/health` there. Changing the number from 8080 to 8001,
  as you did after starting it, has no effect.
- A fresh start of your current file fails with "Port 8080 was already in use", although it says 8001.

What this means: the gateway and Prometheus look for IAM on 8001 and find nothing. A second service with the same mistake can't
start. And `*` means that everyone in the same Wi-Fi can reach the service. Today that is only the health check; after T4 it is
the registration endpoint, without a gateway or rate limit in front. In a bank, this kind of mistake is a typical cause of "internal"
services that turn out to be open to the network.

**How to fix**
```yaml
server:
  address: ${SERVER_ADDRESS:127.0.0.1}
  port: 8001

spring:
  datasource:
    # ... as before
```
Stop the old process on 8080, start again and check the result, not the file:
```bash
ss -ltn | grep 8001                          # must show 127.0.0.1:8001, not *:8001
curl -s localhost:8001/actuator/health       # {"status":"UP"} is part of the answer
```
I tried this layout in a copy: it listens only on 127.0.0.1, health is `UP`, and Flyway migrates an empty database to version 001.
While you are in the file, remove the empty line after `spring:` and end it with a newline.

**Learn more**
- Spring Boot: "Common Application Properties" (search for `server.port`) and "Externalized Configuration"
- IntelliJ marks unknown keys in `application.yml`: a grey or yellow key is worth a look

### F3. 🟡 The branch name is two names glued together
**Where**: branch `feature/KAN-32-day-16-user-registrationfix/dec-test`
**Category**: Collaboration

**What's wrong**
T0 asks for `feature/KAN-32-day-16-user-registration`. The rest, `fix/dec-test`, looks like a second name pasted onto it.

**Why it matters (explained)**
Teams and tools find work through branch names: Jira links, CI rules such as `feature/*`, and the reviewer who looks for your branch.
This one says "feature" and "fix" at once. The branch isn't on GitHub yet, so renaming affects nobody.

**How to fix**
```bash
git branch -m feature/KAN-32-day-16-user-registration
```

**Learn more**
- "Project Tracking" in `CLAUDE.md`; `git help branch`, option `-m`

### F4. 🔵 Advanced (KAN-287): Two Flyway versions work on the same history table
**Where**: `services/iam-service/pom.xml:21`, `:75`, `:86`
**Category**: Code quality

**What's wrong**
The Maven plugin uses Flyway 13.13.0. The service gets 12.4.0 from Spring Boot 4.1.4. The plan told you to keep the plugin, so
this is not your mistake.

**Why it matters (explained)**
Both read and write `flyway_schema_history`. It works today: I applied V001 with 13.13.0, and the service with 12.4.0 accepted it.
But a later plugin version could write something the older library refuses, and then the service doesn't start during a deployment.

**How to fix**
Use `${flyway.version}` from the Spring Boot parent for the plugin and its PostgreSQL dependency, and delete `flyway-plugin.version`.

**Learn more**
- Maven dependency management and BOMs; `docs/patterns/database-migrations.md`

## Architecture review (whole application)
Your setup fits the system: IAM has its own database and user, only Flyway changes the schema, and the REST contract exists before
the code. I looked at this from the IAM side (system overview, communication and event docs, ADRs, service overviews, compose), mainly
for what touches registration; this was not a new full audit of the other services. Known gaps are already recorded in KAN-286:
the outbox for `user.created`, separate database users for migration and runtime, Vault, and the outdated "Spring Boot 3.2+" in the docs.
One gap is new:

### F5. 🟡 Advanced (KAN-288): An attacker can register a victim's email first
**Where**: `docs/api/core-endpoints.md` (endpoint 1), KAN-283, Day 17 in `learning/ENTERPRISE_ROADMAP.md`
**Category**: Architecture (system)

**What's wrong**
The password is chosen before anyone has proved that they own the email. The link proves the email, but not that the same person
chose the password. This is a gap in the plan, not in your code.

**Why it matters (explained)**
The attack is called *account pre-hijacking*:
```mermaid
sequenceDiagram
    Attacker->>IAM: register maria@example.com, attacker's password
    IAM->>Maria: "Verify your email"
    Maria->>IAM: clicks the link
    Note over IAM: user is active, with the attacker's password
    Attacker->>IAM: login works
```
There is a second effect: if Maria ignores the link and registers herself, her address is "known". Nothing changes, and she can't continue.

**How to fix**
Recommended: let the customer choose the password **after** the email link, and delete users who never verify. The alternatives,
their trade-offs and an ADR outline are in the ticket. Nothing changes for T4 today. Read the ticket before you start Day 17, because it
affects that design.

**Learn more**
- "Pre-hijacked accounts", Sudhodanan and Paverd, USENIX Security 2022

| Issue | Files / docs / ADRs to change | Ticket | Priority |
|---|---|---|---|
| Pre-hijacking | `core-endpoints.md`, IAM overview, new ADR | KAN-288 | Decide before go-live, ideally with Day 17 |

## Missing tests
T5 owns today's unit test and isn't started. Tests with a real database (endpoint, race, migration) are already in KAN-286, so there is
no new ticket.

## What you have to correct
1. **F1**: `application.yml:10` → `password: ${IAM_DB_PASSWORD}`. Do this before any `git add`.
2. **F2**: move `server:` to the top level, restart, and check that `ss` shows `127.0.0.1:8001`.
3. **F3**: rename the branch.

Then continue with T2 → T6. They are open work, not review findings.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-287 | F4 | One Flyway version for plugin and service |
| KAN-288 | F5 | Account pre-hijacking |

## What you did well
- **The right Spring Boot 4 starters** (`pom.xml:28`, `:46`): `webmvc` and `spring-boot-starter-flyway`. Most tutorials still show the old
  names, and with only `flyway-core` no migration would run.
- **No versions on the dependencies**: the parent chooses versions that were tested together. You also removed your own
  `postgresql.version`, and the plugin now uses the parent's value.
- **Correct scopes**: `postgresql` is `runtime`, so your code can't use driver classes by accident; the test starter is `test`.
- **Only `spring-security-crypto`**, not the whole security starter. You avoided the 401 pitfall from the plan.
- **`ddl-auto: validate` and `open-in-view: false`** (`application.yml:13-14`): Hibernate never changes the schema, and no database
  connection is held while the response is written.

## DONE WHEN checklist
**Story**
- [ ] Register returns 200 and creates a `pending_verification` user — T4 not started
- [ ] BCrypt hash at cost 12 in the row — T4 not started
- [ ] Same response for a known email — T4 not started
- [ ] Weak password gives 400 with an RFC 7807 body — T3 not started

**T0 (KAN-279)**
- [ ] Branch name — F3
- [x] Postgres is running and V001 is applied — `flyway_schema_history` has version 001, successful

**T1 (KAN-280)**
- [x] Parent 4.1.4, Flyway plugin kept — `pom.xml:7-12`, `:74`
- [x] All nine dependencies with the right scopes — `pom.xml:24-65`
- [x] `spring-boot-maven-plugin` — the build creates a JAR that starts
- [ ] Port 8001 — F2, it uses 8080
- [ ] Reachable only from your machine — F2, it listens on `*`
- [x] Database on port 5433 as `iam_user` — `application.yml:8-9`
- [ ] Password from the environment — F1
- [x] `ddl-auto: validate` — `application.yml:13`
- [x] `open-in-view: false` — `application.yml:14`
- [x] JSON in snake_case — tried in a copy: `first_name` goes in and comes out

Verify line of T1: **not met**, `localhost:8001` doesn't answer. The Flyway line with version 001 does appear.

**T2–T6**: not started.

## Before you commit
- `.idea/misc.xml` has changes from your IDE, and `.claude/skills/review-code/SKILL.md` isn't part of this story. Leave both out of the
  KAN-32 commit, or give them their own.
- Add files by name, not with `git add .`.
- Suggested message once F1 and F2 are fixed: `KAN-280 feat(iam): bootstrap Spring Boot service`

## Production-readiness gaps
Vault for the database password, metrics, a non-root container image and separate database users: all in KAN-286.

## Learning plan from this review
1. **Where Spring reads settings, and in which order**: explains F1 and F2. Resource: Spring Boot, "Externalized Configuration".
2. **Network interfaces: `127.0.0.1` and `*`**: decides who can reach a service. Resource: `man ss`, then try both.
3. **Handling secrets**: a daily task in any bank. Resource: OWASP Secrets Management Cheat Sheet.
4. **`AttributeConverter` for enums**: you need it next, in T2. Two enums with the same translation code are a good case for one
   small generic base class. Resource: Jakarta Persistence, `AttributeConverter`.

## Questions to reflect on
1. You changed the port from 8080 to 8001 and nothing happened. Which command would have shown you that in five seconds?
2. If the password had been pushed yesterday and you delete the line today, who can still read it?
3. Why is it better that the service doesn't start without a password than that it uses a default?
4. In T4 you hash the password before looking up the email. What could an attacker measure if you did it the other way round?
