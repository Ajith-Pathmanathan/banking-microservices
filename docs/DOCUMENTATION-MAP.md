# 📚 Documentation Path Map

## Complete Navigation Guide for Banking Microservices

This document provides a structured navigation map for all documentation in the banking microservices project.

---

## 🗂️ Directory Structure

```
banking-microservices/
│
├── 📄 README.md                                    # Project overview & quick start
│
├── 📁 docs/
│   │
│   ├── 📁 architecture/                            # System design & patterns
│   │   ├── 📄 system-overview.md                   # High-level architecture
│   │   ├── 📄 communication-patterns.md            # Service communication
│   │   └── 📄 event-driven-architecture.md         # Kafka & event patterns
│   │
│   ├── 📁 services/                                # Individual service docs
│   │   │
│   │   ├── 📁 api-gateway/
│   │   │   └── 📄 overview.md                      # Gateway routing, rate limiting
│   │   │
│   │   ├── 📁 iam/
│   │   │   └── 📄 overview.md                      # Auth, JWT, 2FA
│   │   │
│   │   ├── 📁 account/
│   │   │   └── 📄 overview.md                      # Account lifecycle, KYC
│   │   │
│   │   ├── 📁 ledger/
│   │   │   └── 📄 overview.md                      # Double-entry, balances
│   │   │
│   │   ├── 📁 transaction/
│   │   │   └── 📄 overview.md                      # Transfers, saga
│   │   │
│   │   ├── 📁 payment/
│   │   │   └── 📄 overview.md                      # ACH, Wire, Cards
│   │   │
│   │   ├── 📁 notification/
│   │   │   └── 📄 overview.md                      # Push, Email, SMS
│   │   │
│   │   └── 📁 audit/
│   │       └── 📄 overview.md                      # Compliance, CTR/SAR
│   │
│   ├── 📁 patterns/                                # Critical design patterns
│   │   ├── 📄 idempotency.md                       # Prevent double-charging
│   │   ├── 📄 saga-pattern.md                      # Distributed transactions
│   │   └── 📄 circuit-breaker.md                   # Prevent cascade failures
│   │
│   ├── 📁 security/
│   │   ├── 📄 security-overview.md                 # Auth, encryption, compliance
│   │   ├── 📄 jwt-design.md                        # Tokens, sessions, revocation, 2FA
│   │   ├── 📄 authorization-design.md              # Roles, permissions, ownership, break-glass
│   │   ├── 📄 rate-limiting.md                     # Limits, login lock, 429, Redis keys
│   │   ├── 📄 audit-logging.md                     # Audit events, protection, retention
│   │   └── 📄 secret-rotation.md                   # Rotation intervals and steps
│   │
│   ├── 📁 infrastructure/
│   │   │
│   │   ├── 📁 docker/
│   │   │   └── 📄 docker-setup.md                  # Docker Compose, Dockerfiles
│   │   │
│   │   ├── 📁 kubernetes/
│   │   │   └── 📄 kubernetes-deployment.md         # K8s manifests, HPA
│   │   │
│   │   └── 📁 monitoring/
│   │       └── 📄 monitoring-setup.md              # Prometheus, Grafana, Jaeger
│   │
│   ├── 📁 implementation/
│   │   └── 📄 step-by-step-guide.md                # Development roadmap
│   │
│   └── 📁 testing/
│       └── 📄 testing-strategy.md                  # Unit, integration, E2E
│
├── 📁 src/                                         # Source code (to be created)
│   ├── 📁 api-gateway/
│   ├── 📁 iam-service/
│   ├── 📁 account-service/
│   ├── 📁 ledger-service/
│   ├── 📁 transaction-service/
│   ├── 📁 payment-service/
│   ├── 📁 notification-service/
│   ├── 📁 audit-service/
│   └── 📁 shared/
│
├── 📁 infrastructure/                              # IaC files (to be created)
│   ├── 📁 docker/
│   ├── 📁 kubernetes/
│   └── 📁 terraform/
│
└── 📁 scripts/                                     # Utility scripts
```

---

## 📍 Quick Links by Topic

### 🏗️ Architecture & Design

| Document | Path | Description |
|----------|------|-------------|
| System Overview | `docs/architecture/system-overview.md` | High-level system design, service catalog |
| Communication Patterns | `docs/architecture/communication-patterns.md` | Sync vs async, gRPC, REST |
| Event-Driven Architecture | `docs/architecture/event-driven-architecture.md` | Kafka topics, event schemas |

### 🔧 Microservices

| Service | Path | Tech Stack | Port |
|---------|------|------------|------|
| API Gateway | `docs/services/api-gateway/overview.md` | Spring Boot (Java) | 8000 |
| IAM Service | `docs/services/iam/overview.md` | Spring Boot (Java) | 8001 |
| Account Service | `docs/services/account/overview.md` | Spring Boot (Java) + native Hibernate, PostgreSQL | 8002 |
| Ledger Service | `docs/services/ledger/overview.md` | Spring Boot (Java) + Spring JDBC, Oracle | 8003 |
| Transaction Service | `docs/services/transaction/overview.md` | Spring Boot (Java) | 8004 |
| Payment Service | `docs/services/payment/overview.md` | Spring Boot (Java) | 8005 |
| Notification Service | `docs/services/notification/overview.md` | Spring Boot (Java) | 8006 |
| Audit Service | `docs/services/audit/overview.md` | Spring Boot (Java) | 8007 |

### 🎯 Critical Patterns

| Pattern | Path | Why It's Critical |
|---------|------|-------------------|
| Idempotency | `docs/patterns/idempotency.md` | **MUST IMPLEMENT** - Prevents double-charging |
| Saga Pattern | `docs/patterns/saga-pattern.md` | **MUST IMPLEMENT** - Distributed transactions |
| Circuit Breaker | `docs/patterns/circuit-breaker.md` | **MUST IMPLEMENT** - Prevents cascade failures |

### 🔐 Security

| Document | Path | Topics |
|----------|------|--------|
| Security Overview | `docs/security/security-overview.md` | Summary of auth, encryption, PCI-DSS |
| JWT Design | `docs/security/jwt-design.md` | Tokens, refresh, revocation, 2FA (ADR-012) |
| Authorization Design | `docs/security/authorization-design.md` | Roles, permission matrix, ownership and attribute rules, break-glass (ADR-013) |
| Rate Limiting | `docs/security/rate-limiting.md` | Token bucket, limits per IP and user, login lock, 429 response, Redis keys |
| Audit Logging | `docs/security/audit-logging.md` | Audit event, what must be audited, who can't change it, storage and retention |
| Secret Rotation | `docs/security/secret-rotation.md` | Rotation intervals and steps |

### 🏭 Infrastructure

| Document | Path | Topics |
|----------|------|--------|
| Docker Setup | `docs/infrastructure/docker/docker-setup.md` | docker-compose, Dockerfiles |
| Kubernetes | `docs/infrastructure/kubernetes/kubernetes-deployment.md` | Deployments, Services, HPA |
| Monitoring | `docs/infrastructure/monitoring/monitoring-setup.md` | Prometheus, Grafana, Jaeger |

### 📋 Implementation & Testing

| Document | Path | Topics |
|----------|------|--------|
| Step-by-Step Guide | `docs/implementation/step-by-step-guide.md` | 16-week development roadmap |
| Testing Strategy | `docs/testing/testing-strategy.md` | Unit, integration, E2E, load |

---

## 🚀 Reading Order for Beginners

### Phase 1: Understand the Architecture
```
1. README.md
2. docs/architecture/system-overview.md
3. docs/architecture/communication-patterns.md
4. docs/architecture/event-driven-architecture.md
```

### Phase 2: Learn Critical Patterns
```
5. docs/patterns/idempotency.md
6. docs/patterns/saga-pattern.md
7. docs/patterns/circuit-breaker.md
```

### Phase 3: Study Core Services
```
8. docs/services/iam/overview.md
9. docs/services/ledger/overview.md
10. docs/services/transaction/overview.md
```

### Phase 4: Security & Infrastructure
```
11. docs/security/security-overview.md
12. docs/infrastructure/docker/docker-setup.md
13. docs/infrastructure/monitoring/monitoring-setup.md
```

### Phase 5: Implementation
```
14. docs/implementation/step-by-step-guide.md
15. docs/testing/testing-strategy.md
```

---

## 🗺️ Visual Path Map

```
                                    ┌─────────────────┐
                                    │    README.md    │
                                    │  (Start Here)   │
                                    └────────┬────────┘
                                             │
                    ┌────────────────────────┼────────────────────────┐
                    │                        │                        │
                    ▼                        ▼                        ▼
        ┌───────────────────┐    ┌───────────────────┐    ┌───────────────────┐
        │    ARCHITECTURE   │    │     SERVICES      │    │   INFRASTRUCTURE  │
        └─────────┬─────────┘    └─────────┬─────────┘    └─────────┬─────────┘
                  │                        │                        │
     ┌────────────┼────────────┐           │           ┌────────────┼────────────┐
     │            │            │           │           │            │            │
     ▼            ▼            ▼           │           ▼            ▼            ▼
┌─────────┐ ┌─────────┐ ┌─────────┐       │     ┌─────────┐ ┌─────────┐ ┌─────────┐
│ System  │ │ Comms   │ │ Events  │       │     │ Docker  │ │  K8s    │ │Monitor- │
│Overview │ │Patterns │ │ Driven  │       │     │ Setup   │ │ Deploy  │ │  ing    │
└─────────┘ └─────────┘ └─────────┘       │     └─────────┘ └─────────┘ └─────────┘
                                          │
          ┌───────────────────────────────┼───────────────────────────────┐
          │           │           │       │       │           │           │
          ▼           ▼           ▼       ▼       ▼           ▼           ▼
     ┌────────┐ ┌────────┐ ┌────────┐ ┌────────┐ ┌────────┐ ┌────────┐ ┌────────┐
     │  IAM   │ │Account │ │ Ledger │ │ Trans  │ │Payment │ │ Notif  │ │ Audit  │
     │Service │ │Service │ │Service │ │Service │ │Service │ │Service │ │Service │
     │ (Java) │ │ (Java) │ │ (Java) │ │ (Java) │ │ (Java) │ │ (Java) │ │ (Java) │
     └────────┘ └────────┘ └────────┘ └────────┘ └────────┘ └────────┘ └────────┘
                                          │
                    ┌─────────────────────┼─────────────────────┐
                    │                     │                     │
                    ▼                     ▼                     ▼
            ┌─────────────┐       ┌─────────────┐       ┌─────────────┐
            │ IDEMPOTENCY │       │    SAGA     │       │  CIRCUIT    │
            │   Pattern   │       │   Pattern   │       │  BREAKER    │
            │  (CRITICAL) │       │  (CRITICAL) │       │  (CRITICAL) │
            └─────────────┘       └─────────────┘       └─────────────┘
                                          │
                    ┌─────────────────────┼─────────────────────┐
                    │                     │                     │
                    ▼                     ▼                     ▼
            ┌─────────────┐       ┌─────────────┐       ┌─────────────┐
            │  SECURITY   │       │IMPLEMENTA-  │       │   TESTING   │
            │  Overview   │       │TION GUIDE   │       │  Strategy   │
            └─────────────┘       └─────────────┘       └─────────────┘
```

---

## 📂 Full File Listing

### Documentation Files (19 total)

```bash
# Architecture (3 files)
docs/architecture/system-overview.md
docs/architecture/communication-patterns.md
docs/architecture/event-driven-architecture.md

# Services (8 files)
docs/services/api-gateway/overview.md
docs/services/iam/overview.md
docs/services/account/overview.md
docs/services/ledger/overview.md
docs/services/transaction/overview.md
docs/services/payment/overview.md
docs/services/notification/overview.md
docs/services/audit/overview.md

# Patterns (3 files)
docs/patterns/idempotency.md
docs/patterns/saga-pattern.md
docs/patterns/circuit-breaker.md

# Security (1 file)
docs/security/security-overview.md

# Infrastructure (3 files)
docs/infrastructure/docker/docker-setup.md
docs/infrastructure/kubernetes/kubernetes-deployment.md
docs/infrastructure/monitoring/monitoring-setup.md

# Implementation (1 file)
docs/implementation/step-by-step-guide.md

# Testing (1 file)
docs/testing/testing-strategy.md
```

---

## 🔗 Cross-References

### Service Dependencies

| Service | Depends On | Used By |
|---------|------------|---------|
| API Gateway | All Services | External Clients |
| IAM | - | All Services |
| Account | IAM | Transaction, Payment |
| Ledger | - | Transaction, Payment |
| Transaction | IAM, Account, Ledger | API Gateway |
| Payment | Ledger, Transaction | API Gateway |
| Notification | IAM | Transaction, Payment, Audit |
| Audit | - | All Services |

### Pattern Usage by Service

| Service | Idempotency | Saga | Circuit Breaker |
|---------|-------------|------|-----------------|
| API Gateway | - | - | ✅ |
| IAM | ✅ | - | - |
| Account | ✅ | - | ✅ |
| Ledger | ✅ | - | - |
| Transaction | ✅ | ✅ | ✅ |
| Payment | ✅ | ✅ | ✅ |
| Notification | ✅ | - | ✅ |
| Audit | ✅ | - | - |

---

## 📊 Documentation Statistics

| Category | Files | ~Lines | Status |
|----------|-------|--------|--------|
| Architecture | 3 | 1,500 | ✅ Complete |
| Services | 8 | 8,500 | ✅ Complete |
| Patterns | 3 | 2,300 | ✅ Complete |
| Security | 1 | 500 | ✅ Complete |
| Infrastructure | 3 | 1,800 | ✅ Complete |
| Implementation | 1 | 700 | ✅ Complete |
| Testing | 1 | 800 | ✅ Complete |
| **Total** | **20** | **~16,100** | **✅ Complete** |

---

## 🎯 Quick Reference: What to Read For...

| If You Need To... | Read These Documents |
|-------------------|---------------------|
| **Understand the architecture** | `system-overview.md`, `communication-patterns.md` |
| **Implement a new service** | `step-by-step-guide.md`, relevant service `overview.md` |
| **Handle money safely** | `ledger/overview.md`, `idempotency.md`, `saga-pattern.md` |
| **Add authentication** | `iam/overview.md`, `security-overview.md` |
| **Deploy to production** | `docker-setup.md`, `kubernetes-deployment.md` |
| **Set up monitoring** | `monitoring-setup.md` |
| **Write tests** | `testing-strategy.md` |
| **Prevent double-charging** | `idempotency.md` |
| **Handle service failures** | `circuit-breaker.md`, `saga-pattern.md` |
| **Process external payments** | `payment/overview.md` |
| **Send notifications** | `notification/overview.md` |
| **Meet compliance requirements** | `audit-logging.md`, `audit/overview.md`, `security-overview.md` |

