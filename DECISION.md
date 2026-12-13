# Architecture Decision Records (ADR)

This document captures major architectural decisions for the Banking Microservices project in ADR (Architecture Decision Record) format.

---

## ADR-001: Single Language Strategy - Java + Spring Boot

**Date**: 2026-05-03  
**Status**: ✅ Accepted

### Context

We are building a microservices platform with 8-10 independent services. Each service could potentially use a different language/framework (polyglot architecture). However, polyglot approaches introduce operational overhead:
- Different deployment pipelines
- Multiple observability implementations
- Inconsistent security patterns
- Higher onboarding friction

### Decision

**We will standardize on Java 21 + Spring Boot 3.2+** for all microservices.

### Rationale

1. **Consistency**: Single language and framework means patterns are applied uniformly across all services
2. **Operational Efficiency**: One CI/CD pipeline, one observability stack setup, one deployment strategy
3. **Team Productivity**: Engineers learn one framework deeply instead of juggling multiple
4. **Enterprise Maturity**: Spring Boot is battle-tested in financial institutions
5. **Ecosystem**: Rich libraries for microservices (Spring Cloud, Resilience4j, gRPC)
6. **JVM Performance**: Mature JVM with excellent observability, profiling, and tuning tools

### Consequences

- **Positive**:
  - Fast onboarding for new team members
  - Code reuse across services (shared libraries)
  - Simple cross-service patterns (all services speak the same patterns)
  
- **Negative**:
  - Less flexibility if a specific service would benefit from a different language
  - JVM startup time (mitigated by containerization)
  - Java verbosity (mitigated by using Spring Boot conventions)

### Alternatives Considered

1. Polyglot (each service chooses language): Rejected due to operational complexity
2. Go microservices: Rejected - less mature ecosystem for banking-specific patterns
3. Node.js services: Rejected - not ideal for CPU-bound financial calculations

---

## ADR-002: Database per Service

**Date**: 2026-05-03  
**Status**: ✅ Accepted

### Context

In microservices, services must be independently deployable and scalable. A shared database creates:
- Tight coupling (schema changes impact multiple services)
- Scalability bottleneck
- Data ownership confusion

### Decision

**Each service owns its own database**. No service shares a database with another service. PostgreSQL is the default; the Ledger Service uses Oracle (see ADR-010).

Database mapping:
- IAM Service → `iam_db` (PostgreSQL)
- Account Service → `accounts_db` (PostgreSQL)
- Ledger Service → `LEDGER` schema in Oracle pluggable database `FREEPDB1` (see ADR-010)
- Transaction Service → `transactions_db`
- Payment Service → `payments_db`
- Notification Service → `notifications_db`
- Audit Service → `audit_db`
- API Gateway → Redis (session/cache only)

### Rationale

1. **Independence**: Services can be deployed, scaled, and evolved independently
2. **Security**: Compromised service cannot access other databases
3. **Performance**: No shared lock contention across services
4. **Schema Evolution**: Services can modify their schema without coordinating with others

### Consequences

- **Positive**: Full autonomy per service
- **Negative**: 
  - Distributed data (joins across services not possible)
  - Eventual consistency needed (harder to reason about)
  - Cross-service data queries require API calls (slower)

### Mitigation

- Use event-driven architecture (Kafka) for data propagation
- Each service maintains necessary local copies of foreign data
- Implement CQRS pattern where needed

---

## ADR-003: Communication Patterns

**Date**: 2026-05-03  
**Status**: ✅ Accepted

### Decision

**Multi-pattern communication**:
- **External APIs**: REST/JSON over HTTP
- **Service-to-service (internal)**: gRPC + Protobuf
- **Async events**: Apache Kafka
- **Session/Cache**: Redis

### Rationale

1. **REST for external**: Familiar to API consumers, easy debugging
2. **gRPC for internal**: Type-safe, binary protocol, blazingly fast
3. **Kafka for events**: Audit trail, replay capability, loose coupling
4. **Redis for ephemeral**: Low latency, good for sessions and distributed locks

### Consequences

- Multiple protocols to learn and operate
- **Mitigation**: Clear pattern: REST external, gRPC internal, Kafka events

---

## ADR-004: Idempotency as First-Class Pattern

**Date**: 2026-05-03  
**Status**: ✅ Accepted

### Decision

**All mutation endpoints require an `X-Idempotency-Key` header** to prevent accidental duplicate operations.

### Rationale

Banking systems must handle network failures, retries, and user errors gracefully. Without idempotency:
- User clicks "Pay $100", network timeout, user clicks again → Charged $200 ❌
- With idempotency → Response cached, second attempt returns original result ✅

### Implementation

1. Accept `X-Idempotency-Key` on all POST/PUT/PATCH requests
2. Cache response for 24 hours (Redis + DB)
3. Return cached response on duplicate requests
4. Use idempotency key as secondary unique constraint on mutation entities

**Amended 2026-12-11 (Day 11)**: step 1 now covers DELETE too (every POST, PUT, PATCH and DELETE), except `/v1/auth/register` and `/v1/auth/login`, which have no JWT to scope the key to. See ADR-011.

**Amended 2026-12-12 (Day 12)**: the auth endpoints without a key are now register, login, mfa-verifications, refresh, logout and logout-all. The one list, with reasons, is `docs/patterns/idempotency.md`, "Endpoints without an idempotency key". See ADR-012.

**Amended 2026-12-06 (Day 9)**: step 2 now reads: each service's `idempotency_keys` table is the source of truth, written in the same DB transaction as the business change; Redis is only an optional cache in front of it (deferred). See `docs/patterns/idempotency.md` → *Decisions (Day 9) → Storage*.

### Consequences

- **Positive**: Prevents double-charging, safe retries
- **Negative**: Cache management overhead (24-hour TTL)

---

## ADR-005: Double-Entry Bookkeeping Foundation

**Date**: 2026-05-03  
**Status**: ✅ Accepted

### Decision

Every financial transaction creates TWO balanced journal entries:
- **Debit**: Money leaving account (increases assets, decreases liabilities)
- **Credit**: Money entering account (decreases assets, increases liabilities)

**Constraint**: Sum(Debits) MUST ALWAYS = Sum(Credits)

### Rationale

1. **Self-auditing**: If totals don't match, you have a bug (mathematical certainty)
2. **14-century tested**: Double-entry bookkeeping has proven reliability
3. **Compliance**: Required by accounting standards (GAAP)
4. **Fraud detection**: Easier to spot anomalies with balanced ledgers

### Example

Transfer $100 from Account A to Account B:
```
Journal Entry:
  Debit:  Account A  -$100  (money leaving)
  Credit: Account B  +$100  (money entering)
  
  Total Debits:  $100
  Total Credits: $100
  Status: BALANCED ✓
```

---

## ADR-006: Saga Pattern for Distributed Transactions

**Date**: 2026-05-03  
**Status**: ✅ Accepted

### Context

Transfers involve multiple services (Account Service, Ledger Service, Notification Service). Traditional two-phase commit (2PC) is not used in microservices due to:
- Poor availability under failures
- Long blocking times
- Complexity

### Decision

**Use orchestration-based Saga pattern** with compensating transactions for rollback.

### Saga Steps for Transfer

1. **Validate** → Check accounts exist and have sufficient balance
2. **Hold** → Place hold on source account
3. **Debit** → Debit source account
4. **Credit** → Credit destination account
5. **Release** → Release hold
6. **Notify** → Send notifications to both users

If any step fails → execute compensating transactions in reverse order.

### Consequences

- **Positive**: Handles partial failures gracefully
- **Negative**: Complexity (must reason about failure scenarios)

---

## ADR-007: Soft Deletes, Not Hard Deletes

**Date**: 2026-05-03  
**Status**: ✅ Accepted

### Decision

Financial records are **NEVER hard-deleted**. Instead, mark as deleted with timestamp/reason.

Example:
```sql
UPDATE accounts SET deleted_at = NOW(), deletion_reason = 'user_requested' 
WHERE id = 'account_123';
```

### Rationale

1. **Audit trail**: Must retain records for 7-10 years (regulatory)
2. **Debugging**: Can investigate what happened after deletion
3. **Reversibility**: Can technically restore if needed
4. **Compliance**: GDPR requires retention for investigation

### Consequences

- **Positive**: Full audit trail
- **Negative**: More storage, must filter deleted records in queries

---

## ADR-008: Secrets Management Strategy

**Date**: 2026-05-03  
**Status**: ✅ Accepted

### Decision

**Three-tier secret management**:
1. **Development**: `.env` files (git-ignored)
2. **Staging**: HashiCorp Vault container (docker-compose)
3. **Production**: AWS Secrets Manager or Vault

### Rationale

1. **Development**: Local .env for fast iteration
2. **Staging**: Vault in container for realistic testing
3. **Production**: Managed secrets service (never commit secrets)

**Never commit secrets to version control** - this is non-negotiable.

---

## ADR-009: Flyway for Database Migrations

**Date**: 2026-05-03 (revised 2026-10-02: Liquibase → Flyway, to match the roadmap and service docs)  
**Status**: ✅ Accepted
(Alternative considered: Liquibase)

### Decision

Each service uses Flyway with plain SQL migrations. Migrations are the **only** thing that creates or alters schema — Hibernate runs with `hbm2ddl.auto=validate` and never generates DDL.

Plain SQL (not YAML/XML changelogs) is deliberate: you write the DDL for PostgreSQL and for Oracle by hand and see the dialect differences.

Naming convention:
```
src/main/resources/db/migration/
  ├── V001__initial_schema.sql
  ├── V002__add_account_status_index.sql
  ├── V003__add_idempotency_keys_table.sql
```

The Oracle-backed Ledger Service additionally needs the `org.flywaydb:flyway-database-oracle` module (Flyway 10+ ships database support as separate modules).

### Rationale

1. **Version control**: Migrations are tracked in Git
2. **Reproducibility**: Fresh environment can replay all migrations
3. **Zero-downtime**: Expand-Migrate-Contract pattern for schema changes
4. **Rollback (amended 2026-12-08, Day 10)**: forward-only. Applied migrations are never rolled back; a change is undone with a new migration, and breaking changes use expand/contract. See [`docs/patterns/database-migrations.md`](docs/patterns/database-migrations.md).

---

## ADR-010: Data Access Strategy per Service (Learning-Driven)

**Date**: 2026-10-02  
**Status**: ✅ Accepted

### Context

This is a learning project whose goal is deep fundamentals, not only productivity. If every service uses Spring Data JPA on PostgreSQL, the layers underneath — JDBC, connections, transactions, locking, what Hibernate actually does, and how another RDBMS behaves — stay hidden. Database-per-service (ADR-002) already makes per-service persistence choices safe: no other service can see the difference.

### Decision

| Service | Data access | Database | Why |
|---------|-------------|----------|-----|
| **Ledger** | Raw JDBC first, then **Spring JDBC** (`JdbcTemplate` / `NamedParameterJdbcTemplate`). **No JPA, no Hibernate.** | **Oracle Database 23ai Free** (`LEDGER` schema in `FREEPDB1`) | Append-only, correctness-critical, SQL-shaped. You write every statement, every lock and every transaction boundary yourself. |
| **Account** | **Plain Hibernate** (native `SessionFactory` / `Session` API) wired with Spring's `LocalSessionFactoryBean` + `HibernateTransactionManager`. **No Spring Data.** | PostgreSQL (`accounts_db`) | Entity lifecycle, dirty checking, flush timing, `@Version` optimistic locking, lazy loading, N+1, first-level cache — all visible because no repository abstraction hides them. |
| IAM, Transaction, Payment, Notification, Audit | Spring Data JPA (unchanged) | PostgreSQL | The productive industry default — now understood from the bottom up. |

Rules that still apply to all services:
- Spring Boot stays (no hand-wired Spring Framework apps). The Ledger simply does not include `spring-boot-starter-data-jpa`; the Account Service replaces it with `hibernate-core` + `spring-orm` and configures them by hand.
- Flyway owns the schema everywhere (ADR-009).
- Money is `BigDecimal` in Java, `NUMBER(19,4)` in Oracle and `DECIMAL(19,4)` in PostgreSQL.
- Idempotency, double-entry, optimistic locking and soft delete are mandatory regardless of data-access style.

### Learning progression

1. **Raw JDBC** (Ledger, Day 26): `DataSource` → `Connection` → `PreparedStatement` → `ResultSet`, `setAutoCommit(false)`, `commit()`, `rollback()`, try-with-resources. Write it once by hand, feel the pain.
2. **Spring JDBC** (Ledger, Days 26-35): refactor to `JdbcTemplate`, `RowMapper`, `batchUpdate`, `@Transactional`. Know exactly what Spring removed.
3. **Native Hibernate** (Account, Days 21-25): `Session`, `persist`/`merge`/`find`, HQL, `@Version`, fetch plans, SQL logging always on.
4. **Spring Data JPA** (all other services): the abstraction is no longer magic.

### Alternatives Considered

- **Everything on Spring Data JPA + PostgreSQL** — fastest to build, but the fundamentals stay hidden. Rejected for learning reasons.
- **Plain Spring Framework without Boot** — teaches what auto-configuration does, but costs days of wiring (Tomcat, Kafka, gRPC, Actuator) unrelated to banking. Better done as a small separate lab.
- **Oracle for every service** — heavy (≈2 GB RAM for one container) and loses the PostgreSQL-vs-Oracle comparison.

### Consequences

- **Positive**:
  - Direct experience with JDBC, transaction demarcation, `SELECT ... FOR UPDATE`, and isolation levels on two different engines
  - Oracle is the dominant database in real banks — directly relevant experience
  - Contrasting three data-access styles in one system is strong interview material
- **Negative**:
  - Two database engines to run, back up and monitor locally
  - Oracle 23ai Free limits: 2 CPU threads, 2 GB RAM, 12 GB user data — fine for learning, not for load tests beyond that
  - More code in the Ledger and Account services (no generated repositories)
  - Oracle-specific SQL in Ledger migrations; Testcontainers needs the `oracle-free` module

### Oracle vs PostgreSQL differences you will hit

| Topic | PostgreSQL | Oracle |
|-------|------------|--------|
| Isolation levels | READ COMMITTED, REPEATABLE READ, SERIALIZABLE (SSI) | READ COMMITTED, SERIALIZABLE only (`ORA-08177` on conflict) |
| Error inside a transaction | Whole transaction aborted until rollback | Only the failing statement is rolled back (statement-level atomicity) |
| UUID | native `UUID` | `RAW(16)` (or `VARCHAR2(36)`) |
| Money | `DECIMAL(19,4)` | `NUMBER(19,4)` |
| Auto-generated keys | `gen_random_uuid()`, `IDENTITY` | `SYS_GUID()`, sequences, `IDENTITY` |
| Empty string | `''` ≠ `NULL` | `''` **is** `NULL` |
| Partial index | `WHERE status = 'active'` | Not supported — use function-based index |
| Row-lock wait control | `NOWAIT`, `SKIP LOCKED` | `NOWAIT`, `WAIT n`, `SKIP LOCKED` |
| Query plan | `EXPLAIN ANALYZE` | `EXPLAIN PLAN` + `DBMS_XPLAN.DISPLAY_CURSOR` |
| "Database per service" | one database + user | one schema (= user) inside a pluggable database |

---

## ADR-011: REST API Conventions

**Date**: 2026-12-11  
**Status**: ✅ Accepted

### Context

The external REST rules were spread over several docs that disagreed. `communication-patterns.md` used a `data`/`attributes`/`meta` envelope, money as integer cents (`"amount": 10000`) and a custom `{"error": {"code": …}}` body. Service overviews mixed `/api/v1` and `/v1`, used prefixed IDs (`acc_…`, `txn_…`), returned `202` for transfers and `403` for other users' accounts. Every client would have needed special cases per service, and a misread error on a payment (retry or not?) can mean a double charge.

### Decision

One standard, `docs/api/api-standards.md`, wins over every service doc:

- **Paths**: `https://api.yourbank.com/v1/{resource}`. No `/api` segment; major version in the path. Plural kebab-case nouns, no verbs (except `/v1/auth/**`), at most one level of nesting, the caller's own data scoped by the JWT.
- **JSON**: snake_case fields, lowercase UUID IDs with no prefixes, ISO 8601 UTC instants, no envelope: the body is the resource, a collection is `{ "items": [...] }`.
- **Money**: a decimal string plus an ISO 4217 currency (`{"amount": "100.00", "currency": "USD"}`), with the currency's minor-unit decimals. Never a JSON number, never integer cents in REST.
- **Status codes**: a fixed set (200, 201, 204, 400, 401, 403, 404, 409, 422, 429, 500, 503), with tie-breakers. No `202`: a transfer is `201` with `status: pending`. Another user's resource is `404`, never `403`.
- **Errors**: RFC 7807 / RFC 9457 Problem Details (`application/problem+json`), relative `type` URIs (`/problems/insufficient-funds`) from a fixed catalogue, plus `trace_id` and `errors[]` extensions.
- **Pagination**: cursor only (`limit`, `cursor` → `items`, `next_cursor`, `has_more`), with a fixed unique sort such as `created_at DESC, id DESC`. No offset.
- **Idempotency**: `X-Idempotency-Key` on every POST, PUT, PATCH and DELETE, except `/v1/auth/register` and `/v1/auth/login` (ADR-004 amended).

**Amended 2026-12-12 (Day 12)**: the exceptions now also include `/v1/auth/mfa-verifications`, `/v1/auth/refresh`, `/v1/auth/logout` and `/v1/auth/logout-all` (ADR-012). The list lives in `docs/patterns/idempotency.md`, "Endpoints without an idempotency key".

### Alternatives Considered

- **Keep the envelope** (`data`/`meta`): rejected. Problem Details errors already have their own top-level shape, so an envelope would mean two body rules. Request metadata goes in headers (`X-Request-ID`).
- **Integer minor units for money**: rejected for REST. The client must then know each currency's decimals (JPY 0, BHD 3), and the mistake is silent. gRPC may still use `int64` internally (to be aligned on the gRPC day).
- **Offset pagination**: rejected. It gets slower on deep pages, and rows shift between pages as new transactions arrive, so a statement can show a payment twice.

### Consequences

- **Positive**:
  - Clients integrate once: one error shape, one money format, one paging scheme across every service
  - Retry behaviour follows from the status code and problem `type` alone
  - Spring's `ProblemDetail` and Jackson's `SNAKE_CASE` naming give most of it with configuration, not code
- **Negative**:
  - Service overviews still show the old shapes until each service's day aligns them (list in `docs/api/core-endpoints.md`, "Follow-ups for the service docs")
  - Changing a field, status code or problem `type` after release needs `/v2`
  - No "jump to page N" and no cheap total count on lists

---

## ADR-012: Token-Based Authentication

**Date**: 2026-12-12  
**Status**: ✅ Accepted

### Context

Every request that moves money is authorised by a token, so a token that can be forged, lives too long, can't be revoked after a phone is stolen, or claims a 2FA that never happened leads straight to account takeover. Eight services sit behind one gateway, and checking a server-side session on every call would make IAM a dependency of every request. The old docs disagreed with each other and with the roadmap: PII (`email`, names) and `usr_…` IDs in the token, `roles`/`permissions` arrays, a `2fa_verified` boolean, refresh tokens of 7 days in one place and 30 in another, refresh tokens in a cookie in one place and the JSON body in another.

### Decision

The full design is `docs/security/jwt-design.md`; it wins over every other doc.

- **Signing**: RS256. Only IAM holds the private key (Vault); verifiers use the public key from IAM's JWKS, chosen by the `kid` header. The verifier pins `alg` and requires `typ: at+jwt` (RFC 9068).
- **Claims**: `iss`, `sub` (the `users.id` UUID), `aud`, `client_id`, `iat`, `exp`, `jti`, `sid`, `acr`, `scope` (space-separated, `<resource>:<read|write>`). No PII, no `roles`, no `kyc_level`.
- **Lifetimes**: access token 15 min; refresh token 7 days idle and 30 days absolute; clock skew 60 s.
- **Refresh tokens**: opaque 256-bit random strings, stored as SHA-256 hashes, sent in the JSON body in v1. Rotated on every use, with reuse detection: a used token presented again revokes the whole session (`sid`). Each login is one `auth_sessions` row (holding `acr`, the 30-day expiry and `revoked_at`) that every refresh and every revoke locks with `SELECT … FOR UPDATE`, so a revoke can never miss a token minted at the same moment.
- **Revocation**: logout, logout-all, password change and fraud lock revoke the session row in IAM's DB and deny-list the `sid` in the gateway's Redis (via `banking.user.events`) for 960 s. If Redis is down, money-moving calls (transfers, payments) fail closed and everything else fails open. Logout is authenticated by the refresh token in the body (RFC 7009 style), so it works with an expired access token, and always returns `204`.
- **2FA**: `acr` = `aal1` (password) or `aal2` (password + TOTP). Transfers and payments need `aal2`, else `403 /problems/insufficient-authentication-level`. A 2FA login is `200` + `mfa_token`, then `POST /v1/auth/mfa-verifications`. A refresh keeps the session's `acr`. Binding the first second factor needs proof beyond the password (a code to the contact details verified at onboarding); changing a factor or those contact details needs `aal2`; a new factor has a 24 h cool-down for new beneficiaries.
- **Idempotency**: `/v1/auth/mfa-verifications`, `/v1/auth/refresh`, `/v1/auth/logout` and `/v1/auth/logout-all` take no `X-Idempotency-Key`, like login (ADR-004 and ADR-011 amended; list in `docs/patterns/idempotency.md`): the first two are single-use by design, the logouts naturally idempotent.

**Amended 2026-12-14 (Day 13)**: staff scopes use more actions than `read` and `write`, and break-glass tokens carry one extra claim, `break_glass` (ADR-013).

### Alternatives Considered

- **HS256**: rejected. One shared secret would sit in every verifier's config, and a leak of any one service's config could mint tokens for any user.
- **Server-side sessions (session ID cookie)**: rejected. Every request would need a lookup in a shared session store; a JWT is verified locally with a public key.
- **JWT refresh tokens**: rejected. They are valid by signature alone, so revoking one needs the same lookup that an opaque token gives for free.
- **Short access TTL only, no deny-list**: rejected. A fraud lock would leave up to 16 min of access, including transfers.

### Consequences

- **Positive**:
  - No call to IAM per request; services trust the gateway-verified claims
  - A leaked verifier config can't forge tokens; key rotation touches only IAM
  - A stolen refresh token gives at most one refresh and is detected at the next one
  - A password alone can read data but never move money, because enrolling a second factor needs more than the password
- **Negative**:
  - One Redis lookup per request in the gateway, plus a Kafka consumer to fill the deny-list
  - Two parallel refreshes from one client look like reuse and log the user out: clients must refresh one at a time
  - An `aal2` session stays `aal2` for up to 30 days; per-transaction step-up is advanced work
  - The gateway and IAM overviews still show old shapes until their days align them (list in `jwt-design.md`, "Docs still to align")

---

## ADR-013: Authorization: RBAC with Attribute Rules

**Date**: 2026-12-14  
**Status**: ✅ Accepted

### Context

ADR-012 settles who is calling. It doesn't settle what they may do, and that is where most serious API leaks happen: a logged-in customer changes an ID in the URL and reads someone else's account. The other classic is the insider whose access is far wider than the job needs. The old docs disagreed: the roadmap's `admin` could do everything, `security-overview.md` and the IAM overview listed different roles (`user`, `premium`, `business`), and the same permission was `accounts:read:own` in one place and `accounts:read` in another.

### Decision

The full design is `docs/security/authorization-design.md`; it wins over every other doc. A request must pass **every** layer, and anything not listed is denied.

- **Roles (RBAC)**: `customer`, `support`, `compliance`, `admin`; one role per user. `premium` and `business` are account types, not roles. `admin` manages staff only: no money movement, no customer data in daily work. A staff role takes effect only after `compliance` approves it, and IAM issues staff permissions only at `aal2`.
- **Permissions**: `resource:action`. IAM turns the role into the token's `scope` at login and at every refresh. Services check scopes, never role names. Own data and any customer's data are different permissions (`accounts:read`, `accounts:read-any`).
- **Object-level rule**: a customer reaches an account only through a live `account_holders` row for the token's `sub`, checked inside the query. No row is `404`. `accounts.user_id` is never used for authorization.
- **Attribute rules (ABAC)**: a few named rules, in the service that owns the action. More than 10,000 USD, or a weekend in New York → `201` with `pending_review`, until `compliance` approves. On approval the user, account and holder are checked again. An international payment needs KYC `standard` or higher, else `403`.
- **Break-glass**: an `admin` may read **one** customer's data for at most 60 minutes, after `compliance` approves. The grant and its audit event are saved in one transaction: no audit entry, no access.
- **Closing a user**: blocked while they are `primary` on an open account or have an unfinished transfer or payment. Nothing is hard-deleted (ADR-007).

This amends ADR-012: a `scope` action can be more than `read` or `write` for staff, and break-glass tokens carry one extra claim, `break_glass`.

### Alternatives Considered

- **RBAC only**: rejected. A role can't say "only your own account" or "only up to 10,000". Trying to leads to a role for every limit and product (`premium`, `business_large`, …), and the ownership check is still missing.
- **ABAC only**: rejected. With every decision in rules, nobody can answer an auditor's simple question, "what can support do?", without evaluating all of them. A role matrix answers it in one column.
- **A central call to IAM (`CheckPermission`) on every request**: rejected. IAM would be a dependency of every request: slower, and when IAM is down the whole bank is down. IAM also doesn't know who holds an account or what a transfer is worth, so the service must check that itself anyway. It would have one real advantage: a removed permission stops at once.
- **A policy engine (OPA, Cedar)**: deferred, not rejected. Three rules don't justify another system to run. Compare again in the advanced pass, when there are more rules or they change often.

### Consequences

- **Positive**:
  - No call to IAM to check a permission; renaming or splitting a role changes only IAM's data
  - "What can support do?" is one column of a table
  - Nobody can both start and approve a transfer, and one phished staff user can't empty accounts
  - A forgotten rule closes an endpoint instead of opening it
- **Negative**:
  - **Scopes are fixed when the token is issued.** A removed permission keeps working until the token expires (≤ 16 min), unless the sessions are revoked (≤ 5 s). Changing a staff role therefore always revokes them
  - Rules live in several services, so each must enforce and test its own. A service that forgets the ownership check leaks data, and the gateway can't catch it
  - Transaction and Payment need the Account Service for every ownership check; when it is down they answer `503`
  - Every weekend and large transfer needs a person, so compliance must be staffed for it
  - Adding or changing a staff member always takes two people, also when it's urgent. Two dishonest people together can still misuse it; only notifications and reviews would catch that
  - The IAM, Account and gateway overviews still show old shapes until their days align them (list in `authorization-design.md`, "Docs still to align")

---

Additional ADRs will be added as we progress through the 120-day roadmap.

