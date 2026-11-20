# 🏦 Banking Microservices - Progress Tracker

> **History only.** From roadmap Day 6, progress is tracked in Jira. The current state is in
> `learning/jira-backup/BOARD.md`; this file is no longer updated.

**Start Date**: ****\_\_\_****  
**Expected Completion**: ****\_\_\_**** (120 days from start)  
**Daily Commitment**: 2 hours

---

## Progress Overview

| Phase                          | Days   | Status         | Completion |
| ------------------------------ | ------ | -------------- | ---------- |
| Phase 1: Foundation            | 1-15   | 🟡 In Progress | 5/15       |
| Phase 2: Core Services         | 16-45  | ⚪ Not Started | 0/30       |
| Phase 3: External Integrations | 46-65  | ⚪ Not Started | 0/20       |
| Phase 4: Advanced Features     | 66-90  | ⚪ Not Started | 0/25       |
| Phase 5: Production Readiness  | 91-120 | ⚪ Not Started | 0/30       |

**Overall Progress**: 4/120 days (3.3%)

---

## Phase 1: Foundation & Infrastructure (Days 1-15)

- [x] **Day 1**: Project Structure & Development Environment
- [x] **Day 2**: Infrastructure as Code - Database Setup
- [x] **Day 3**: Infrastructure - Message Queue Setup
- [x] **Day 4**: Observability Stack - Monitoring Setup
- [x] **Day 5**: Security Foundation - Secrets Management
- [ ] **Day 6**: Protocol Buffers - Service Contracts
- [ ] **Day 7**: Data Modeling - Account Service Schema
- [ ] **Day 8**: Data Modeling - Ledger Schema (Double-Entry)
- [ ] **Day 9**: Idempotency Pattern - Theory & Design
- [ ] **Day 10**: Database Migrations Strategy
- [ ] **Day 11**: API Design - RESTful Standards
- [ ] **Day 12**: Authentication Design - JWT Strategy
- [ ] **Day 13**: Authorization Design - RBAC vs ABAC
- [ ] **Day 14**: Rate Limiting & DDoS Protection
- [ ] **Day 15**: Audit Logging Design

**Key Deliverables:**

- [ ] Docker Compose with all infrastructure (PostgreSQL + Oracle for the Ledger)
- [ ] Database schemas for all 8 services
- [ ] API standards document
- [ ] Security architecture document
- [ ] Proto file definitions

---

## Phase 2: Core Services (Days 16-45)

### IAM Service (Days 16-20)

- [ ] **Day 16**: User Registration
- [ ] **Day 17**: Email Verification
- [ ] **Day 18**: Login & JWT Generation
- [ ] **Day 19**: Refresh Token Flow
- [ ] **Day 20**: Password Reset Flow

### Account Service (Days 21-25)

- [ ] **Day 21**: Account Creation with FSM
- [ ] **Day 22**: Account Operations
- [ ] **Day 23**: Account Closure
- [ ] **Day 24**: Joint Accounts
- [ ] **Day 25**: Account Freeze/Unfreeze

### Ledger Service (Days 26-35)

- [ ] **Day 26**: Ledger Account Creation
- [ ] **Day 27**: Balance Inquiry
- [ ] **Day 28**: Posting Transactions (Credits)
- [ ] **Day 29**: Posting Transactions (Debits)
- [ ] **Day 30**: Holds (Pending Transactions)
- [ ] **Day 31**: Reversal & Adjustments
- [ ] **Day 32**: Interest Calculation
- [ ] **Day 33**: Balance Reconciliation
- [ ] **Day 34**: Statement Generation
- [ ] **Day 35**: Ledger Performance Testing

### Transaction Service (Days 36-45)

- [ ] **Day 36**: Transaction Service Setup
- [ ] **Day 37**: Internal Transfer - Validation Step
- [ ] **Day 38**: Transfer Saga - Hold Step
- [ ] **Day 39**: Transfer Saga - Debit/Credit Steps
- [ ] **Day 40**: Transaction Notifications
- [ ] **Day 41**: Transaction History & Search
- [ ] **Day 42**: Transaction Limits & Velocity Checks
- [ ] **Day 43**: Scheduled Transfers
- [ ] **Day 44**: Transaction Disputes
- [ ] **Day 45**: Transaction Analytics

**Key Deliverables:**

- [ ] IAM service with authentication working
- [ ] Account service with full CRUD
- [ ] Ledger service with double-entry bookkeeping
- [ ] Transaction service with saga pattern
- [ ] End-to-end transfer flow working

---

## Phase 3: External Integrations (Days 46-65)

### Payment Service (Days 46-55)

- [ ] **Day 46**: Payment Service Architecture
- [ ] **Day 47**: ACH Integration (Theory)
- [ ] **Day 48**: Payment Provider Abstraction & Plaid Integration
- [ ] **Day 49**: Webhook Ingestion — Signature, Replay, Ordering
- [ ] **Day 50**: Card Payments — Authorization vs Capture
- [ ] **Day 51**: Reconciliation Engine
- [ ] **Day 52**: Payment Saga — Outbound Transfer End to End
- [ ] **Day 53**: Fraud & Velocity Controls
- [ ] **Day 54**: Payment Service Testing & Failure Injection
- [ ] **Day 55**: Payment Service Hardening & Review

### Notification & Audit (Days 56-65)

- [ ] **Day 56**: Notification Service — Architecture & Channel Abstraction
- [ ] **Day 57**: Template Engine & Localization
- [ ] **Day 58**: Delivery, Retry & Dead Letter Handling
- [ ] **Day 59**: User Preferences & Regulatory Overrides
- [ ] **Day 60**: Notification Service — Testing & Review
- [ ] **Day 61**: Audit Service — Immutable Event Store
- [ ] **Day 62**: Tamper Evidence — Hash Chaining
- [ ] **Day 63**: Compliance Reporting & Retention
- [ ] **Day 64**: Correlation — Tying Audit to Traces and Events
- [ ] **Day 65**: Audit Service — Testing & Phase 3 Review

**Key Deliverables:**

- [ ] Payment rail abstraction with at least one real provider integration
- [ ] Webhook ingestion that is signature-verified and replay-safe
- [ ] Daily reconciliation producing zero unexplained breaks
- [ ] Notification service consuming events idempotently
- [ ] Tamper-evident audit log with a verifiable hash chain

---

## Phase 4: Advanced Features (Days 66-90)

### Security Hardening (Days 66-75)

- [ ] **Day 66**: Threat Modeling with STRIDE
- [ ] **Day 67**: Encryption at Rest — Field Level and Key Management
- [ ] **Day 68**: Key Rotation & Secret Lifecycle
- [ ] **Day 69**: mTLS and Zero-Trust Service Communication
- [ ] **Day 70**: Input Validation & Injection Defense
- [ ] **Day 71**: Authorization Deep Dive — Object-Level Access
- [ ] **Day 72**: Rate Limiting, Abuse & Account Takeover Defense
- [ ] **Day 73**: MFA and Step-Up Authentication
- [ ] **Day 74**: Dependency & Supply Chain Security
- [ ] **Day 75**: Penetration Testing Your Own System

### Performance & Scaling (Days 76-85)

- [ ] **Day 76**: Baseline — Load Testing and SLO Verification
- [ ] **Day 77**: Database Performance — Indexing and Query Plans
- [ ] **Day 78**: Connection Pooling and Resource Limits
- [ ] **Day 79**: Caching Strategy
- [ ] **Day 80**: Read Replicas and CQRS
- [ ] **Day 81**: Partitioning and Data Lifecycle
- [ ] **Day 82**: Sharding Strategy (Design)
- [ ] **Day 83**: JVM and Application Tuning
- [ ] **Day 84**: Async Processing and Backpressure
- [ ] **Day 85**: Performance Review and Regression Guard

### Monitoring & Alerting (Days 86-90)

- [ ] **Day 86**: Business Metrics and RED/USE Instrumentation
- [ ] **Day 87**: SLO-Based Alerting and Error Budgets
- [ ] **Day 88**: Dashboards That Answer Questions
- [ ] **Day 89**: Structured Logging and Log Hygiene
- [ ] **Day 90**: Runbooks and On-Call Readiness

**Key Deliverables:**

- [ ] Threat model with all HIGH findings remediated
- [ ] Measured SLO compliance under load test
- [ ] Business metrics dashboard including `ledger_imbalance_amount`
- [ ] Burn-rate alerts wired to runbooks

---

## Phase 5: Production Readiness (Days 91-120)

### Kubernetes Deployment (Days 91-100)

- [ ] **Day 91**: Container Hardening and Image Build
- [ ] **Day 92**: Kubernetes Fundamentals — Deployments and Services
- [ ] **Day 93**: Configuration and Secrets in Kubernetes
- [ ] **Day 94**: Stateful Infrastructure on Kubernetes
- [ ] **Day 95**: Ingress, TLS, and the Gateway
- [ ] **Day 96**: Autoscaling and Capacity
- [ ] **Day 97**: CI Pipeline
- [ ] **Day 98**: CD Pipeline and Progressive Delivery
- [ ] **Day 99**: Multi-Environment and Promotion
- [ ] **Day 100**: Kubernetes Review and Chaos Warm-up

### Disaster Recovery (Days 101-110)

- [ ] **Day 101**: RTO, RPO, and the DR Plan
- [ ] **Day 102**: Backup Strategy
- [ ] **Day 103**: Restore Drills and Point-in-Time Recovery
- [ ] **Day 104**: Kafka Durability and Event Replay
- [ ] **Day 105**: Multi-AZ and Regional Failover
- [ ] **Day 106**: Graceful Degradation
- [ ] **Day 107**: Chaos Engineering
- [ ] **Day 108**: Incident Response Simulation
- [ ] **Day 109**: Business Continuity and Data Integrity Recovery
- [ ] **Day 110**: DR Review and Sign-off

### Documentation & Handoff (Days 111-120)

- [ ] **Day 111**: API Documentation
- [ ] **Day 112**: Architecture Documentation
- [ ] **Day 113**: Architecture Decision Records
- [ ] **Day 114**: Operational Runbooks — Completion
- [ ] **Day 115**: Developer Onboarding Documentation
- [ ] **Day 116**: Compliance and Security Documentation
- [ ] **Day 117**: Performance and Capacity Documentation
- [ ] **Day 118**: The Portfolio README
- [ ] **Day 119**: Demo, Walkthrough, and Interview Preparation
- [ ] **Day 120**: Final Review and What Comes Next

**Key Deliverables:**

- [ ] Full stack running on Kubernetes with CI/CD
- [ ] A restore drill completed with measured RTO/RPO
- [ ] Chaos experiments run with hypothesis violations fixed
- [ ] README, ADRs, runbooks, and a recorded demo
- [ ] `RETROSPECTIVE.md` and a `v1.0.0` tag

---

## Daily Log Template

### Day 1: Project Structure & Development Environment

**Date**: 2026-05-03  
**Time Spent**: 2 hours  
**Status**: ✅ Completed

**What I Built:**

- ✅ Verified all prerequisites installed (Java 21, Maven 3.8.7, Docker 29.4.2, Git, PostgreSQL Client)
- ✅ Created `.gitignore` with Java/Maven/Docker/Spring Boot patterns
- ✅ Populated `DECISION.md` with 9 Architecture Decision Records (ADRs)
- ✅ Created `/shared` directory structure for proto and libraries
- ✅ Created `/infrastructure` directory for Docker, Kubernetes, scripts
- ✅ Created `DEVELOPMENT.md` with comprehensive setup guide
- ✅ Created `check-prerequisites.sh` script for environment verification

**Key Learnings:**

- Standardized on Java 21 + Spring Boot 3.2+ for all services (single-language strategy for consistency)
- Database-per-service pattern prevents tight coupling and enables independent scaling
- Idempotency pattern is critical to prevent double-charging in banking systems
- Double-entry bookkeeping: every transaction creates balanced debit/credit entries
- ADRs document "not just WHAT we built, but WHY" - crucial for onboarding future developers

**Challenges Faced:**

- None! Prerequisites were already installed, and directory structure was pre-created

**Tomorrow's Focus:**

- **Day 2**: Database setup with docker-compose.yml
  - Create PostgreSQL container with 8 databases
  - Set up 8 separate database users with proper permissions
  - Write init-databases.sql script
  - Add health checks to containers

---

### Day 2: Infrastructure as Code - Database Setup

**Date**: 2026-10-29  
**Status**: ✅ Completed

**What I Built:**

- ✅ `compose.yml` with PostgreSQL 15 (`bank_db_pg`) and Oracle XE 21c (`oracle-ledger`), both with health checks
- ✅ Postgres init script: 7 databases (`accounts_db`, `api_gateway_db`, `audit_db`, `iam_db`, `notifications_db`, `payments_db`, `transactions_db`), each with its own `<service>_user`
- ✅ Isolation: `REVOKE CONNECT ... FROM PUBLIC` + per-user `GRANT CONNECT`; cross-database login is refused
- ✅ Oracle init script: `ledger` user in `XEPDB1` with limited grants; `system.help` not readable

**Key Learnings:**

- Postgres grants `CONNECT` to `PUBLIC` by default, so `GRANT` alone does not isolate databases
- The Oracle XE image ships a pre-built DB, so `/opt/oracle/scripts/setup` is skipped; use `scripts/startup` with an idempotent script
- `ALTER ROLE ... RENAME` clears the password in Postgres

**Challenges Faced:**

- `ledger_user` had no `CREATE SESSION` (init script never ran) -> fixed via startup mount
- Naming mismatches between docs and setup -> standardized on plural `_db` names and `<service>s_user`

**Tomorrow's Focus:**

- **Day 3**: Message queue setup (Kafka + Zookeeper + Kafka UI, topics)

---

### Day X: [Title]

**Date**: ****\_\_\_****  
**Time Spent**: 2 hours  
**Status**: ✅ Completed / ⏳ In Progress / ❌ Blocked

**What I Built:**

-

## **Key Learnings:**

## **Challenges Faced:**

## **Questions/Blockers:**

## **Tomorrow's Focus:**

---

## Weekly Review Template

### Week X (Days **_ - _**)

**Completed:**

-

## **Challenges:**

## **Key Insights:**

## **Adjustments Needed:**

## **Next Week Goals:**

---

## Architectural Decisions Log

Track major decisions here:

| Date | Decision | Reasoning | Trade-offs |
| ---- | -------- | --------- | ---------- |
|      |          |           |            |

---

## Blockers & Help Needed

| Date | Blocker | Tried | Status |
| ---- | ------- | ----- | ------ |
|      |         |       |        |

---

## Resources Consumed

Track articles, videos, docs you found helpful:

| Date | Resource | Topic | Rating     |
| ---- | -------- | ----- | ---------- |
|      |          |       | ⭐⭐⭐⭐⭐ |

---

## Code Statistics

Update monthly:

| Month   | Lines of Code | Tests Written | Services Running | Coverage |
| ------- | ------------- | ------------- | ---------------- | -------- |
| Month 1 |               |               |                  |          |
| Month 2 |               |               |                  |          |
| Month 3 |               |               |                  |          |
| Month 4 |               |               |                  |          |

---

## Skills Acquired

Mark when you feel confident:

**Backend Development:**

- [ ] Microservices architecture
- [ ] RESTful API design
- [ ] gRPC communication
- [ ] Database schema design
- [ ] SQL optimization
- [ ] Event-driven architecture

**DevOps:**

- [ ] Docker containerization
- [ ] Docker Compose orchestration
- [ ] Kubernetes deployment
- [ ] CI/CD pipelines
- [ ] Infrastructure as Code

**Security:**

- [ ] JWT authentication
- [ ] Password hashing
- [ ] Encryption at rest/transit
- [ ] Secrets management
- [ ] OWASP best practices

**Financial Systems:**

- [ ] Double-entry bookkeeping
- [ ] Idempotency pattern
- [ ] Saga pattern
- [ ] Transaction reconciliation
- [ ] Audit logging

**Observability:**

- [ ] Prometheus metrics
- [ ] Grafana dashboards
- [ ] Distributed tracing
- [ ] Log aggregation
- [ ] Alerting

---

## Portfolio Artifacts

Track what you can showcase:

- [ ] Architecture diagram (high-level)
- [ ] Database schema diagram
- [ ] API documentation (Swagger/OpenAPI)
- [ ] Sequence diagrams (for key flows)
- [ ] Demo video (end-to-end transfer)
- [ ] Blog posts written
- [ ] GitHub repository (well-documented)
- [ ] Performance benchmarks
- [ ] Security audit checklist

---

## Interview Prep

Questions you can now confidently answer:

- [ ] "Design a payment system"
- [ ] "How do you ensure data consistency across microservices?"
- [ ] "Explain the saga pattern"
- [ ] "How do you prevent double-charging?"
- [ ] "How do you scale a ledger system?"
- [ ] "Design an authentication system"
- [ ] "How do you handle database migrations?"
- [ ] "Explain CAP theorem with examples"

---

## Celebration Milestones 🎉

- [ ] **Day 15**: Foundation complete! Infrastructure running locally
- [ ] **Day 30**: First service (IAM) fully functional
- [ ] **Day 45**: Money transfer working end-to-end
- [ ] **Day 60**: External payments integrated
- [ ] **Day 75**: Security audit passed
- [ ] **Day 90**: Performance targets met
- [ ] **Day 105**: Deployed to Kubernetes
- [ ] **Day 120**: SYSTEM COMPLETE! 🚀

---

## Notes & Reflections

Use this space for free-form notes, ideas, or reflections:
