# Project Skills — How to Use

Two Claude Code skills support the 120-day roadmap (`learning/ENTERPRISE_ROADMAP.md`):

| Skill | What it does | Output |
|-------|--------------|--------|
| `/day-task` | Builds a production-grade learning + task plan for a roadmap day | `learning/tasks/day-NN.md` |
| `/review-code` | Reviews your code, infra and the whole architecture as a fintech architect / Java tech lead | `learning/reviews/day-NN-review.md` |

Skills live in `.claude/skills/<name>/SKILL.md`. Claude Code loads them automatically when you
start it from this repo's root folder.

---

## Daily workflow

```text
1. /day-task            → read learning/tasks/day-NN.md (Learn → Design → Build)
2. Research + design    → answer the "Check your understanding" questions
3. Write the code       → type it yourself, commit in small steps
4. /review-code N       → read learning/reviews/day-NN-review.md
5. Fix findings         → 🔴 and 🟠 first, then 🟡
6. /review-code N       → re-review (saved as day-NN-review-v2.md)
7. Tick the day in learning/PROGRESS_TRACKER.md
```

---

## `/day-task` — generate the day's plan

### Usage

```text
/day-task              # next unchecked day, basic 2-hour plan
/day-task 4            # a specific day, basic 2-hour plan
/day-task 4 advanced   # full enterprise-depth plan (after the project is done)
```

You can also ask in plain words: "plan day 7", "what should I do next?".

### Basic mode (default) — `learning/tasks/day-NN.md`

A plan that fits in **2 hours**: short Learn section (key concepts, research questions, a few
links), Build tasks whose estimates add up to ≤ 120 min, DONE WHEN, a few pitfalls, and a
one-line list of what was deferred. Deferred items are collected in `learning/tasks/ADVANCED_BACKLOG.md`.

### Advanced mode — `learning/tasks/advanced/day-NN-advanced.md`

The full plan below, meant for a second pass once the 120-day project is complete.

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
- If `learning/tasks/day-NN.md` already exists, Claude asks before overwriting it.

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

Each finding has: **Where** (`file:line`) → **What's wrong** → **Why it matters** (concept +
failure scenario) → **How to fix** → **Learn more**. The report also has a scorecard, an
architecture review, a missing-tests table, what you did well, the DONE WHEN checklist,
production-readiness gaps, a learning plan and reflection questions.

### Tips

- The review never edits your code. It only writes the report.
- Earlier reports are kept (`-v2`, `-v3`…), so you can see your progress.
- Commit before reviewing. Then you can run `/review-code HEAD~1..HEAD` for a focused review.
- If an architecture finding asks for a decision, write a new ADR in `DECISION.md`.

---

## Folders

```text
.claude/skills/day-task/SKILL.md      # plan generator instructions
.claude/skills/review-code/SKILL.md   # reviewer instructions
learning/tasks/                       # generated day plans
learning/reviews/                     # generated review reports
```

## Customising

Edit the `SKILL.md` files to change behaviour, for example the report sections, the severity
levels or the checklist. Changes take effect in the next Claude Code session (or after `/clear`).
