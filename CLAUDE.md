# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Status

This is a **documentation-first** learning project. All architecture is documented in `docs/` but no source code has been written yet. Implementation follows the 120-day roadmap in `learning/ENTERPRISE_ROADMAP.md`. Read relevant docs before implementing any service.

## Tech Stack

All microservices use **Java 21 + Spring Boot 3.2+** — single-language strategy for consistency.

| Layer | Technology |
|-------|-----------|
| Build | Maven 3.9+ or Gradle 8.5+ |
| Databases | PostgreSQL 15+ (default), Oracle Database 23ai Free (Ledger only), Redis 7+ (cache/sessions) |
| Data access | Spring Data JPA (default); **plain Spring JDBC** in Ledger; **native Hibernate** (no Spring Data) in Account — see ADR-010 in `DECISION.md` |
| Migrations | Flyway, plain SQL (ADR-009); Hibernate never generates DDL |
| Messaging | Apache Kafka 3.5+ |
| Internal RPC | gRPC + Protobuf 3.21+ |
| Orchestration | Docker Compose (dev), Kubernetes (prod) |
| Observability | Prometheus + Grafana, Jaeger, ELK Stack |
| Resilience | Resilience4j (circuit breaker) |
| API Gateway | Spring Cloud Gateway (reactive, WebFlux) — NOT a servlet-stack service |

## Build & Run Commands

No code exists yet. Once implemented, the planned commands are:

```bash
# Start all infrastructure
docker-compose up -d

# View logs for a specific service
docker-compose logs -f <service_name>

# Connect to PostgreSQL
psql -h localhost -U banking_user -d iam_db

# Connect to Oracle (Ledger)
docker exec -it oracle-ledger sqlplus ledger/<password>@FREEPDB1

# List Kafka topics
kafka-topics --bootstrap-server localhost:9092 --list

# Consume Kafka topic for debugging
kafka-console-consumer --bootstrap-server localhost:9092 --topic user.events
```

## Architecture: 8 Microservices

Each service runs independently with its own database. Services never share databases.

| Service | Port | Database |
|---------|------|----------|
| API Gateway | 8000 | Redis |
| IAM Service | 8001 | iam_db |
| Account Service | 8002 | accounts_db (PostgreSQL, native Hibernate) |
| Ledger Service | 8003 | `LEDGER` schema in Oracle `FREEPDB1` (Spring JDBC, no ORM) |
| Transaction Service | 8004 | transactions_db |
| Payment Service | 8005 | payments_db |
| Notification Service | 8006 | notifications_db |
| Audit Service | 8007 | audit_db |

**Request flow**: Client → API Gateway (auth + rate limiting) → Service (REST or gRPC) → Kafka events → Downstream consumers

**External APIs**: REST/JSON. **Internal service-to-service**: gRPC/Protobuf.

**Kafka topics**: `banking.user.events`, `banking.account.events`, `banking.transaction.events`, `banking.payment.events`, `banking.notification.events`, `banking.audit.events`, `banking.ledger.events` — partitioned by `user_id` for ordering guarantees. All topics use the `banking.` prefix namespace.

## Critical Banking Patterns

These patterns are non-negotiable in a banking system. See `docs/patterns/` for full specs.

**Idempotency** (`docs/patterns/idempotency.md`): All mutation endpoints require a unique `X-Idempotency-Key` header. Cache the response for 24 hours and return it on duplicate requests. Prevents double-charges on retries.

**Saga Pattern** (`docs/patterns/saga-pattern.md`): Distributed transactions use orchestration-based sagas with compensating transactions for rollback. Sequence for transfers: Validate → Hold funds → Debit source → Credit destination → Release hold.

**Circuit Breaker** (`docs/patterns/circuit-breaker.md`): Implemented via Resilience4j. States: CLOSED → OPEN → HALF_OPEN. Prevents cascade failures.

**Double-Entry Bookkeeping**: Every financial transaction creates paired debit and credit journal entries that must always balance. Never create a single-sided ledger entry.

**Optimistic Locking**: Use version fields to detect concurrent update conflicts on financial records.

**Soft Delete**: Financial records are never hard-deleted. Mark as deleted for compliance/audit requirements.

## Data Access Rules (ADR-010)

These exist for learning; do not "simplify" them away.

- **Ledger Service**: no JPA/Hibernate dependency at all. SQL lives in repository classes using `JdbcTemplate`/`NamedParameterJdbcTemplate`. Row locks via explicit `SELECT ... FOR UPDATE`; optimistic locking via `UPDATE ... WHERE id = ? AND version = ?` and checking the update count. Oracle SQL dialect (`NUMBER(19,4)`, `RAW(16)` ids, `SYSTIMESTAMP`).
- **Account Service**: no `spring-boot-starter-data-jpa`, no `JpaRepository`. Repositories are classes that use `SessionFactory.getCurrentSession()`; transactions via `HibernateTransactionManager`. `hibernate.show_sql`/`format_sql` on in dev.
- **All other services**: Spring Data JPA.

## Security Architecture

- **JWT tokens**: RS256 (asymmetric) signing
- **Passwords**: BCrypt with work factor 12
- **Secrets**: HashiCorp Vault or AWS Secrets Manager (never hardcode)
- **Auth flow**: Login → JWT (short-lived) + Refresh Token (long-lived) → refresh cycle

## API Standards

- Error format: RFC 7807 Problem Details
- Status codes: 200, 201, 204, 400, 401, 403, 404, 409, 422, 429, 500, 503
- All mutation endpoints must accept and enforce `X-Idempotency-Key`

## Balance Types

Account balances have four components: `total`, `available`, `pending`, `hold`. Transactions affect these differently — a hold reduces `available` without reducing `total`.

## Project Tracking (Jira)

From roadmap Day 6, plans and work are tracked in Jira. Do not create new files in
`learning/tasks/`. Code reviews are the exception: they are Markdown files in `learning/reviews/`
(`day-NN-review.md`, `day-NN-tN-review.md`, re-reviews `-v2`…), not Jira comments.

- `/jira` manages tickets, sprints and releases; `/day-task` publishes to Jira. `/review-code`
  writes the review file and creates Jira tickets only for advanced (out-of-scope) findings;
  fix-now findings never become tickets. All of them use `.claude/skills/jira/jira.sh`.
- **Claude never runs `git commit` or `git push` itself.** Leave changes in the working tree,
  suggest a commit message, and let the user commit and push.
- Commit messages start with the ticket key, then follow Conventional Commits:
  `KAN-42 feat(vault): add seed script`. Branch names: `feature/KAN-42-vault-seed`.
- A sprint is one week: 4 new roadmap days plus 1 day for review fixes and catch-up.
- Advanced (post-project) work lives on backlog tickets labelled `advanced`; it never blocks a
  roadmap day.
- Connection details live in `~/.config/banking-jira/env`. Never put the Jira site URL, login
  email or API token in a tracked file, commit message or ticket text.
- `learning/jira-backup/` is a generated export of the board. Do not edit it by hand.

## Key Documentation

- `docs/architecture/system-overview.md` — high-level design
- `docs/architecture/communication-patterns.md` — REST, gRPC, Kafka patterns
- `docs/services/<service-name>/overview.md` — per-service specs
- `docs/patterns/` — idempotency, saga, circuit breaker
- `DECISION.md` — ADRs (ADR-010: per-service data access strategy)
- `docs/security/security-overview.md` — auth and secrets
- `docs/infrastructure/docker/docker-setup.md` — Docker Compose config
- `learning/ENTERPRISE_ROADMAP.md` — 120-day implementation plan with daily tasks
- `learning/QUICK_REFERENCE.md` — patterns and commands cheat sheet
