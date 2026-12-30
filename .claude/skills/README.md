# Project Skills — How to Use

Three Claude Code skills support the 120-day roadmap (`learning/ENTERPRISE_ROADMAP.md`).
From Day 6 the project is run in **Jira**: plans and tasks are tickets, not files. Code reviews
are Markdown files in `learning/reviews/`; only advanced (out-of-scope) review findings become
Jira tickets. Days 1–5 keep their plan files in `learning/tasks/` as history.

| Skill | What it does | Output |
|-------|--------------|--------|
| `/jira` | Acts as the project manager: creates tickets, sprints and releases, reports progress and risks | Jira board + `learning/jira-backup/` |
| `/day-task` | Builds a learning + task plan for a roadmap day | The day's Jira story: one complete ticket |
| `/review-code` | Reviews your code, infra and the whole architecture as a fintech architect / Java tech lead | Jira tickets linked to the day's story |

Skills live in `.claude/skills/<name>/SKILL.md`. Claude Code loads them automatically when you
start it from this repo's root folder.

---

## Daily workflow

```text
1. /jira                → stand-up: sprint status, what is next, risks
2. /day-task            → one ticket with the requirements and API contract;
                          the contract is also in docs/api/core-endpoints.md
3. Write the code       → move the story to In Progress and build the whole day;
                          commit as: KAN-42 feat(vault): add seed script
4. /review-code N       → story moves to In Review; findings become tickets linked to it.
                          Findings on topics the plan deferred go to the day's advanced
                          backlog ticket and do not block the day
5. Fix findings         → 🔴 and 🟠 first, then 🟡
6. /review-code N       → re-review: fixed tickets are closed, new ones added
7. Move the story to Done, commit learning/jira-backup/
```

A sprint holds **4 new roadmap days plus 1 day for review fixes and catch-up**.

At the end of a week `/jira close` closes the sprint and `/jira plan` fills the next one; when a
whole phase is Done, `/jira release` ships it.

---

## `/jira` — the project manager

### First-time connection

1. In Jira: Project settings → Features, turn on **Sprints** and **Releases**.
2. Create an API token: Atlassian account → Security → API tokens.
3. Save the connection details **outside the repo**:

   ```bash
   mkdir -p ~/.config/banking-jira && chmod 700 ~/.config/banking-jira
   cat > ~/.config/banking-jira/env <<'EOF'
   JIRA_BASE_URL=https://<your-site>.atlassian.net
   JIRA_EMAIL=<your Atlassian login email>
   JIRA_API_TOKEN=<the token>
   JIRA_PROJECT_KEY=KAN
   JIRA_BOARD_ID=1
   EOF
   chmod 600 ~/.config/banking-jira/env
   ```

4. Check it: `.claude/skills/jira/jira.sh whoami`, then run `/jira setup` once.

The site name, email and token must never appear in a tracked file. Tickets are referred to by
key only.

### Usage

```text
/jira            # check: stand-up report, fixes whatever is missing, refreshes the backup
/jira setup      # once: 5 releases, the epics, 120 day stories (asks before creating)
/jira plan       # create and fill the next sprint (4 roadmap days + 1 catch-up day)
/jira close      # close the sprint, carry over unfinished work, short retrospective
/jira release    # mark a finished phase as released, with release notes
/jira backup     # export only
```

Plain words also work: "check Jira", "plan the sprint", "what's the status?".

### How the board is organised

| Jira | Meaning |
|------|---------|
| Release | A roadmap phase (`v0.1 Foundation` … `v1.0 Production Ready`) |
| Epic | A roadmap group (Foundation, IAM Service, Ledger Service, …) |
| Story `Day N: …` | One roadmap day, labelled `day-NN` |
| Sub-task `T1. …` | One task of the day's plan (Days 6–17 only; later days have one ticket) |
| Ticket labelled `review` | An older review finding (before review findings moved to the chat); closed as they are fixed |
| Ticket labelled `advanced` | Post-project work for a day, kept in the backlog |
| Sprint | One week: 4 new roadmap days + 1 review and catch-up day |

### Backup

Every run exports the board to `learning/jira-backup/` (`issues.json` with every ticket, and a
readable `BOARD.md`). Commit it with your work. If the Jira site is ever lost, the tickets can
be recreated from this folder, and it shows your tracked progress to anyone reading the repo.

---

## `/day-task` — generate the day's plan

### Usage

```text
/day-task              # next unchecked day, basic 2-hour plan
/day-task 4            # a specific day, basic 2-hour plan
/day-task 4 advanced   # full enterprise-depth plan (after the project is done)
```

You can also ask in plain words: "plan day 7", "what should I do next?".

### Basic mode (default) — the day's Jira story

A plan that fits in **2 hours**. The story description holds a short Learn section (key
concepts, research questions, a few links), DONE WHEN, a few pitfalls and a one-line list of
what was deferred. It also holds the whole specification: flow, API contract, numbered
requirements, examples and verify commands. There are no sub-tasks.
The deferred list is also saved on a backlog ticket, `Day N (advanced): <title>`.

### Advanced mode — a separate ticket in the backlog

The full plan below, meant for a second pass once the 120-day project is complete. It goes on
the day's advanced ticket (labels `advanced`, `adv-day-NN`, epic `Advanced Pass`), which is
linked to the day's story and is never put in a sprint until you ask. The day's story stays
as it was.

| Part | Contents |
|------|----------|
| 1. Learn | Concepts, how real banks/fintechs do it, regulation (PCI DSS, SOX, GDPR, PSD2, AML/KYC…), production failure modes, best practices and anti-patterns, trade-offs, research questions, resources, self-check questions |
| 2. Design | Diagram, data model, REST/gRPC/Kafka contracts, non-functional requirements, threat model |
| 3. Build | **Core** tasks (~2h, meets DONE WHEN), then **Hardening** tasks (tests, observability, security, resilience, ops, docs). Each has paths, requirements, production bar, hints, and a verify command |
| 4–9 | Banking rules for the day, production-readiness checklist, DONE WHEN with commands, pitfalls, stretch goals, reflection |

### Tips

- The full production path is usually more than 2 hours. Do the Core path first, and spread the
  Hardening tasks over the next sessions.
- The plan gives hints, not full code, so you build muscle memory by typing it yourself.
- If the story already has a plan, Claude asks before replacing it.

---

## `/review-code` — production-grade review

### Usage

```text
/review-code              # uncommitted changes + new files
/review-code 3            # everything produced for roadmap day 3 (+ its DONE WHEN)
/review-code services/ledger-service      # a file or folder
/review-code infrastructure/docker        # infra works too
/review-code HEAD~3..HEAD                 # a commit range
```

Plain words also work: "review my code", "review day 5", "check the kafka setup".

### What it checks

- **Banking correctness**: BigDecimal money, double-entry, balance types, locking, idempotency, sagas, outbox, audit
- **Architecture & design patterns**: ADR-010 data access, layering, Hexagonal, Repository, Strategy, State machine, Outbox, Saga, Value Objects, SOLID
- **Java / Spring Boot quality**: Java 21 idioms, injection, `@Transactional`, exceptions → RFC 7807, validation, performance
- **Naming**: packages, classes, methods, REST paths, DB tables/constraints, Flyway files, Kafka topics, proto, env vars
- **Tests**: unit, Testcontainers integration, concurrency, idempotency, saga compensation, naming and structure
- **Security**: secrets, JWT, access to other users' data (IDOR), SQL injection, PII masking, CVEs
- **Infrastructure**: Docker/Compose/K8s/Kafka/DB settings, with each dev-only shortcut flagged
- **Observability & ops**: structured logs, metrics, tracing, timeouts, retries, graceful shutdown
- **Collaboration**: Javadoc, OpenAPI docs, ADRs, README, commit messages, change size
- **Whole-application architecture** (every time): service boundaries, data ownership, money flow
  end to end, security architecture, resilience, consistency between docs and ADRs, gaps vs
  industry practice. It reports these even when they are outside the files you changed.

### Reading the report

| Severity | Meaning | Action |
|----------|---------|--------|
| 🔴 Critical | Money loss, data corruption, security or compliance breach | Fix before anything else |
| 🟠 Major | Likely production incident, rule/ADR violation, missing money-path tests | Fix this session |
| 🟡 Minor | Maintainability, naming, docs | Fix before the day is closed |
| 🔵 Suggestion | Polish or alternatives | Optional |

Each 🔴, 🟠 and 🟡 finding is its own ticket with: **Where** (`file:line`) → **What's wrong** →
**Why it matters** (concept + failure scenario) → **How to fix** → **Learn more**. A comment on
the day's story holds the scorecard, suggestions, architecture review, missing-tests table,
what you did well, the DONE WHEN checklist, production-readiness gaps, a learning plan and
reflection questions.

### Tips

- The review never edits your code. It only creates and updates tickets.
- A re-review closes the tickets you fixed and adds a new comment, so you can see your progress.
- Commit before reviewing. Then you can run `/review-code HEAD~1..HEAD` for a focused review.
- If an architecture finding asks for a decision, write a new ADR in `DECISION.md`.

---

## Folders

```text
.claude/skills/jira/SKILL.md          # project-manager instructions
.claude/skills/jira/jira.sh           # Jira API wrapper used by all three skills
.claude/skills/day-task/SKILL.md      # plan generator instructions
.claude/skills/review-code/SKILL.md   # reviewer instructions
learning/jira-backup/                 # exported copy of the Jira board
learning/reviews/                     # code reviews (all days)
learning/tasks/                       # plans for Days 1–5 (history)
~/.config/banking-jira/env            # Jira connection details (outside the repo)
```

## Customising

Edit the `SKILL.md` files to change behaviour, for example the report sections, the severity
levels or the checklist. Changes take effect in the next Claude Code session (or after `/clear`).
