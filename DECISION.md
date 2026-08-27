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

**Each service owns its own PostgreSQL database**. No service shares a database with another service.

Database mapping:
- IAM Service → `iam_db`
- Account Service → `accounts_db`
- Ledger Service → `ledger_db`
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

## ADR-009: Liquibase for Database Migrations

**Date**: 2026-05-03  
**Status**: ✅ Accepted
(Alternative: Flyway - either is acceptable)

### Decision

Each service uses Liquibase (or Flyway) for database schema migrations.

Naming convention:
```
db/changelog/
  ├── 001_initial_schema.yml
  ├── 002_add_accounts_table.yml
  ├── 003_add_idempotency_keys_table.yml
```

### Rationale

1. **Version control**: Migrations are tracked in Git
2. **Reproducibility**: Fresh environment can replay all migrations
3. **Zero-downtime**: Expand-Migrate-Contract pattern for schema changes
4. **Rollback**: Can rollback previous migrations if needed

---

Additional ADRs will be added as we progress through the 120-day roadmap.

