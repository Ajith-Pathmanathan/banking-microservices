# Implementation Path

## Step-by-Step Development Guide

This document provides a detailed, step-by-step guide for building the banking microservices system from scratch. Follow this path to build a production-grade system incrementally.

---

## Phase 1: Foundation (Weeks 1-2)

### Step 1.1: Set Up Development Environment

**Day 1-2: Install Prerequisites**

```bash
# Install Go
wget https://go.dev/dl/go1.22.0.linux-amd64.tar.gz
sudo tar -C /usr/local -xzf go1.22.0.linux-amd64.tar.gz
export PATH=$PATH:/usr/local/go/bin

# Install Java/Kotlin
sudo apt install openjdk-21-jdk
sdk install kotlin
sdk install gradle 8.5

# Install Docker
sudo apt install docker.io docker-compose-v2

# Install PostgreSQL client
sudo apt install postgresql-client

# Install protobuf
sudo apt install protobuf-compiler
go install google.golang.org/protobuf/cmd/protoc-gen-go@latest
go install google.golang.org/grpc/cmd/protoc-gen-go-grpc@latest

# Install sqlc (for Go database code generation)
go install github.com/sqlc-dev/sqlc/cmd/sqlc@latest
```

**Day 3: Project Structure Setup**

```bash
# Create project root
mkdir -p banking-microservices
cd banking-microservices

# Create service directories
mkdir -p src/{api-gateway,iam-service,account-service,ledger-service,transaction-service,payment-service,notification-service,audit-service}

# Create shared directories
mkdir -p src/shared/{proto,go-common,java-common}

# Create infrastructure directories
mkdir -p infrastructure/{docker,kubernetes,terraform}

# Create scripts directory
mkdir -p scripts
```

### Step 1.2: Set Up Local Infrastructure

**docker-compose.yml for development:**

```yaml
# infrastructure/docker/docker-compose.yml
version: '3.8'

services:
  postgres:
    image: postgres:15-alpine
    environment:
      POSTGRES_USER: banking
      POSTGRES_PASSWORD: banking_dev_password
      POSTGRES_DB: banking
    ports:
      - "5432:5432"
    volumes:
      - postgres_data:/var/lib/postgresql/data
      - ./init-db.sql:/docker-entrypoint-initdb.d/init.sql
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U banking"]
      interval: 5s
      timeout: 5s
      retries: 5

  redis:
    image: redis:7-alpine
    ports:
      - "6379:6379"
    command: redis-server --appendonly yes
    volumes:
      - redis_data:/data

  zookeeper:
    image: confluentinc/cp-zookeeper:7.5.0
    environment:
      ZOOKEEPER_CLIENT_PORT: 2181
    ports:
      - "2181:2181"

  kafka:
    image: confluentinc/cp-kafka:7.5.0
    depends_on:
      - zookeeper
    ports:
      - "9092:9092"
    environment:
      KAFKA_BROKER_ID: 1
      KAFKA_ZOOKEEPER_CONNECT: zookeeper:2181
      KAFKA_ADVERTISED_LISTENERS: PLAINTEXT://localhost:9092
      KAFKA_OFFSETS_TOPIC_REPLICATION_FACTOR: 1

  kafka-ui:
    image: provectuslabs/kafka-ui:latest
    ports:
      - "8080:8080"
    environment:
      KAFKA_CLUSTERS_0_NAME: local
      KAFKA_CLUSTERS_0_BOOTSTRAPSERVERS: kafka:9092

volumes:
  postgres_data:
  redis_data:
```

**Database initialization:**

```sql
-- infrastructure/docker/init-db.sql

-- Create separate databases for each service
CREATE DATABASE iam_db;
CREATE DATABASE account_db;
CREATE DATABASE ledger_db;
CREATE DATABASE transaction_db;
CREATE DATABASE payment_db;
CREATE DATABASE notification_db;
CREATE DATABASE audit_db;

-- Create service users with limited permissions
CREATE USER iam_user WITH PASSWORD 'iam_password';
CREATE USER account_user WITH PASSWORD 'account_password';
CREATE USER ledger_user WITH PASSWORD 'ledger_password';
CREATE USER transaction_user WITH PASSWORD 'transaction_password';
CREATE USER payment_user WITH PASSWORD 'payment_password';
CREATE USER notification_user WITH PASSWORD 'notification_password';
CREATE USER audit_user WITH PASSWORD 'audit_password';

-- Grant permissions
GRANT ALL PRIVILEGES ON DATABASE iam_db TO iam_user;
GRANT ALL PRIVILEGES ON DATABASE account_db TO account_user;
GRANT ALL PRIVILEGES ON DATABASE ledger_db TO ledger_user;
GRANT ALL PRIVILEGES ON DATABASE transaction_db TO transaction_user;
GRANT ALL PRIVILEGES ON DATABASE payment_db TO payment_user;
GRANT ALL PRIVILEGES ON DATABASE notification_db TO notification_user;
GRANT ALL PRIVILEGES ON DATABASE audit_db TO audit_user;
```

### Step 1.3: Define Proto Files

```protobuf
// src/shared/proto/common/v1/common.proto
syntax = "proto3";

package common.v1;

option go_package = "github.com/yourbank/banking/gen/common/v1";

import "google/protobuf/timestamp.proto";

message Money {
  string amount = 1;      // Decimal as string: "100.00"
  string currency = 2;    // ISO 4217: "USD"
}

message PaginationRequest {
  int32 page_size = 1;
  string page_token = 2;
}

message PaginationResponse {
  string next_page_token = 1;
  int32 total_count = 2;
}

message Error {
  string code = 1;
  string message = 2;
  map<string, string> details = 3;
}
```

---

## Phase 2: IAM Service - Spring Boot (Weeks 3-4)

### Step 2.1: Initialize Spring Boot Project

```bash
cd src/iam-service

# Create Spring Boot project with Spring Initializr
curl https://start.spring.io/starter.zip \
  -d dependencies=web,security,data-jpa,validation,actuator \
  -d type=gradle-project-kotlin \
  -d language=kotlin \
  -d javaVersion=21 \
  -d name=iam-service \
  -d packageName=com.yourbank.iam \
  -o iam-service.zip

unzip iam-service.zip
rm iam-service.zip
```

### Step 2.2: Implement Core Authentication

**build.gradle.kts:**

```kotlin
plugins {
    id("org.springframework.boot") version "3.2.0"
    id("io.spring.dependency-management") version "1.1.4"
    kotlin("jvm") version "1.9.21"
    kotlin("plugin.spring") version "1.9.21"
    kotlin("plugin.jpa") version "1.9.21"
}

dependencies {
    // Spring Boot
    implementation("org.springframework.boot:spring-boot-starter-web")
    implementation("org.springframework.boot:spring-boot-starter-data-jpa")
    implementation("org.springframework.boot:spring-boot-starter-data-redis")
    implementation("org.springframework.boot:spring-boot-starter-security")
    implementation("org.springframework.boot:spring-boot-starter-validation")
    implementation("org.springframework.boot:spring-boot-starter-actuator")
    
    // Kotlin
    implementation("com.fasterxml.jackson.module:jackson-module-kotlin")
    implementation("org.jetbrains.kotlin:kotlin-reflect")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-core")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-reactor")
    
    // Database
    runtimeOnly("org.postgresql:postgresql")
    implementation("org.flywaydb:flyway-core")
    
    // JWT
    implementation("io.jsonwebtoken:jjwt-api:0.12.3")
    runtimeOnly("io.jsonwebtoken:jjwt-impl:0.12.3")
    runtimeOnly("io.jsonwebtoken:jjwt-jackson:0.12.3")
    
    // 2FA
    implementation("com.warrenstrange:googleauth:1.5.0")
    
    // Kafka
    implementation("org.springframework.kafka:spring-kafka")
    
    // Testing
    testImplementation("org.springframework.boot:spring-boot-starter-test")
    testImplementation("org.springframework.security:spring-security-test")
    testImplementation("io.mockk:mockk:1.13.8")
    testImplementation("org.testcontainers:postgresql")
}
```

**Key files to implement:**

1. `domain/entity/User.kt` - User entity
2. `repository/UserRepository.kt` - Database access
3. `service/AuthService.kt` - Authentication logic
4. `service/TokenService.kt` - JWT generation
5. `controller/AuthController.kt` - REST endpoints
6. `security/JwtAuthFilter.kt` - JWT validation filter

### Step 2.3: Database Migration

```sql
-- src/iam-service/src/main/resources/db/migration/V1__create_users.sql
CREATE TABLE users (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email VARCHAR(255) UNIQUE NOT NULL,
    email_verified BOOLEAN DEFAULT FALSE,
    password_hash VARCHAR(255) NOT NULL,
    first_name VARCHAR(100) NOT NULL,
    last_name VARCHAR(100) NOT NULL,
    status VARCHAR(20) DEFAULT 'pending_verification',
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);
```

### Step 2.4: Run and Test

```bash
# Start infrastructure
cd infrastructure/docker
docker-compose up -d

# Run IAM service
cd src/iam-service
./gradlew bootRun

# Test registration
curl -X POST http://localhost:8001/v1/auth/register \
  -H "Content-Type: application/json" \
  -d '{"email":"test@example.com","password":"SecureP@ss123!","first_name":"John","last_name":"Doe"}'

# Test login
curl -X POST http://localhost:8001/v1/auth/login \
  -H "Content-Type: application/json" \
  -d '{"email":"test@example.com","password":"SecureP@ss123!"}'
```

---

## Phase 3: Ledger Service - Go (Weeks 5-6)

### Step 3.1: Initialize Go Project

```bash
cd src/ledger-service

# Initialize Go module
go mod init github.com/yourbank/ledger-service

# Install dependencies
go get github.com/gin-gonic/gin
go get github.com/jackc/pgx/v5
go get github.com/shopspring/decimal
go get github.com/spf13/viper
go get go.uber.org/zap
go get github.com/prometheus/client_golang
```

### Step 3.2: Project Structure

```
ledger-service/
├── cmd/
│   └── server/
│       └── main.go
├── internal/
│   ├── config/
│   │   └── config.go
│   ├── domain/
│   │   ├── ledger_account.go
│   │   ├── journal_entry.go
│   │   └── balance_hold.go
│   ├── repository/
│   │   └── ledger_repo.go
│   ├── service/
│   │   ├── ledger_service.go
│   │   └── balance_service.go
│   ├── handler/
│   │   └── ledger_handler.go
│   └── grpc/
│       └── ledger_grpc.go
├── api/
│   └── proto/
│       └── ledger/v1/ledger.proto
├── db/
│   ├── migrations/
│   │   └── 001_create_tables.sql
│   ├── queries/
│   │   └── ledger.sql
│   └── sqlc.yaml
├── config/
│   └── config.yaml
├── Dockerfile
├── go.mod
└── go.sum
```

### Step 3.3: Implement Double-Entry Bookkeeping

```go
// internal/service/ledger_service.go
package service

import (
    "context"
    "fmt"
    
    "github.com/jackc/pgx/v5/pgxpool"
    "github.com/shopspring/decimal"
    "github.com/yourbank/ledger-service/internal/domain"
    "github.com/yourbank/ledger-service/internal/repository"
)

type LedgerService struct {
    db   *pgxpool.Pool
    repo *repository.Queries
}

func (s *LedgerService) Transfer(ctx context.Context, req TransferRequest) (*domain.JournalEntry, error) {
    // Start transaction
    tx, err := s.db.Begin(ctx)
    if err != nil {
        return nil, fmt.Errorf("failed to begin transaction: %w", err)
    }
    defer tx.Rollback(ctx)
    
    queries := s.repo.WithTx(tx)
    
    // Check idempotency
    existing, err := queries.GetJournalEntryByIdempotencyKey(ctx, req.IdempotencyKey)
    if err == nil {
        return existing, nil // Already processed
    }
    
    // Get source account with lock
    sourceAccount, err := queries.GetLedgerAccountForUpdate(ctx, req.FromAccountID)
    if err != nil {
        return nil, fmt.Errorf("source account not found: %w", err)
    }
    
    // Check balance
    amount := decimal.RequireFromString(req.Amount)
    if sourceAccount.AvailableBalance.LessThan(amount) {
        return nil, ErrInsufficientFunds
    }
    
    // Get destination account with lock
    destAccount, err := queries.GetLedgerAccountForUpdate(ctx, req.ToAccountID)
    if err != nil {
        return nil, fmt.Errorf("destination account not found: %w", err)
    }
    
    // Create journal entry
    entry, err := queries.CreateJournalEntry(ctx, repository.CreateJournalEntryParams{
        IdempotencyKey: req.IdempotencyKey,
        TransactionID:  req.TransactionID,
        EntryType:      "transfer",
        Description:    req.Description,
    })
    if err != nil {
        return nil, fmt.Errorf("failed to create journal entry: %w", err)
    }
    
    // Create debit line (source)
    newSourceBalance := sourceAccount.AvailableBalance.Sub(amount)
    _, err = queries.CreateJournalLine(ctx, repository.CreateJournalLineParams{
        JournalEntryID:  entry.ID,
        LedgerAccountID: sourceAccount.ID,
        EntryType:       "debit",
        Amount:          amount,
        Currency:        req.Currency,
        BalanceAfter:    newSourceBalance,
    })
    if err != nil {
        return nil, fmt.Errorf("failed to create debit line: %w", err)
    }
    
    // Create credit line (destination)
    newDestBalance := destAccount.AvailableBalance.Add(amount)
    _, err = queries.CreateJournalLine(ctx, repository.CreateJournalLineParams{
        JournalEntryID:  entry.ID,
        LedgerAccountID: destAccount.ID,
        EntryType:       "credit",
        Amount:          amount,
        Currency:        req.Currency,
        BalanceAfter:    newDestBalance,
    })
    if err != nil {
        return nil, fmt.Errorf("failed to create credit line: %w", err)
    }
    
    // Update balances
    err = queries.UpdateLedgerAccountBalance(ctx, repository.UpdateLedgerAccountBalanceParams{
        ID:               sourceAccount.ID,
        AvailableBalance: newSourceBalance,
        TotalBalance:     sourceAccount.TotalBalance.Sub(amount),
        Version:          sourceAccount.Version + 1,
    })
    if err != nil {
        return nil, fmt.Errorf("failed to update source balance: %w", err)
    }
    
    err = queries.UpdateLedgerAccountBalance(ctx, repository.UpdateLedgerAccountBalanceParams{
        ID:               destAccount.ID,
        AvailableBalance: newDestBalance,
        TotalBalance:     destAccount.TotalBalance.Add(amount),
        Version:          destAccount.Version + 1,
    })
    if err != nil {
        return nil, fmt.Errorf("failed to update destination balance: %w", err)
    }
    
    // Commit transaction
    if err := tx.Commit(ctx); err != nil {
        return nil, fmt.Errorf("failed to commit: %w", err)
    }
    
    return entry, nil
}
```

---

## Phase 4: Transaction Service - Go (Week 7)

### Step 4.1: Implement Saga Orchestration

The Transaction Service orchestrates multi-service operations using the Saga pattern:

```go
// internal/saga/transfer_saga.go
package saga

func (o *Orchestrator) ExecuteTransferSaga(ctx context.Context, req TransferRequest) (*Transaction, error) {
    saga := NewTransferSaga(req)
    
    // Step 1: Validate accounts (Account Service)
    if err := o.validateAccounts(ctx, saga); err != nil {
        return nil, err
    }
    
    // Step 2: Create hold (Ledger Service)
    if err := o.createHold(ctx, saga); err != nil {
        o.compensateValidation(ctx, saga)
        return nil, err
    }
    
    // Step 3: Debit source (Ledger Service)
    if err := o.debitSource(ctx, saga); err != nil {
        o.compensateHold(ctx, saga)
        return nil, err
    }
    
    // Step 4: Credit destination (Ledger Service)
    if err := o.creditDestination(ctx, saga); err != nil {
        o.compensateDebit(ctx, saga)
        o.compensateHold(ctx, saga)
        return nil, err
    }
    
    // Step 5: Release hold and complete
    if err := o.completeTransaction(ctx, saga); err != nil {
        // Log error but transaction is complete
        o.logger.Error("Failed to complete transaction", zap.Error(err))
    }
    
    // Step 6: Publish event (async)
    o.publishTransactionCompleted(ctx, saga)
    
    return saga.Transaction, nil
}
```

---

## Phase 5: API Gateway - Go (Week 8)

### Step 5.1: Implement Gateway

```go
// cmd/gateway/main.go
package main

import (
    "github.com/gin-gonic/gin"
    "github.com/yourbank/gateway/internal/middleware"
    "github.com/yourbank/gateway/internal/proxy"
)

func main() {
    r := gin.New()
    
    // Middleware chain
    r.Use(gin.Recovery())
    r.Use(middleware.RequestID())
    r.Use(middleware.Logger())
    r.Use(middleware.RateLimiter())
    r.Use(middleware.SecurityHeaders())
    
    // Public routes (no auth)
    public := r.Group("/v1")
    {
        public.POST("/auth/register", proxy.To("iam-service"))
        public.POST("/auth/login", proxy.To("iam-service"))
        public.POST("/auth/refresh", proxy.To("iam-service"))
    }
    
    // Protected routes
    protected := r.Group("/v1")
    protected.Use(middleware.JWTAuth())
    {
        // Users
        protected.GET("/users/me", proxy.To("iam-service"))
        protected.PATCH("/users/me", proxy.To("iam-service"))
        
        // Accounts
        protected.GET("/accounts", proxy.To("account-service"))
        protected.POST("/accounts", proxy.To("account-service"))
        protected.GET("/accounts/:id", proxy.To("account-service"))
        
        // Balances
        protected.GET("/balances/:account_id", proxy.To("ledger-service"))
        
        // Transfers
        protected.POST("/transfers", middleware.Require2FA(), proxy.To("transaction-service"))
        protected.GET("/transfers/:id", proxy.To("transaction-service"))
    }
    
    r.Run(":8000")
}
```

---

## Phase 6: Remaining Services (Weeks 9-12)

### Week 9: Account Service (Spring Boot)
- Account creation and lifecycle
- KYC integration
- Beneficiary management

### Week 10: Payment Service (Spring Boot)
- ACH integration
- Wire transfers
- Card processing

### Week 11: Notification Service (Go)
- Push notifications
- Email/SMS delivery
- User preferences

### Week 12: Audit Service (Spring Boot)
- Event logging
- Compliance reporting
- Pattern detection

---

## Phase 7: Testing (Weeks 13-14)

### Unit Tests

```go
// internal/service/ledger_service_test.go
func TestTransfer_Success(t *testing.T) {
    // Setup
    ctx := context.Background()
    db := setupTestDB(t)
    service := NewLedgerService(db)
    
    // Create test accounts with balances
    source := createTestAccount(t, db, "1000.00")
    dest := createTestAccount(t, db, "0.00")
    
    // Execute transfer
    req := TransferRequest{
        IdempotencyKey: "test-" + uuid.NewString(),
        FromAccountID:  source.ID,
        ToAccountID:    dest.ID,
        Amount:         "100.00",
        Currency:       "USD",
    }
    
    entry, err := service.Transfer(ctx, req)
    
    // Assertions
    require.NoError(t, err)
    require.NotNil(t, entry)
    
    // Verify balances
    sourceBalance := getBalance(t, db, source.ID)
    destBalance := getBalance(t, db, dest.ID)
    
    assert.Equal(t, "900.00", sourceBalance.String())
    assert.Equal(t, "100.00", destBalance.String())
}

func TestTransfer_InsufficientFunds(t *testing.T) {
    ctx := context.Background()
    db := setupTestDB(t)
    service := NewLedgerService(db)
    
    source := createTestAccount(t, db, "50.00")
    dest := createTestAccount(t, db, "0.00")
    
    req := TransferRequest{
        IdempotencyKey: "test-" + uuid.NewString(),
        FromAccountID:  source.ID,
        ToAccountID:    dest.ID,
        Amount:         "100.00",
        Currency:       "USD",
    }
    
    _, err := service.Transfer(ctx, req)
    
    assert.ErrorIs(t, err, ErrInsufficientFunds)
}
```

### Integration Tests

```go
// tests/integration/transfer_test.go
func TestEndToEndTransfer(t *testing.T) {
    // Setup test environment
    env := setupTestEnvironment(t)
    defer env.Cleanup()
    
    // Create users
    user1 := env.CreateUser(t, "user1@test.com")
    user2 := env.CreateUser(t, "user2@test.com")
    
    // Create accounts
    account1 := env.CreateAccount(t, user1.ID, "1000.00")
    account2 := env.CreateAccount(t, user2.ID, "0.00")
    
    // Execute transfer via API Gateway
    token := env.Login(t, user1.Email, "password")
    
    resp := env.Client.POST("/v1/transfers",
        WithHeader("Authorization", "Bearer "+token),
        WithHeader("X-Idempotency-Key", uuid.NewString()),
        WithJSON(map[string]interface{}{
            "from_account_id": account1.ID,
            "to_account_id":   account2.ID,
            "amount":          "100.00",
            "currency":        "USD",
        }),
    )
    
    assert.Equal(t, 201, resp.StatusCode)
    
    // Verify transfer completed
    var transfer TransferResponse
    json.Unmarshal(resp.Body, &transfer)
    assert.Equal(t, "completed", transfer.Status)
    
    // Verify balances
    balance1 := env.GetBalance(t, account1.ID)
    balance2 := env.GetBalance(t, account2.ID)
    
    assert.Equal(t, "900.00", balance1)
    assert.Equal(t, "100.00", balance2)
    
    // Verify notification sent
    notifications := env.GetNotifications(t, user2.ID)
    assert.Len(t, notifications, 1)
    assert.Contains(t, notifications[0].Body, "received $100.00")
}
```

---

## Phase 8: Deployment (Weeks 15-16)

### Kubernetes Manifests

```yaml
# infrastructure/kubernetes/ledger-service/deployment.yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: ledger-service
  namespace: banking
spec:
  replicas: 3
  selector:
    matchLabels:
      app: ledger-service
  template:
    metadata:
      labels:
        app: ledger-service
    spec:
      containers:
        - name: ledger-service
          image: yourbank/ledger-service:latest
          ports:
            - containerPort: 8003
            - containerPort: 50053
          env:
            - name: DATABASE_URL
              valueFrom:
                secretKeyRef:
                  name: ledger-secrets
                  key: database-url
          resources:
            requests:
              memory: "256Mi"
              cpu: "250m"
            limits:
              memory: "512Mi"
              cpu: "500m"
          livenessProbe:
            httpGet:
              path: /health
              port: 8003
            initialDelaySeconds: 10
            periodSeconds: 10
          readinessProbe:
            httpGet:
              path: /ready
              port: 8003
            initialDelaySeconds: 5
            periodSeconds: 5
```

---

## Development Milestones Checklist

### Phase 1: Foundation
- [ ] Development environment set up
- [ ] Docker Compose running
- [ ] Proto files defined
- [ ] Shared libraries created

### Phase 2: IAM Service
- [ ] User registration working
- [ ] Login with JWT working
- [ ] Password reset working
- [ ] 2FA implemented
- [ ] Unit tests passing

### Phase 3: Ledger Service
- [ ] Double-entry bookkeeping working
- [ ] Balance queries working
- [ ] Hold management working
- [ ] Idempotency working
- [ ] Unit tests passing

### Phase 4: Transaction Service
- [ ] Saga orchestration working
- [ ] Transfer flow complete
- [ ] Rollback working
- [ ] Unit tests passing

### Phase 5: API Gateway
- [ ] JWT validation working
- [ ] Rate limiting working
- [ ] Request routing working
- [ ] Circuit breakers working

### Phase 6: Supporting Services
- [ ] Account Service complete
- [ ] Payment Service complete
- [ ] Notification Service complete
- [ ] Audit Service complete

### Phase 7: Testing
- [ ] Unit test coverage >80%
- [ ] Integration tests passing
- [ ] E2E tests passing
- [ ] Load tests completed

### Phase 8: Deployment
- [ ] Docker images built
- [ ] Kubernetes manifests ready
- [ ] CI/CD pipeline working
- [ ] Monitoring set up
- [ ] Alerts configured

---

## Next Steps After Core Build

1. **Security Hardening**
   - Penetration testing
   - Security audit
   - Compliance review

2. **Performance Optimization**
   - Database query optimization
   - Caching strategy
   - Connection pooling

3. **Advanced Features**
   - Multi-currency support
   - International payments
   - Mobile app APIs

4. **Operations**
   - Runbooks
   - Incident response
   - On-call procedures

