---
name: day-task
description: Generate a task and learning plan for a roadmap day of the banking-microservices project. Default is a focused 2-hour BASIC plan (core concepts + tasks that meet DONE WHEN); "advanced" gives the full enterprise-depth plan (regulation, hardening, failure modes). Use when the user asks for "today's task", "plan day N", "generate tasks for day N", or "what should I do next".
argument-hint: "[day-number] [advanced]  (omit the day to use the next unchecked day in learning/PROGRESS_TRACKER.md)"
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

- If `$ARGUMENTS` holds a number, use that day. Otherwise use the first unchecked
  `- [ ] **Day N**` in `learning/PROGRESS_TRACKER.md`.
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

Write to `learning/tasks/day-NN.md` (zero-padded). If it exists, ask before overwriting.

```markdown
# Day N: <title>

**Goal**: <one sentence>
**Why a bank cares**: <1–2 sentences>
**Prerequisites**: <prior-day deliverables, ✅/❌>
**Time**: ~2h (task estimates add up to ≤ 120 min)
**Advanced version**: `learning/tasks/advanced/day-NN-advanced.md` — after the project is done.

## Part 1 — Learn (≤15 min read)
6–10 bullets: only the concepts needed to do today's tasks, each defined in plain words.
The roadmap's research questions (answer in 2–3 lines each). 3–4 resource links, official docs first.

## Part 2 — Build
Tasks T0, T1, … each 5–30 min, estimates summing to ≤ 120 min. Each task:
### T1. <verb-first title>  (~20 min)
- **Create/modify**: `exact/path`
- **Requirements**: the concrete outcome, 2–5 bullets
- **Hint**: the one or two non-obvious things
- **Verify**: a command or URL that proves it works

## Part 3 — DONE WHEN
The roadmap checklist (trim items that belong to deferred work and say so).

## Part 4 — Pitfalls
3–5 mistakes people actually hit on this exact task.

## Deferred to the advanced pass (after the project)
One line listing the skipped topics (hardening, extra tests, regulation, runbooks, ADRs, …).
```

Basic-mode rules:
- **Fit in 2 hours.** Add up the estimates before writing; if over 120 min, cut scope (move it
  to Deferred) rather than squeezing estimates.
- Keep the baseline habits that cost nothing: exact image tags (no `latest`), secrets from
  `.env` via `${VAR:?}`, ports bound to `127.0.0.1`, and the CLAUDE.md banking rules
  (BigDecimal money, double-entry, idempotency, ADR-010 data access) whenever the day touches them.
- No sections on regulation, failure-mode tables, threat models, trade-off matrices, production
  checklists or stretch goals — those belong to advanced mode.
- Append (or update) the day's row in `learning/tasks/ADVANCED_BACKLOG.md`: day, topic, deferred items,
  link to `advanced/day-NN-advanced.md` (the file may not exist yet; it is generated later
  with `/day-task N advanced`).
- Finish with a short chat summary: day, file written, task count and total minutes, what was
  deferred, missing prerequisites.

## 3b. Advanced mode — write the plan

Write to `learning/tasks/advanced/day-NN-advanced.md`. If it exists, ask before overwriting.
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
- **Create/modify**: `exact/path`
- **Requirements**: concrete outcome, names, constraints, edge cases to handle
- **Production bar**: what makes this production-grade, not demo-grade
- **Hints**: non-obvious parts, no full solution
- **Verify**: command whose output proves it works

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
- Add an entry to the daily log / PROGRESS_TRACKER notes.
```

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
- Don't edit `learning/ENTERPRISE_ROADMAP.md` or `learning/PROGRESS_TRACKER.md`.
- Advanced mode: finish with a short chat summary: day, file written, core vs hardening task
  counts, hours estimate, missing prerequisites.
