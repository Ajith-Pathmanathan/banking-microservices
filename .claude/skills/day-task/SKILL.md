---
name: day-task
description: Generate a task and learning plan for a roadmap day of the banking-microservices project and put it on the day's Jira story as one complete ticket (requirements and API contract, no sub-tasks). Default is a focused 2-hour BASIC plan (core concepts + tasks that meet DONE WHEN); "advanced" gives the full enterprise-depth plan (regulation, hardening, failure modes). Use when the user asks for "today's task", "plan day N", "generate tasks for day N", or "what should I do next".
argument-hint: "[day-number] [advanced]  (omit the day to use the next roadmap day that is not Done in Jira)"
---

# Generate a day plan

Two modes:

- **Basic (default)** — the user has **2 hours per day** and wants to learn the basics first,
  finish the 120-day project, and only then come back for production depth. The plan must fit
  in 2 hours: the essential concepts and the tasks that meet the roadmap's DONE WHEN, nothing
  more. Everything advanced is listed (one line each) as deferred, not taught.
- **Advanced** (`$ARGUMENTS` contains `advanced`) — the full enterprise-depth plan, for the
  pass after the project is done. See "Advanced mode" below.

In both modes it is a hands-on learning project: explain and guide, but do **not** hand over
complete implementations. Signatures, schemas, config keys, CLI commands and ≤10-line
illustrative snippets are fine; full classes and method bodies are not.

## 1. Pick the day and mode

- If `$ARGUMENTS` holds a number, use that day. Otherwise use the lowest-numbered roadmap
  story that is not Done in Jira:
  `.claude/skills/jira/jira.sh search 'project = <KEY> AND labels = roadmap AND statusCategory != Done'`
  (the project key is in the wrapper's config; `jira.sh meta` prints it).
- If Jira has no roadmap stories yet, tell the user to run `/jira setup` first and stop.
- Days 1–5 already have their plan in `learning/tasks/day-NN.md`. If the picked day is one of
  them and that file exists, point the user to the file and stop; publish it to Jira only if
  the user asked for that day by number.
- Mode is `advanced` if `$ARGUMENTS` contains that word, else basic.
- Tell the user which day and mode you picked in one line.

## 2. Gather context

1. The day's section in `learning/ENTERPRISE_ROADMAP.md` (`grep -n "Day N:"`, read to the next `---`):
   Goal, Theory, Task, Research Questions, DONE WHEN.
2. The docs the day touches: `docs/services/<service>/overview.md`, `docs/patterns/*.md`,
   `docs/architecture/*.md`, `docs/infrastructure/**`. Advanced mode also reads
   `docs/security/security-overview.md`, `docs/testing/testing-strategy.md`,
   `docs/FINTECH_ARCHITECT_REVIEW.md`.
3. Applicable ADRs in `DECISION.md` (always ADR-010 when a data layer is involved).
4. Current repo state in `services/`, `shared/`, `infrastructure/`: what exists, what this day
   builds on, which prior deliverables are missing (these become step 0 — in basic mode only
   the ones today's tasks truly need; the rest go to the deferred list).
5. Use WebSearch when you need current facts (latest stable versions, vendor docs; in advanced
   mode also regulation and CVEs). Prefer primary sources and cite them in Resources.

## 3a. Basic mode (default) — write the plan

**Where the plan goes: Jira, not a file.** From Day 6 onward nothing is written to
`learning/tasks/`. (Days 1–5 keep their existing files.) Build the plan with the structure
below, then publish it as described in section 4.

```markdown
# Day N: <title>

**Goal**: <one sentence>
**Why a bank cares**: <1–2 sentences>
**Prerequisites**: <prior-day deliverables, ✅/❌>
**Time**: ~2h (task estimates add up to ≤ 120 min)
**Advanced version**: run `/day-task N advanced` after the project is done.

## Part 1 — Learn (≤15 min read)
6–10 bullets: only the concepts needed to do today's tasks, each defined in plain words.
The roadmap's research questions (answer in 2–3 lines each). 3–4 resource links, official docs first.

## Part 2 — Build
**One specification for the whole day** (section 3c), with the parts for the day's help level
(section 3d). The API contract is one part of it. Not split into tasks.
Then **Suggested order**: 3–6 one-line steps with minutes, summing to ≤ 120 min. It is only a
route through the work: no requirement, name or limit may appear there and nowhere else.

## Part 3 — DONE WHEN
The roadmap checklist (trim items that belong to deferred work and say so).

## Part 4 — Pitfalls
3–5 mistakes people actually hit on this exact task.

## Deferred to the advanced pass (after the project)
One line listing the skipped topics (hardening, extra tests, regulation, runbooks, ADRs, …).
```

Basic-mode rules:
- **One ticket per day, no sub-tasks** (from Day 18, the user's choice). Split into small tickets,
  the day felt like a puzzle: the user saw pieces, not the feature. Now they read the whole
  requirement, build the whole feature, then get one review and learn from their own mistakes.
- **A short day, not a short spec.** The 2-hour limit cuts the number of requirements, never the detail of
  a requirement. What the user has to work out alone is decided by the help level (section 3d), not
  by lack of time. `/review-code` checks the code against the same ticket.
- **Fit in 2 hours.** Add up the estimates before writing; if over 120 min, cut scope (move it
  to Deferred) rather than squeezing estimates.
- Keep the baseline habits that cost nothing: exact image tags (no `latest`), secrets from
  `.env` via `${VAR:?}`, ports bound to `127.0.0.1`, and the CLAUDE.md banking rules
  (BigDecimal money, double-entry, idempotency, ADR-010 data access) whenever the day touches them.
- No sections on regulation, failure-mode tables, threat models, trade-off matrices, production
  checklists or stretch goals — those belong to advanced mode.
- Deferred items go on the story as a final "Deferred to the advanced pass" section **and**
  onto the day's advanced backlog ticket (section 4a). Do not add rows to
  `learning/tasks/ADVANCED_BACKLOG.md` for Day 6 and later.
- Finish with a short chat summary: day, story key, requirement count and total minutes, where the contract is, what was
  deferred, missing prerequisites.

## 3c. The specification (complete form)

In basic mode there is one specification for the day, on the story. In advanced mode there is one
per task. The user codes from the ticket and the review checks against it. So everything a review could
later demand as "fix now" must already be written there. Write these parts in this order; leave out
a part that doesn't apply (a docs task has no API contract), never leave it half filled.

1. **Goal**: one sentence, what works afterwards that didn't before.
2. **Files**: table of exact path, new or change, and what goes in. Check paths against the repo:
   a test sits in the same package as the class it tests.
3. **API contract** (the task touches an endpoint). `docs/api/core-endpoints.md` and
   `docs/api/api-standards.md` are the source: copy from them, name the section, and if they are
   missing something or wrong, say so and correct them.
   In basic mode at levels 1–3, **the contract doc comes first**: write or correct the endpoint in
   `core-endpoints.md` (and new problem types in `api-standards.md`) before publishing the ticket,
   and tell the user what changed. The ticket names the section and holds the same contract. If the
   two ever differ, the doc wins. At level 4 the user writes the doc.
   - Method, path, who may call it, headers (idempotency key: required, or why not)
   - Request: JSON example, and a table: field, type, required, rule with exact limits, error message
   - Success: status, headers, JSON example, and where each value comes from
   - **Errors**: a table with **every** status this endpoint can return: status, `type`, `title`, when,
     what the caller must not learn. One complete JSON error example. Mark the errors that another
     day or the gateway delivers.
4. **Data contract** (the task touches a table, event, proto or cache): columns with type, nullability,
   default and constraint names; event type, topic, key and fields; what is written in one transaction.
5. **Requirements**: a numbered list **R1, R2, …**. Each is one testable statement with exact values
   ("BCrypt cost 12", not "a secure hash"). Cover, where they apply:
   - normal case, and the order of the steps when it matters
   - every rejected case and what happens to the data then
   - limits: minimum, maximum, empty, null, upper and lower case, bytes or characters
   - repeated and simultaneous requests
   - transaction boundary: what is inside, what must be outside
   - security: what is never returned and never logged
   - logging: level, exact fields, one example line
6. **Names**: the classes and public method signatures other tasks or the review rely on, with return
   types. Signatures only, no bodies.
7. **Examples to check against**: a table: input or situation → expected response → expected row or
   log line. At least one row for each R. Values must be real; try them out when possible.
8. **Not in this task**: what is left out on purpose, and which day or advanced ticket has it.
9. **Hint**: the one or two non-obvious things. No full solution.
10. **Verify**: copy-and-paste commands with the expected output, and which R each one proves.
11. **Ready for review**: a checklist with one line per R, plus "names and paths as above", "no unused
    code or imports", "commit message starts with the ticket key".

**Check before publishing** (level 1 and advanced mode; section 3d): could somebody who has only this ticket write the code, without asking
a question or guessing a name, a limit, a status or a message? If not, add what is missing.
Two requirements that look alike but differ (a database value and an API value) get a sentence saying so.

Say each thing once. Before the requirements, describe the whole flow in 5–10 numbered steps, from
the request to the response, so the user sees how the parts fit together.

## 3d. How much help the ticket gives (basic mode)

The user is training for real work, where tickets are incomplete. So the help goes down with the
roadmap day. Section 3c describes level 1; the higher levels leave parts out **on purpose**.

| Level | Days | The ticket contains | The user writes |
|---|---|---|---|
| 1 | up to 30 | All parts of section 3c | Code |
| 2 | 31–60 | Goal, files, API and data contract, requirements, not in this task, verify | Names, examples and test cases |
| 3 | 61–90 | Goal, business rules, API contract, not in this task | Files, data contract, requirements R1…, names, examples, verify |
| 4 | 91–120 | A short request as from a product owner: who needs what, why, and DONE WHEN | Everything else, API contract included |

- Put the level in the story header: `Help level: 2 of 4`.
- From level 2, the ticket ends with **"Your part"**: the parts the user has to write before coding,
  as empty headings to fill in on the ticket. Don't fill them in, and don't publish the answers elsewhere.
- **Never leave out silently** what can cause money loss, a security hole or a broken project rule
  (`CLAUDE.md`, ADRs). At levels 3 and 4, ask it as a question: "What happens if this request arrives twice?"
- When the user asks to check their part ("check my requirements for KAN-x"), review it before they code:
  name what is missing as questions first, and give the answer only if they ask for it.
- Time to write "Your part" counts towards the 120 minutes.
- If the user asks for more or less help, use that level for the day and say so in the header.

## 3b. Advanced mode — write the plan

Publish to the day's **advanced backlog ticket** (section 4a), not to the day's story: Parts
1–2 and 4–9 become that ticket's description, and each Part 3 task becomes a sub-task of it
labelled `advanced`. The day's story is left untouched. Nothing is
written to `learning/tasks/advanced/`.
The user wants **enterprise fintech experience** here: teach the topic the way a senior
engineer at a bank or payments company knows it — domain, regulation, failure modes,
operations, best practices — nothing skipped. Assume the basic plan for this day is already
built; start from that state.
Use **every** section below; write "N/A — <reason>" only when a section truly does not apply.

```markdown
# Day N: <title>

**Goal**: <one sentence>
**Why a bank cares**: <the business/regulatory reason this exists, 2–3 sentences>
**Prerequisites**: <prior-day deliverables, ✅/❌ in repo>
**Touches**: <paths created/modified>
**Time**: Core path ~2h · Full production path ~Xh (split across sessions if needed)

---

## Part 1 — Learn (enterprise depth)

### 1.1 Concepts from first principles
Every concept needed today, defined precisely, with the mental model and how they relate.
Include the vocabulary a fintech engineer is expected to know (e.g. posting, value date,
settlement, reconciliation, nostro/vostro, authorization vs capture — whatever applies).

### 1.2 How real banks and fintechs do it
Industry practice: how core-banking systems, card processors, payment companies
(e.g. Stripe, Adyen, Monzo, Nubank, JPMorgan-style platforms) approach this problem; common
architectures; build-vs-buy; what changes at scale (TPS, data volume, multi-region).

### 1.3 Regulation, compliance & audit
Rules that constrain this design (as applicable): PCI DSS, SOX, GDPR/data residency, PSD2/SCA,
AML/KYC, BSA, NACHA, ISO 20022, SOC 2, record-retention periods, audit-trail requirements,
four-eyes/maker-checker. State concretely what each one forces you to do in code or ops.

### 1.4 Failure modes — what goes wrong in production
Concrete incident scenarios: race conditions, duplicate processing, partial failure,
network partitions, clock skew, retries, poison messages, data drift, migrations gone wrong.
For each: trigger → impact (money/customers/regulator) → prevention → detection.

### 1.5 Best practices & anti-patterns
Two lists. Each item one line with the reason. Cover design, code, data, security, ops.

### 1.6 Trade-offs & alternatives
The real decisions (e.g. pessimistic vs optimistic locking, outbox vs CDC, sync vs async)
with when each wins. Tie back to the ADRs in `DECISION.md`; flag if a new ADR is warranted.

### 1.7 Research questions
The roadmap's questions plus deeper ones (aim 8–15), grouped: fundamentals, production,
security/compliance, scale. Each with a hint of where to look.

### 1.8 Resources
Official docs, RFCs, standards, engineering blogs, books/chapters — with links. Primary sources first.

### 1.9 Check your understanding
5–8 senior-interview-level questions you should answer without notes before coding.

---

## Part 2 — Design (before coding)
- Components/sequence diagram to draw (Mermaid skeleton is fine).
- Data model: tables, columns, types (money = NUMERIC/NUMBER(19,4) + currency), constraints,
  indexes, version column, soft-delete, audit columns.
- Contracts: REST endpoints (status codes, RFC 7807 errors, `X-Idempotency-Key`), gRPC/proto,
  Kafka events (topic `banking.*`, key, schema, versioning).
- Non-functional requirements: latency/throughput targets, consistency, availability,
  RPO/RTO, retention.
- Threat model (STRIDE-lite): assets, entry points, top threats, mitigations.

---

## Part 3 — Build (production-grade tasks)
Ordered tasks, 15–30 min each. **Core path** first (≈2h, meets DONE WHEN), then
**Production hardening** tasks. Each task:

### T1. <verb-first title>  (~20 min) [Core | Hardening]
The full task specification from section 3c, plus:
- **Production bar**: what makes this production-grade, not demo-grade

Hardening tasks must cover, where applicable:
- **Testing**: unit, integration with Testcontainers (Postgres/Oracle/Kafka), contract tests,
  concurrency tests for money paths, failure-injection tests, migration tests.
- **Observability**: structured JSON logs with correlation/trace id, Micrometer metrics
  (business + technical), OpenTelemetry/Jaeger spans, alerts worth paging on, dashboard panels.
- **Security**: secrets from Vault/env (never committed), least-privilege DB users, input
  validation, PII/PAN masking in logs, dependency/CVE scan, non-root pinned containers.
- **Resilience**: timeouts, retries with backoff + jitter, circuit breakers, bulkheads,
  idempotent consumers, DLQ.
- **Operations**: health/readiness probes, graceful shutdown, config per environment,
  zero-downtime migration (expand/contract), runbook entry, backup/restore check.
- **Docs**: ADR if a decision was made, README/overview update.

---

## Part 4 — Banking rules that apply today
Each relevant rule tied to a task: idempotency, double-entry balance, optimistic locking,
soft delete, BigDecimal money, four balance types, RFC 7807, ADR-010 data access, secrets,
`banking.` topics keyed by `user_id`, audit events.

## Part 5 — Production readiness checklist
Checkbox list (security, observability, testing, resilience, ops, compliance) the user ticks
before calling the day "production-grade".

## Part 6 — DONE WHEN
Roadmap checklist verbatim, each with a verification command. Then extra production criteria.

## Part 7 — Pitfalls
6–10 specific mistakes on this exact task, including subtle ones seniors still make.

## Part 8 — Stretch
Optional advanced extensions (scale, multi-region, chaos testing, performance tuning).

## Part 9 — Reflection & log
- What did I learn? - What would break at 10× load? - What would an auditor ask?
- Add what you learned as a comment on the day's Jira story.
```

## 4. Publish to Jira

Use `.claude/skills/jira/jira.sh`; follow the conventions and privacy rules in
`.claude/skills/jira/SKILL.md` (wiki text, never the site URL or email in any text).

1. Find the day's story: `jira.sh search 'project = <KEY> AND labels = "day-NN"'`.
   If it is missing, create it the way `/jira setup` would (label, epic, release).
2. If the story already has a plan (a Requirements section, or sub-tasks on days up to 17), ask
   before replacing it, and never delete sub-tasks that are In Progress or Done.
3. Story description (`jira.sh update <KEY> --desc-file <file>`), converted to wiki text:
   the header lines (Goal, Why a bank cares, Prerequisites, Time, Help level), Part 1 Learn, Part 2 Build
   (the full specification and the suggested order), Part 3 DONE WHEN, Part 4 Pitfalls, and the
   Deferred list. Use `||head||` tables and `{code:json}` for bodies.
   Jira limits a description to 32,767 characters: if it is longer, shorten Learn first, never the
   requirements or the contract.
4. **Create no sub-tasks** in basic mode.
5. Remind the user of the workflow: move the story to In Progress, build the whole day, run its
   Verify commands, then `/review-code N` once. Several small commits are still good; all of them
   start with the story key, for example `KAN-34 feat(iam): add login endpoint`.
6. Run `jira.sh export` so the repo backup includes the new plan.

## 4a. The advanced backlog ticket

Advanced work is kept apart from the 2-hour day so it never blocks a sprint. Each day has at
most one advanced ticket, and it waits in the backlog until the 120 days are done.

- **Find or create** (never duplicate): `jira.sh search 'project = <KEY> AND labels = "adv-day-NN"'`.
  If missing, create it: type `Task`, summary `Day N (advanced): <roadmap title>`, labels
  `advanced` and `adv-day-NN` (same zero-padding as `day-NN`), parent = the `Advanced Pass`
  epic (label `epic-advanced-pass`; create the epic if it does not exist), **no fix version
  and no sprint**. Then `jira.sh link <advanced KEY> <story KEY>`.
- It must **not** carry the `roadmap` or `day-NN` labels: those identify the day's story and
  the progress counts.
- **Basic mode** writes the Deferred list into this ticket's description as a bullet list
  under `h2. Deferred from the basic plan`, so the backlog fills up as the days go by.
- **Advanced mode** replaces the description with the full plan (Parts 1–2 and 4–9, keeping
  the deferred list at the end) and adds one sub-task per Part 3 task, labelled `advanced`.
  If the ticket already has sub-tasks, ask before replacing them.
- Leave the ticket in To Do. It is only pulled into a sprint when the user asks for it.

## Rules

- Advanced mode only — **no shortcuts**: don't drop sections, don't say "out of scope" for anything production
  needs, don't use toy defaults (H2, `ddl-auto=update`, `double` for money, hardcoded
  passwords, `latest` image tags, disabled TLS/auth "for now") without flagging them as
  dev-only with the production alternative.
- Respect `CLAUDE.md` fixed choices: Java 21 + Spring Boot 3.2+, Flyway plain SQL,
  Ledger = Oracle + Spring JDBC (no JPA), Account = native Hibernate `SessionFactory`,
  others = Spring Data JPA, gateway = Spring Cloud Gateway (WebFlux).
- Use real paths and names from the repo; stay consistent with what already exists.
- Be accurate. If unsure about a regulation detail or version, verify with WebSearch
  or say it needs checking — never invent facts, numbers or citations.
- Don't edit `learning/ENTERPRISE_ROADMAP.md` or `learning/PROGRESS_TRACKER.md`. Progress is
  tracked in Jira from Day 6; the tracker file is history.
- Advanced mode: finish with a short chat summary: day, story key, core vs hardening task
  counts, hours estimate, missing prerequisites.
