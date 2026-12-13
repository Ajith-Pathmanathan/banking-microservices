# System Architecture Overview

## Introduction

This document describes the high-level architecture of our production-grade banking microservices system. The architecture follows modern fintech best practices used by companies like Monzo, Revolut, N26, and Cash App.

---

## Architecture Principles

### 1. Domain-Driven Design (DDD)
Each microservice owns a specific business domain and its data. Services are organized around business capabilities, not technical layers.

### 2. Database Per Service
Each service has its own dedicated database. Services never share databases directly. This ensures:
- Independent deployments
- Technology flexibility
- Fault isolation
- Clear ownership

### 3. Event-Driven Architecture
Services communicate asynchronously through events when possible. This provides:
- Loose coupling
- Better scalability
- Resilience to failures
- Audit trail built-in

### 4. API-First Design
All service interfaces are designed and documented before implementation.

---

## Service Catalog

### Core Services

| Service | Domain | Port | Database | Data access | Description |
|---------|--------|------|----------|-------------|-------------|
| **API Gateway** | Routing | 8000 | Redis | — | Entry point, authentication, rate limiting |
| **IAM Service** | Identity | 8001 | PostgreSQL | Spring Data JPA | User management, authentication, authorization |
| **Account Service** | Accounts | 8002 | PostgreSQL | Native Hibernate (no Spring Data) | Bank account lifecycle management |
| **Ledger Service** | Money | 8003 | **Oracle 23ai Free** | Spring JDBC (no ORM) | Double-entry bookkeeping, balances |
| **Transaction Service** | Transactions | 8004 | PostgreSQL | Spring Data JPA | Money movement orchestration |
| **Payment Service** | Payments | 8005 | PostgreSQL | Spring Data JPA | External payment processing |
| **Notification Service** | Communications | 8006 | Redis + PostgreSQL | Spring Data JPA | Push, email, SMS notifications |
| **Audit Service** | Compliance | 8007 | PostgreSQL + TimescaleDB | Spring Data JPA | Audit logs, compliance reporting |

Data access styles differ on purpose — see ADR-010 in `DECISION.md`.

### Infrastructure Services

| Service | Purpose | Port |
|---------|---------|------|
| **PostgreSQL** | Primary database | 5432 |
| **Oracle Database 23ai Free** | Ledger Service database (`FREEPDB1`) | 1521 |
| **Redis** | Caching, sessions | 6379 |
| **Kafka** | Event streaming | 9092 |
| **Zookeeper** | Kafka coordination | 2181 |
| **Prometheus** | Metrics collection | 9090 |
| **Grafana** | Dashboards | 3000 |
| **Jaeger** | Distributed tracing | 16686 |
| **Elasticsearch** | Log storage | 9200 |
| **Kibana** | Log visualization | 5601 |

---

## Detailed Architecture Diagram

```
                                    ┌─────────────────────┐
                                    │   Load Balancer     │
                                    │  (AWS ALB / Nginx)  │
                                    └──────────┬──────────┘
                                               │
                                               ▼
┌──────────────────────────────────────────────────────────────────────────────────┐
│                                  API GATEWAY                                      │
│  ┌─────────────────────────────────────────────────────────────────────────────┐ │
│  │                              Kong / Custom Go                                │ │
│  │                                                                              │ │
│  │  ┌──────────────┐  ┌──────────────┐  ┌──────────────┐  ┌──────────────┐    │ │
│  │  │    Rate      │  │   JWT/API    │  │   Request    │  │   Circuit    │    │ │
│  │  │   Limiting   │  │   Validation │  │   Routing    │  │   Breaker    │    │ │
│  │  └──────────────┘  └──────────────┘  └──────────────┘  └──────────────┘    │ │
│  └─────────────────────────────────────────────────────────────────────────────┘ │
│                                         │                                         │
│                               ┌─────────┴─────────┐                              │
│                               │       Redis       │                              │
│                               │  (Rate Limiting)  │                              │
│                               └───────────────────┘                              │
└──────────────────────────────────────────────────────────────────────────────────┘
                                          │
        ┌─────────────────────────────────┼─────────────────────────────────┐
        │                                 │                                 │
        ▼                                 ▼                                 ▼
┌───────────────────┐         ┌───────────────────┐         ┌───────────────────┐
│    IAM SERVICE    │         │  ACCOUNT SERVICE  │         │  LEDGER SERVICE   │
│                   │         │                   │         │                   │
│ • User Registration│        │ • Account Creation│         │ • Balance Mgmt    │
│ • Authentication  │         │ • Account Status  │         │ • Journal Entries │
│ • Token Management│         │ • KYC Management  │         │ • Double-Entry    │
│ • Password Reset  │         │ • Account Types   │         │ • Reconciliation  │
│                   │         │                   │         │                   │
│ ┌───────────────┐ │         │ ┌───────────────┐ │         │ ┌───────────────┐ │
│ │  PostgreSQL   │ │         │ │  PostgreSQL   │ │         │ │    Oracle     │ │
│ │   iam_db      │ │         │ │  accounts_db  │ │         │ │ LEDGER schema │ │
│ └───────────────┘ │         │ └───────────────┘ │         │ └───────────────┘ │
└─────────┬─────────┘         └─────────┬─────────┘         └─────────┬─────────┘
          │                             │                             │
          └─────────────────────────────┼─────────────────────────────┘
                                        │
                                        ▼
┌──────────────────────────────────────────────────────────────────────────────────┐
│                              TRANSACTION SERVICE                                  │
│                                                                                   │
│  • Transfer Orchestration    • Idempotency Management    • Saga Coordination    │
│  • Balance Validation        • Transaction Status        • Rollback Handling    │
│                                                                                   │
│  ┌───────────────────────────────────────────────────────────────────────────┐  │
│  │                            PostgreSQL (transactions_db)                    │  │
│  └───────────────────────────────────────────────────────────────────────────┘  │
└──────────────────────────────────────────────────────────────────────────────────┘
          │                             │                             │
          ▼                             ▼                             ▼
┌───────────────────┐         ┌───────────────────┐         ┌───────────────────┐
│  PAYMENT SERVICE  │         │ NOTIFICATION SVC  │         │   AUDIT SERVICE   │
│                   │         │                   │         │                   │
│ • External Pymnts │         │ • Push Notifs     │         │ • Event Logging   │
│ • Bank Transfers  │         │ • Email           │         │ • Compliance      │
│ • Card Processing │         │ • SMS             │         │ • Reporting       │
│ • Payment Rails   │         │ • Preferences     │         │ • Analytics       │
│                   │         │                   │         │                   │
│ ┌───────────────┐ │         │ ┌───────────────┐ │         │ ┌───────────────┐ │
│ │  PostgreSQL   │ │         │ │Redis + Postgres│ │        │ │  TimescaleDB  │ │
│ │  payments_db  │ │         │ │notifications_db│ │        │ │   audit_db    │ │
│ └───────────────┘ │         │ └───────────────┘ │         │ └───────────────┘ │
└───────────────────┘         └───────────────────┘         └───────────────────┘
          │                             │                             │
          └─────────────────────────────┼─────────────────────────────┘
                                        │
                                        ▼
┌──────────────────────────────────────────────────────────────────────────────────┐
│                                 APACHE KAFKA                                      │
│                                                                                   │
│  Topics:                                                                          │
│  ┌─────────────┐ ┌─────────────┐ ┌─────────────┐ ┌─────────────┐ ┌─────────────┐│
│  │user.created │ │account.     │ │transaction. │ │payment.     │ │notification.││
│  │user.updated │ │  created    │ │  initiated  │ │  initiated  │ │  requested  ││
│  │user.closed  │ │account.     │ │transaction. │ │payment.     │ │notification.││
│  │             │ │  updated    │ │  completed  │ │  completed  │ │  sent       ││
│  │             │ │account.     │ │transaction. │ │payment.     │ │             ││
│  │             │ │  closed     │ │  failed     │ │  failed     │ │             ││
│  └─────────────┘ └─────────────┘ └─────────────┘ └─────────────┘ └─────────────┘│
│                                                                                   │
│  ┌─────────────────────────────────────────────────────────────────────────────┐│
│  │                         Dead Letter Queue (DLQ)                              ││
│  │   • dlq.user.events  • dlq.transaction.events  • dlq.payment.events         ││
│  └─────────────────────────────────────────────────────────────────────────────┘│
└──────────────────────────────────────────────────────────────────────────────────┘
                                        │
                                        ▼
┌──────────────────────────────────────────────────────────────────────────────────┐
│                              OBSERVABILITY STACK                                  │
│                                                                                   │
│  ┌─────────────────┐  ┌─────────────────┐  ┌─────────────────┐                  │
│  │   Prometheus    │  │     Jaeger      │  │   ELK Stack     │                  │
│  │                 │  │                 │  │                 │                  │
│  │ • Metrics       │  │ • Distributed   │  │ • Elasticsearch │                  │
│  │ • Alerting      │  │   Tracing       │  │ • Logstash      │                  │
│  │                 │  │ • Latency       │  │ • Kibana        │                  │
│  └────────┬────────┘  └────────┬────────┘  └────────┬────────┘                  │
│           │                    │                    │                            │
│           └────────────────────┼────────────────────┘                            │
│                                │                                                  │
│                                ▼                                                  │
│                    ┌─────────────────────┐                                       │
│                    │      Grafana        │                                       │
│                    │   Unified Dashboard │                                       │
│                    └─────────────────────┘                                       │
└──────────────────────────────────────────────────────────────────────────────────┘
```

---

## Service Communication Patterns

### Synchronous (Request-Response)

Used for operations that require immediate response:

```
Client → API Gateway → Service → Response
```

**Examples:**
- User login (IAM)
- Balance inquiry (Ledger)
- Account status check (Account)

**Protocol:** REST (external), gRPC (internal)

### Asynchronous (Event-Driven)

Used for operations that can be processed later:

```
Service A → Kafka Topic → Service B (Consumer)
```

**Examples:**
- Send notification after transfer
- Update audit log
- Trigger fraud detection

**Protocol:** Kafka with Protobuf messages

---

## Data Flow Examples

### 1. User Registration Flow

```
1. Client → API Gateway → IAM Service
2. IAM Service validates input
3. IAM Service creates user in PostgreSQL
4. IAM Service publishes "user.created" to Kafka
5. Account Service consumes event
6. Account Service auto-creates default account
7. Notification Service consumes event
8. Notification Service sends welcome email
9. Audit Service logs the registration
```

### 2. Money Transfer Flow

```
1. Client → API Gateway → Transaction Service
2. Transaction Service generates idempotency key
3. Transaction Service calls Ledger Service (gRPC)
4. Ledger Service checks sender balance
5. Transaction Service initiates Saga
6. Ledger Service debits sender (within transaction)
7. Ledger Service credits receiver (within transaction)
8. Transaction Service publishes "transaction.completed"
9. Notification Service sends notifications
10. Audit Service logs the transfer
```

---

## Scalability Considerations

### Horizontal Scaling

| Service | Scaling Strategy | Min Instances | Max Instances |
|---------|-----------------|---------------|---------------|
| API Gateway | Auto-scale on CPU/RPS | 3 | 20 |
| IAM Service | Auto-scale on CPU | 2 | 10 |
| Account Service | Auto-scale on CPU | 2 | 10 |
| Ledger Service | Auto-scale on CPU (careful) | 3 | 15 |
| Transaction Service | Auto-scale on queue depth | 3 | 20 |
| Payment Service | Auto-scale on queue depth | 2 | 10 |
| Notification Service | Auto-scale on queue depth | 2 | 20 |
| Audit Service | Auto-scale on queue depth | 2 | 10 |

### Database Scaling

| Database | Strategy |
|----------|----------|
| PostgreSQL | Read replicas, connection pooling (PgBouncer) |
| Oracle (Ledger) | Active Data Guard standby for reads, RAC for scale-out (enterprise editions — design only here), interval partitioning |
| Redis | Redis Cluster, Redis Sentinel |
| Kafka | Partitioning, multiple brokers |

---

## Failure Modes and Resilience

### Circuit Breaker Pattern

Every service-to-service call is wrapped in a Resilience4j circuit breaker:

```yaml
# application.yml
resilience4j:
  circuitbreaker:
    instances:
      ledgerService:
        failureRateThreshold: 50          # % of calls failing to trip OPEN
        minimumNumberOfCalls: 5
        permittedNumberOfCallsInHalfOpenState: 2
        waitDurationInOpenState: 30s
        slidingWindowType: COUNT_BASED
        slidingWindowSize: 10
```

States: `CLOSED` → `OPEN` → `HALF_OPEN` → `CLOSED`

### Retry Strategy

```yaml
resilience4j:
  retry:
    instances:
      ledgerService:
        maxAttempts: 3
        waitDuration: 100ms
        enableExponentialBackoff: true
        exponentialBackoffMultiplier: 2
        exponentialMaxWaitDuration: 10s
        retryExceptions:
          - java.io.IOException
          - org.springframework.web.client.ResourceAccessException
        ignoreExceptions:
          - com.yourbank.common.InsufficientFundsException
```

**Only retry what is safe to retry.** A read is always safe. A mutation is safe only when
it carries an idempotency key — otherwise a retry is a second transfer.

### Dead Letter Queue

Failed messages go to DLQ for:
- Manual inspection
- Automated retry after fix
- Alert generation

---

## Security Zones

```
┌─────────────────────────────────────────────────────────────────────────┐
│                          PUBLIC ZONE (DMZ)                              │
│                                                                         │
│  ┌───────────────┐                                                     │
│  │ Load Balancer │ ←── TLS 1.3 Only                                    │
│  └───────┬───────┘                                                     │
└──────────┼──────────────────────────────────────────────────────────────┘
           │
           │ TLS
           ▼
┌─────────────────────────────────────────────────────────────────────────┐
│                        APPLICATION ZONE                                 │
│                                                                         │
│  ┌───────────────┐     mTLS      ┌───────────────────────────────────┐ │
│  │  API Gateway  │ ◄────────────► │         Microservices            │ │
│  └───────────────┘               │  (IAM, Account, Ledger, etc.)     │ │
│                                  └───────────────────────────────────┘ │
└─────────────────────────────────────────────────────────────────────────┘
           │
           │ mTLS
           ▼
┌─────────────────────────────────────────────────────────────────────────┐
│                          DATA ZONE                                      │
│                                                                         │
│  ┌───────────────┐  ┌───────────────┐  ┌───────────────┐              │
│  │  PostgreSQL   │  │     Redis     │  │     Kafka     │              │
│  │  (Encrypted)  │  │  (Encrypted)  │  │  (Encrypted)  │              │
│  └───────────────┘  └───────────────┘  └───────────────┘              │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## Next Steps

1. Review [Communication Patterns](./communication-patterns.md)
2. Understand [Event-Driven Architecture](./event-driven-architecture.md)
3. Explore individual [Service Documentation](../services/)

