# 🏦 Enterprise Banking Microservices - 120-Day Roadmap

**Duration**: 120 days × 2 hours = 240 hours  
**Approach**: Learn by building - Research, Design, Implement Iteratively  
**Philosophy**: Struggle through implementation, understand the "Why"

---

## How to Use This Roadmap

- **Each day is standalone**: You can complete tasks out of order if needed
- **2-hour time-box**: Stop after 2 hours, even if incomplete. Resume next day.
- **Research First**: Always understand the concept before coding
- **No Copy-Paste**: Type everything yourself to build muscle memory
- **Pseudo-code provided**: Translate to your chosen language
- **Document learnings**: Keep a daily log of what you learned and struggled with

---

# Phase 1: Foundation & Infrastructure (Days 1-15)

## Day 1: Project Structure & Development Environment

**Goal**: Set up a professional Java Spring Boot microservices workspace

**Theory**: Standardizing on Java + Spring Boot simplifies onboarding, deployment, and operations while still supporting enterprise-grade throughput and reliability. A single-language platform reduces cognitive load and makes cross-service patterns (security, observability, resilience) consistent.

**Task** (2 hours):

1. Install prerequisites: Docker, PostgreSQL client, JDK 21, Maven or Gradle
2. Create professional directory structure:
   ```
   banking-microservices/
   ├── services/
   │   ├── api-gateway/
   │   ├── iam-service/
   │   ├── ledger-service/
   │   └── ...
   ├── shared/
   │   ├── proto/
   │   └── libraries/
   ├── infrastructure/
   └── scripts/
   ```
3. Initialize Git with proper `.gitignore`
4. Create a `DECISIONS.md` to log architectural decisions (ADR format)

**Research Questions**:

- Why do some fintech teams standardize on one language for all services?
- What is an ADR (Architecture Decision Record)?

**DONE WHEN**:

- [ ] `./check-prerequisites.sh` exits 0 with Java 21, Maven 3.9+, Docker and psql all found
- [ ] `git status` is clean and `.gitignore` excludes `target/`, `.env`, `*.log`
- [ ] `DECISION.md` holds at least one ADR with Context / Decision / Alternatives / Consequences
- [ ] `tree -L 2` shows `services/`, `shared/`, `infrastructure/`

---

## Day 2: Infrastructure as Code - Database Setup

**Goal**: Understand multi-tenant database architecture

**Theory**: Real banks NEVER share databases between services. Each service owns its data completely. This enables independent scaling, deployment, and prevents cascade failures. One compromised service can't access another's data.

Database-per-service also means each service may pick its own engine. This project uses that freedom on purpose (ADR-010): the **Ledger runs on Oracle**, everything else on PostgreSQL. In Oracle, "a database per service" is a **schema** (= a user) inside a pluggable database, not a separate `CREATE DATABASE`.

**Task** (2 hours):

1. Create `docker-compose.yml` with:
   - PostgreSQL container
   - One database per PostgreSQL-backed service (IAM, Account, Transaction, Payment, Notification, Audit)
   - One database user per service with ONLY permissions on its own DB
   - Oracle container `gvenzl/oracle-free:23-slim` (Oracle Database 23ai Free) for the Ledger — set `ORACLE_PASSWORD`, `APP_USER=ledger`, `APP_USER_PASSWORD`, map port `1521`, give it a named volume and `mem_limit: 2g`
2. Write `init-databases.sql` script for PostgreSQL
3. Add health checks to all containers (Oracle: the image ships `healthcheck.sh`; first start takes 1-3 minutes, so use a long `start_period`)
4. Document WHY we use separate databases — and why Ledger uses a different engine — in `DECISION.md`

**Research Questions**:

- What is database-per-service pattern?
- What are the tradeoffs vs shared database?
- How do banks handle GDPR right-to-erasure across services?
- In Oracle, what is the difference between a CDB, a PDB, a user and a schema?
- Why does `CREATE USER 'iam_user'` (quoted with single quotes) fail in PostgreSQL? When do you quote identifiers with double quotes, and what does that do to case?

<details>
<summary><strong>Pseudo-code</strong> — open only after 30 minutes stuck</summary>

```sql
-- For each service:
CREATE DATABASE {service}_db WITH OWNER {service}_user ENCODING 'UTF8';
CREATE USER {service}_user WITH PASSWORD 'secure_password';
GRANT ALL PRIVILEGES ON DATABASE {service}_db TO {service}_user;
-- Critical: REVOKE access from other users
```

</details>

**DONE WHEN**:

- [x] `docker compose up -d postgres` then `docker compose ps` shows **healthy**, not just running
- [x] `psql -h localhost -U iam_user -d iam_db -c '\dt'` connects
- [x] `psql -h localhost -U iam_user -d accounts_db` is **refused** — run it and see the error
- [x] Every PostgreSQL-backed service has its own database and user, each owning only its own database
- [x] `docker exec -it oracle-ledger sqlplus ledger/<password>@//localhost:1521/XEPDB1` connects and `SELECT USER FROM dual;` returns `LEDGER` (Oracle XE 21c uses `XEPDB1`)
- [x] The `ledger` Oracle user cannot read any other schema (`SELECT * FROM system.help` fails)
- [x] `docker compose ps` shows **both** database containers healthy

---

## Day 3: Infrastructure - Message Queue Setup

**Goal**: Understand event-driven architecture foundations

**Theory**: Banks process millions of transactions daily. Synchronous service calls create tight coupling and cascade failures. Event-driven architecture using Kafka provides: audit trail (immutable log), replay capability (disaster recovery), and loose coupling (services evolve independently).

**Task** (2 hours):

1. Add Kafka + Zookeeper to `docker-compose.yml`
2. Add Kafka UI tool for debugging
3. Create initial topic structure:
   - `user.events` (user registration, updates)
   - `account.events` (account creation, status changes)
   - `transaction.events` (money movements)
   - `audit.events` (all system events)
4. Configure topic partitions (research optimal count)
5. Test with kafka-console-producer/consumer

**Research Questions**:

- What is event sourcing? How is it different from event-driven?
- Why do banks need immutable event logs?
- What are Kafka partitions and how do they affect ordering?
- What is idempotent consumer pattern?

**DONE WHEN**:

- [ ] `kafka-topics --bootstrap-server localhost:9092 --list` shows all 7 `banking.*` topics
- [ ] You produced a message and consumed it back from the console
- [ ] Kafka UI loads and shows the topics
- [ ] Two messages with the same key demonstrably land on the same partition

---

## Day 4: Observability Stack - Monitoring Setup

**Goal**: Build production-grade observability from day 1

**Theory**: You can't manage what you can't measure. Real financial systems require:

- **Metrics** (Prometheus): Response times, error rates, throughput
- **Logs** (ELK Stack): Structured logs for debugging
- **Traces** (Jaeger): Track requests across multiple services
- **Dashboards** (Grafana): Business and technical metrics

**Task** (2 hours):

> No services exist yet on Day 4, so this day builds the **platform** and proves it works against what *is* running (infrastructure + the observability tools themselves). Service targets are declared now and will show DOWN until each service is built.

1. Add to `compose.yml`:
   - Prometheus (pinned image, config mounted read-only, data volume)
   - Grafana (datasource + dashboard provider provisioned from files, credentials from `.env`)
   - Jaeger (OTLP 4317/4318 enabled, UI on 16686)
2. Scrape targets that can be UP today:
   - `prometheus`, `jaeger` (self-metrics on :14269)
   - Infra exporters: `postgres-exporter`, `redis-exporter`, `kafka-exporter` (attach Kafka to the shared network first)
   - Container metrics via `cadvisor` (optional)
3. Declare the 8 service targets (ports 8000-8007) in a separate `file_sd` file so they can be added without editing `prometheus.yml`. Expected state: DOWN until built. Document which metrics path each uses (`/actuator/prometheus`; Gateway is WebFlux but also Actuator).
4. Create the initial Grafana dashboard structure: scrape health, latency P99 (balance/transfer), availability, infra panels (Postgres connections, Kafka lag). Panels with no data yet are fine.
5. Add baseline alert rules (`rules/*.yml`): `TargetDown`, `PrometheusConfigReloadFailed`. Alertmanager is deferred to Day 87.
6. Prove tracing works without a service: send a synthetic span to Jaeger via OTLP (`curl` to `:4318/v1/traces`) and find it in the UI.
7. Define SLOs (Service Level Objectives) for banking in `docs/operations/slos.md`:
   - P99 latency < 100ms for balance checks
   - P99 latency < 500ms for transfers
   - 99.99% uptime (4 nines = 52 minutes downtime/year)
   - Zero data loss tolerance
   - Each SLO paired with its SLI PromQL query and measurement window
8. Record what is deferred: instrumenting services (Micrometer), ELK/Loki logging, Alertmanager, SLO burn-rate alerts.

**Research Questions**:

- What are the four golden signals of monitoring?
- What's the difference between SLA, SLO, and SLI?
- How do banks measure availability vs uptime?

**DONE WHEN**:

- [ ] Prometheus `/targets` shows every target that exists today (Prometheus, Jaeger, infra exporters) as UP; the 8 service targets are declared and expected DOWN
- [ ] Grafana starts with the Prometheus datasource and a dashboard already provisioned — no manual clicking
- [ ] Jaeger UI loads at :16686 and a synthetic OTLP span is searchable
- [ ] `TargetDown` alert fires when you stop an exporter, then resolves
- [ ] `docs/operations/slos.md` states numeric latency and availability targets with SLI queries

---

## Day 5: Security Foundation - Secrets Management

**Goal**: Never commit secrets to version control

**Theory**: Banks lose licenses and face lawsuits when credentials leak. Production systems use:

- **Development**: Environment variables + .env files (git-ignored)
- **Staging/Production**: HashiCorp Vault, AWS Secrets Manager, or Kubernetes Secrets
- **Principle**: Secrets are injected at runtime, never stored in code

**Task** (2 hours):

1. Research HashiCorp Vault vs AWS Secrets Manager
2. Add Vault to `docker-compose.yml` for local dev
3. Create secrets structure:
   ```
   secret/
   ├── databases/
   │   ├── iam-db
   │   ├── ledger-db
   │   └── ...
   ├── api-keys/
   │   ├── stripe
   │   └── twilio
   └── jwt/
       ├── private-key
       └── public-key
   ```
4. Write script to seed Vault with dev secrets
5. Document secret rotation policy

**Research Questions**:

- How often should database passwords be rotated?
- What is the difference between encryption at-rest vs in-transit?
- How do banks handle key rotation without downtime?

**DONE WHEN**:

- [ ] `git grep -iE 'password|secret|api_key' -- ':!*.md'` returns no real value
- [ ] Every credential comes from Vault or an untracked `.env`
- [ ] A service reads a secret at runtime; the secret is in neither the image nor the repo
- [ ] `.env.example` is committed with placeholders only

---

## Day 6: Protocol Buffers - Service Contracts

**Goal**: Define service interfaces before implementation

**Theory**: In microservices, the API contract is THE most important artifact. Protocol Buffers provide:

- Strongly-typed interfaces (catches errors at compile-time)
- Language-agnostic contracts with Java-generated server/client stubs
- Backward/forward compatibility (services can deploy independently)
- Auto-generated client libraries

**Task** (2 hours):

1. Install `protoc` compiler + plugins
2. Create `shared/proto/` structure:
   ```
   proto/
   ├── common/v1/
   │   ├── money.proto
   │   ├── pagination.proto
   │   └── errors.proto
   ├── iam/v1/
   │   └── iam.proto
   └── ledger/v1/
       └── ledger.proto
   ```
3. Define `Money` message type (critical for banking):
   ```protobuf
   message Money {
     string amount = 1;  // Use string, not float!
     string currency = 2; // ISO 4217 code
   }
   ```
4. Research WHY we use strings for money amounts

**Research Questions**:

- Why do banks never use `float` or `double` for money?
- What is the Banker's Rounding rule?
- What are the risks of floating-point arithmetic in finance?
- How do you represent negative balances?

**Key Learning**: `0.1 + 0.2 = 0.30000000000000004` in floating point. This is CATASTROPHIC in banking.

**DONE WHEN**:

- [ ] `mvn compile` generates Java classes from the `.proto` files
- [ ] `Money` is `string amount` + `string currency` — never a float
- [ ] A serialize → deserialize round-trip test passes
- [ ] Adding an optional field does not break the old parser (proved by a test)

---

## Day 7: Data Modeling - Account Service Schema

**Goal**: Design a banking account schema that handles real-world complexity

**Theory**: Account management is harder than it looks. Real banks support:

- Multiple account types (checking, savings, investment, loan)
- Joint accounts (multiple owners)
- Account hierarchies (business with sub-accounts)
- Freezing/unfreezing (legal holds)
- State transitions (pending → active → closed)

**Task** (2 hours):

1. Design `accounts` table schema
2. Add critical constraints:
   - Account numbers must be unique
   - Closed accounts cannot be reopened
   - Status transitions must be valid (FSM)
3. Design `account_owners` junction table (many-to-many)
4. Add audit columns (created_by, updated_by, deleted_at)
5. Define indexes for common queries
6. Sketch how this schema maps to Hibernate entities (the Account Service uses **native Hibernate**, ADR-010): which column is `@Version`, which relation is `LAZY`, how `deleted_at` will be filtered (`@SQLRestriction`)

**Research Questions**:

- What is a Finite State Machine (FSM)?
- What is soft delete vs hard delete? When to use each?
- What is optimistic locking? Why do banks need it?
- Who should own the schema — Hibernate (`hbm2ddl.auto=update`) or Flyway? Why is letting the ORM generate DDL dangerous in a bank?

**Pseudo-schema**:

```sql
CREATE TABLE accounts (
    id UUID PRIMARY KEY,
    account_number VARCHAR(20) UNIQUE NOT NULL,
    account_type VARCHAR(20) NOT NULL, -- checking, savings, etc
    status VARCHAR(20) NOT NULL,       -- pending, active, frozen, closed
    currency VARCHAR(3) NOT NULL DEFAULT 'USD',
    opened_at TIMESTAMP NOT NULL,
    closed_at TIMESTAMP,
    closed_reason TEXT,
    version BIGINT NOT NULL DEFAULT 0, -- For optimistic locking
    created_at TIMESTAMP NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMP NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_status CHECK (status IN (...)),
    CONSTRAINT closed_immutable CHECK (closed_at IS NULL OR status = 'closed')
);
```

**DONE WHEN**:

- [ ] The Flyway migration applies cleanly to an empty database
- [ ] `accounts` has a `version` column (optimistic locking) and `deleted_at` (soft delete)
- [ ] An invalid status value is rejected by a CHECK constraint — proved by a failing INSERT
- [ ] Balances are **not** stored here — they belong to the Ledger (Account holds metadata only)

---

## Day 8: Data Modeling - Ledger Schema (Double-Entry)

**Goal**: Implement the foundation of all banking: double-entry bookkeeping

**Theory**: Double-entry bookkeeping has been used since the 14th century. Every transaction has two sides:

- **Debit**: Money leaving (increases assets, decreases liabilities)
- **Credit**: Money entering (decreases assets, increases liabilities)

The fundamental equation: **Assets = Liabilities + Equity**

For every transaction: **Sum(Debits) = Sum(Credits)** (always balanced)

This creates a self-auditing system. If totals don't match, you have a bug.

**Task** (2 hours):

1. Research double-entry bookkeeping (seriously, spend 30 min on this)
2. Design three tables **in Oracle SQL** (the Ledger runs on Oracle, ADR-010):
   - `ledger_accounts` (stores current balances)
   - `journal_entries` (groups related transactions)
   - `journal_lines` (individual debits/credits)
3. Translate types deliberately: `UUID` → `RAW(16)` (default `SYS_GUID()`), `DECIMAL(19,4)` → `NUMBER(19,4)`, `TIMESTAMP ... DEFAULT NOW()` → `TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP`, `TEXT` → `VARCHAR2(4000)` or `CLOB`
4. Enforce the balance invariant on `ledger_accounts` with a plain CHECK constraint: `available_balance = total_balance - hold_balance - pending_balance`
5. Enforce "each journal entry must balance" in the database (see the research question on mutating tables)
6. Design indexes for balance calculations

**Research Questions**:

- What's the difference between a ledger and a journal?
- How do banks calculate available vs pending balance?
- What is a "hold" on funds?
- How do banks handle overdrafts?
- Why does a row-level trigger on `journal_lines` that queries `journal_lines` fail with `ORA-04091: table is mutating`? Compare: a compound trigger, inserting both lines in one `INSERT ALL` statement, and an `ON COMMIT` materialized view with a CHECK constraint. Which one actually checks at commit time?
- Oracle has no `BOOLEAN` column before 23ai and treats `''` as `NULL`. How does that affect your schema?

**Pseudo-schema** (Oracle):

```sql
CREATE TABLE journal_entries (
    id              RAW(16)       DEFAULT SYS_GUID() PRIMARY KEY,
    entry_type      VARCHAR2(50)  NOT NULL, -- transfer, deposit, fee, etc
    idempotency_key VARCHAR2(255) NOT NULL CONSTRAINT uq_je_idem UNIQUE,
    description     VARCHAR2(4000),
    created_at      TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL
);

CREATE TABLE journal_lines (
    id                RAW(16)      DEFAULT SYS_GUID() PRIMARY KEY,
    journal_entry_id  RAW(16)      NOT NULL REFERENCES journal_entries(id),
    ledger_account_id RAW(16)      NOT NULL,
    line_type         VARCHAR2(10) NOT NULL, -- debit or credit
    amount            NUMBER(19,4) NOT NULL,

    CONSTRAINT positive_amount CHECK (amount > 0)
);

-- Critical check: Every entry must balance
-- Sum(credits) = Sum(debits) for each journal_entry
```

**DONE WHEN**:

- [ ] `journal_entries` and `journal_lines` exist; a line cannot exist without its entry
- [ ] An unbalanced entry is rejected by a constraint or trigger, not by application code
- [ ] `SELECT SUM(debits) - SUM(credits)` returns exactly 0 on seeded data
- [ ] The application user has no UPDATE or DELETE privilege on `journal_lines` (Oracle: the tables live in a separate owner schema; the app connects as a user granted only `SELECT, INSERT` — or block it with a trigger and explain why you chose that)
- [ ] An UPDATE that breaks `available = total - hold - pending` fails with `ORA-02290`

---

## Day 9: Idempotency Pattern - Theory & Design

**Goal**: Prevent the nightmare of double-charging customers

**Theory**: Idempotency is THE most critical pattern in banking. Network failures, retries, and user double-clicks are inevitable. An idempotent operation produces the same result when called multiple times.

Real example: User clicks "Pay $100". Request times out. User clicks again. Without idempotency: charged $200. With idempotency: second request returns cached response from first request.

**Task** (2 hours):

1. Read your existing `idempotency.md` doc thoroughly
2. Design idempotency key format:
   ```
   idk_{service}_{operation}_{timestamp}_{random}
   Example: idk_payment_create_1679384920_abc123xyz
   ```
3. Design storage strategy:
   - Option A: Redis (fast, TTL-based expiry)
   - Option B: Database table (permanent audit trail)
   - Recommended: Both (Redis for speed, DB for audit)
4. Design TTL policy (how long to store keys)
5. Design conflict resolution (what if key exists but operation still processing?)

**Research Questions**:

- What RFC defines idempotency for HTTP?
- How long should idempotency keys be stored? (24 hours? 7 days?)
- What if user submits same key with DIFFERENT parameters?
- How do you handle idempotency with eventual consistency?

<details>
<summary><strong>Pseudo-code</strong> — open only after 30 minutes stuck</summary>

```
function handleRequest(request, idempotencyKey):
    stored = checkIdempotencyStore(idempotencyKey)

    if stored exists:
        if stored.status == "processing":
            return 409 Conflict "Request already processing"
        else:
            return stored.response  // Return cached response

    // Mark as processing
    storeIdempotency(idempotencyKey, status="processing")

    try:
        result = processRequest(request)
        storeIdempotency(idempotencyKey, status="completed", response=result)
        return result
    catch error:
        storeIdempotency(idempotencyKey, status="failed", error=error)
        throw error
```

</details>

**DONE WHEN**:

- [ ] `docs/patterns/idempotency.md` states your key scope, TTL and storage choice
- [ ] The schema has a UNIQUE constraint on the idempotency key
- [ ] You have written down what happens on same key + different body (409)
- [ ] The 24-hour expiry mechanism is decided and documented

---

## Day 10: Database Migrations Strategy

**Goal**: Learn to evolve database schemas without downtime

**Theory**: Banks cannot have downtime for schema changes. Production databases with millions of rows require careful migration strategies:

- **Backward-compatible changes**: Add new columns (deployed first)
- **Forward-compatible changes**: Remove old columns (deployed last)
- **Zero-downtime pattern**: Expand-Migrate-Contract

**Task** (2 hours):

1. Migration tool: **Flyway** with plain SQL (ADR-009). Liquibase is the alternative you should be able to explain.
2. Set up migration framework for every service database — including the Oracle `LEDGER` schema (needs the `flyway-database-oracle` module) and the native-Hibernate Account Service (`hbm2ddl.auto=validate`, Flyway owns the schema)
3. Create naming convention:
   ```
   V001__initial_schema.sql
   V002__add_account_status_index.sql
   V003__add_kyc_level_column.sql
   ```
4. Write your first migration: IAM users table
5. Practice rollback procedure

**Research Questions**:

- What is the expand-migrate-contract pattern?
- How do you rename a column without downtime?
- What if a migration fails halfway through?
- How do you test migrations on production-sized data?
- PostgreSQL runs DDL inside transactions; Oracle **auto-commits** every DDL statement. What does that mean for a migration that fails halfway on Oracle?

**DONE WHEN**:

- [ ] `mvn flyway:migrate` applies every migration in order on an empty database — on PostgreSQL **and** on Oracle
- [ ] Running it a second time is a no-op
- [ ] An expand/contract example for renaming a column with zero downtime is written
- [ ] The rollback strategy is documented (forward-only, and how to undo)

---

## Day 11: API Design - RESTful Standards

**Goal**: Design consistent, predictable APIs

**Theory**: Well-designed APIs are a product. They should be:

- **Consistent**: Same patterns across all endpoints
- **Predictable**: Developers can guess the next endpoint
- **Versioned**: Allow evolution without breaking clients
- **Well-documented**: OpenAPI/Swagger specification

**Task** (2 hours):

1. Define API standards document:
   - URL structure: `/v1/accounts/{id}/transactions`
   - HTTP verbs: GET (read), POST (create), PUT (replace), PATCH (update), DELETE
   - Response codes: 200 OK, 201 Created, 400 Bad Request, 401 Unauthorized, 403 Forbidden, 404 Not Found, 409 Conflict, 429 Too Many Requests, 500 Internal Server Error
   - Error format (RFC 7807 Problem Details)
   - Pagination (cursor-based vs offset)
2. Design 10 core endpoints across services
3. Document each with:
   - Purpose
   - Request/response schemas
   - Possible error codes
   - Rate limits

**Research Questions**:

- What is REST? What are the constraints?
- Cursor-based vs offset-based pagination: pros/cons?
- Why do APIs need versioning?
- What is HATEOAS? (Spoiler: you probably don't need it)

**Example Endpoint Design**:

```
POST /v1/transfers
Headers:
  Authorization: Bearer <jwt>
  Idempotency-Key: idk_xxx
  Content-Type: application/json

Request Body:
{
  "from_account": "acc_111",
  "to_account": "acc_222",
  "amount": "100.00",
  "currency": "USD",
  "description": "Rent payment"
}

Response: 201 Created
{
  "transfer_id": "txn_456",
  "status": "pending",
  "created_at": "2026-03-28T10:30:00Z"
}
```

**DONE WHEN**:

- [ ] Every status code in the standard has a documented "use it when" rule
- [ ] One RFC 7807 example exists per error code
- [ ] Cursor pagination is documented with a real request/response pair
- [ ] Path naming is settled: plural nouns, no verbs

---

## Day 12: Authentication Design - JWT Strategy

**Goal**: Design a secure, scalable token-based authentication system

**Theory**: Banks use short-lived access tokens (15 minutes) + long-lived refresh tokens (30 days). This limits damage if an access token is stolen. The token contains all authorization data (claims), eliminating database lookups on every request.

**Task** (2 hours):

1. Design JWT payload structure:
   ```json
   {
     "sub": "user_123", // User ID
     "email": "user@example.com",
     "roles": ["customer"],
     "permissions": ["read:account", "write:transfer"],
     "kyc_level": "verified",
     "2fa_verified": true,
     "session_id": "sess_abc", // For logout all sessions
     "iat": 1679384920, // Issued at
     "exp": 1679385820 // Expires in 15 min
   }
   ```
2. Design refresh token flow
3. Design token revocation strategy:
   - Problem: JWTs are stateless, can't revoke individual tokens
   - Solution: Maintain blacklist in Redis or tie to session_id
4. Design 2FA integration (token only valid after 2FA)

**Research Questions**:

- Why are JWTs better than session cookies for microservices?
- What's the difference between symmetric (HS256) vs asymmetric (RS256) signing?
- How do you handle key rotation?
- What is a JWT refresh token rotation?

**DONE WHEN**:

- [ ] An RS256 key pair exists and the private key is **not** in git
- [ ] Claims are documented: `sub`, `iat`, `exp`, `jti`, `acr`, `scope`
- [ ] Access and refresh TTLs are chosen with a written justification
- [ ] You can explain in one paragraph why not HS256

---

## Day 13: Authorization Design - RBAC vs ABAC

**Goal**: Design fine-grained permissions system

**Theory**:

- **RBAC** (Role-Based Access Control): User has roles, roles have permissions
  - Simple, works for most cases
  - Example: "admin" can do everything, "customer" can only access own accounts
- **ABAC** (Attribute-Based Access Control): Decisions based on attributes
  - Flexible, handles complex rules
  - Example: "Allow if user.kyc_level >= 'verified' AND transaction.amount <= user.daily_limit"

Banks use hybrid: RBAC for basic structure + ABAC for business rules.

**Task** (2 hours):

1. Design role hierarchy:
   ```
   admin → can access all accounts, all operations
   support → can view accounts, cannot transfer money
   customer → can only access own accounts
   ```
2. Design permission structure:
   ```
   resource:action
   accounts:read
   accounts:create
   accounts:update
   transfers:create
   transfers:approve (for large amounts)
   ```
3. Design attribute-based rules:
   - Transfers > $10,000 require 2FA
   - International transfers require KYC level 2
   - Weekend transfers require risk review
4. Document cascade: "If user deleted, what happens to their accounts?"

**Research Questions**:

- How do banks handle privileged access (admin actions)?
- What is the principle of least privilege?
- How often should permissions be audited?

**DONE WHEN**:

- [ ] A role → permission matrix covers all 8 services
- [ ] The RBAC/ABAC decision is in `DECISION.md` with alternatives considered
- [ ] The object-level rule is explicit: a user reads only their own accounts
- [ ] The break-glass admin path is designed and requires an audit entry

---

## Day 14: Rate Limiting & DDoS Protection

**Goal**: Protect services from abuse and overload

**Theory**: Banks face constant attacks: credential stuffing, DoS, scraping. Rate limiting protects both from malicious attacks and from poorly-written client apps that retry too aggressively.

Multiple layers:

1. **Infrastructure layer**: Cloudflare, AWS Shield (DDoS protection)
2. **Gateway layer**: Rate limit by API key / user
3. **Service layer**: Rate limit specific operations (e.g., only 3 password reset requests per hour)

**Task** (2 hours):

1. Design rate limiting tiers:
   ```
   Anonymous:  10 req/min  (login, register)
   Basic user: 100 req/min (normal operations)
   Premium:    1000 req/min
   Partner:    10000 req/min (for integrations)
   ```
2. Choose algorithm:
   - Token Bucket (allows bursts, recommended)
   - Leaky Bucket (smooth traffic)
   - Fixed Window (simple but has boundary issue)
   - Sliding Window (accurate but complex)
3. Design rate limit headers:
   ```
   X-RateLimit-Limit: 100
   X-RateLimit-Remaining: 47
   X-RateLimit-Reset: 1679385820
   ```
4. Design response when limit hit:
   ```
   429 Too Many Requests
   Retry-After: 60
   ```

**Research Questions**:

- What's the difference between throttling and rate limiting?
- How do distributed rate limiters work?
- How do you rate limit by IP vs by user?
- What's the "thundering herd" problem?

**DONE WHEN**:

- [ ] The algorithm (token bucket / sliding window) is chosen and justified
- [ ] Per-IP, per-user and per-endpoint limits are tabulated
- [ ] The 429 response includes `Retry-After`
- [ ] Redis key design and TTLs are documented

---

## Day 15: Audit Logging Design

**Goal**: Design comprehensive audit trail for compliance

**Theory**: Banks are required by law to keep immutable audit logs of all operations:

- Who did what, when, and why
- Logs must be tamper-proof
- Logs must be retained for 7-10 years
- Logs must be searchable for investigations

**Task** (2 hours):

1. Design audit event structure:
   ```json
   {
     "event_id": "evt_123",
     "timestamp": "2026-03-28T10:30:00Z",
     "actor": {
       "type": "user|service|system",
       "id": "user_123",
       "ip_address": "192.168.1.1",
       "user_agent": "..."
     },
     "action": "transfer.create",
     "resource": {
       "type": "transaction",
       "id": "txn_456"
     },
     "result": "success|failure",
     "metadata": {
       "amount": "100.00",
       "from_account": "acc_111",
       "to_account": "acc_222"
     }
   }
   ```
2. Define which events to audit (everything that mutates data)
3. Design storage strategy:
   - Hot storage: PostgreSQL (last 90 days)
   - Warm storage: TimescaleDB (last 2 years)
   - Cold storage: S3 Glacier (7+ years)
4. Design tamper-proof mechanism (append-only, write-once)

**Research Questions**:

- What is the difference between audit logs and application logs?
- What is a CTR (Currency Transaction Report)?
- What is a SAR (Suspicious Activity Report)?
- How do banks detect money laundering in logs?

**DONE WHEN**:

- [ ] The audit event schema includes actor, action, resource, before/after and `trace_id`
- [ ] The list of must-audit events is agreed and written down
- [ ] The immutability approach is chosen (DB rules / WORM)
- [ ] Retention is documented per record type

---

# Phase 2: Core Services (Days 16-45)

## Day 16-20: IAM Service - User Management (5 days)

### Day 16: IAM - User Registration

**Goal**: Implement secure user registration with validation

**Theory**: User registration is the entry point. Must validate:

- Email uniqueness (avoid credential stuffing)
- Password strength (minimum 12 chars, complexity rules)
- Rate limiting (prevent spam registrations)
- Email verification (prove ownership)

**Task** (2 hours):

1. Set up Spring Boot project structure
2. Create `User` entity with fields:
   - id, email, password_hash (NEVER store plain passwords)
   - email_verified, phone_verified
   - kyc_level (none, basic, verified)
   - status (pending, active, suspended, closed)
   - created_at, updated_at
3. Implement POST `/v1/auth/register` endpoint:
   - Validate email format
   - Check email uniqueness
   - Hash password with bcrypt (work factor 12-14)
   - Store user with status='pending'
   - Generate email verification token
   - Send verification email (stub for now)
4. Implement input validation:
   - Email: RFC 5322 compliant
   - Password: Minimum 12 chars, at least 1 uppercase, 1 lowercase, 1 number, 1 special char

**Research Questions**:

- Why bcrypt instead of SHA-256?
- What is a work factor / cost factor?
- How do you prevent email enumeration attacks?
- What is the OWASP password guidelines?

<details>
<summary><strong>Pseudo-code</strong> — open only after 30 minutes stuck</summary>

```
function register(email, password):
    // Validate input
    if not isValidEmail(email):
        throw BadRequest("Invalid email format")

    if not isStrongPassword(password):
        throw BadRequest("Password too weak")

    // Check uniqueness (prevents timing attack: always check existence)
    existingUser = findUserByEmail(email)
    if existingUser:
        // Don't reveal that email exists! Return generic message
        return "If email is valid, you'll receive verification link"

    // Hash password (NEVER store plaintext)
    passwordHash = bcrypt.hash(password, workFactor=12)

    // Create user
    user = User(
        id=generateUUID(),
        email=email,
        password_hash=passwordHash,
        status='pending',
        email_verified=false
    )

    database.save(user)

    // Generate verification token
    token = generateSecureToken()
    saveVerificationToken(user.id, token, expiresIn=24hours)

    // Send email (async)
    sendVerificationEmail(email, token)

    // Publish event
    publishEvent("user.registered", user.id)

    return "Check your email for verification link"
```

</details>

**DONE WHEN**:

- [ ] `POST /v1/auth/register` returns 201 and creates a user with `status='pending'`
- [ ] The stored value is a bcrypt hash at cost 12 — confirmed by reading the row
- [ ] Registering an existing email returns the **same** response as a new one (no enumeration)
- [ ] A weak password is rejected with 422 and an RFC 7807 body

---

### Day 17: IAM - Email Verification

**Goal**: Implement secure email verification flow

**Theory**: Unverified emails lead to account takeovers. The verification token should:

- Be cryptographically random (not guessable)
- Expire after 24 hours
- Be single-use (consumed after verification)

**Task** (2 hours):

1. Create `email_verification_tokens` table
2. Implement token generation:
   - Use `crypto/rand` (NOT `math/rand`)
   - 32 bytes of entropy minimum
   - Store hash of token, not plaintext (prevents DB breach from being useful)
3. Implement GET `/v1/auth/verify-email?token=xxx`
4. Handle edge cases:
   - Token expired
   - Token already used
   - Token doesn't exist
   - User already verified
5. After verification:
   - Update user.email_verified = true
   - Update user.status = 'active'
   - Delete verification token
   - Publish "user.verified" event

**Research Questions**:

- Why store hash of token instead of plaintext?
- What's the difference between random and secure random?
- Should verification links work multiple times? (No!)

**DONE WHEN**:

- [ ] The verification token is single-use — a second attempt returns 400
- [ ] A token older than 24h is rejected
- [ ] Verifying sets `status='active'` and `email_verified=true`
- [ ] The token is cryptographically random (>= 32 bytes), not sequential

---

### Day 18: IAM - Login & JWT Generation

**Goal**: Implement secure login with JWT issuance

**Theory**: Login is high-risk:

- Credential stuffing (attackers use leaked passwords)
- Brute force attacks (try common passwords)
- Rate limiting is critical (max 5 attempts per 15 minutes)

**Task** (2 hours):

1. Implement POST `/v1/auth/login`:
   - Validate email & password
   - Rate limit: 5 attempts per 15 minutes per email
   - Check user exists & email verified
   - Verify password with bcrypt.compare()
   - Generate access token (15 min expiry)
   - Generate refresh token (30 day expiry)
   - Store refresh token in database (for revocation)
   - Return both tokens
2. Implement JWT generation:
   - Sign with RS256 (asymmetric)
   - Include claims: user_id, email, roles, kyc_level
   - Set expiration
3. Handle failed login:
   - Log attempt (for fraud detection)
   - Don't reveal if email exists ("Invalid credentials")
   - Lock account after 10 failed attempts

**Research Questions**:

- Why use bcrypt.compare() instead of comparing hashes?
- What is timing attack in password comparison?
- How do you detect credential stuffing?

<details>
<summary><strong>Pseudo-code</strong> — open only after 30 minutes stuck</summary>

```
function login(email, password):
    // Check rate limit
    attempts = getLoginAttempts(email, last15Minutes)
    if attempts >= 5:
        throw TooManyRequests("Too many login attempts. Try again in 15 minutes")

    // Find user (constant-time operation)
    user = findUserByEmail(email)

    // Always call bcrypt even if user not found (prevents timing attack)
    if user:
        passwordMatch = bcrypt.compare(password, user.password_hash)
    else:
        bcrypt.compare(password, "$2a$12$fakehashtopreventtimingattack")
        passwordMatch = false

    if not passwordMatch:
        incrementLoginAttempts(email)
        logFailedLogin(email, ip_address)
        throw Unauthorized("Invalid credentials")

    // Check user status
    if not user.email_verified:
        throw Forbidden("Please verify your email")

    if user.status != 'active':
        throw Forbidden("Account is not active")

    // Generate tokens
    accessToken = generateJWT(
        subject=user.id,
        claims={
            email: user.email,
            roles: user.roles,
            kyc_level: user.kyc_level
        },
        expiresIn=15minutes
    )

    refreshToken = generateSecureToken()
    saveRefreshToken(user.id, refreshToken, expiresIn=30days)

    // Clear login attempts
    clearLoginAttempts(email)

    // Log successful login
    logSuccessfulLogin(user.id, ip_address)

    return {
        access_token: accessToken,
        refresh_token: refreshToken,
        expires_in: 900 // 15 minutes in seconds
    }
```

</details>

**DONE WHEN**:

- [ ] `POST /v1/auth/login` returns an access token and a refresh token
- [ ] Tampering with any byte of the payload makes verification fail
- [ ] Login with an unverified email is rejected
- [ ] A wrong password and an unknown email take the same time (no timing oracle)

---

### Day 19: IAM - Refresh Token Flow

**Goal**: Implement token refresh without re-authentication

**Theory**: Short-lived access tokens improve security. Refresh tokens allow getting new access tokens without logging in again. If refresh token is stolen, attacker has 30-day window. Mitigation: refresh token rotation (invalidate old token when new one issued).

**Task** (2 hours):

1. Create `refresh_tokens` table:
   - token_hash (hashed value)
   - user_id
   - expires_at
   - revoked_at
   - replaced_by (for rotation)
2. Implement POST `/v1/auth/refresh`:
   - Validate refresh token exists & not expired
   - Check not revoked
   - Generate new access token
   - Generate new refresh token (rotation)
   - Mark old refresh token as replaced
   - Return new tokens
3. Implement token family tracking (detect reuse)
4. If old token reused: revoke entire family (possible attack)

**Research Questions**:

- What is refresh token rotation?
- What is refresh token family?
- How do you handle refresh token theft?

**DONE WHEN**:

- [ ] Refresh returns a new access token
- [ ] The refresh token rotates — the old one is rejected after use
- [ ] Reusing a rotated token revokes the whole token family (theft detection)
- [ ] Logout invalidates the refresh token immediately

---

### Day 20: IAM - Password Reset Flow

**Goal**: Implement secure password reset

**Theory**: Password reset is high-risk:

- Must verify user identity (send to registered email)
- Token must expire quickly (1 hour max)
- Must be single-use
- New password must be different from old

**Task** (2 hours):

1. Implement POST `/v1/auth/forgot-password`:
   - Rate limit: 3 requests per hour per email
   - Generate reset token (expires in 1 hour)
   - Send email with reset link
   - Don't reveal if email exists
2. Implement POST `/v1/auth/reset-password`:
   - Validate token exists & not expired
   - Validate new password strength
   - Check new password != old password
   - Hash new password
   - Update user
   - Revoke all refresh tokens (force re-login everywhere)
   - Send notification email "Your password was changed"
3. Log all password changes for audit

**Research Questions**:

- Should password reset revoke all sessions?
- How do you prevent password reset phishing?

**DONE WHEN**:

- [ ] A reset request returns the same response whether or not the email exists
- [ ] The reset token is single-use and time-limited
- [ ] A successful reset invalidates **every** existing session and refresh token
- [ ] The new password must differ from the old one

---

## Day 21-25: Account Service (5 days)

### Day 21: Account Creation with FSM

**Goal**: Implement account lifecycle with finite state machine

**Theory**: Account lifecycle is complex:

```
pending → active → frozen → closed
          ↓
       suspended
```

Not all transitions are valid (can't go from closed → active). FSM prevents invalid state transitions.

**Data access for this service: native Hibernate, no Spring Data** (ADR-010). Do not add `spring-boot-starter-data-jpa`.

**Task** (2 hours):

0. Set up the persistence layer by hand:
   - Dependencies: `spring-boot-starter-jdbc` (DataSource + HikariCP), `org.hibernate.orm:hibernate-core`, `spring-orm`, `flyway-core`, PostgreSQL driver
   - A `HibernateConfig` `@Configuration` that defines a `LocalSessionFactoryBean` (packages to scan, dialect, `hbm2ddl.auto=validate`, `show_sql`, `format_sql`, `generate_statistics`) and a `HibernateTransactionManager`
   - Repositories are plain `@Repository` classes calling `sessionFactory.getCurrentSession()` — write `persist`, `find`, and one HQL query yourself
1. Create `accounts` table (from Day 7 design)
2. Implement state machine:
   ```
   Allowed transitions:
   pending → active (KYC completed)
   active → frozen (legal hold)
   active → suspended (suspicious activity)
   frozen → active (hold released)
   suspended → closed (terminated)
   active → closed (user requested)
   ```
3. Implement POST `/v1/accounts`:
   - Check user authenticated (require JWT)
   - Check user doesn't have too many accounts (limit 5)
   - Validate account type (checking, savings)
   - Generate unique account number
   - Create in 'pending' state
   - Publish "account.created" event
4. Implement validation: User can't create account if KYC not completed

**Research Questions**:

- How do banks generate account numbers?
- What's IBAN vs account number?
- Can account numbers be reused after closure? (NO!)
- What are the four Hibernate entity states (transient, managed, detached, removed)? Which one is your `Account` in after the transaction commits?
- What does `getCurrentSession()` need in order to work, and why does it fail outside `@Transactional`?

<details>
<summary><strong>Pseudo-code</strong> — open only after 30 minutes stuck</summary>

```
enum AccountStatus:
    PENDING
    ACTIVE
    FROZEN
    SUSPENDED
    CLOSED

class AccountStateMachine:
    def allowedTransitions():
        return {
            PENDING: [ACTIVE, CLOSED],
            ACTIVE: [FROZEN, SUSPENDED, CLOSED],
            FROZEN: [ACTIVE, CLOSED],
            SUSPENDED: [CLOSED],
            CLOSED: [] // Terminal state
        }

    def transition(currentStatus, newStatus):
        if newStatus not in allowedTransitions()[currentStatus]:
            throw InvalidStateTransitionError()
        return newStatus

function createAccount(userId, accountType):
    // Validate user
    user = getUser(userId)
    if user.kyc_level == 'none':
        throw Forbidden("Complete KYC before opening account")

    // Check account limit
    existingAccounts = countUserAccounts(userId)
    if existingAccounts >= 5:
        throw BadRequest("Maximum account limit reached")

    // Generate account number (10-12 digits, checksum)
    accountNumber = generateAccountNumber()

    // Create account
    account = Account(
        id=generateUUID(),
        user_id=userId,
        account_number=accountNumber,
        type=accountType,
        status=PENDING,
        currency='USD',
        opened_at=now()
    )

    database.save(account)

    // Create ledger entry (zero balance)
    ledgerService.createLedgerAccount(account.id, currency='USD')

    // Publish event
    publishEvent("account.created", account)

    // Auto-activate if KYC verified
    if user.kyc_level == 'verified':
        account.status = ACTIVE
        database.update(account)
        publishEvent("account.activated", account)

    return account
```

</details>

**DONE WHEN**:

- [ ] `POST /v1/accounts` creates an account in a valid initial state
- [ ] An illegal transition is rejected — a test proves CLOSED → ACTIVE fails
- [ ] Account numbers stay unique under 10,000 concurrent creates
- [ ] An event lands on `banking.account.events`
- [ ] `spring-boot-starter-data-jpa` is **not** on the classpath (`mvn dependency:tree | grep data-jpa` is empty)
- [ ] With SQL logging on, you can point to the exact INSERT Hibernate issued and explain **when** it was flushed

---

### Day 22: Account Operations

**Goal**: Implement account read operations with authorization

**Theory**: Users should only see their own accounts (unless joint account). Support staff might see accounts for support. Must check authorization on EVERY request.

**Task** (2 hours):

1. Implement GET `/v1/accounts`:
   - List current user's accounts only
   - Filter by status (e.g., active only)
   - Pagination (cursor-based)
   - Sort by opened_at
2. Implement GET `/v1/accounts/{id}`:
   - Check user owns account OR is support staff
   - Return full account details
   - Include current balance (call Ledger service)
3. Implement authorization middleware:
   - Extract user_id from JWT
   - Verify account belongs to user
4. Handle errors gracefully:
   - 404 vs 403 (don't leak information)
5. Implement PATCH with Hibernate dirty checking — load the entity, change fields, commit; **no explicit `update()` call**. Then do it once with a detached entity and `merge()` and compare the SQL
6. Handle `OptimisticLockException` / `StaleObjectStateException` from `@Version` and map it to **409 Conflict**

**Research Questions**:

- What is dirty checking, and when does Hibernate flush (`FlushMode.AUTO`)?
- What is the first-level cache? Why does a second `session.find()` for the same id issue no SQL?
- `persist` vs `merge` vs `update` — what are the differences?

**DONE WHEN**:

- [ ] `GET /v1/accounts` returns only the caller's accounts
- [ ] Requesting another user's account id returns **404**, not 403
- [ ] PATCH updates only permitted fields — mass assignment is blocked
- [ ] `version` increments on every update
- [ ] Two concurrent PATCHes on the same account: one succeeds, the other gets **409** (test proves it)

---

### Day 23: Account Closure

**Goal**: Implement secure account closure

**Theory**: Can't just delete account. Must:

- Check balance is zero
- Move to 'closed' state (soft delete)
- Keep record for auditing (7-10 years)
- Prevent any future transactions

**Task** (2 hours):

1. Implement POST `/v1/accounts/{id}/close`:
   - Verify user owns account
   - Check account status is 'active'
   - Call Ledger service to check balance
   - If balance > 0: reject closure
   - If balance < 0: reject (must be settled first)
   - Update status to 'closed'
   - Set closed_at timestamp
   - Record closure reason
   - Publish "account.closed" event
2. Implement validation: Closed accounts reject all operations
3. Design closure reasons enum:
   - user_requested
   - duplicate
   - fraudulent
   - regulatory
   - dormant

**Research Questions**:

- What happens to interest accrued after closure request?
- Can closed accounts be reopened? (Usually no)

**DONE WHEN**:

- [ ] An account with a non-zero balance cannot be closed (422)
- [ ] A closed account rejects new transactions
- [ ] Closure is a soft delete — the row remains with `deleted_at` set
- [ ] A closure event is published and audited

---

### Day 24: Joint Accounts

**Goal**: Implement multi-owner accounts

**Theory**: Joint accounts have multiple owners. Each owner has full access (in most cases). Complex rules:

- All owners must consent to open
- Any owner can transact
- Account closure requires all owners' consent (or one owner can remove self)

**Task** (2 hours):

1. Create `account_owners` table:
   - account_id
   - user_id
   - ownership_type (primary, joint)
   - permissions (view_only, transact)
   - added_at
   - added_by
2. Implement POST `/v1/accounts/{id}/owners`:
   - Add new owner (requires primary owner)
   - Send invitation to new owner
   - New owner must accept
3. Update authorization logic:
   - User can access account if they're an owner
4. Update closure logic:
   - Only primary owner can close
   - OR all owners must consent

**Research Questions**:

- What's the difference between joint vs authorized user?
- How do disputes between joint owners get resolved?
- Map `account_holders` with `@OneToMany(fetch = LAZY)`. Listing 20 accounts and touching `getHolders()` issues how many queries? Fix the N+1 with `JOIN FETCH` (HQL) and with `@BatchSize` — compare the SQL.
- What is `LazyInitializationException` and why is "open session in view" an anti-pattern?

**DONE WHEN**:

- [ ] Multiple owners can be attached with distinct roles
- [ ] Each role's permissions are enforced by a test
- [ ] Removing the last owner is rejected
- [ ] Every role combination has an authorization test
- [ ] Listing accounts with holders runs a **fixed** number of queries regardless of account count (assert with Hibernate `Statistics.getPrepareStatementCount()`)

---

### Day 25: Account Freeze/Unfreeze

**Goal**: Implement legal hold functionality

**Theory**: Banks must support freezing accounts:

- Court orders
- Fraud investigation
- Debt collection
  Frozen accounts: no withdrawals, but can receive deposits.

**Task** (2 hours):

1. Implement POST `/v1/accounts/{id}/freeze`:
   - Role check: only support/admin can freeze
   - Transition: active → frozen
   - Record freeze reason (legal_hold, fraud, etc)
   - Record freeze authority (court order number)
   - Publish "account.frozen" event
2. Implement POST `/v1/accounts/{id}/unfreeze`:
   - Role check: only admin
   - Transition: frozen → active
   - Record unfreeze reason
   - Publish event
3. Update Ledger service:
   - Frozen accounts: reject debits, allow credits
4. Design audit trail for freeze/unfreeze actions

**DONE WHEN**:

- [ ] A frozen account rejects debits and allows credits (or your documented rule)
- [ ] Freeze/unfreeze requires an elevated role and records a reason in the audit log
- [ ] Existing holds behave exactly as your documented rule says
- [ ] The state machine test covers freezing from every legal source state

---

## Day 26-35: Ledger Service (10 days)

### Day 26: Ledger Account Creation

**Goal**: Set up ledger entries for each banking account

**Theory**: Ledger service is separate from Account service:

- Account service: metadata (account number, type, owner)
- Ledger service: money (balances, transactions)

Separation of concerns allows scaling independently.

**Data access for this service: JDBC only — no JPA, no Hibernate. Database: Oracle** (ADR-010).

**Task** (2 hours):

1. Set up Spring Boot project with:
   - Java 21 + Spring Boot 3.x
   - Spring Web + `spring-boot-starter-jdbc` (**not** Spring Data JPA)
   - Oracle JDBC driver `com.oracle.database.jdbc:ojdbc11`
   - Flyway migrations + `flyway-database-oracle`
   - BigDecimal for precise monetary calculations
   - Java gRPC starter/client for internal service communication
2. **Raw JDBC first** (throw-away, but do it): write `createLedgerAccount` using only `DataSource` → `Connection` → `PreparedStatement` → `executeUpdate()`, with `setAutoCommit(false)`, `commit()`, `rollback()` in `catch`, and try-with-resources. Then refactor it to `JdbcTemplate` and write down every line Spring removed.
3. Create `ledger_accounts` table (from Day 8 design)
4. Implement gRPC service `CreateLedgerAccount`:
   - Called by Account service when account created
   - Initialize with zero balance
   - Set currency
   - Return ledger_account_id
5. Implement idempotency (account_id is natural idempotency key — enforce it with a UNIQUE constraint and translate `DuplicateKeyException`)
6. Write a `RowMapper<LedgerAccount>`; convert `RAW(16)` ↔ `java.util.UUID` yourself (16-byte array)

**Research Questions**:

- Why use Decimal type instead of float?
- What precision is needed? (cents: 2 decimals, stock trading: 4 decimals)
- What does `@Transactional` actually do? (proxy → `DataSourceTransactionManager` → binds a `Connection` to the thread → `setAutoCommit(false)`). Why does calling a `@Transactional` method from the same class bypass it?
- Why must `ResultSet`, `Statement` and `Connection` be closed, and in what order? What happens to the pool if you forget?

<details>
<summary><strong>Pseudo-code</strong> — open only after 30 minutes stuck</summary>

```
function createLedgerAccount(accountId, currency):
    // Check if already exists (idempotency)
    existing = findLedgerAccountByAccountId(accountId)
    if existing:
        return existing

    ledgerAccount = LedgerAccount(
        id=generateUUID(),
        account_id=accountId,
        currency=currency,
        available_balance=Decimal("0.00"),
        pending_balance=Decimal("0.00"),
        hold_balance=Decimal("0.00"),
        total_balance=Decimal("0.00"),
        version=0
    )

    database.save(ledgerAccount)

    // Record creation in audit log
    auditLog.record("ledger_account.created", ledgerAccount)

    return ledgerAccount
```

</details>

**DONE WHEN**:

- [ ] A ledger account is created with a chart-of-accounts type (asset/liability/equity/income/expense)
- [ ] The normal balance side is enforced by the account type
- [ ] Creating a duplicate ledger account for the same account is prevented
- [ ] `SUM(debits) = SUM(credits)` still holds afterwards
- [ ] The raw-JDBC version exists in your notes/commit history and a test proves its `rollback()` path
- [ ] No `jakarta.persistence` / `org.hibernate` import exists in the Ledger codebase

---

### Day 27: Balance Inquiry

**Goal**: Implement fast balance checks

**Theory**: Balance inquiries are the most frequent operation (every API call checks balance). Must be:

- Sub-millisecond (cache if needed)
- Strongly consistent (can't return stale balance)
- Show available vs pending

Available balance = total - pending - hold

**Task** (2 hours):

1. Implement GET `/v1/ledger/accounts/{accountId}/balance`:
   - Return all balance types:
     - total_balance (all money)
     - available_balance (can be withdrawn)
     - pending_balance (holds not yet cleared)
     - hold_balance (frozen funds)
2. Add Redis caching:
   - Cache balance for 5 seconds
   - Invalidate cache on any transaction
   - Handle cache stampede (only one worker thread refreshes)
3. Implement optimistic locking (version field) **by hand in SQL**:
   - `UPDATE ledger_accounts SET ..., version = version + 1 WHERE id = ? AND version = ?`
   - `jdbcTemplate.update(...)` returns the row count — `0` means someone else won; throw and let the caller retry or 409
4. Add monitoring: P99 latency must be < 10ms

**Research Questions**:

- What's the difference between available and current balance?
- How do banks handle negative balances?

**DONE WHEN**:

- [ ] The response returns all four components: total, available, pending, hold
- [ ] `available = total - hold` — verified after placing a hold
- [ ] The balance is derived from or reconciled against journal lines, not a cached column alone
- [ ] p99 < 100ms with 1M journal lines (your Day 4 SLO)

---

### Day 28: Posting Transactions (Credits)

**Goal**: Implement credit operations (adding money)

**Theory**: Credits increase balance. Sources:

- Deposits
- Incoming transfers
- Interest payments
- Refunds

Every credit creates a journal entry with two lines:

- Debit: External account (or suspense account)
- Credit: Customer account

**Task** (2 hours):

1. Implement POST `/v1/ledger/credit`:
   - Parameters: accountId, amount, description, idempotencyKey
   - Validate amount > 0
   - Create journal entry
   - Create two journal lines:
     - Line 1: Debit external account
     - Line 2: Credit customer account
   - Update ledger_account.total_balance
   - Check constraint: Sum(debits) = Sum(credits)
   - Use database transaction (ACID)
   - Insert both journal lines with one `jdbcTemplate.batchUpdate(...)` call
2. Implement idempotency (critical!)
3. Publish "balance.updated" event (via the outbox table, in the same transaction — never directly to Kafka inside the transaction)

**Research Questions**:

- In PostgreSQL a failed statement aborts the whole transaction; in Oracle only that statement is rolled back. What does that change for "catch `DuplicateKeyException` on the idempotency key and re-read" inside one transaction?
- Which Oracle isolation levels exist, and why is READ COMMITTED + `SELECT ... FOR UPDATE` usually preferred over SERIALIZABLE (`ORA-08177`)?

<details>
<summary><strong>Pseudo-code</strong> — open only after 30 minutes stuck</summary>

```
function creditAccount(accountId, amount, description, idempotencyKey):
    // Check idempotency
    existing = checkIdempotency(idempotencyKey)
    if existing:
        return existing

    // Validate amount
    if amount <= 0:
        throw BadRequest("Amount must be positive")

    // Start database transaction
    transaction.begin()
    try:
        // Lock ledger account (prevent concurrent updates)
        ledgerAccount = database.selectForUpdate(ledger_accounts, accountId)

        // Create journal entry
        journalEntry = JournalEntry(
            id=generateUUID(),
            idempotency_key=idempotencyKey,
            entry_type='deposit',
            description=description
        )
        database.save(journalEntry)

        // Create journal lines (double-entry)
        debitLine = JournalLine(
            journal_entry_id=journalEntry.id,
            ledger_account_id=EXTERNAL_ACCOUNT_ID,
            line_type='debit',
            amount=amount
        )

        creditLine = JournalLine(
            journal_entry_id=journalEntry.id,
            ledger_account_id=ledgerAccount.id,
            line_type='credit',
            amount=amount
        )

        database.save([debitLine, creditLine])

        // Update balance
        ledgerAccount.total_balance += amount
        ledgerAccount.available_balance += amount
        ledgerAccount.version += 1
        database.update(ledgerAccount)

        // Verify double-entry constraint
        if not verifyBalanced(journalEntry.id):
            throw InternalError("Journal entry not balanced!")

        transaction.commit()

        // Publish event
        publishEvent("balance.updated", {
            account_id: accountId,
            new_balance: ledgerAccount.available_balance
        })

        // Store idempotency
        storeIdempotency(idempotencyKey, journalEntry)

        return journalEntry

    catch error:
        transaction.rollback()
        throw error
```

</details>

**DONE WHEN**:

- [ ] A credit creates exactly two lines that sum to zero
- [ ] `SUM(debits) = SUM(credits)` after 1,000 randomized postings
- [ ] Concurrent credits to one account show no lost update
- [ ] A negative or zero amount is rejected
- [ ] A test forces the **second** line insert to fail and proves the entry, first line and balance change were all rolled back

---

### Day 29: Posting Transactions (Debits)

**Goal**: Implement debit operations with overdraft protection

**Theory**: Debits decrease balance. Must check:

- Sufficient available balance
- Account not frozen
- Within daily limit

**Task** (2 hours):

1. Implement POST `/v1/ledger/debit`:
   - Validate amount > 0
   - Lock account (SELECT FOR UPDATE)
   - Check available balance >= amount
   - If insufficient: reject with specific error
   - Create journal entry (reversed from credit)
   - Update balance
   - Commit transaction
2. Implement overdraft handling:
   - Some accounts allow overdraft (up to limit)
   - Business accounts might have this
   - Personal accounts usually disallow
3. Handle concurrent debits (race condition):
   - Two requests to withdraw $50 each
   - Balance only $60
   - Both should not succeed
   - Solution: Row-level locking — write the `SELECT ... FROM ledger_accounts WHERE id = ? FOR UPDATE` yourself
4. Prevent deadlocks on transfers: always lock the two accounts in a fixed order (e.g. by id). Reproduce `ORA-00060: deadlock detected` first by locking in request order, then fix it
5. Try `FOR UPDATE WAIT 3` and `FOR UPDATE NOWAIT` and map `ORA-30006` / `ORA-00054` to a retryable error

**Research Questions**:

- What is optimistic vs pessimistic locking?
- How do banks handle overdraft fees?
- Oracle readers never block writers and writers never block readers (multi-version read consistency via undo). What exactly does `FOR UPDATE` block, and what does a plain `SELECT` see while another transaction holds the lock?

**DONE WHEN**:

- [ ] A debit beyond available balance is rejected
- [ ] Two concurrent full-balance debits: **exactly one** succeeds
- [ ] Any overdraft rule follows your documented policy
- [ ] The ledger still balances after the concurrency test
- [ ] A test with 50 concurrent transfers in both directions between A and B finishes with **no** `ORA-00060`

---

### Day 30: Holds (Pending Transactions)

**Goal**: Implement fund holds for pending transactions

**Theory**: When you use a debit card, merchant places a hold:

- Money is not immediately transferred
- Hold reserves the amount (reduces available balance)
- Hold is released or captured within 7 days
- If captured: debit account
- If released: restore available balance

**Task** (2 hours):

1. Implement POST `/v1/ledger/holds`:
   - Place hold on account
   - Check available_balance >= amount
   - Update balances:
     ```
     available_balance -= amount
     hold_balance += amount
     // total_balance unchanged
     ```
   - Create journal entry with status='pending'
   - Set hold expiry (7 days)
2. Implement POST `/v1/ledger/holds/{id}/capture`:
   - Convert hold to actual debit
   - Update balances:
     ```
     hold_balance -= amount
     total_balance -= amount
     ```
   - Update journal entry status='completed'
3. Implement POST `/v1/ledger/holds/{id}/release`:
   - Release hold without capture
   - Restore available balance
4. Implement background job:
   - Auto-release expired holds (after 7 days)

**Research Questions**:

- Why do holds expire?
- What happens if hold amount != capture amount?

**DONE WHEN**:

- [ ] Placing a hold reduces `available` but **not** `total`
- [ ] Releasing a hold restores `available`
- [ ] A scheduled job auto-releases expired holds
- [ ] A hold larger than the available balance is rejected

---

### Day 31: Reversal & Adjustments

**Goal**: Implement transaction corrections

**Theory**: Sometimes transactions must be reversed:

- Merchant refund
- Bank error
- Fraud reversal
  Reversals create offsetting journal entries (don't delete original).

**Task** (2 hours):

1. Implement POST `/v1/ledger/reverse`:
   - Parameters: originalJournalEntryId, reason
   - Create new journal entry with reversed lines:
     - Original: Debit A, Credit B
     - Reversal: Debit B, Credit A
   - Link reversal to original (reversal_of field)
   - Update balances
   - Mark original as 'reversed'
2. Implement validation:
   - Can't reverse already-reversed entry
   - Can't reverse pending entry (release hold instead)
3. Implement manual adjustments (admin only):
   - For bank errors
   - Requires approval + reason

**Research Questions**:

- Why create reversal instead of deleting transaction?
- What's the difference between reversal and refund?

**DONE WHEN**:

- [ ] A reversal creates new compensating entries; the original rows are untouched
- [ ] Reversing the same entry twice is prevented
- [ ] The ledger balances after the reversal
- [ ] The reversal links to the original entry id and is audited

---

### Day 32: Interest Calculation

**Goal**: Implement interest accrual for savings accounts

**Theory**: Savings accounts earn interest:

- Calculated daily (on daily closing balance)
- Compounded monthly
- Posted monthly (credited to account)

Formula: Interest = Principal × Rate × Time / 365

**Task** (2 hours):

1. Implement daily interest calculation:
   - Run at end of each day
   - For each savings account:
     - Calculate interest: balance × (annual_rate / 365)
     - Store in `accrued_interest` field
2. Implement monthly posting:
   - Run on last day of month
   - Credit accrued_interest to account
   - Reset accrued_interest to 0
3. Create `interest_rates` table:
   - account_type
   - rate (e.g., 0.05 for 5% APY)
   - effective_from
   - effective_to
4. Handle edge cases:
   - Account opened mid-month
   - Account closed mid-month
   - Negative balance (charge interest?)

**Research Questions**:

- What's the difference between APR and APY?
- How is compound interest calculated?

**DONE WHEN**:

- [ ] Interest is computed with `BigDecimal` and a documented rounding mode (HALF_EVEN)
- [ ] The day-count convention is chosen and written down
- [ ] Posting interest creates balanced entries
- [ ] Recomputation is deterministic — same inputs give byte-identical output

---

### Day 33: Balance Reconciliation

**Goal**: Implement daily balance verification

**Theory**: At end of each day, verify:

- Sum of all account balances = Sum of all journal entries
- No orphaned journal entries
- No accounts with negative balance (unless allowed)

This detects bugs early.

**Task** (2 hours):

1. Implement reconciliation job:

   ```
   reported_balance = sum(ledger_accounts.total_balance)
   calculated_balance = sum(journal_lines where type='credit')
                       - sum(journal_lines where type='debit')

   if reported_balance != calculated_balance:
       ALERT: Balance mismatch!
   ```

2. Implement per-account reconciliation:
   - For each account, recalculate balance from journal entries
   - Compare with stored balance
   - Flag discrepancies
3. Implement repair process (if mismatch found):
   - Lock account
   - Recalculate correct balance
   - Create adjustment entry
   - Update account balance
4. Send alerts to ops team on mismatch
5. Do the per-account recalculation as **one set-based SQL statement** (`GROUP BY ledger_account_id` joined to `ledger_accounts`), not a Java loop of queries — compare the timings

**Research Questions**:

- How often do banks reconcile?
- What causes balance discrepancies?

**DONE WHEN**:

- [ ] A job compares computed balances against stored balances and reports differences
- [ ] Deliberately injected drift is detected by that job
- [ ] `ledger_imbalance_amount` is exported as a metric
- [ ] A non-zero imbalance raises an alert

---

### Day 34: Statement Generation

**Goal**: Implement account statement generation

**Theory**: Banks provide monthly statements with:

- Opening balance
- All transactions
- Closing balance
- Interest earned
- Fees charged

**Task** (2 hours):

1. Implement GET `/v1/ledger/accounts/{id}/statement`:
   - Parameters: startDate, endDate
   - Query journal entries for account in date range
   - Calculate opening balance (balance before startDate)
   - List all transactions chronologically
   - Calculate running balance
   - Calculate closing balance
   - Group by type (deposits, withdrawals, fees, interest)
2. Format as:

   ```
   Account Statement
   Period: Mar 1, 2026 - Mar 31, 2026

   Opening Balance: $1,000.00

   Transactions:
   Mar 5  Deposit          +$500.00   $1,500.00
   Mar 10 ATM Withdrawal   -$100.00   $1,400.00
   Mar 15 Transfer Out     -$200.00   $1,200.00
   Mar 31 Interest Credit  +$5.00     $1,205.00

   Closing Balance: $1,205.00
   ```

3. Implement PDF generation (use library)
4. Store statements in S3

**Research Questions**:

- Are statements legally required?
- How long must banks retain statements?

**DONE WHEN**:

- [ ] A statement for a period sums to its closing balance
- [ ] `opening + credits - debits = closing` is asserted, not assumed
- [ ] The same period regenerates an identical statement
- [ ] Large periods paginate

---

### Day 35: Ledger Performance Testing

**Goal**: Validate ledger performance under load

**Theory**: Ledger is the bottleneck. Must handle:

- 1000+ transactions per second
- Sub-millisecond balance checks
- No lost transactions (ACID)

**Task** (2 hours):

1. Write load test script:
   - Simulate 1000 concurrent users
   - Each performs: balance check, debit, credit
   - Run for 5 minutes
2. Measure:
   - Throughput (transactions/second)
   - Latency (P50, P95, P99)
   - Error rate
   - Database connections
3. Identify bottlenecks:
   - Row-level locks causing contention?
   - Database connection pool exhausted?
   - CPU bound or I/O bound?
4. Implement optimizations:
   - Add indexes on common queries — read the plan with `EXPLAIN PLAN FOR ...` and `SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(format => 'ALLSTATS LAST'))`
   - Tune connection pool size
   - Tune JDBC: statement caching, `fetchSize`, batch size for inserts
   - Add read replicas for balance checks (design only — Oracle Free has no Data Guard; explain how Active Data Guard would serve reads)
5. Set SLOs:
   - P99 < 100ms for balance checks
   - P99 < 500ms for transactions
   - 0% error rate

**Research Questions**:

- What's the difference between latency and throughput?
- How do you scale a ledger horizontally?
- Oracle Free is capped at 2 CPU threads and 2 GB RAM. Which of your numbers are limited by that cap rather than by your code?

**DONE WHEN**:

- [ ] 1M journal lines are seeded
- [ ] Balance query p99 < 100ms
- [ ] Transfer p99 < 500ms under concurrent load
- [ ] `DBMS_XPLAN` output confirms the index is used — you did not assume it

---

## Day 36-45: Transaction Service (10 days)

### Day 36: Transaction Service Setup

**Goal**: Set up orchestrator for multi-step transactions

**Theory**: Transaction service coordinates transfers:

- Doesn't store money (that's Ledger's job)
- Orchestrates saga across Account + Ledger + Notification services
- Tracks transaction state

**Task** (2 hours):

1. Set up Spring Boot project
2. Create `transactions` table:
   ```sql
   CREATE TABLE transactions (
       id UUID PRIMARY KEY,
       idempotency_key VARCHAR(255) UNIQUE,
       type VARCHAR(50), -- internal_transfer, external_payment, deposit, withdrawal
       from_account_id UUID,
       to_account_id UUID,
       amount DECIMAL(19, 4),
       currency VARCHAR(3),
       status VARCHAR(20), -- initiated, processing, completed, failed, reversed
       initiated_by UUID, -- user_id
       initiated_at TIMESTAMP,
       completed_at TIMESTAMP,
       error_message TEXT
   );
   ```
3. Create `transaction_steps` table (for saga):
   ```sql
   CREATE TABLE transaction_steps (
       id UUID PRIMARY KEY,
       transaction_id UUID,
       step_name VARCHAR(50), -- validate, hold, debit, credit, notify
       status VARCHAR(20), -- pending, completed, failed, compensated
       started_at TIMESTAMP,
       completed_at TIMESTAMP,
       error_message TEXT
   );
   ```
4. Design transaction state machine

**Research Questions**:

- What's the difference between transaction and transfer?

**DONE WHEN**:

- [ ] The service boots and `/actuator/health` returns UP
- [ ] It can call Ledger over gRPC and Account over REST
- [ ] `transactions` and `saga_state` tables are migrated
- [ ] A trace from gateway → transaction → ledger appears as one trace in Jaeger

---

### Day 37: Internal Transfer - Validation Step

**Goal**: Implement pre-flight checks for transfers

**Theory**: Before initiating transfer, validate:

- Source account exists and active
- Destination account exists and active
- Source has sufficient balance
- Transfer within daily limit
- Transfer not to same account
- Amount > 0

**Task** (2 hours):

1. Implement POST `/v1/transfers`:
   - Extract user_id from JWT
   - Validate request payload
   - Check user owns source account
   - Rate limit: 100 transfers per hour per user
2. Implement validation chain:
   ```
   validateAccounts() →
   validateBalance() →
   validateLimits() →
   validateCompliance()
   ```
3. For each validation:
   - If fails: return specific error
   - If passes: continue
4. Create transaction record with status='initiated'
5. Return transaction_id immediately (don't wait for completion)

<details>
<summary><strong>Pseudo-code</strong> — open only after 30 minutes stuck</summary>

```
function initiateTransfer(fromAccountId, toAccountId, amount, description):
    // Idempotency check
    idempotencyKey = request.headers['X-Idempotency-Key']
    existing = checkIdempotency(idempotencyKey)
    if existing:
        return existing

    // Validate request
    if amount <= 0:
        throw BadRequest("Amount must be positive")

    if fromAccountId == toAccountId:
        throw BadRequest("Cannot transfer to same account")

    // Validate accounts
    fromAccount = accountService.getAccount(fromAccountId)
    if not fromAccount:
        throw NotFound("Source account not found")

    if fromAccount.status != 'active':
        throw BadRequest("Source account is not active")

    toAccount = accountService.getAccount(toAccountId)
    if not toAccount:
        throw NotFound("Destination account not found")

    if toAccount.status != 'active':
        throw BadRequest("Destination account is not active")

    // Validate balance
    balance = ledgerService.getBalance(fromAccountId)
    if balance.available_balance < amount:
        throw BadRequest("Insufficient funds")

    // Check daily limit
    todayTotal = sumTransfersToday(fromAccountId)
    if todayTotal + amount > DAILY_LIMIT:
        throw BadRequest("Daily transfer limit exceeded")

    // Create transaction record
    transaction = Transaction(
        id=generateUUID(),
        idempotency_key=idempotencyKey,
        type='internal_transfer',
        from_account_id=fromAccountId,
        to_account_id=toAccountId,
        amount=amount,
        currency='USD',
        status='initiated',
        initiated_by=current_user_id,
        initiated_at=now()
    )

    database.save(transaction)

    // Execute saga asynchronously
    saga.execute(transaction)

    return {
        transaction_id: transaction.id,
        status: 'initiated',
        message: 'Transfer is being processed'
    }
```

</details>

**DONE WHEN**:

- [ ] A transfer to a closed or frozen account is rejected before any money moves
- [ ] A same-account transfer is rejected
- [ ] A currency mismatch is rejected
- [ ] **Zero** ledger rows are created when validation fails

---

### Day 38: Transfer Saga - Hold Step

**Goal**: Implement fund hold as first saga step

**Theory**: Saga pattern for transfer:

1. Hold funds on source account (reserving)
2. Debit source account
3. Credit destination account
4. Release hold
5. Send notifications

If any step fails: execute compensating transactions.

**Task** (2 hours):

1. Implement saga orchestrator:
   ```java
   class TransferSaga {
       steps = [
           new HoldStep(),
           new DebitStep(),
           new CreditStep(),
           new ReleaseHoldStep(),
           new NotifyStep()
       ]

       compensations = {
           HoldStep: ReleaseHoldCompensation,
           DebitStep: CreditBackCompensation,
           CreditStep: DebitBackCompensation
       }
   }
   ```
2. Implement HoldStep:
   - Call ledgerService.placeHold(fromAccountId, amount)
   - If successful: save hold_id, proceed to next step
   - If failed: mark transaction as 'failed'
3. Implement ReleaseHoldCompensation:
   - Call ledgerService.releaseHold(hold_id)
4. Store step progress in transaction_steps table

<details>
<summary><strong>Pseudo-code</strong> — open only after 30 minutes stuck</summary>

```
class TransferSaga:
    def execute(transaction):
        for step in steps:
            // Record step start
            stepRecord = TransactionStep(
                transaction_id=transaction.id,
                step_name=step.name,
                status='pending',
                started_at=now()
            )
            database.save(stepRecord)

            try:
                result = step.execute(transaction)

                stepRecord.status = 'completed'
                stepRecord.completed_at = now()
                stepRecord.result = result
                database.update(stepRecord)

            catch error:
                stepRecord.status = 'failed'
                stepRecord.error_message = error.message
                database.update(stepRecord)

                // Execute compensations for completed steps
                this.compensate(transaction)

                transaction.status = 'failed'
                database.update(transaction)

                return

        // All steps successful
        transaction.status = 'completed'
        transaction.completed_at = now()
        database.update(transaction)

    def compensate(transaction):
        completedSteps = getCompletedSteps(transaction.id).reverse()

        for stepRecord in completedSteps:
            compensation = compensations[stepRecord.step_name]
            compensation.execute(transaction, stepRecord.result)
```

</details>

**DONE WHEN**:

- [ ] The hold is placed before the debit and `available` drops
- [ ] A failure after the hold releases it — compensation actually runs
- [ ] Saga state is persisted between steps
- [ ] Killing the service after the hold and restarting resumes or releases it

---

### Day 39: Transfer Saga - Debit/Credit Steps

**Goal**: Complete money movement

**Task** (2 hours):

1. Implement DebitStep:
   - Call ledgerService.debit(fromAccountId, amount)
   - If fails: compensate (release hold)
2. Implement CreditStep:
   - Call ledgerService.credit(toAccountId, amount)
   - If fails: compensate (credit back to source, release hold)
3. Implement ReleaseHoldStep:
   - Call ledgerService.releaseHold(hold_id)
4. Handle partial failures:
   - Debit succeeded but credit failed
   - Must reverse debit (cannot leave money in limbo)
5. Add retry logic:
   - If step fails due to network error: retry 3 times
   - If fails due to business logic: don't retry
6. Test failure scenarios:
   - Destination account closed mid-transfer
   - Network timeout during credit
   - Database deadlock

**DONE WHEN**:

- [ ] The full happy path moves money and both balances are correct
- [ ] A failure at the credit step reverses the debit and releases the hold
- [ ] `SUM(debits) = SUM(credits)` after 100 randomly injected failures
- [ ] No saga is left in EXECUTING when the test finishes

---

### Day 40: Transaction Notifications

**Goal**: Notify users of transaction events

**Theory**: Users expect real-time notifications:

- "You sent $100 to Alice"
- "You received $50 from Bob"
- "Transfer failed: insufficient funds"

**Task** (2 hours):

1. Create NotifyStep in saga:
   - Call notificationService.send()
   - Send to both sender and recipient
   - Different messages for each
2. Implement async notification:
   - Don't block transaction on notification failure
   - If notification fails: log and retry later
3. Implement notification service (stub):
   - POST `/v1/notifications/send`
   - Store in database
   - Push to Kafka 'notification.requested' topic
   - Worker consumes and sends (email, push, SMS)
4. Design notification payload:
   ```json
   {
     "user_id": "user_123",
     "type": "transfer_sent",
     "channel": "push",
     "title": "Money sent",
     "body": "You sent $100.00 to Alice",
     "data": {
       "transaction_id": "txn_456",
       "amount": "100.00",
       "recipient": "Alice Smith"
     }
   }
   ```

**DONE WHEN**:

- [ ] A completed transfer publishes an event
- [ ] The notification service consumes it and creates exactly one row
- [ ] Replaying that event 10 times still yields one notification
- [ ] A notification failure does **not** fail the transfer

---

### Day 41: Transaction History & Search

**Goal**: Implement transaction queries

**Theory**: Users need to search transactions:

- By date range
- By account
- By type (sent vs received)
- By status

Must be fast (indexed) and paginated.

**Task** (2 hours):

1. Implement GET `/v1/transactions`:
   - Filter by account_id
   - Filter by date range
   - Filter by type
   - Filter by status
   - Sort by date (newest first)
   - Cursor-based pagination
2. Add database indexes:
   ```sql
   CREATE INDEX idx_transactions_from_account ON transactions(from_account_id, initiated_at DESC);
   CREATE INDEX idx_transactions_to_account ON transactions(to_account_id, initiated_at DESC);
   CREATE INDEX idx_transactions_user ON transactions(initiated_by, initiated_at DESC);
   ```
3. Implement search:
   - Search by description (full-text search)
   - Search by amount (exact or range)
4. Add CSV export for date range

**Research Questions**:

- What's the difference between cursor-based and offset-based pagination?
- Why is offset-based pagination slow for large datasets?

**DONE WHEN**:

- [ ] History returns only the caller's transactions
- [ ] Cursor pagination stays stable while new rows are inserted concurrently
- [ ] Date, amount and status filters work and use an index
- [ ] p99 < 200ms with 1M rows

---

### Day 42: Transaction Limits & Velocity Checks

**Goal**: Implement fraud prevention

**Theory**: Banks limit transactions to prevent fraud:

- **Per-transaction limit**: $5,000 per transfer
- **Daily limit**: $10,000 per day
- **Velocity checks**: No more than 10 transfers per hour

**Task** (2 hours):

1. Create `transaction_limits` table:
   ```sql
   CREATE TABLE transaction_limits (
       account_id UUID,
       limit_type VARCHAR(50), -- per_transaction, daily, weekly, monthly
       max_amount DECIMAL(19, 4),
       max_count INT,
       effective_from TIMESTAMP,
       effective_to TIMESTAMP
   );
   ```
2. Implement limit checks in validation:
   - Check transaction amount <= per_transaction_limit
   - Calculate today's total transfers
   - Check today's total + amount <= daily_limit
   - Count transfers in last hour
   - Check count <= velocity_limit
3. Implement different limits for:
   - New accounts (lower limits)
   - Verified accounts (higher limits)
   - Business accounts (highest limits)
4. Make limits configurable per account

**Research Questions**:

- How do banks detect unusual spending patterns?
- What's the difference between rule-based and ML-based fraud detection?

**DONE WHEN**:

- [ ] The per-transaction ceiling is enforced by KYC level
- [ ] The daily aggregate limit holds under concurrent requests
- [ ] A limit rejection returns 422 with a specific problem type
- [ ] Counters expire correctly at the window boundary

---

### Day 43: Scheduled Transfers

**Goal**: Implement recurring transfers

**Theory**: Users want to schedule:

- One-time future transfer ("Pay rent on April 1")
- Recurring transfers ("Pay $1000 every month")

**Task** (2 hours):

1. Create `scheduled_transfers` table:
   ```sql
   CREATE TABLE scheduled_transfers (
       id UUID PRIMARY KEY,
       from_account_id UUID,
       to_account_id UUID,
       amount DECIMAL(19, 4),
       currency VARCHAR(3),
       schedule_type VARCHAR(20), -- once, daily, weekly, monthly
       next_execution_at TIMESTAMP,
       last_execution_at TIMESTAMP,
       status VARCHAR(20), -- active, paused, cancelled, completed
       created_at TIMESTAMP
   );
   ```
2. Implement POST `/v1/scheduled-transfers`:
   - Create scheduled transfer record
   - Calculate next_execution_at
3. Implement background job:
   - Run every minute
   - Find scheduled_transfers where next_execution_at <= now()
   - Execute transfer
   - Update next_execution_at (for recurring)
   - Handle failures (retry? skip? notify user?)
4. Implement pause/resume/cancel operations

**Research Questions**:

- What if scheduled transfer date is weekend?
- What if insufficient funds on scheduled date?

**DONE WHEN**:

- [ ] A scheduled transfer executes at its due time
- [ ] A double-run of the scheduler does not execute it twice
- [ ] Insufficient funds at execution follows your documented retry rule
- [ ] Cancelling before execution works

---

### Day 44: Transaction Disputes

**Goal**: Implement dispute resolution process

**Theory**: Users can dispute transactions:

- Unauthorized transaction (fraud)
- Duplicate charge
- Wrong amount
- Service not received

**Task** (2 hours):

1. Create `disputes` table:
   ```sql
   CREATE TABLE disputes (
       id UUID PRIMARY KEY,
       transaction_id UUID,
       raised_by UUID,
       reason VARCHAR(50),
       description TEXT,
       status VARCHAR(20), -- open, investigating, resolved, rejected
       resolution TEXT,
       created_at TIMESTAMP,
       resolved_at TIMESTAMP
   );
   ```
2. Implement POST `/v1/transactions/{id}/dispute`:
   - Create dispute record
   - Freeze related funds (provisional credit)
   - Notify support team
   - Set status to 'investigating'
3. Implement admin endpoints:
   - GET `/v1/disputes` (list all disputes)
   - POST `/v1/disputes/{id}/resolve`
   - POST `/v1/disputes/{id}/reject`
4. Implement resolution actions:
   - If resolved in user's favor: reverse transaction
   - If rejected: unfreeze funds

**Research Questions**:

- What's the chargeback process?
- What's Regulation E (US electronic funds law)?

**DONE WHEN**:

- [ ] A dispute can be opened against a settled transaction
- [ ] Any provisional credit is a real double-entry posting
- [ ] The dispute state machine rejects illegal transitions
- [ ] Resolution posts a final adjusting entry — history is never edited

---

### Day 45: Transaction Analytics

**Goal**: Implement transaction reporting

**Theory**: Banks need analytics:

- Total transaction volume (count and amount)
- Average transaction size
- Peak transaction times
- Most common transaction types
- Geographic distribution


**Task** (2 hours):

1. Implement GET `/v1/analytics/transactions`:
   - Parameters: dateRange, granularity (hourly, daily, monthly)
   - Return aggregated data
2. Implement queries:
   ```sql
   -- Daily transaction volume
   SELECT
       DATE(initiated_at) as date,
       COUNT(*) as count,
       SUM(amount) as total_amount,
       AVG(amount) as avg_amount
   FROM transactions
   WHERE status = 'completed'
   GROUP BY DATE(initiated_at);
   ```
3. Add caching (analytics don't need real-time data)
4. Implement dashboard:
   - Total transactions today
   - Total volume today
   - Failed transaction rate
   - Average processing time

**Research Questions**:

- What's OLTP vs OLAP?
- Should analytics queries run on production database?

**DONE WHEN**:

- [ ] Aggregates are computed from the ledger, not the transactions table
- [ ] Spend-by-category totals are correct on seeded data
- [ ] Analytics queries hit a read model or replica, never the write path
- [ ] No PII appears in exported aggregates

---

# Phase 3: External Integrations (Days 46-65)

## Day 46-55: Payment Service (10 days)

### Day 46: Payment Service Architecture

**Goal**: Design external payment integration

**Theory**: Payment service handles:

- ACH transfers (US bank transfers)
- Wire transfers (domestic and international)
- Card payments (debit/credit)
- External payment APIs (Stripe, Plaid, etc.)

Key challenges:

- Each payment rail has different processing times
- Must handle async webhooks
- Must reconcile with external statements

**Task** (2 hours):

1. Research payment rails:
   - ACH: 1-3 business days, low cost
   - Wire: Same day, high cost
   - RTP (Real-Time Payments): Instant, medium cost
   - Cards: Instant authorization, settlement next day
2. Design `external_payments` table:
   ```sql
   CREATE TABLE external_payments (
       id UUID PRIMARY KEY,
       type VARCHAR(50), -- ach, wire, card
       direction VARCHAR(20), -- incoming, outgoing
       internal_account_id UUID,
       external_account TEXT, -- encrypted
       amount DECIMAL(19, 4),
       currency VARCHAR(3),
       status VARCHAR(20), -- initiated, pending, completed, failed, returned
       provider VARCHAR(50), -- stripe, plaid, manual
       provider_payment_id VARCHAR(255),
       initiated_at TIMESTAMP,
       completed_at TIMESTAMP
   );
   ```
3. Design webhook handling:
   - POST `/v1/webhooks/stripe`
   - Verify webhook signature
   - Update payment status
   - Publish event
4. Document integration requirements

**DONE WHEN**:

- [ ] The `external_payments` table is migrated
- [ ] The payment status state machine lists every legal transition
- [ ] The webhook endpoint is designed: path, auth, response codes
- [ ] `docs/services/payment/overview.md` matches what you designed

---

### Day 47: ACH Integration (Theory)

**Goal**: Understand ACH system

**Theory**: ACH (Automated Clearing House) is the backbone of US banking:

- Batch processing (files sent to Fed Reserve)
- Next-day settlement (or same-day for extra fee)
- Reversible (customer can initiate return within 60 days)
- Low cost (usually free or $0.25-0.50)

ACH credits: Push money (payroll, tax refund)
ACH debits: Pull money (bill payment, mortgage)

**Task** (2 hours):

1. Research ACH deeply:
   - What is NACHA?
   - What are SEC codes (PPD, CCD, WEB)?
   - What is a return code (R01, R03, R29)?
   - What is an addenda record?
2. Read NACHA operating rules (summary)
3. Understand ACH file format (NACHA format):
   - File header
   - Batch header
   - Entry detail records
   - Addenda records
   - Batch trailer
   - File trailer
4. Document ACH flow:
   ```
   Day 0: Submit ACH file → Bank
   Day 1: Bank sends to Fed Reserve
   Day 2: Recipient bank receives
   Day 3: Funds available
   ```

**Research Questions**:

- What happens if ACH debit hits account with insufficient funds?
- Can ACH be reversed? (Yes, by originator or recipient)

**DONE WHEN**:

- [ ] `docs/services/payment/ach.md` covers SEC codes, return codes and the settlement timeline
- [ ] You can explain R01 vs R29 without looking it up
- [ ] The Day 0 → Day 3 ACH flow diagram is in the repo
- [ ] Your handling of an insufficient-funds return is written down

---

### Day 48: Payment Provider Abstraction & Plaid Integration

**Goal**: Isolate every external payment rail behind one internal interface

**Theory**: Never let a vendor SDK leak into your domain. Stripe, Plaid, and your future ACH originator all have different models, error shapes, and retry semantics. An anti-corruption layer means swapping providers is a config change, not a rewrite. Banks change processors more often than you'd think — usually for pricing.

**Task** (2 hours):

1. Define the internal port (interface), not the vendor's model:
   ```java
   public interface PaymentRail {
       RailType type();                                   // ACH, WIRE, CARD, RTP
       RailQuote quote(PaymentRequest req);               // fee + ETA
       RailSubmission submit(PaymentRequest req);         // returns provider ref
       RailStatus poll(String providerPaymentId);
       boolean supports(Currency c, Country country);
   }
   ```
2. Implement `PlaidLinkAdapter` for external bank account verification:
   - Exchange `public_token` → `access_token` (server-side only, never in the client)
   - Fetch `auth` product → routing + account number
   - Store the Plaid `item_id`; encrypt the `access_token` with the Vault transit key from Day 5
3. Store external accounts with tokenization — **never** store a raw account number:
   ```sql
   CREATE TABLE external_accounts (
       id UUID PRIMARY KEY,
       user_id UUID NOT NULL,
       provider VARCHAR(50) NOT NULL,
       provider_item_id VARCHAR(255) NOT NULL,
       account_token TEXT NOT NULL,        -- encrypted, not the PAN/DDA
       account_last4 VARCHAR(4) NOT NULL,  -- for display only
       routing_number_hash VARCHAR(64),    -- for dedupe, not retrieval
       verification_status VARCHAR(20),    -- pending, verified, failed
       created_at TIMESTAMPTZ DEFAULT now(),
       UNIQUE (user_id, provider, provider_item_id)
   );
   ```
4. Write a `FakePaymentRail` used by every test — deterministic, no network

**Research Questions**:

- What is an anti-corruption layer (Evans, DDD)?
- Why is micro-deposit verification being replaced by instant auth?
- What data does PCI-DSS forbid you from storing even encrypted (CVV, full track data)?

**DONE WHEN**:

- [ ] The `PaymentRail` interface exists and no vendor type appears outside its adapter package
- [ ] The whole test suite runs with zero network calls, using `FakePaymentRail`
- [ ] Dumping `external_accounts` shows a token and last4 — **never** a full account number
- [ ] Swapping the active rail is a config change, proved by a test

---

### Day 49: Webhook Ingestion — Signature, Replay, and Ordering

**Goal**: Accept untrusted async callbacks safely

**Theory**: A webhook endpoint is a public, unauthenticated URL that mutates money state. It is the single most attacked surface in a payments system. Three defenses are mandatory: signature verification (authenticity), replay windows (freshness), and out-of-order tolerance (providers do not guarantee ordering — a `succeeded` can arrive before the `pending` that preceded it).

**Task** (2 hours):

1. Implement `POST /v1/webhooks/{provider}`:
   - Read the **raw** body bytes before any JSON parsing (re-serializing breaks the HMAC)
   - Verify HMAC-SHA256 with constant-time comparison
   - Reject timestamps older than 5 minutes (replay window)
2. Persist first, process later — the endpoint must return 200 in <1s:
   ```sql
   CREATE TABLE webhook_events (
       id UUID PRIMARY KEY,
       provider VARCHAR(50) NOT NULL,
       provider_event_id VARCHAR(255) NOT NULL,
       event_type VARCHAR(100) NOT NULL,
       payload JSONB NOT NULL,
       signature_verified BOOLEAN NOT NULL,
       processed_at TIMESTAMPTZ,
       processing_attempts INT DEFAULT 0,
       UNIQUE (provider, provider_event_id)   -- idempotency at ingestion
   );
   ```
3. Handle out-of-order updates with a status rank, never a blind overwrite:
   ```
   rank = {initiated:0, pending:1, completed:2, failed:2, returned:3}
   if rank(incoming) <= rank(current) and current is terminal: ignore (log it)
   else: apply transition
   ```
4. Return 200 for duplicates (unique violation → already have it), 401 for bad signature

**Research Questions**:

- Why must you verify against the raw body rather than the parsed object?
- Why is `String.equals` unsafe for signature comparison?
- What is the difference between at-least-once and exactly-once webhook delivery?

<details>
<summary><strong>Pseudo-code</strong> — open only after 30 minutes stuck</summary>

```
function handleWebhook(rawBody, headers, provider):
    if not verifySignature(rawBody, headers.signature, secretFor(provider)):
        return 401
    if now() - headers.timestamp > 5.minutes:
        return 400 "stale"
    try:
        insert into webhook_events(provider, provider_event_id, payload, ...)
    catch UniqueViolation:
        return 200  // already received, provider is retrying
    publishToKafka("banking.payment.webhooks", event)
    return 200
```

</details>

**DONE WHEN**:

- [ ] An invalid signature returns 401 and writes nothing
- [ ] A duplicate `provider_event_id` returns 200 and leaves exactly one row
- [ ] An out-of-order `completed` then `pending` leaves the final state as `completed`
- [ ] The endpoint responds in under 1s — processing happens asynchronously

---

### Day 50: Card Payments — Authorization vs Capture

**Goal**: Model the two-phase nature of card money

**Theory**: A card payment is not one event. **Authorization** places a hold on the cardholder's available balance (typically expires in 7 days). **Capture** actually moves the money, and may be for a lower amount (partial capture) but never higher. This maps exactly onto the `hold` / `available` balance split you built in the Account Service — that is not a coincidence, it is the same primitive.

**Task** (2 hours):

1. Model the card lifecycle explicitly:
   ```
   authorized → captured → settled
             ↘ voided (before capture)
   captured  → refunded (partial or full)
   settled   → disputed → chargeback_won | chargeback_lost
   ```
2. Implement auth: reserve funds via the Ledger hold mechanism from Day 8, store `auth_code` and `auth_expires_at`
3. Implement capture: release the hold, post the real double-entry journal
4. Implement void and refund — a refund is a **new** transaction with a link to the original, never a mutation or delete of the original
5. Write a scheduled job that voids authorizations past `auth_expires_at`

**Research Questions**:

- What is an interchange fee and who pays it?
- Why is a refund not the same as a void?
- What is a chargeback and what is the merchant's liability window?
- Why must you never delete a settled transaction row?

**DONE WHEN**:

- [ ] An authorization reduces `available` but not `total`
- [ ] A capture posts a balanced journal entry
- [ ] A void before capture releases the hold and posts nothing
- [ ] A refund creates a new linked transaction; the original is untouched
- [ ] The scheduled job auto-voids an expired authorization

---

### Day 51: Reconciliation Engine

**Goal**: Prove your ledger matches the outside world every single day

**Theory**: Reconciliation is the defining discipline of a real financial system. Your internal ledger says one thing; the provider's settlement file says another. Any gap is either a bug, a timing difference, or fraud — and you cannot tell which until you match line by line. Banks run this daily and no one goes home until it balances.

**Task** (2 hours):

1. Build a settlement file importer (CSV/JSON from the provider) into a staging table
2. Implement three-way matching: internal ledger entry ↔ payment record ↔ provider settlement line
3. Classify every exception rather than swallowing it:
   ```
   MISSING_INTERNAL  – provider has it, we don't        → we dropped a webhook
   MISSING_EXTERNAL  – we have it, provider doesn't     → in-flight or lost submission
   AMOUNT_MISMATCH   – both exist, amounts differ       → fee handling bug
   DUPLICATE         – we booked it twice               → idempotency failure
   TIMING            – settles in the next window       → benign, auto-clears
   ```
4. Create `reconciliation_runs` and `reconciliation_exceptions` tables with an assignee and resolution note
5. Emit a Prometheus metric: `reconciliation_unmatched_amount_total{provider}` — this is a page-worthy alert

**Research Questions**:

- What is a suspense account and why is it needed during reconciliation?
- How do banks handle a break that is never resolved?
- Why should reconciliation read from the ledger rather than the payments table?

**DONE WHEN**:

- [ ] Importing a settlement file matches lines three ways
- [ ] Each exception type is produced by a deliberately crafted test file
- [ ] `reconciliation_unmatched_amount_total` is exported
- [ ] A break can be assigned to someone and resolved with a note

---

### Day 52: Payment Saga — Outbound Transfer End to End

**Goal**: Wire the payment rail into the saga orchestrator from Day 36-45

**Theory**: An outbound payment crosses a trust boundary you cannot roll back. Once the ACH file is submitted, "compensate" no longer means "undo" — it means "initiate a return", which is a new forward transaction. This is the difference between a compensating transaction and a rollback, and getting it wrong is how money gets created out of thin air.

**Task** (2 hours):

1. Define the saga steps and their compensations:
   ```
   1. validate_payment      → (none)
   2. place_hold            → release_hold
   3. debit_internal        → credit_reversal
   4. submit_to_rail        → request_return   (NOT a delete)
   5. await_settlement      → (terminal, no compensation)
   ```
2. Mark step 4 as the **point of no return** — after it, the saga can only roll forward
3. Persist saga state so it survives a service restart mid-flight
4. Handle the ambiguous case: submission timed out, so you do not know if the provider received it → query by your idempotency key before ever retrying
5. Test: kill the service between step 3 and 4, restart, assert exactly one submission

**Research Questions**:

- What is the "unknown outcome" problem in distributed payments?
- Why does every provider API accept an idempotency key?
- What is a pivot transaction in saga terminology?

**DONE WHEN**:

- [ ] The saga survives a service restart between debit and submit
- [ ] After a timeout and retry the fake rail records **exactly one** submission
- [ ] The point of no return is explicit in code and cannot compensate backwards
- [ ] The ledger balances after every injected failure

---

### Day 53: Fraud & Velocity Controls

**Goal**: Block obviously bad money movement before it leaves

**Theory**: You are not building an ML fraud model. You are building deterministic rules that a compliance officer can explain in court. Rules run synchronously in the payment path and must be fast (<20ms) and fully logged — every decision, including the allows.

**Task** (2 hours):

1. Implement a rule engine with configurable, versioned thresholds:
   - Velocity: N transactions per hour per user
   - Amount: single transaction ceiling by KYC level (ties back to Day 16's `kyc_level`)
   - Aggregate: rolling 24h / 30d outbound totals
   - Novelty: first payment to a newly added external account → hold 24h
   - Geo/IP: country mismatch vs profile
2. Return one of three outcomes, never a boolean: `ALLOW`, `REVIEW`, `BLOCK`
3. Store every decision with the rule version and the inputs used:
   ```sql
   CREATE TABLE fraud_decisions (
       id UUID PRIMARY KEY,
       payment_id UUID NOT NULL,
       outcome VARCHAR(10) NOT NULL,
       triggered_rules JSONB NOT NULL,
       ruleset_version VARCHAR(20) NOT NULL,
       evaluated_at TIMESTAMPTZ DEFAULT now(),
       decided_by VARCHAR(50)   -- 'system' or reviewer id
   );
   ```
4. Build a minimal review queue endpoint for `REVIEW` outcomes
5. Use Redis sorted sets for velocity counters (O(log n) range counts, TTL-based expiry)

**Research Questions**:

- What is SAR (Suspicious Activity Report) filing and its 30-day deadline?
- Why must fraud rules be versioned and their decisions immutable?
- What is the tradeoff between false positives and customer trust?

**DONE WHEN**:

- [ ] Each rule fires on a crafted input
- [ ] A decision row is written for ALLOW as well as BLOCK
- [ ] Rule evaluation completes in under 20ms at p99
- [ ] REVIEW outcomes appear in the review queue endpoint

---

### Day 54: Payment Service Testing & Failure Injection

**Goal**: Prove the payment path survives every realistic failure

**Theory**: Payments fail in ways happy-path tests never reach: the provider returns 500 after having actually accepted the payment; the webhook arrives twice; settlement never comes. If you have not tested it, assume it is broken.

**Task** (2 hours):

1. Set up WireMock (or a fake rail) to simulate: timeout, 500-after-accept, duplicate webhook, out-of-order webhook, never-settles
2. Write the tests that matter:
   - Duplicate webhook → exactly one ledger entry
   - Timeout then retry → exactly one provider submission
   - Out-of-order `completed` before `pending` → final state is `completed`
   - Saga crash mid-flight → recovers to a consistent state on restart
3. Add a property-based test: for any sequence of webhook events in any order, the final payment status is deterministic
4. Assert the ledger invariant after every test: `SUM(debits) = SUM(credits)`

**Research Questions**:

- What is jqwik / property-based testing and why does it suit state machines?
- Why is a Testcontainers Postgres better than H2 for this service?

**DONE WHEN**:

- [ ] All five failure scenarios have a test
- [ ] A property test shows any webhook ordering yields a deterministic final status
- [ ] The ledger invariant is asserted at the end of every test
- [ ] No test touches the network

---

### Day 55: Payment Service Hardening & Review

**Goal**: Close out the Payment Service

**Task** (2 hours):

1. Self-review the whole service as if it were someone else's PR
2. Verify: every mutation endpoint enforces `X-Idempotency-Key`; no account number is stored in the clear; no provider secret is in the repo
3. Add Resilience4j circuit breakers around each rail adapter with a documented fallback
4. Add metrics: `payment_submitted_total{rail,status}`, `payment_latency_seconds{rail}`, `payment_hold_amount_current`
5. Write an ADR in `DECISIONS.md`: why you chose an anti-corruption layer over direct SDK usage
6. Update `LEARNINGS.md` and move the day's Jira story to Done

**DONE WHEN**:

- [ ] Every mutation endpoint rejects a missing `X-Idempotency-Key` with 400
- [ ] The circuit breaker opens under a failing rail and a test exercises the fallback
- [ ] Payment metrics are visible in Grafana
- [ ] The anti-corruption-layer ADR is written

---

## Day 56-65: Notification & Audit Services

### Day 56: Notification Service — Architecture & Channel Abstraction

**Goal**: Build a service that turns domain events into messages people receive

**Theory**: The Notification Service is a pure Kafka consumer — nothing calls it synchronously. It listens to `banking.*.events` and decides what, if anything, a human should be told. Keeping it downstream-only means a failing SMS provider can never block a transfer.

**Task** (2 hours):

1. Scaffold the service (port 8006, `notifications_db`) as a Kafka consumer with no public mutation API
2. Define a channel port with the same anti-corruption discipline as payments:
   ```java
   public interface NotificationChannel {
       ChannelType type();               // EMAIL, SMS, PUSH, IN_APP
       DeliveryResult send(RenderedMessage msg);
       boolean supports(Recipient r);
   }
   ```
3. Implement `EmailChannel` (SMTP/SES), `SmsChannel` (stub), `InAppChannel` (DB row)
4. Design the core schema:
   ```sql
   CREATE TABLE notifications (
       id UUID PRIMARY KEY,
       user_id UUID NOT NULL,
       event_id UUID NOT NULL,             -- source event, for idempotency
       template_key VARCHAR(100) NOT NULL,
       channel VARCHAR(20) NOT NULL,
       status VARCHAR(20) NOT NULL,        -- queued, sent, delivered, bounced, failed
       attempts INT DEFAULT 0,
       payload JSONB NOT NULL,
       sent_at TIMESTAMPTZ,
       created_at TIMESTAMPTZ DEFAULT now(),
       UNIQUE (event_id, channel)          -- one send per event per channel
   );
   ```
5. Note the `UNIQUE (event_id, channel)` constraint — that single line is your idempotent consumer

**Research Questions**:

- Why should notification never be in the synchronous transaction path?
- What happens to a transfer if the email provider is down? (Nothing. That is the point.)

**DONE WHEN**:

- [ ] The service consumes from Kafka and exposes no public mutation API
- [ ] `UNIQUE (event_id, channel)` is enforced by the database
- [ ] Replaying one event 100 times creates exactly one notification
- [ ] A dead email provider does not block the consumer indefinitely

---

### Day 57: Template Engine & Localization

**Goal**: Separate message content from message delivery

**Theory**: Compliance will demand wording changes. Marketing will demand tone changes. Neither should require a deploy of the Transaction Service — or ideally of anything. Templates are data, versioned like schema.

**Task** (2 hours):

1. Store templates in the database with a version and locale, not in the JAR:
   ```sql
   CREATE TABLE notification_templates (
       template_key VARCHAR(100) NOT NULL,
       locale VARCHAR(10) NOT NULL,
       channel VARCHAR(20) NOT NULL,
       version INT NOT NULL,
       subject TEXT,
       body TEXT NOT NULL,
       active BOOLEAN DEFAULT false,
       PRIMARY KEY (template_key, locale, channel, version)
   );
   ```
2. Render with a sandboxed engine (Thymeleaf/Handlebars) — never `String.format` on user data
3. Escape per channel: HTML-escape for email, strip for SMS. A user's display name is untrusted input.
4. Implement locale fallback: `fr-CA` → `fr` → `en`
5. Store the **rendered** message alongside the template version — for audit you need what was actually sent, not what the template says today

**Research Questions**:

- What is template injection (SSTI) and how does a sandboxed engine prevent it?
- Why store the rendered output rather than re-rendering for support tickets?

**DONE WHEN**:

- [ ] Templates load from the database — changing a row changes output with no redeploy
- [ ] A display name containing `<script>` is escaped for email and stripped for SMS
- [ ] Locale fallback `fr-CA` → `fr` → `en` works
- [ ] The rendered output is stored alongside the template version

---

### Day 58: Delivery, Retry & Dead Letter Handling

**Goal**: Make delivery reliable without hammering providers

**Task** (2 hours):

1. Implement exponential backoff with jitter: `min(2^attempt * base, cap) ± random`
2. Classify failures — retry only what is retryable:
   ```
   RETRYABLE:     429, 5xx, timeout, connection reset
   PERMANENT:     invalid address, hard bounce, unsubscribed  → do not retry
   ```
3. After N attempts, move to a dead-letter table with the full failure history
4. Consume provider delivery webhooks (bounce, complaint) and update status
5. Implement automatic suppression: a hard bounce or spam complaint disables that address permanently

**Research Questions**:

- Why is jitter necessary in backoff? (Thundering herd on recovery.)
- What is a suppression list and why is ignoring it an email-reputation death sentence?
- What is the difference between a soft and hard bounce?

**DONE WHEN**:

- [ ] Retryable failures retry with exponential backoff plus jitter
- [ ] Permanent failures do **not** retry
- [ ] After N attempts the message lands in the dead-letter table with its full history
- [ ] A hard bounce adds the address to the suppression list automatically

---

### Day 59: User Preferences & Regulatory Overrides

**Goal**: Respect user choice — except where the law overrides it

**Theory**: Marketing messages are opt-in. Transactional and regulatory notices (overdraft, fraud alert, statement availability, account closure) are legally mandated and **cannot** be opted out of. Conflating the two is a regulatory finding.

**Task** (2 hours):

1. Classify every template: `MARKETING`, `TRANSACTIONAL`, `REGULATORY`
2. Build the preference matrix (user × category × channel)
3. Enforce the rule in one place:
   ```
   if category == REGULATORY: send regardless of preference (log the override)
   if category == TRANSACTIONAL: honor channel choice, but at least one channel must remain
   if category == MARKETING: strict opt-in, honor unsubscribe immediately
   ```
4. Implement quiet hours for non-urgent categories, using the user's timezone
5. Add a one-click unsubscribe token (signed, scoped to the category — not to everything)

**Research Questions**:

- What does TCPA require for SMS in the US?
- What is CAN-SPAM's unsubscribe deadline? (10 business days.)
- Why must a fraud alert ignore quiet hours?

**DONE WHEN**:

- [ ] A user with every channel disabled still receives a REGULATORY message
- [ ] Marketing requires explicit opt-in
- [ ] Quiet hours are respected for routine messages and ignored for fraud alerts
- [ ] The unsubscribe token is scoped to one category, not to everything

---

### Day 60: Notification Service — Testing & Review

**Task** (2 hours):

1. Test the idempotent consumer: replay the same Kafka event 100× → exactly one notification row
2. Test that a provider outage produces retries and never blocks consumer offset commits indefinitely
3. Test regulatory override: user has all channels off → regulatory message still sends
4. Add metrics: `notification_sent_total{channel,status}`, `notification_queue_depth`, `notification_delivery_latency_seconds`
5. Write the ADR: why Kafka-consumer-only instead of a synchronous API

**DONE WHEN**:

- [ ] The idempotent-consumer test passes
- [ ] During a provider outage retries happen and offsets still commit
- [ ] The regulatory-override test passes
- [ ] `notification_sent_total` and queue depth are exported

---

### Day 61: Audit Service — Immutable Event Store

**Goal**: Build the system of record for "who did what, when, and from where"

**Theory**: An audit log that can be edited is not an audit log. Regulators require **write-once** storage with demonstrable integrity. The Audit Service consumes every `banking.*.events` topic and is the only service permitted to be a universal subscriber.

**Task** (2 hours):

1. Scaffold the service (port 8007, `audit_db`) subscribing to all seven topics
2. Design the append-only schema:
   ```sql
   CREATE TABLE audit_log (
       id BIGSERIAL PRIMARY KEY,          -- monotonic, gap-detectable
       event_id UUID NOT NULL UNIQUE,
       occurred_at TIMESTAMPTZ NOT NULL,
       recorded_at TIMESTAMPTZ DEFAULT now(),
       actor_id UUID,                     -- null = system
       actor_type VARCHAR(20),            -- user, system, admin, service
       action VARCHAR(100) NOT NULL,
       resource_type VARCHAR(50) NOT NULL,
       resource_id VARCHAR(100),
       source_ip INET,
       trace_id VARCHAR(64),              -- ties to Jaeger
       before_state JSONB,
       after_state JSONB,
       prev_hash CHAR(64),
       row_hash CHAR(64) NOT NULL
   );
   ```
3. Enforce immutability at the database level, not in application code:
   ```sql
   REVOKE UPDATE, DELETE ON audit_log FROM audit_user;
   CREATE RULE audit_no_update AS ON UPDATE TO audit_log DO INSTEAD NOTHING;
   CREATE RULE audit_no_delete AS ON DELETE TO audit_log DO INSTEAD NOTHING;
   ```
4. Partition by month (`PARTITION BY RANGE (occurred_at)`) — you will have hundreds of millions of rows

**Research Questions**:

- Why enforce immutability in the database rather than the service?
- What is WORM storage and where does SEC 17a-4 require it?
- Why record both `occurred_at` and `recorded_at`?

**DONE WHEN**:

- [ ] The service consumes all seven topics
- [ ] The service user has no UPDATE or DELETE grant — proved by a failing statement
- [ ] Monthly partitioning is in place with future partitions pre-created
- [ ] Both `occurred_at` and `recorded_at` are populated and can differ

---

### Day 62: Tamper Evidence — Hash Chaining

**Goal**: Make undetected modification computationally infeasible

**Theory**: Chaining each row's hash to its predecessor turns the log into a blockchain-of-one. Altering row 5,000 invalidates every hash from 5,000 onward — and you can prove it in seconds.

**Task** (2 hours):

1. Compute each row's hash over its canonical serialization plus the previous hash:
   ```
   row_hash = SHA256(prev_hash || event_id || occurred_at || actor_id ||
                     action || resource_id || canonical_json(after_state))
   ```
2. Use a **canonical** JSON serialization (sorted keys, no whitespace) — otherwise verification is non-deterministic
3. Write a chain verifier that walks the log and reports the first broken link
4. Publish a daily "anchor": the head hash, signed, written to a separate store (or emailed to compliance)
5. Add a scheduled job that verifies the previous day's chain and alerts on failure

**Research Questions**:

- Why is a signed daily anchor stronger than the chain alone? (An attacker with full DB access could recompute the whole chain — but not forge yesterday's signature.)
- What is a Merkle tree and when would it beat a linear chain here?

**DONE WHEN**:

- [ ] The chain verifier walks the whole log and reports OK
- [ ] Corrupting one row makes the verifier name that exact row
- [ ] Canonical JSON makes verification deterministic across runs
- [ ] A signed daily anchor is written to a separate store

---

### Day 63: Compliance Reporting & Retention

**Goal**: Answer regulator questions without a developer writing a query

**Task** (2 hours):

1. Build read-only reporting endpoints:
   - `GET /v1/audit/user/{id}` — full activity history (subject access request)
   - `GET /v1/audit/resource/{type}/{id}` — everything that touched one account
   - `GET /v1/audit/search?actor=&action=&from=&to=` — paginated, cursor-based
2. Implement export to CSV and JSON with the chain hashes included so the recipient can verify
3. Define a retention policy per record type (7 years is the common floor for financial records) and implement partition archival to cold storage — archive, never delete
4. Handle the GDPR conflict head-on: right-to-erasure vs. mandatory financial retention. The standard resolution is pseudonymization — erase the PII, keep the transaction record with a tombstoned subject reference. Document this in `DECISIONS.md`.
5. Restrict these endpoints to a `COMPLIANCE_OFFICER` role and — critically — audit the audit access itself

**Research Questions**:

- How long must banks retain transaction records under BSA? (5 years.) Under SOX? (7 years.)
- How do real banks reconcile GDPR Article 17 with financial retention law?
- Why must reading the audit log itself be audited?

**DONE WHEN**:

- [ ] A subject access request returns a complete user history
- [ ] Exports include the chain hashes so the recipient can verify them
- [ ] Retention is implemented as partition archival, never deletion
- [ ] Reading the audit log itself writes an audit entry

---

### Day 64: Correlation — Tying Audit to Traces and Events

**Goal**: Make one user complaint answerable in under five minutes

**Theory**: A customer says "my transfer failed at 2pm." You need: the API request, every service hop, the Kafka events, the ledger entries, and the notification — all from one identifier. That identifier is the trace ID, propagated everywhere from Day 4.

**Task** (2 hours):

1. Propagate `trace_id` from the gateway through REST headers, gRPC metadata, and Kafka record headers
2. Store `trace_id` on every audit row, ledger entry, payment, and notification
3. Build `GET /v1/audit/trace/{traceId}` returning the unified timeline across all services
4. Add the `trace_id` to every structured log line so ELK, Jaeger, and the audit log join cleanly
5. Test it: run a transfer, take the trace ID, reconstruct the whole story

**Research Questions**:

- What is W3C Trace Context (`traceparent`) and why use the standard header?
- Why does a Kafka consumer need to restore the trace context from record headers?

**DONE WHEN**:

- [ ] `trace_id` propagates over REST, gRPC **and** Kafka record headers
- [ ] `GET /v1/audit/trace/{id}` returns the unified cross-service timeline
- [ ] A real transfer's trace shows every service hop with no gaps
- [ ] You can answer "what happened to this transfer" in under five minutes

---

### Day 65: Audit Service — Testing & Phase 3 Review

**Task** (2 hours):

1. Test tamper detection: manually corrupt a row via superuser, assert the verifier finds it
2. Test that the service account genuinely cannot UPDATE or DELETE
3. Test gap detection: missing `id` sequence values are flagged
4. Load-test ingestion at your expected peak event rate; confirm no consumer lag growth
5. **Phase 3 review**: all 8 services now exist. Run the full stack, execute a transfer end to end, and confirm it appears in the ledger, the audit log, the trace, and the user's inbox.
6. Record a 5-minute walkthrough of that flow — this becomes portfolio material

**DONE WHEN**:

- [ ] The tamper-detection test passes
- [ ] Gap detection flags a missing sequence id
- [ ] Ingestion keeps up at peak rate with no consumer lag growth
- [ ] One transfer is visible in the ledger, the audit log, the trace **and** the user's inbox
- [ ] The 5-minute walkthrough is recorded

---

# Phase 4: Advanced Features (Days 66-90)

## Day 66-75: Security Hardening

### Day 66: Threat Modeling with STRIDE

**Goal**: Know what you are defending against before you build defenses

**Theory**: Security work without a threat model is decoration. STRIDE gives you six categories to walk each trust boundary against: Spoofing, Tampering, Repudiation, Information disclosure, Denial of service, Elevation of privilege.

**Task** (2 hours):

1. Draw the data flow diagram with explicit trust boundaries: internet → gateway, gateway → services, services → databases, services → external providers
2. For each boundary, enumerate STRIDE threats and record the existing mitigation (or the gap)
3. Rank by risk = likelihood × impact; the top gaps become Days 67-75
4. Write `docs/security/threat-model.md` with the diagram and the ranked table

**Research Questions**:

- What is a trust boundary and why does every crossing need authentication?
- How does the OWASP API Security Top 10 differ from the classic web Top 10?

**DONE WHEN**:

- [ ] `docs/security/threat-model.md` exists with a data flow diagram and marked trust boundaries
- [ ] Every boundary has all six STRIDE categories considered
- [ ] Threats are ranked by likelihood × impact
- [ ] The top three gaps map to specific days in 67-75

---

### Day 67: Encryption at Rest — Field Level and Key Management

**Goal**: Protect sensitive data even if the database is stolen

**Theory**: Full-disk encryption protects against a stolen drive, not against a compromised application or a leaked backup. Field-level encryption protects specific columns (SSN, account numbers, dates of birth) with keys the database never sees.

**Task** (2 hours):

1. Classify every column: PUBLIC / INTERNAL / CONFIDENTIAL / RESTRICTED. Document it.
2. Implement envelope encryption: a per-record data key, wrapped by a Vault-held master key
3. Use a JPA `AttributeConverter` so encryption is transparent to the domain code
4. Solve the searchability problem: you cannot index ciphertext, so store a blind index (`HMAC(key, normalized_value)`) for exact-match lookups
5. Verify: dump the table and confirm no plaintext RESTRICTED values appear

**Research Questions**:

- What is envelope encryption and why not encrypt everything with one key?
- Why is deterministic encryption unsafe for low-cardinality fields? (Frequency analysis.)
- What is a blind index and what does it leak?

**DONE WHEN**:

- [ ] Every column is classified in a written table
- [ ] A raw table dump shows ciphertext for every RESTRICTED field
- [ ] The `AttributeConverter` makes encryption invisible to domain code
- [ ] A blind index supports exact-match lookup on an encrypted column

---

### Day 68: Key Rotation & Secret Lifecycle

**Goal**: Be able to rotate any key without downtime

**Task** (2 hours):

1. Version every key; store `key_version` alongside each ciphertext so old data stays readable
2. Implement lazy re-encryption: on read, if `key_version < current`, re-encrypt on write-back
3. Rotate the JWT RS256 signing key with an overlap window — publish both keys in JWKS, sign with the new, verify with either
4. Move all service credentials to Vault dynamic secrets with short TTLs
5. Write and actually rehearse a `docs/security/key-rotation-runbook.md`

**Research Questions**:

- What is crypto-shredding and how does it help with GDPR erasure?
- Why must JWKS expose multiple keys during rotation?
- What is the blast radius of a leaked static database password vs a 1-hour dynamic credential?

**DONE WHEN**:

- [ ] Rotating the master key leaves all previously encrypted data readable
- [ ] Lazy re-encryption upgrades rows on write
- [ ] JWKS serves both keys during overlap and tokens signed with either verify
- [ ] The rotation runbook has been rehearsed end to end, not just written

---

### Day 69: mTLS and Zero-Trust Service Communication

**Goal**: Stop trusting the network

**Theory**: "Inside the VPC" is not an authentication scheme. Every service call should prove both identities cryptographically, so a compromised pod cannot impersonate the Ledger Service.

**Task** (2 hours):

1. Stand up a local CA; issue a short-lived cert per service
2. Enable mTLS on all gRPC channels; require and verify client certs
3. Map the cert's SAN to a service identity and enforce an authorization matrix — Notification Service has no business calling the Ledger
4. Automate cert renewal before expiry; alert at 30 days remaining
5. Test the negative case: a service with no cert, and one with a valid-but-unauthorized identity

**Research Questions**:

- What is SPIFFE/SPIRE and what problem does workload identity solve?
- Why are short-lived certificates preferable to long-lived ones with a CRL?

**DONE WHEN**:

- [ ] gRPC rejects a client presenting no certificate
- [ ] gRPC rejects a valid certificate with an unauthorized service identity
- [ ] Certificate renewal is automated and a 30-day expiry alert exists
- [ ] Service identity comes from the certificate, never from a header

---

### Day 70: Input Validation & Injection Defense

**Goal**: Close the classic vulnerability classes systematically

**Task** (2 hours):

1. Audit every endpoint for parameterized queries — grep for string concatenation near `createQuery` / `jdbcTemplate`
2. Enforce a strict allow-list validation layer at the DTO boundary (Bean Validation with custom constraints)
3. Add mass-assignment protection: never bind request bodies directly to entities
4. Guard against JSON attacks: max depth, max payload size, duplicate key rejection
5. Validate every numeric amount: positive, scale ≤ 4, within `DECIMAL(19,4)` range, currency in an allow-list
6. Add SpotBugs + `find-sec-bugs` to the Maven build and fail on high-severity findings

**Research Questions**:

- Why is `DECIMAL` mandatory and `double` forbidden for money?
- What is BOLA/IDOR (OWASP API #1) and how do you test for it?
- What is a billion-laughs / deeply-nested-JSON DoS?

**DONE WHEN**:

- [ ] `grep` finds no string concatenation building SQL anywhere
- [ ] Request bodies bind to DTOs, never directly to entities
- [ ] Oversized and deeply nested JSON is rejected
- [ ] `find-sec-bugs` runs in the build and fails it on HIGH severity

---

### Day 71: Authorization Deep Dive — Object-Level Access

**Goal**: Ensure user A can never read user B's account

**Theory**: The most common real API vulnerability is not broken authentication but broken **object-level** authorization: the token is valid, the endpoint checks the role, and then the code fetches `accountId` from the path without checking ownership.

**Task** (2 hours):

1. Write a test that authenticates as user A and requests every user-B resource by ID. Every one must return 404 (not 403 — 403 confirms existence).
2. Centralize ownership checks in a policy layer; forbid ad-hoc `if (account.userId.equals(...))` scattered in controllers
3. Implement resource-scoped permissions: `account:read:own` vs `account:read:any`
4. Add a "break-glass" admin path that requires a reason string and writes an audit entry with elevated severity
5. Test privilege escalation: can a `SUPPORT` role grant itself `ADMIN`?

**Research Questions**:

- Why return 404 rather than 403 for another user's resource?
- What is the confused deputy problem in a service mesh?

**DONE WHEN**:

- [ ] User A receives 404 for **every** one of user B's resources
- [ ] Ownership checks live in one policy component, not scattered in controllers
- [ ] A SUPPORT role cannot escalate itself to ADMIN (test)
- [ ] Break-glass requires a reason and writes an elevated-severity audit entry

---

### Day 72: Rate Limiting, Abuse & Account Takeover Defense

**Goal**: Make automated attacks expensive

**Task** (2 hours):

1. Layer the limits: per-IP (coarse), per-user (fine), per-endpoint (login is stricter than balance)
2. Implement progressive delays and lockout on failed logins, with a CAPTCHA step before hard lockout
3. Detect credential stuffing: many distinct usernames, one IP, high failure rate
4. Notify on security-relevant events: new device, password change, MFA change, new external account — and make these notifications non-optional (Day 59 REGULATORY category)
5. Implement session invalidation on password change: revoke every refresh token for that user

**Research Questions**:

- Why should a password reset invalidate existing sessions?
- What is a token binding and how does it limit refresh-token theft?
- Why is per-IP rate limiting insufficient on its own? (NAT, and botnets.)

**DONE WHEN**:

- [ ] Per-IP, per-user and per-endpoint limits are all enforced
- [ ] Failed logins trigger progressive delay, then lockout
- [ ] A password change revokes every refresh token for that user
- [ ] A new-device login sends a notification that cannot be disabled

---

### Day 73: MFA and Step-Up Authentication

**Goal**: Require stronger proof for riskier actions

**Theory**: Not all actions deserve the same authentication strength. Checking a balance is low risk; adding a new external payee and sending $10,000 to it is not. Step-up auth re-challenges at the moment of risk rather than making every login painful.

**Task** (2 hours):

1. Implement TOTP (RFC 6238): secret generation, QR provisioning URI, 30s window with ±1 step drift
2. Generate single-use recovery codes, stored hashed
3. Add an `acr` (authentication context class reference) claim to the JWT recording how the user authenticated
4. Define step-up triggers: adding a payee, transfers over a threshold, changing security settings
5. Return `403` with a `WWW-Authenticate` challenge indicating the required `acr`, and let the client re-challenge

**Research Questions**:

- Why is SMS the weakest second factor? (SIM swap.)
- What is `acr` / `amr` in OIDC?
- Why must TOTP codes be single-use even within their window? (Replay.)

**DONE WHEN**:

- [ ] TOTP enrolls by QR and validates with ±1 step of drift
- [ ] A used code cannot be replayed inside its own window
- [ ] Recovery codes are single-use and stored hashed
- [ ] A large transfer triggers step-up and returns the `acr` challenge

---

### Day 74: Dependency & Supply Chain Security

**Goal**: Know and control what you ship

**Task** (2 hours):

1. Add OWASP Dependency-Check to the build; fail on CVSS ≥ 7
2. Generate an SBOM (CycloneDX) per service as a build artifact
3. Pin base images by digest, not tag; rebuild weekly to pick up OS patches
4. Run Trivy against every built image; fail on HIGH/CRITICAL in the CI pipeline
5. Enable Dependabot; document a policy for how fast a critical CVE must be patched

**Research Questions**:

- What is an SBOM and why do regulators increasingly require one?
- What was the practical lesson of Log4Shell for dependency inventory?
- Why is `FROM eclipse-temurin:21` less safe than pinning the digest?

**DONE WHEN**:

- [ ] Dependency-Check fails the build at CVSS >= 7
- [ ] An SBOM is produced per service as a build artifact
- [ ] Base images are pinned by digest, not tag
- [ ] Trivy reports no HIGH or CRITICAL findings

---

### Day 75: Penetration Testing Your Own System

**Goal**: Attack what you built

**Task** (2 hours):

1. Run OWASP ZAP in automated scan mode against the gateway; triage every finding
2. Manually attempt, and document the result of, each of these:
   - JWT `alg: none` and algorithm confusion (RS256 → HS256 with the public key as secret)
   - Expired and future-dated token acceptance
   - IDOR across every resource type
   - Replaying a captured idempotency key with a different body (must 409, not silently accept)
   - Negative and overflow amounts
   - Race condition: two concurrent transfers of the full balance (must not both succeed)
3. Write `docs/security/pentest-findings.md` with severity, reproduction, and fix
4. Fix everything HIGH or above before moving on

**Research Questions**:

- What is JWT algorithm confusion and why must you pin the expected algorithm?
- Why is the concurrent-full-balance-transfer test the single best proof your locking works?

**DONE WHEN**:

- [ ] All seven manual attacks were attempted and the results written up
- [ ] `alg:none` and RS256 → HS256 confusion are both rejected
- [ ] Two concurrent full-balance transfers: exactly one succeeds
- [ ] Every HIGH finding is fixed and re-tested

---

## Day 76-85: Performance & Scaling

### Day 76: Baseline — Load Testing and SLO Verification

**Goal**: Measure before you optimize

**Theory**: Every optimization without a baseline is superstition. You defined SLOs on Day 4 (P99 < 100ms balance, < 500ms transfer, 99.99% uptime). Now prove whether you meet them.

**Task** (2 hours):

1. Write k6 (or Gatling) scenarios: balance check, transfer, login, statement query
2. Model realistic traffic — 80% reads, 20% writes, with a Zipfian distribution of hot accounts
3. Run ramp, soak (1h), and spike profiles
4. Record P50/P95/P99/P99.9 and error rate per endpoint into `docs/performance/baseline.md`
5. Identify the top three violations of your SLOs — those are Days 77-85

**Research Questions**:

- Why is P99 more meaningful than the mean for user experience?
- What is coordinated omission and how does it make load-test results lie?
- Why does a soak test find bugs a ramp test misses? (Leaks, pool exhaustion.)

**DONE WHEN**:

- [ ] k6 scenarios exist for balance, transfer, login and statement
- [ ] Ramp, soak (1h) and spike profiles have all been run
- [ ] p50/p95/p99/p99.9 per endpoint are recorded in `docs/performance/baseline.md`
- [ ] The three worst SLO violations are named

---

### Day 77: Database Performance — Indexing and Query Plans

**Goal**: Fix the layer where most latency actually lives

**Task** (2 hours):

1. Enable `pg_stat_statements`; rank queries by total time, not by count
2. `EXPLAIN (ANALYZE, BUFFERS)` the top 10; look for sequential scans, bad row estimates, and nested loops over large sets
3. Add covering and composite indexes with correct column order (equality columns first, range last)
4. Add partial indexes for the common filtered case (`WHERE status = 'active'`)
5. Verify each index is actually used, and drop the ones that are not — every index taxes writes
6. Check for N+1 queries from JPA; fix with `@EntityGraph` or explicit joins (Account Service: native Hibernate — use `JOIN FETCH` / `@BatchSize`, as on Day 24)
7. Ledger (Oracle): rank SQL by elapsed time from `V$SQL` / `V$SQLSTATS` and read plans with `DBMS_XPLAN.DISPLAY_CURSOR` — the Oracle counterpart of `pg_stat_statements`

**Research Questions**:

- Why does composite index column order matter?
- What is an index-only scan and what does it require? (Visibility map / recent VACUUM.)
- Why can adding an index slow down a write-heavy ledger table?

**DONE WHEN**:

- [ ] `pg_stat_statements` is enabled and queries ranked by total time
- [ ] The top 10 queries have EXPLAIN plans captured before and after
- [ ] No sequential scan remains on a hot path
- [ ] Unused indexes are dropped and N+1 queries are eliminated

---

### Day 78: Connection Pooling and Resource Limits

**Goal**: Stop the database from being the failure point under load

**Task** (2 hours):

1. Size HikariCP deliberately: `pool = ((core_count * 2) + effective_spindle_count)` as a starting point, then measure. Bigger is usually worse.
2. Set aggressive timeouts: connection, socket, statement, and transaction — an unbounded wait is an outage
3. Add PgBouncer in transaction mode in front of Postgres; understand what breaks (prepared statements, session state, advisory locks)
4. Ledger (Oracle): compare HikariCP with Oracle UCP (Universal Connection Pool) and read about DRCP (Oracle's server-side pooling). Count sessions in `V$SESSION` under load
4. Set bounded thread pools with bounded queues for every async executor; unbounded queues turn latency spikes into OOMs
5. Add bulkheads (Resilience4j) so a slow downstream cannot consume every thread

**Research Questions**:

- Why does a larger connection pool often reduce throughput?
- What is the difference between PgBouncer session, transaction, and statement pooling?
- What is the bulkhead pattern and how does it differ from a circuit breaker?

**DONE WHEN**:

- [ ] Pool size was chosen by measurement and the numbers are recorded
- [ ] Connection, socket, statement and transaction timeouts are all set
- [ ] PgBouncer is in front and its incompatibilities are documented
- [ ] No unbounded queue exists anywhere in the service

---

### Day 79: Caching Strategy

**Goal**: Cache aggressively without ever showing a stale balance

**Theory**: In banking, the cacheability of data varies enormously. Reference data (currencies, fee schedules) can be cached for hours. An account balance is the one thing you must never serve stale — but the account's *metadata* can be cached freely. Cache the immutable, compute the mutable.

**Task** (2 hours):

1. Classify every read: never-cache (balance, pending holds), short TTL (account metadata, 30s), long TTL (reference data, hours), immutable (settled transactions — cache forever)
2. Implement cache-aside with Redis; always set a TTL, even on "immutable" data
3. Prevent the classic failure modes:
   - **Stampede**: single-flight / request coalescing on miss
   - **Penetration**: cache negative results briefly
   - **Avalanche**: jitter the TTLs so keys do not expire together
4. Implement event-driven invalidation — the Kafka consumer invalidates on `account.updated`, rather than relying on TTL alone
5. Measure hit ratio per key prefix; a cache below ~80% hit rate is often not worth its complexity

**Research Questions**:

- Why is cache-aside preferred over write-through for financial data?
- What is a cache stampede and why does a mutex beat a longer TTL?
- Why must the ledger always be the source of truth for a balance?

**DONE WHEN**:

- [ ] A balance is never served from cache — a test proves it
- [ ] Stampede protection is verified with concurrent misses on a cold key
- [ ] TTLs are jittered
- [ ] Hit ratio per key prefix is visible in Grafana

---

### Day 80: Read Replicas and CQRS

**Goal**: Scale reads without endangering write correctness

**Task** (2 hours):

1. Add a Postgres streaming replica; route read-only queries with a `@Transactional(readOnly = true)` datasource router
2. Confront replication lag directly — decide, per endpoint, whether stale reads are acceptable. Balance: never. Transaction history: yes, a few seconds.
3. Implement read-your-writes: after a write, pin that user's reads to the primary for a short window
4. Build a CQRS read model for statements: a denormalized projection built from Kafka events, optimized for the query shape
5. Monitor `pg_stat_replication` lag and alert past your tolerance threshold

**Research Questions**:

- What is read-your-writes consistency and why do users notice its absence immediately?
- When does CQRS add more complexity than it removes?
- Why can a synchronous replica hurt write latency?

**DONE WHEN**:

- [ ] Read-only queries route to the replica
- [ ] Read-your-writes holds immediately after a write (test)
- [ ] A statement read model rebuilt from Kafka matches the ledger exactly
- [ ] Replication lag alerting is configured

---

### Day 81: Partitioning and Data Lifecycle

**Goal**: Keep queries fast as tables reach hundreds of millions of rows

**Task** (2 hours):

1. Partition `transactions` and `audit_log` (PostgreSQL) by month with `PARTITION BY RANGE`, and the Ledger's `journal_lines` (Oracle) with **interval partitioning**: `PARTITION BY RANGE (created_at) INTERVAL (NUMTOYMINTERVAL(1, 'MONTH'))`
2. Automate partition creation ahead of time on PostgreSQL (pg_partman or a scheduled job) — a missing future partition is a production outage. Note that Oracle interval partitioning creates them automatically; write down what you gain and lose
3. Verify partition pruning actually happens in `EXPLAIN` for your common queries
4. Implement archival: detach old partitions and move to cold storage rather than deleting
5. Benchmark the same query before and after partitioning to quantify the win

**Research Questions**:

- Why is partition pruning ineffective if the query does not filter on the partition key?
- What is the difference between partitioning and sharding?
- Why detach rather than `DELETE` old data?

**DONE WHEN**:

- [ ] Three tables are partitioned by month
- [ ] Future partitions are auto-created and a missing-partition alarm exists
- [ ] `EXPLAIN` shows partition pruning on the common query
- [ ] A before/after benchmark quantifies the improvement

---

### Day 82: Sharding Strategy (Design)

**Goal**: Plan horizontal data scale before you need it

**Theory**: Sharding is the last resort — it breaks joins, transactions, and your sanity. Design it now so you know the shard key, but do not implement it unless the numbers demand it. Choosing the wrong shard key is nearly irreversible.

**Task** (2 hours):

1. Choose the shard key. `user_id` keeps a user's data co-located, which matters because most transactions are within one user's accounts.
2. Confront the hard case: a transfer between accounts on different shards is a distributed transaction. Your saga already handles this — note that as a payoff of Phase 2.
3. Design routing (directory-based vs hash-based) and resharding (consistent hashing to limit data movement)
4. Document why you are **not** sharding yet, with the specific metric threshold that would trigger it
5. Write `docs/architecture/sharding-strategy.md`

**Research Questions**:

- What is a hot shard and how does the key choice cause it?
- Why is consistent hashing preferable to modulo for resharding?
- Why do most systems that shard regret their first shard key?

**DONE WHEN**:

- [ ] `docs/architecture/sharding-strategy.md` exists
- [ ] The shard key is chosen with a written hot-shard analysis
- [ ] The cross-shard transfer path is described and reuses the saga
- [ ] The numeric metric threshold that would trigger sharding is stated

---

### Day 83: JVM and Application Tuning

**Goal**: Reduce the latency you control in-process

**Task** (2 hours):

1. Profile with async-profiler under load; produce a flame graph and find the real hot path
2. Tune GC: G1 with a `MaxGCPauseMillis` target, or ZGC if P99 pauses dominate. Measure — do not cargo-cult flags.
3. Right-size the heap; watch for allocation-rate-driven GC pressure rather than heap exhaustion
4. Fix the common Java costs: excessive object allocation in loops, unbounded string concatenation, over-eager JPA fetching, reflection in hot paths
5. Enable virtual threads (Java 21) for I/O-bound request handling and re-measure — note that they help throughput, not per-request latency

**Research Questions**:

- What is a stop-the-world pause and why does it matter for a P99 SLO?
- When do virtual threads help, and when do they not? (Blocking I/O yes; CPU-bound no.)
- Why can a larger heap increase pause times?

**DONE WHEN**:

- [ ] A flame graph was captured under load
- [ ] The GC choice is justified by measured pause times, not by defaults
- [ ] `MaxRAMPercentage` is set so the JVM respects the container limit
- [ ] Virtual threads were measured, then kept or reverted based on the numbers

---

### Day 84: Async Processing and Backpressure

**Goal**: Degrade gracefully instead of collapsing

**Task** (2 hours):

1. Move everything non-critical off the request path: notifications, audit writes, analytics, statement generation
2. Implement backpressure — bounded queues that reject with 503 + `Retry-After` rather than growing without limit
3. Tune Kafka consumers: `max.poll.records`, concurrency, and manual offset commits after processing (never before)
4. Add load shedding: under sustained overload, reject low-priority requests first to protect transfers
5. Test the failure mode: drive load past capacity and confirm the system sheds rather than falls over

**Research Questions**:

- What is backpressure and why is an unbounded queue an anti-pattern?
- What is the difference between load shedding and rate limiting?
- Why commit Kafka offsets after processing rather than before?

**DONE WHEN**:

- [ ] Notifications, audit and analytics are off the request path
- [ ] Overload returns 503 with `Retry-After` instead of growing a queue
- [ ] Kafka offsets commit **after** processing, never before
- [ ] Load shedding protects transfers under sustained overload (tested)

---

### Day 85: Performance Review and Regression Guard

**Task** (2 hours):

1. Re-run the Day 76 load tests; compare against baseline in a table
2. Confirm each SLO is met or document precisely why it is not
3. Add a performance test stage to CI that fails on regression beyond a threshold
4. Write `docs/performance/optimization-report.md`: what you changed, what it bought, what you tried that did not help (the last section is the most interesting one in an interview)
5. Update `DECISIONS.md` with the caching and replica ADRs

**DONE WHEN**:

- [ ] A baseline-vs-current comparison table exists
- [ ] Each SLO is met, or the gap is explained with numbers
- [ ] CI fails on a performance regression beyond your threshold
- [ ] `optimization-report.md` includes what did **not** work

---

## Day 86-90: Monitoring & Alerting

### Day 86: Business Metrics and RED/USE Instrumentation

**Goal**: Instrument what the business cares about, not just the JVM

**Theory**: Technical metrics tell you the system is up. Business metrics tell you it is *working*. "Transfers per minute dropped 90%" is an outage even when every health check is green.

**Task** (2 hours):

1. Apply RED to every service (Rate, Errors, Duration) and USE to every resource (Utilization, Saturation, Errors)
2. Add banking-specific business metrics:
   ```
   transfers_completed_total{status}
   transfer_amount_sum{currency}
   ledger_imbalance_amount        # MUST be 0 — anything else is a P1
   saga_compensations_total{step}
   idempotency_conflicts_total
   reconciliation_unmatched_total{provider}
   auth_failures_total{reason}
   ```
3. Use histograms (not gauges) for latency so percentiles are computable across instances
4. Keep cardinality under control — never label a metric with `user_id` or `account_id`
5. Verify every metric appears in Prometheus and means what you think it means

**Research Questions**:

- Why does high-cardinality labeling kill Prometheus?
- Why is `ledger_imbalance_amount` the single most important metric in the system?
- What is the difference between a summary and a histogram?

**DONE WHEN**:

- [ ] RED is instrumented per service and USE per resource
- [ ] All seven banking metrics export, including `ledger_imbalance_amount`
- [ ] Latency uses histograms so percentiles aggregate across instances
- [ ] No unbounded label exists — cardinality has been checked, not assumed

---

### Day 87: SLO-Based Alerting and Error Budgets

**Goal**: Alert on symptoms users feel, not on causes you guessed

**Theory**: Alerting on "CPU > 80%" pages you for a non-problem. Alerting on burn rate — the speed at which you are consuming your error budget — pages you only when users are actually being harmed.

**Task** (2 hours):

1. Formalize the SLIs behind each Day-4 SLO (good events / valid events)
2. Compute the error budget: 99.99% monthly = ~4.3 minutes of allowed failure
3. Implement multi-window, multi-burn-rate alerts:
   ```
   Page:   14.4x burn over 1h  AND 14.4x over 5m   (budget gone in ~2 days)
   Page:   6x burn over 6h     AND 6x over 30m
   Ticket: 1x burn over 3d     AND 1x over 6h
   ```
4. Write alert rules in Prometheus with links to the relevant runbook in the annotation
5. Ruthlessly delete every alert that is not actionable — alert fatigue is a real outage cause

**Research Questions**:

- What is a burn-rate alert and why two windows?
- What does an exhausted error budget mean for feature velocity?
- Why is alerting on cause (CPU) worse than alerting on symptom (latency)?

**DONE WHEN**:

- [ ] SLIs are defined as good-events / valid-events ratios
- [ ] The error budget is computed in minutes per month
- [ ] Multi-window burn-rate rules are deployed
- [ ] Every alert links to a runbook; non-actionable alerts have been deleted

---

### Day 88: Dashboards That Answer Questions

**Goal**: Build dashboards someone can use at 3am

**Task** (2 hours):

1. Build a three-tier structure:
   - **Executive**: transfers/min, total volume, error rate, active users — one screen, no jargon
   - **Service**: RED per service, dependency health, saturation
   - **Debug**: per-endpoint latency heatmaps, DB pool, Kafka consumer lag, GC
2. Put the money-correctness panels front and center: ledger imbalance, unmatched reconciliation, failed sagas
3. Annotate dashboards with deploy markers so you can correlate a regression to a release
4. Add a `traceID` exemplar link from latency panels straight into Jaeger
5. Test the dashboard by using it: inject a fault and see whether the dashboard tells you what broke

**Research Questions**:

- What are the four golden signals and where do they belong in this hierarchy?
- Why are deploy annotations one of the highest-value dashboard features?

**DONE WHEN**:

- [ ] All three dashboard tiers exist
- [ ] Money-correctness panels are on the first screen
- [ ] Deploy annotations are visible on the time axis
- [ ] Injecting a fault: the dashboard identifies it without you reading logs

---

### Day 89: Structured Logging and Log Hygiene

**Goal**: Make logs searchable and safe

**Task** (2 hours):

1. Emit JSON logs with a consistent schema: `timestamp`, `level`, `service`, `trace_id`, `span_id`, `user_id`, `event`, `message`
2. Implement PII redaction at the appender level — never rely on developers remembering. Redact: account numbers, tokens, passwords, SSNs, full emails.
3. Set per-level retention (DEBUG 3 days, INFO 30 days, security events 7 years to the audit store)
4. Add sampling for high-volume DEBUG so logging cost does not scale linearly with traffic
5. Build saved ELK queries: "all errors for one trace", "all auth failures by IP", "all saga compensations today"

**Research Questions**:

- Why redact at the appender rather than the call site?
- What is log sampling and when is it dangerous? (Never sample security or financial events.)
- Why should logs never be the system of record for financial data?

**DONE WHEN**:

- [ ] Logs are JSON with `trace_id` on every line
- [ ] PII is redacted at the appender — tested with a card number and an email address
- [ ] Retention differs per level and is configured
- [ ] The three saved ELK queries return what you expect

---

### Day 90: Runbooks and On-Call Readiness

**Goal**: Make the system operable by someone who did not build it

**Theory**: This is the difference between a portfolio project and a production system. Write the runbooks as if you will be woken at 3am and will not remember any of this.

**Task** (2 hours):

1. Write one runbook per page-worthy alert in `docs/operations/runbooks/`, each with: symptom, impact, diagnosis steps with exact commands, mitigation, escalation, and rollback
2. Cover at minimum: ledger imbalance detected, Kafka consumer lag growing, database connection exhaustion, payment provider down, saga stuck in-flight, replication lag high
3. Define severity levels and response expectations (P1: page immediately, 15-min response)
4. Write the incident response template: detect → triage → mitigate → resolve → postmortem
5. Run a drill: have someone (or a script) break something, and follow only the runbook to fix it. Every gap you hit is a runbook bug — fix it now.

**Research Questions**:

- What makes a blameless postmortem effective?
- Why should mitigation always come before root-cause analysis during an incident?
- What is MTTD vs MTTR and which one do runbooks actually improve?

**DONE WHEN**:

- [ ] A runbook exists for every page-worthy alert
- [ ] Each contains exact commands, and you verified them by running them
- [ ] Severity levels and escalation paths are defined
- [ ] You fixed a deliberately broken system using **only** the runbook

---

# Phase 5: Production Readiness (Days 91-120)

## Day 91-100: Kubernetes Deployment

### Day 91: Container Hardening and Image Build

**Goal**: Produce small, secure, reproducible images

**Task** (2 hours):

1. Write a multi-stage Dockerfile per service: build stage with the full JDK, runtime stage with a JRE or distroless base
2. Run as a non-root user with a read-only root filesystem and no shell in the final image
3. Use Spring Boot layered JARs so dependency layers cache across builds
4. Pin base images by digest; add a `HEALTHCHECK`; set `-XX:MaxRAMPercentage` rather than a fixed `-Xmx` so the JVM respects container limits
5. Verify: image size, `trivy image` clean of HIGH/CRITICAL, container starts as UID != 0

**Research Questions**:

- Why does the JVM need `MaxRAMPercentage` in a container? (Pre-container heap heuristics see the host, not the cgroup limit.)
- What does distroless remove and what does that cost you in debugging?
- Why do layered JARs speed up CI dramatically?

**DONE WHEN**:

- [ ] The container runs as a non-root user with a read-only root filesystem
- [ ] Trivy reports no HIGH or CRITICAL findings on the image
- [ ] The image size is recorded and under your target
- [ ] `MaxRAMPercentage` is set and the JVM respects the cgroup memory limit

---

### Day 92: Kubernetes Fundamentals — Deployments and Services

**Goal**: Get the stack running on Kubernetes

**Task** (2 hours):

1. Install a local cluster (kind or k3d) with enough resources for the full stack
2. Write manifests per service: Deployment, Service, ConfigMap, ServiceAccount
3. Set resource requests and limits deliberately — requests drive scheduling, limits drive throttling and OOM-kills. Never set a CPU limit equal to the request on a latency-sensitive JVM service.
4. Configure the three probes correctly, because conflating them causes outages:
   ```
   startupProbe:   slow JVM boot — protects the other two from firing early
   readinessProbe: "can I serve traffic right now?" — removes from Service endpoints
   livenessProbe:  "am I unrecoverably broken?" — restarts the pod
   ```
5. Critically: a liveness probe must **not** check downstream dependencies. If the database is down, restarting your pod does not help — it makes recovery worse.

**Research Questions**:

- What actually happens when a pod exceeds its memory limit vs its CPU limit?
- Why is a dependency-checking liveness probe an outage amplifier?
- What is the role of a startup probe for a slow-booting Spring Boot app?

**DONE WHEN**:

- [ ] Every service runs on kind or k3d
- [ ] Requests and limits are set on every pod
- [ ] Startup, readiness and liveness probes are configured distinctly
- [ ] Stopping the database leaves pods **running** — proving liveness does not check dependencies

---

### Day 93: Configuration and Secrets in Kubernetes

**Goal**: Get config and credentials into pods without baking them in

**Task** (2 hours):

1. Move all non-secret config to ConfigMaps, mounted as files or env vars per Spring profile
2. Integrate Vault via the Agent Injector or External Secrets Operator — do **not** rely on plain Kubernetes Secrets, which are only base64-encoded
3. Enable encryption at rest for etcd if you are managing the cluster yourself
4. Set up per-namespace RBAC so a service account can read only its own secrets
5. Verify the negative case: exec into a pod and confirm you cannot read another service's credentials

**Research Questions**:

- Why is a Kubernetes Secret not actually secret by default?
- What is the Vault Agent sidecar pattern and how does it handle lease renewal?
- Why does a secret mounted as a file beat one in an environment variable? (Env vars leak into crash dumps, child processes, and `/proc`.)

**DONE WHEN**:

- [ ] No secret appears in a ConfigMap or baked into an image
- [ ] Vault injection delivers credentials at runtime
- [ ] Exec'ing into a pod cannot read another service's secret
- [ ] Secrets are mounted as files, not environment variables

---

### Day 94: Stateful Infrastructure on Kubernetes

**Goal**: Run Postgres and Kafka correctly, or decide not to

**Theory**: Running stateful systems on Kubernetes is genuinely hard. Make the decision explicitly: an operator for a real cluster, or managed services (RDS, MSK) with Kubernetes running only stateless workloads. Most production banks choose managed. Do it here once for the learning.

**Task** (2 hours):

1. Deploy Postgres with an operator (CloudNativePG or Zalando) — StatefulSet, PVCs, and automated failover
2. Deploy Kafka with Strimzi; configure `replication.factor=3` and `min.insync.replicas=2` so a single broker loss cannot lose an event
3. Configure StorageClasses and confirm PVCs survive a pod delete
4. Test failover: kill the Postgres primary and time the promotion
5. Decide where the Ledger's Oracle runs: outside the cluster (a managed Oracle service, or a VM) vs. the Oracle Database Operator for Kubernetes. For this project, keep it outside the cluster and connect via a `Service` of type `ExternalName` + a Secret
6. Write an ADR recording whether you would run this self-managed in production, and why

**Research Questions**:

- Why does `min.insync.replicas=2` with `acks=all` matter for financial events?
- What is a StatefulSet's ordering guarantee and why do databases need it?
- What is the operator pattern?

**DONE WHEN**:

- [ ] Postgres runs via an operator with a working PVC that survives a pod delete
- [ ] Kafka runs with `replication.factor=3` and `min.insync.replicas=2`
- [ ] Killing the Postgres primary promotes a standby, and you recorded the time
- [ ] An ADR records whether you would self-manage this in production

---

### Day 95: Ingress, TLS, and the Gateway

**Goal**: Expose the system safely to the outside world

**Task** (2 hours):

1. Deploy an ingress controller (NGINX or Traefik); route only the API Gateway externally — every other service stays cluster-internal
2. Automate TLS with cert-manager; enforce TLS 1.2+ and a modern cipher suite
3. Add NetworkPolicies with a default-deny posture, then allow only the specific flows your Day 66 diagram permits
4. Set security headers at the edge: HSTS, `X-Content-Type-Options`, CSP where applicable
5. Verify from outside the cluster that nothing but the gateway is reachable

**Research Questions**:

- Why default-deny NetworkPolicies rather than default-allow?
- What is HSTS preloading and what is its risk?
- Why should internal services never have an Ingress?

**DONE WHEN**:

- [ ] Only the API Gateway is reachable from outside the cluster — verified from outside
- [ ] TLS is issued by cert-manager and restricted to 1.2+
- [ ] A default-deny NetworkPolicy is in place with explicit allows only
- [ ] Security headers are present in the response

---

### Day 96: Autoscaling and Capacity

**Goal**: Scale with demand instead of over-provisioning

**Task** (2 hours):

1. Configure HPA on CPU plus a custom metric — request rate or Kafka consumer lag is far better than CPU for this workload
2. Tune scale-up and scale-down behavior with stabilization windows to prevent flapping
3. Add PodDisruptionBudgets so a node drain cannot take a service to zero replicas
4. Configure anti-affinity so replicas spread across nodes and zones
5. Load-test the autoscaling itself: does it scale fast enough to protect your SLO, and does the database survive the resulting connection surge? (This is where PgBouncer from Day 78 earns its place.)

**Research Questions**:

- Why is CPU a poor scaling signal for I/O-bound services?
- What is a PodDisruptionBudget and what does it protect against?
- Why can autoscaling the app tier cause a database outage?

**DONE WHEN**:

- [ ] The HPA scales on a custom metric (request rate or consumer lag), not just CPU
- [ ] An oscillating load does not cause flapping
- [ ] A PodDisruptionBudget prevents a node drain from zeroing a service
- [ ] Scaling up does not exhaust the database connection pool

---

### Day 97: CI Pipeline

**Goal**: Every commit gets built, tested, scanned, and signed automatically

**Task** (2 hours):

1. Build a GitHub Actions workflow: compile → unit tests → integration tests (Testcontainers) → static analysis → dependency scan → image build → image scan → push
2. Enforce quality gates that actually fail the build: coverage threshold, zero HIGH security findings, no failing tests
3. Cache Maven dependencies and Docker layers to keep the pipeline under ten minutes — a slow pipeline gets bypassed
4. Tag images with the git SHA, never `latest`
5. Add branch protection: no direct pushes to `main`, required passing checks

**Research Questions**:

- Why is `latest` unusable for a production deployment?
- What belongs in CI vs CD?
- Why is pipeline speed a correctness issue, not just a convenience one?

**DONE WHEN**:

- [ ] The pipeline runs on every push and pull request
- [ ] The coverage gate and the security gate each fail the build when violated
- [ ] The pipeline completes in under 10 minutes
- [ ] Images are tagged with the git SHA and branch protection is on

---

### Day 98: CD Pipeline and Progressive Delivery

**Goal**: Deploy safely and roll back instantly

**Task** (2 hours):

1. Adopt GitOps with Argo CD or Flux: the cluster state is a git repository, and deployment is a merge
2. Implement progressive delivery — canary 5% → 25% → 100%, with automated rollback triggered by your Day 87 SLO metrics
3. Separate deploy from release using feature flags, so a risky change can ship dark
4. Write the database migration strategy for zero-downtime: expand → migrate → contract, never a breaking change in one step
5. Practice a rollback and time it. If rollback takes longer than five minutes, it is not a rollback.

**Research Questions**:

- What is the expand/contract migration pattern and why is it mandatory for zero downtime?
- Why must a canary be evaluated on business metrics, not just HTTP 500s?
- What is the difference between deployment and release?

**DONE WHEN**:

- [ ] Cluster state reconciles from git — a manual `kubectl edit` is reverted
- [ ] A canary rolls back automatically on an SLO breach (tested, not assumed)
- [ ] An expand/contract migration runs with zero downtime
- [ ] A rollback was performed and measured at under five minutes

---

### Day 99: Multi-Environment and Promotion

**Goal**: Make dev, staging, and prod differ only in configuration

**Task** (2 hours):

1. Structure manifests with Kustomize overlays (or Helm values) per environment — one base, three overlays
2. Ensure staging is production-like in topology, even if smaller in scale. A staging environment that differs structurally teaches you nothing.
3. Define the promotion path: merge to main → auto-deploy dev → automated tests → manual gate → staging → soak → production
4. Handle test data: never copy production PII to lower environments. Generate synthetic data or anonymize on extract.
5. Document the environment matrix in `docs/operations/environments.md`

**Research Questions**:

- Why is copying production data to staging a compliance violation?
- What is configuration drift and how does GitOps prevent it?

**DONE WHEN**:

- [ ] One base and three overlays; only configuration differs between environments
- [ ] The promotion path was followed for one real change
- [ ] No production PII exists in any lower environment
- [ ] `docs/operations/environments.md` matches reality

---

### Day 100: Kubernetes Review and Chaos Warm-up

**Task** (2 hours):

1. Run the full stack on Kubernetes and execute an end-to-end transfer
2. Verify observability survived the migration: metrics scraped, traces joined, logs shipped
3. Kill a random pod during a load test and confirm zero failed transfers
4. Drain a node and confirm the PDB holds
5. Document the deployment architecture with a diagram in `docs/infrastructure/kubernetes/`

**DONE WHEN**:

- [ ] An end-to-end transfer works on Kubernetes
- [ ] Metrics, traces and logs all still arrive after the migration
- [ ] Killing a random pod during a load test causes zero failed transfers
- [ ] A node drain respects the PodDisruptionBudget

---

## Day 101-110: Disaster Recovery

### Day 101: RTO, RPO, and the DR Plan

**Goal**: Define what "recovered" means before you need it

**Theory**: **RPO** (Recovery Point Objective) is how much data you can afford to lose. **RTO** (Recovery Time Objective) is how long you can afford to be down. For a bank's ledger, RPO is effectively zero — losing a committed transaction is not an acceptable outcome at any price. That constraint dictates every technical choice that follows.

**Task** (2 hours):

1. Set RPO/RTO per data class: ledger (RPO 0), accounts (RPO < 1min), notifications (RPO 1h, honestly — resending is fine)
2. Enumerate failure scenarios by blast radius: pod, node, availability zone, region, and "someone ran DELETE without a WHERE clause"
3. Note that the last one is the most common real disaster, and that replication does not protect against it — replicas faithfully replicate the mistake
4. Write `docs/operations/dr-plan.md` with scenario, detection, decision-maker, procedure, and expected RTO
5. Define who is authorized to declare a disaster and initiate failover

**Research Questions**:

- Why does replication not protect against logical corruption?
- What is the cost curve of RPO approaching zero?
- Why is the decision to fail over often harder than the failover itself?

**DONE WHEN**:

- [ ] RPO and RTO are set per data class with actual numbers
- [ ] Failure scenarios are enumerated by blast radius, including operator error
- [ ] `docs/operations/dr-plan.md` names a decision-maker per scenario
- [ ] Logical corruption is explicitly covered — you wrote down why replication does not help

---

### Day 102: Backup Strategy

**Goal**: Take backups that can actually restore

**Task** (2 hours):

1. Configure continuous WAL archiving to object storage — this, not the nightly dump, is what gives you RPO ≈ 0
2. Take base backups (pgBackRest or the operator's mechanism) on a schedule with defined retention
3. Follow 3-2-1: three copies, two media types, one off-site. Add immutability (object-lock) so ransomware cannot delete your backups.
4. Encrypt backups and store the keys separately from the data — a backup encrypted with a key only that cluster holds is not a backup
5. Back up more than Postgres: Kafka topic configs, Vault, Kubernetes manifests (already in git), and the schema migration history
6. Ledger (Oracle): put the database in `ARCHIVELOG` mode and take RMAN backups (`BACKUP DATABASE PLUS ARCHIVELOG`). Also take a Data Pump export (`expdp`) of the `LEDGER` schema and explain why a logical export is **not** a substitute for RMAN

**Research Questions**:

- What is PITR and what does it require? (Base backup + continuous WAL.)
- Why is an immutable/object-locked backup the primary ransomware defense?
- What is the single most common reason a restore fails? (Nobody ever tested it.)

**DONE WHEN**:

- [ ] WAL archiving to object storage is running
- [ ] The Oracle ledger is in `ARCHIVELOG` mode and an RMAN backup completes (`LIST BACKUP SUMMARY` shows it)
- [ ] Base backups run on a schedule with defined retention
- [ ] Backups are encrypted with keys stored separately from the data
- [ ] Object-lock or equivalent immutability is enabled

---

### Day 103: Restore Drills and Point-in-Time Recovery

**Goal**: Prove the backups work — the only fact that matters

**Task** (2 hours):

1. Restore the full database to a scratch environment from backup. Time it. Compare against your RTO.
2. Perform a PITR to a specific timestamp — simulate "a bad migration ran at 14:32, recover to 14:31"
   - PostgreSQL: base backup + WAL replay to `recovery_target_time`
   - Oracle ledger: RMAN `RECOVER ... UNTIL TIME`, and separately try `FLASHBACK TABLE ... TO TIMESTAMP` for a single bad UPDATE — compare cost and blast radius
3. Verify integrity after restore: row counts, the ledger balance invariant, and the Day 62 audit hash chain
4. Document every surprise you hit. There will be several; that is the point of the drill.
5. Schedule this drill monthly and record results in `docs/operations/restore-drills.md`

**Research Questions**:

- Why is an untested backup equivalent to no backup?
- How do you verify a restored ledger is actually correct, not just present?
- Why does restore time grow non-linearly with database size?

**DONE WHEN**:

- [ ] A full restore has been completed and timed against your RTO
- [ ] PITR to a specific minute succeeded
- [ ] Restored data passes both the ledger invariant and the audit hash chain
- [ ] Every surprise is recorded in `docs/operations/restore-drills.md`

---

### Day 104: Kafka Durability and Event Replay

**Goal**: Guarantee no event is ever lost, and be able to rebuild from the log

**Task** (2 hours):

1. Harden producer config for financial events: `acks=all`, `enable.idempotence=true`, `max.in.flight.requests<=5`, infinite retries with delivery timeout
2. Set broker durability: `replication.factor=3`, `min.insync.replicas=2`, `unclean.leader.election.enable=false` (this last one trades availability for not losing data — the correct trade here)
3. Set retention long enough to rebuild projections; consider compacted topics for state
4. Implement replay: rebuild a CQRS read model from the beginning of the topic, into a new consumer group
5. Test it: delete the statement read model entirely and rebuild it from Kafka. Verify it matches the ledger.

**Research Questions**:

- What does unclean leader election actually lose, and why disable it for money?
- Why is `enable.idempotence` insufficient on its own for end-to-end exactly-once?
- What is the relationship between the outbox pattern (Phase 2) and replay?

**DONE WHEN**:

- [ ] `acks=all`, idempotent producer, and unclean leader election disabled
- [ ] Killing a broker loses zero events — verified by counting
- [ ] A read model deleted and rebuilt from the topic matches the ledger
- [ ] Retention is long enough to rebuild every projection

---

### Day 105: Multi-AZ and Regional Failover

**Goal**: Survive losing a whole availability zone

**Task** (2 hours):

1. Spread nodes, Kafka brokers, and Postgres replicas across at least three AZs
2. Configure synchronous replication to a same-region standby (RPO 0) and asynchronous to a remote region (RPO seconds)
3. Automate promotion; understand and mitigate split-brain — fencing and quorum are not optional
4. Plan DNS/traffic failover and account for TTL propagation delay in your RTO
5. Test: kill an entire AZ's worth of nodes and measure actual recovery

**Research Questions**:

- What is split-brain and why does automated failover risk causing it?
- Why does cross-region synchronous replication usually violate latency SLOs?
- What is a quorum and why do you need an odd number of voters?

**DONE WHEN**:

- [ ] Nodes, brokers and replicas are spread across three AZs
- [ ] A synchronous standby is in-region and an asynchronous replica is cross-region
- [ ] An AZ-kill test was run and recovery time recorded
- [ ] Split-brain is prevented by quorum or fencing — and you tested it

---

### Day 106: Graceful Degradation

**Goal**: Stay partially useful when a dependency dies

**Theory**: The right answer to "the fraud service is down" is rarely "reject all transfers." It is usually "allow low-risk transfers under a threshold, queue the rest for review, and tell the user." Design each degradation deliberately rather than letting the circuit breaker's default decide for you.

**Task** (2 hours):

1. Define a degradation mode for each dependency failure, and be explicit about which ones are fail-closed (fraud checks above a threshold, authorization) vs fail-open (notifications, analytics)
2. Implement meaningful circuit breaker fallbacks — a cached balance with a staleness warning beats a 500
3. Add a feature-flag kill switch per non-critical subsystem
4. Return honest degraded responses: `503` with `Retry-After`, or a `X-Degraded-Mode` header, rather than silently serving wrong data
5. Test each degradation mode by actually stopping the dependency

**Research Questions**:

- When is fail-open a security vulnerability rather than a resilience feature?
- Why is serving a stale balance sometimes worse than an error? (Because a user may act on it.)

**DONE WHEN**:

- [ ] Every dependency has a documented degradation mode
- [ ] Fail-closed vs fail-open is decided per dependency, with the reasoning written
- [ ] Degraded responses are honest (503 + `Retry-After`, or `X-Degraded-Mode`)
- [ ] Each mode was tested by actually stopping the dependency

---

### Day 107: Chaos Engineering

**Goal**: Find the failures before your users do

**Task** (2 hours):

1. State a hypothesis first — "killing one ledger pod causes zero failed transfers" — then run the experiment
2. Start in staging with a small blast radius and an abort condition defined up front
3. Run experiments in increasing severity: pod kill, network latency injection, packet loss, DNS failure, dependency 500s, disk pressure, clock skew
4. Include clock skew explicitly — it breaks JWT validation, TOTP, and idempotency windows in ways nothing else does
5. Record every hypothesis violation as a bug and fix it. Write `docs/operations/chaos-experiments.md`.

**Research Questions**:

- Why must a chaos experiment start with a hypothesis rather than "let's break things"?
- What is blast radius control?
- Why is clock skew unusually damaging in an auth system?

**DONE WHEN**:

- [ ] Every experiment states its hypothesis **before** it runs
- [ ] Blast radius and abort conditions are defined up front
- [ ] The clock-skew experiment was run against JWT, TOTP and idempotency windows
- [ ] Every hypothesis violation was logged as a bug and fixed

---

### Day 108: Incident Response Simulation

**Goal**: Practice the human part of the system

**Task** (2 hours):

1. Run a game day: have someone inject a failure without telling you which one
2. Practice the full loop — detect via alert, triage with dashboards, mitigate via runbook, communicate status, resolve
3. Time each phase: MTTD, time to mitigate, MTTR
4. Write a blameless postmortem with a timeline, contributing factors, and action items that have owners
5. Feed every gap back into the runbooks and alerts. A game day that finds nothing was too easy.

**Research Questions**:

- Why "contributing factors" rather than "root cause"?
- What is the incident commander role and why separate it from the person fixing things?

**DONE WHEN**:

- [ ] A game day was run with a fault you did not choose
- [ ] MTTD and MTTR were measured
- [ ] A blameless postmortem exists with action items that have owners
- [ ] Every runbook gap found was fixed the same day

---

### Day 109: Business Continuity and Data Integrity Recovery

**Goal**: Handle the specifically financial disasters

**Theory**: The worst incident in a banking system is not downtime — it is *incorrect money*. A bug that double-posted 4,000 transactions is far harder than an outage, because you cannot simply restart into correctness.

**Task** (2 hours):

1. Write the procedure for a detected ledger imbalance: freeze the affected accounts, stop the bleeding, quantify the exposure, correct with adjusting entries — **never** by editing history
2. Build a reversal/adjustment mechanism that is itself double-entry and fully audited
3. Write the mass-correction procedure: identify affected transactions by trace, generate compensating entries, reconcile, and notify affected customers
4. Define the customer communication and regulatory notification path, including timelines
5. Test the whole thing on a copy of your data: inject 1,000 corrupted entries, detect, quantify, and correct them

**Research Questions**:

- Why is a correcting entry mandatory instead of an `UPDATE`?
- What are a bank's notification obligations when it discovers a material error?
- Why is "restore from backup" usually the wrong answer to logical corruption in a ledger?

**DONE WHEN**:

- [ ] The ledger-imbalance procedure is written and rehearsed
- [ ] The adjusting-entry mechanism is itself double-entry and fully audited
- [ ] 1,000 injected corrupt entries were detected, quantified and corrected on a data copy
- [ ] History was never edited — the hash chain still validates afterwards

---

### Day 110: DR Review and Sign-off

**Task** (2 hours):

1. Verify every RTO/RPO target from Day 101 against measured drill results — replace every assumption with a number
2. Close the gaps or explicitly accept the risk in writing
3. Finalize `docs/operations/dr-plan.md` with the real measured numbers
4. Set the recurring calendar: monthly restore drill, quarterly game day, annual full DR test
5. Update `DECISIONS.md` with the DR architecture ADR

**DONE WHEN**:

- [ ] Every RTO/RPO target is replaced with a measured number
- [ ] Remaining gaps are closed or the risk is accepted in writing
- [ ] The drill calendar is set (monthly restore, quarterly game day, annual full DR)
- [ ] The DR architecture ADR is written

---

## Day 111-120: Documentation & Handoff

### Day 111: API Documentation

**Goal**: Make the API usable without reading the source

**Task** (2 hours):

1. Generate OpenAPI 3.1 specs from annotations (springdoc); host Swagger UI behind auth
2. Document every endpoint properly: auth requirements, the `X-Idempotency-Key` contract, every error code with an RFC 7807 example, and rate limits
3. Write realistic request/response examples for the full transfer flow — not `{"foo": "bar"}`
4. Publish a Postman/Bruno collection with environment variables and a working auth pre-request script
5. Add a "getting started in 5 minutes" guide: register → verify → create account → fund → transfer

**Research Questions**:

- Why document error responses more carefully than success responses?
- What makes a "5-minute quickstart" the highest-value page in any API doc?

**DONE WHEN**:

- [ ] An OpenAPI 3.1 spec is generated and served behind auth
- [ ] Every error code is documented with an RFC 7807 example
- [ ] The Postman/Bruno collection works end to end from a clean import
- [ ] You followed your own 5-minute quickstart cold and it worked

---

### Day 112: Architecture Documentation

**Goal**: Explain the system at every zoom level

**Task** (2 hours):

1. Draw C4 diagrams: Context (who uses it, what it talks to), Container (the 8 services + infra), Component (inside the Ledger Service), and one Code-level diagram for the saga orchestrator
2. Document the critical sequence flows with diagrams: login, transfer with saga, payment with webhook, event replay
3. Keep diagrams as code (Mermaid or PlantUML) in the repo so they can be reviewed and diffed
4. Write the data flow document showing where money state lives and who is authorized to change it
5. Update `docs/architecture/system-overview.md` to match what you actually built, not what you planned on Day 1

**Research Questions**:

- What is the C4 model and why four levels?
- Why do diagrams-as-code survive while Visio files rot?

**DONE WHEN**:

- [ ] C4 levels 1-3 exist as diagrams-as-code in the repo
- [ ] Four sequence diagrams exist: login, transfer saga, payment webhook, event replay
- [ ] The diagrams render when viewed in the repository
- [ ] `system-overview.md` describes what you built, not what you planned on Day 1

---

### Day 113: Architecture Decision Records

**Goal**: Preserve the reasoning, not just the result

**Theory**: Code shows *what* you did. ADRs show *why*, and what you rejected. In interviews, the rejected alternatives are the most compelling part — they prove you evaluated tradeoffs rather than following a tutorial.

**Task** (2 hours):

1. Backfill ADRs for every significant decision: single language, database-per-service, gRPC internally, orchestration saga over choreography, Kafka over RabbitMQ, double-entry ledger, RS256 over HS256, optimistic over pessimistic locking
2. Use a consistent format: Context / Decision / Alternatives Considered / Consequences / Status
3. Be honest in Consequences — record the costs you accepted, not just the benefits
4. Mark any decision you would now reverse as `Superseded` with a link, rather than deleting it
5. Add an index to `DECISIONS.md`

**Research Questions**:

- Why keep superseded ADRs?
- Why is the "Alternatives Considered" section the one interviewers read?

**DONE WHEN**:

- [ ] An ADR exists for each of the eight major decisions
- [ ] Every ADR has its Alternatives Considered section genuinely filled in
- [ ] Consequences list the costs you accepted, not only the benefits
- [ ] Superseded ADRs are kept and linked, not deleted

---

### Day 114: Operational Runbooks — Completion

**Goal**: Finish the operator-facing documentation

**Task** (2 hours):

1. Complete the Day 90 runbook set and add routine operational procedures: deploying, rolling back, rotating a key, adding a service, scaling for a known traffic event, onboarding a payment provider
2. Write the on-call handbook: what pages you, what does not, escalation, and where everything lives
3. Add a troubleshooting decision tree for the top ten support questions ("customer says transfer is missing")
4. Validate every command in every runbook by actually running it — stale commands are worse than no runbook
5. Organize under `docs/operations/`

**DONE WHEN**:

- [ ] Routine procedures are documented: deploy, roll back, rotate a key, scale, onboard a provider
- [ ] The on-call handbook is written
- [ ] A troubleshooting decision tree covers the top ten support questions
- [ ] Every command in every runbook was validated by running it

---

### Day 115: Developer Onboarding Documentation

**Goal**: Get a new engineer productive on day one

**Task** (2 hours):

1. Rewrite `DEVELOPMENT.md` so the path from clone to a passing local transfer is a single documented sequence
2. Ensure `docker compose up` genuinely brings up a working system with seeded data — no manual steps, no undocumented prerequisites
3. Write the seed script: test users, accounts with balances, historical transactions, so the system is explorable immediately
4. Document the local workflow: run one service against containerized dependencies, run tests, debug, view traces
5. **Validate by wiping**: clone into a fresh directory and follow your own instructions literally. Every stumble is a documentation bug.

**Research Questions**:

- Why is "time to first successful local transaction" the metric that matters for onboarding?
- Why does seeded data matter more than documentation for exploration?

**DONE WHEN**:

- [ ] A fresh clone reaches a working transfer with no undocumented steps
- [ ] `docker compose up` seeds data automatically
- [ ] You measured time-to-first-successful-transfer and recorded it
- [ ] Every stumble you hit while validating became a documentation fix

---

### Day 116: Compliance and Security Documentation

**Goal**: Assemble the package an auditor would ask for

**Task** (2 hours):

1. Write the security overview: authn/authz model, encryption at rest and in transit, key management, secrets handling
2. Produce a data inventory: every PII field, where it lives, how it is protected, and how long it is retained
3. Map controls to a framework (SOC 2 common criteria or PCI-DSS where card data is involved), noting which are implemented, partial, or N/A
4. Document the incident response and breach notification plan with timelines
5. Consolidate the threat model, pentest findings, and their remediation status

**Research Questions**:

- What is a control mapping and why do auditors start there?
- What is PCI scope reduction and how does tokenization achieve it?

**DONE WHEN**:

- [ ] The data inventory lists every PII field with its protection and retention
- [ ] The control mapping table is complete with a status per control
- [ ] Incident response and breach notification are documented with timelines
- [ ] Threat model, pentest findings and remediation status are consolidated

---

### Day 117: Performance and Capacity Documentation

**Goal**: Record what the system can do and when it will need more

**Task** (2 hours):

1. Publish measured performance characteristics per endpoint, with the test conditions stated
2. Document current capacity and the specific bottleneck you would hit first under 10× growth
3. Write the scaling playbook: at what metric threshold you add replicas, add a read replica, or start sharding (referencing Day 82)
4. Include the cost model — what the system costs to run at current and 10× scale
5. State the known limitations honestly; a documented limitation is engineering, an undocumented one is a bug

**DONE WHEN**:

- [ ] Measured performance per endpoint is published with the test conditions stated
- [ ] The first bottleneck under 10x growth is named
- [ ] The scaling playbook has numeric triggers, not adjectives
- [ ] Known limitations are listed honestly

---

### Day 118: The Portfolio README

**Goal**: Make the repository land in 60 seconds

**Theory**: A reviewer gives your repository about a minute. The README decides whether they clone it or close the tab. Lead with what it does and proof it works — not with a wall of technology logos.

**Task** (2 hours):

1. Rewrite `README.md` in this order:
   - One-sentence description of what the system does
   - An architecture diagram, visible without scrolling
   - A short GIF or screenshot of an actual transfer executing end to end
   - Quick start: the exact commands, tested
   - Key engineering decisions, each linking to its ADR
   - The hard problems you solved: double-entry integrity, saga compensation, idempotency under concurrency, exactly-once event handling
   - Test coverage and performance numbers
2. Include the concurrency proof prominently — the test showing two simultaneous full-balance transfers cannot both succeed is your single most persuasive artifact
3. Link to the live demo if you deployed one
4. Keep the technology list short and near the bottom

**Research Questions**:

- Why does a working demo GIF outperform any amount of prose?
- Why lead with problems solved rather than technologies used?

**DONE WHEN**:

- [ ] A reader knows what the system does within 15 seconds
- [ ] The architecture diagram is visible without scrolling
- [ ] A GIF or screenshot shows a real transfer executing
- [ ] The quick-start commands work from a clean clone
- [ ] The concurrency proof is featured, not buried

---

### Day 119: Demo, Walkthrough, and Interview Preparation

**Goal**: Be able to present this system convincingly

**Task** (2 hours):

1. Record a 10-minute walkthrough: the problem, the architecture, one live transfer traced through every service, and one deliberate failure with recovery
2. Rehearse the questions you will actually be asked:
   - "Walk me through what happens when a transfer fails halfway."
   - "How do you guarantee the ledger balances?"
   - "What happens if the same request arrives twice?"
   - "How would you scale this to 10× traffic?"
   - "What would you do differently?"
3. Prepare the honest answer to the last one — a candidate who cannot criticize their own design has not understood it
4. Build a one-page system design summary you can reproduce on a whiteboard from memory
5. Write a blog post on the single hardest problem you solved

**Research Questions**:

- Why is "what would you do differently" the highest-signal interview question?
- How do you explain double-entry bookkeeping in 60 seconds to a non-specialist?

**DONE WHEN**:

- [ ] A 10-minute walkthrough is recorded including a deliberate failure and recovery
- [ ] You answered all five interview questions out loud without notes
- [ ] You reproduced the one-page system design on a whiteboard from memory
- [ ] The blog post is drafted

---

### Day 120: Final Review and What Comes Next

**Goal**: Close the project honestly and decide where to go

**Task** (2 hours):

1. Run the full verification pass: fresh clone → `docker compose up` → seed → transfer → confirm ledger, audit, trace, and notification all agree
2. Run every test suite; run the load test; run the security scan. Record the results in the README.
3. Do a final self-review of the whole codebase as an outside reviewer would
4. Write `RETROSPECTIVE.md`: what you built, what you learned, what took longer than expected, what you would design differently now, and what remains incomplete. Be specific and honest — this document is worth more than another feature.
5. Choose your next direction deliberately:
   - **Depth**: real ACH file generation, an ISO 20022 message parser, or a matching engine
   - **Breadth**: cards issuing, lending, or FX
   - **Scale**: implement the Day 82 sharding design for real
   - **Rigor**: formally verify the ledger invariants with TLA+ or property-based testing at scale
6. Move the Day 120 story to Done, run `/jira release` for `v1.0 Production Ready`, and tag the release `v1.0.0`

**DONE WHEN**:

- [ ] Fresh clone → up → seed → transfer verified end to end
- [ ] All test suites, the load test and the security scan pass, with results in the README
- [ ] `RETROSPECTIVE.md` is written and states honestly what remains incomplete
- [ ] The Jira board (`learning/jira-backup/BOARD.md`) reads 120/120 roadmap days done and `v1.0.0` is tagged

---

# Appendix: Learning Resources

## Books (Read these alongside development)

1. **"Designing Data-Intensive Applications"** by Martin Kleppmann
2. **"Building Microservices"** by Sam Newman
3. **"Database Internals"** by Alex Petrov
4. **"The Phoenix Project"** by Gene Kim (DevOps novel)

## Must-Read Articles

- Martin Fowler: Microservices patterns
- Netflix Tech Blog: Chaos engineering
- Stripe: API design philosophy
- Monzo: Building a bank from scratch

## YouTube Channels

- Hussein Nasser (database engineering)
- ByteByteGo (system design)
- InfoQ (conference talks)

---

# Daily Workflow

**Every 2-hour session:**

1. **Review (10 min)**: Read the day's goal and theory
2. **Research (30 min)**: Research the concept deeply (articles, videos, docs)
3. **Design (20 min)**: Sketch out design on paper/whiteboard
4. **Implement (50 min)**: Write code (struggle through it!)
5. **Test (10 min)**: Write basic tests, verify it works

**Weekly:**

- Code review your own work (pretend you're reviewing someone else's code)
- Update your `LEARNINGS.md` file
- Refactor one thing you built earlier

**Monthly:**

- Do a full system demo (record yourself explaining it)
- Update architecture diagram
- Write a blog post about what you learned

---

# Rules of Engagement

✅ **DO:**

- Struggle through implementation
- Read error messages carefully
- Debug step-by-step
- Ask "Why would a bank need this?"
- Document decisions and tradeoffs

❌ **DON'T:**

- Copy-paste code from StackOverflow blindly
- Skip understanding to "just make it work"
- Ignore errors and move on
- Build without testing
- Skip documentation

---

# Progress Tracking

Create `PROGRESS.md` in your repo:

```markdown
## Week 1 (Days 1-5)

- [x] Day 1: Project setup ✅
- [x] Day 2: Database setup ✅
- [x] Day 3: Kafka setup ✅
- [ ] Day 4: Monitoring (in progress)
- [ ] Day 5: Secrets (not started)

**Challenges faced:**

- Docker networking confusion (solved by reading docker-compose docs)

**Key learnings:**

- Why database-per-service matters for data ownership

**Questions for later:**

- How to handle database migrations in production?
```

---

# Final Note

This roadmap is aggressive but achievable with consistent 2-hour daily investment. The key is **understanding**, not just implementation. When you finish, you'll have:

✅ Production-grade portfolio project
✅ Deep understanding of financial systems
✅ Real-world microservices experience
✅ Battle-tested patterns (saga, idempotency, etc.)
✅ Knowledge of banking regulations and compliance

**Most importantly**: You'll be able to confidently discuss system design in interviews and explain the "why" behind every architectural decision.

Now, go build something extraordinary! 🚀
