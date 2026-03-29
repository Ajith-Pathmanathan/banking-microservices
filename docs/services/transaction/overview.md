# Transaction Service

## Overview

The Transaction Service is the **orchestrator of money movement**. It coordinates transfers between accounts, manages the saga pattern for distributed transactions, ensures idempotency, and handles rollback scenarios.

> **Tech Choice: Go (Golang)**
> 
> Transaction Service is built with Go because:
> - High throughput is critical for transaction processing
> - Saga orchestration benefits from Go's concurrency model
> - Low latency for real-time transaction status
> - Efficient handling of many concurrent transfers

---

## Responsibilities

| Responsibility | Description |
|----------------|-------------|
| **Transfer Orchestration** | Coordinate internal transfers |
| **Saga Management** | Implement saga pattern for distributed transactions |
| **Idempotency** | Prevent duplicate transactions |
| **Transaction Status** | Track and report transaction state |
| **Rollback Handling** | Compensate failed transactions |
| **Fraud Check Integration** | Call fraud detection before processing |
| **Limits Validation** | Check daily/monthly transfer limits |
| **Transaction History** | Provide transaction records |

---

## Tech Stack

| Component | Technology |
|-----------|------------|
| **Language** | Go 1.22+ |
| **HTTP Framework** | Gin |
| **gRPC** | google.golang.org/grpc |
| **Database** | PostgreSQL 15 |
| **ORM** | sqlc |
| **Saga Framework** | Custom implementation |
| **Cache** | Redis 7 |
| **Config** | Viper |
| **Logging** | Zap |

---

## Database Schema

```sql
-- Transactions (saga state machine)
CREATE TABLE transactions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    idempotency_key VARCHAR(255) UNIQUE NOT NULL,
    type VARCHAR(50) NOT NULL,
    -- internal_transfer, external_transfer, payment, refund
    status VARCHAR(50) NOT NULL DEFAULT 'pending',
    -- pending, validating, processing, completed, failed, reversed
    
    -- Source
    from_account_id UUID NOT NULL,
    from_user_id UUID NOT NULL,
    
    -- Destination (nullable for external)
    to_account_id UUID,
    to_user_id UUID,
    to_external_account JSONB,  -- For external transfers
    
    -- Amount
    amount DECIMAL(19, 4) NOT NULL,
    currency VARCHAR(3) NOT NULL,
    fee_amount DECIMAL(19, 4) DEFAULT 0,
    
    -- Metadata
    description TEXT,
    reference VARCHAR(255),
    metadata JSONB DEFAULT '{}',
    
    -- Saga state
    saga_state VARCHAR(50) DEFAULT 'initiated',
    saga_step INT DEFAULT 0,
    compensation_state VARCHAR(50),
    
    -- Audit
    initiated_by UUID NOT NULL,
    initiated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    completed_at TIMESTAMP WITH TIME ZONE,
    failed_at TIMESTAMP WITH TIME ZONE,
    failure_reason TEXT,
    
    -- Related IDs
    journal_entry_id UUID,
    payment_id UUID,
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_transactions_idempotency ON transactions(idempotency_key);
CREATE INDEX idx_transactions_from_account ON transactions(from_account_id);
CREATE INDEX idx_transactions_to_account ON transactions(to_account_id);
CREATE INDEX idx_transactions_status ON transactions(status);
CREATE INDEX idx_transactions_created ON transactions(created_at);
CREATE INDEX idx_transactions_user ON transactions(from_user_id);

-- Saga steps (audit trail)
CREATE TABLE transaction_saga_steps (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    transaction_id UUID NOT NULL REFERENCES transactions(id),
    step_number INT NOT NULL,
    step_name VARCHAR(100) NOT NULL,
    -- validate_balance, create_hold, debit_source, credit_destination, release_hold
    status VARCHAR(50) NOT NULL,
    -- pending, executing, completed, failed, compensating, compensated
    request_payload JSONB,
    response_payload JSONB,
    error_message TEXT,
    started_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    completed_at TIMESTAMP WITH TIME ZONE,
    
    UNIQUE(transaction_id, step_number)
);

CREATE INDEX idx_saga_steps_transaction ON transaction_saga_steps(transaction_id);

-- Transaction limits (daily/monthly)
CREATE TABLE transaction_limits (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL,
    limit_type VARCHAR(50) NOT NULL,
    -- daily_transfer, monthly_transfer, single_transfer
    max_amount DECIMAL(19, 4) NOT NULL,
    current_amount DECIMAL(19, 4) DEFAULT 0,
    period_start DATE NOT NULL,
    period_end DATE NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    
    UNIQUE(user_id, limit_type, period_start)
);

CREATE INDEX idx_limits_user ON transaction_limits(user_id);

-- Scheduled transactions
CREATE TABLE scheduled_transactions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL,
    from_account_id UUID NOT NULL,
    to_account_id UUID,
    to_external_account JSONB,
    amount DECIMAL(19, 4) NOT NULL,
    currency VARCHAR(3) NOT NULL,
    description TEXT,
    
    schedule_type VARCHAR(20) NOT NULL,
    -- once, daily, weekly, monthly
    scheduled_date DATE NOT NULL,
    next_run_at TIMESTAMP WITH TIME ZONE,
    last_run_at TIMESTAMP WITH TIME ZONE,
    
    status VARCHAR(20) DEFAULT 'active',
    -- active, paused, completed, cancelled
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_scheduled_next_run ON scheduled_transactions(next_run_at) 
    WHERE status = 'active';
```

---

## REST API Specification

### Base URL
```
https://api.yourbank.com/v1
```

### Transfer Endpoints

#### POST /transfers
Create a new transfer.

**Headers:**
```
Authorization: Bearer <jwt_token>
X-Idempotency-Key: <unique_key>
```

**Request:**
```json
{
  "from_account_id": "acc_111111111",
  "to_account_id": "acc_222222222",
  "amount": "100.00",
  "currency": "USD",
  "description": "Payment for dinner"
}
```

**Response (201 Created):**
```json
{
  "data": {
    "transaction_id": "txn_123456789",
    "idempotency_key": "idk_550e8400-e29b-41d4-a716-446655440000",
    "type": "internal_transfer",
    "status": "completed",
    "from_account": {
      "account_id": "acc_111111111",
      "balance_after": "1400.00"
    },
    "to_account": {
      "account_id": "acc_222222222",
      "balance_after": "1600.00"
    },
    "amount": "100.00",
    "currency": "USD",
    "description": "Payment for dinner",
    "completed_at": "2024-01-15T10:30:00Z"
  }
}
```

**Response (202 Accepted) - Async Processing:**
```json
{
  "data": {
    "transaction_id": "txn_123456789",
    "status": "processing",
    "message": "Transaction is being processed",
    "check_status_at": "/v1/transactions/txn_123456789"
  }
}
```

**Error Responses:**
| Status | Code | Description |
|--------|------|-------------|
| 400 | INVALID_AMOUNT | Amount must be positive |
| 400 | SAME_ACCOUNT | Cannot transfer to same account |
| 403 | ACCOUNT_NOT_OWNED | Source account not owned by user |
| 404 | ACCOUNT_NOT_FOUND | Account doesn't exist |
| 409 | DUPLICATE_TRANSACTION | Idempotency key already used |
| 422 | INSUFFICIENT_FUNDS | Not enough balance |
| 422 | LIMIT_EXCEEDED | Daily/monthly limit exceeded |
| 422 | ACCOUNT_FROZEN | Account is frozen |

---

#### GET /transactions/{transaction_id}
Get transaction details.

**Response (200 OK):**
```json
{
  "data": {
    "transaction_id": "txn_123456789",
    "idempotency_key": "idk_550e8400-e29b-41d4-a716-446655440000",
    "type": "internal_transfer",
    "status": "completed",
    "from_account": {
      "account_id": "acc_111111111",
      "user_id": "usr_123456789",
      "user_name": "John Doe"
    },
    "to_account": {
      "account_id": "acc_222222222",
      "user_id": "usr_987654321",
      "user_name": "Jane Doe"
    },
    "amount": "100.00",
    "currency": "USD",
    "fee_amount": "0.00",
    "description": "Payment for dinner",
    "reference": "REF123456",
    "initiated_at": "2024-01-15T10:29:58Z",
    "completed_at": "2024-01-15T10:30:00Z",
    "journal_entry_id": "je_123456789"
  }
}
```

---

#### GET /transactions
List user's transactions.

**Query Parameters:**
| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| account_id | string | No | Filter by account |
| type | string | No | Filter by type |
| status | string | No | Filter by status |
| start_date | date | No | Start date |
| end_date | date | No | End date |
| limit | int | No | Page size (default: 20) |
| cursor | string | No | Pagination cursor |

**Response (200 OK):**
```json
{
  "data": {
    "transactions": [
      {
        "transaction_id": "txn_123456789",
        "type": "internal_transfer",
        "status": "completed",
        "direction": "outgoing",
        "counterparty": {
          "name": "Jane Doe",
          "account_id": "acc_222222222"
        },
        "amount": "100.00",
        "currency": "USD",
        "description": "Payment for dinner",
        "created_at": "2024-01-15T10:30:00Z"
      }
    ],
    "pagination": {
      "has_more": true,
      "next_cursor": "eyJpZCI6InR4bl8xMjM0NTY3ODkifQ"
    }
  }
}
```

---

### Scheduled Transfers

#### POST /transfers/scheduled
Schedule a recurring transfer.

**Request:**
```json
{
  "from_account_id": "acc_111111111",
  "to_account_id": "acc_222222222",
  "amount": "500.00",
  "currency": "USD",
  "description": "Monthly rent",
  "schedule_type": "monthly",
  "scheduled_date": "2024-02-01"
}
```

**Response (201 Created):**
```json
{
  "data": {
    "scheduled_id": "sch_123456789",
    "from_account_id": "acc_111111111",
    "to_account_id": "acc_222222222",
    "amount": "500.00",
    "schedule_type": "monthly",
    "next_run_at": "2024-02-01T00:00:00Z",
    "status": "active"
  }
}
```

---

#### GET /transfers/scheduled
List scheduled transfers.

**Response (200 OK):**
```json
{
  "data": {
    "scheduled_transfers": [
      {
        "scheduled_id": "sch_123456789",
        "from_account_id": "acc_111111111",
        "to_account_id": "acc_222222222",
        "amount": "500.00",
        "currency": "USD",
        "description": "Monthly rent",
        "schedule_type": "monthly",
        "next_run_at": "2024-02-01T00:00:00Z",
        "status": "active"
      }
    ]
  }
}
```

---

#### DELETE /transfers/scheduled/{scheduled_id}
Cancel a scheduled transfer.

**Response (204 No Content)**

---

## gRPC Service Definition

```protobuf
// transaction/v1/transaction.proto
syntax = "proto3";

package transaction.v1;

option go_package = "github.com/yourbank/banking/transaction-service/gen/transaction/v1";

import "google/protobuf/timestamp.proto";

service TransactionService {
  // Create a new transfer
  rpc CreateTransfer(CreateTransferRequest) returns (CreateTransferResponse);
  
  // Get transaction status
  rpc GetTransaction(GetTransactionRequest) returns (GetTransactionResponse);
  
  // Check transfer limits
  rpc CheckLimits(CheckLimitsRequest) returns (CheckLimitsResponse);
  
  // Reverse a transaction (admin)
  rpc ReverseTransaction(ReverseTransactionRequest) returns (ReverseTransactionResponse);
}

message Money {
  string amount = 1;
  string currency = 2;
}

message CreateTransferRequest {
  string idempotency_key = 1;
  string from_account_id = 2;
  string to_account_id = 3;
  Money amount = 4;
  string description = 5;
  string initiated_by = 6;
  map<string, string> metadata = 7;
}

message CreateTransferResponse {
  string transaction_id = 1;
  string status = 2;
  Money from_balance_after = 3;
  Money to_balance_after = 4;
  google.protobuf.Timestamp completed_at = 5;
}

message GetTransactionRequest {
  string transaction_id = 1;
}

message GetTransactionResponse {
  Transaction transaction = 1;
}

message Transaction {
  string id = 1;
  string type = 2;
  string status = 3;
  string from_account_id = 4;
  string to_account_id = 5;
  Money amount = 6;
  Money fee = 7;
  string description = 8;
  google.protobuf.Timestamp initiated_at = 9;
  google.protobuf.Timestamp completed_at = 10;
  string failure_reason = 11;
}

message CheckLimitsRequest {
  string user_id = 1;
  Money amount = 2;
  string transaction_type = 3;
}

message CheckLimitsResponse {
  bool allowed = 1;
  Money daily_remaining = 2;
  Money monthly_remaining = 3;
  string reason = 4;
}

message ReverseTransactionRequest {
  string transaction_id = 1;
  string reason = 2;
  string reversed_by = 3;
}

message ReverseTransactionResponse {
  string reversal_transaction_id = 1;
  string status = 2;
  google.protobuf.Timestamp reversed_at = 3;
}
```

---

## Saga Pattern Implementation

### Transfer Saga Steps

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                         TRANSFER SAGA                                        │
│                                                                              │
│  Step 1: Validate                                                           │
│  ├── Check source account exists and active                                 │
│  ├── Check destination account exists and active                            │
│  ├── Check user owns source account                                         │
│  └── Compensation: None (read-only)                                         │
│                                                                              │
│  Step 2: Check Limits                                                       │
│  ├── Check daily transfer limit                                             │
│  ├── Check monthly transfer limit                                           │
│  ├── Check single transaction limit                                         │
│  └── Compensation: None (read-only)                                         │
│                                                                              │
│  Step 3: Fraud Check                                                        │
│  ├── Call fraud detection service                                           │
│  ├── Score transaction risk                                                 │
│  └── Compensation: None (read-only)                                         │
│                                                                              │
│  Step 4: Create Hold                                                        │
│  ├── Place hold on source account via Ledger                               │
│  └── Compensation: Release hold                                             │
│                                                                              │
│  Step 5: Execute Transfer                                                   │
│  ├── Call Ledger.CreateJournalEntry                                        │
│  ├── Debit source, Credit destination                                      │
│  └── Compensation: Reverse journal entry                                    │
│                                                                              │
│  Step 6: Release Hold                                                       │
│  ├── Release the hold (now captured)                                        │
│  └── Compensation: None (already executed transfer)                         │
│                                                                              │
│  Step 7: Update Limits                                                      │
│  ├── Increment daily/monthly usage                                          │
│  └── Compensation: Decrement limits                                         │
│                                                                              │
│  Step 8: Complete                                                           │
│  ├── Mark transaction complete                                              │
│  ├── Publish transaction.completed event                                    │
│  └── Trigger notifications                                                  │
└─────────────────────────────────────────────────────────────────────────────┘
```

### Saga Implementation

```go
// internal/saga/transfer_saga.go
package saga

import (
    "context"
    "fmt"
    
    "go.uber.org/zap"
    
    "transaction-service/internal/domain"
)

type TransferSaga struct {
    ledgerClient  LedgerClient
    accountClient AccountClient
    fraudClient   FraudClient
    limitService  *LimitService
    eventProducer EventProducer
    logger        *zap.Logger
}

type SagaStep struct {
    Name        string
    Execute     func(ctx context.Context, tx *domain.Transaction) error
    Compensate  func(ctx context.Context, tx *domain.Transaction) error
}

func (s *TransferSaga) Execute(ctx context.Context, tx *domain.Transaction) error {
    steps := s.buildSteps()
    executedSteps := make([]SagaStep, 0)
    
    for i, step := range steps {
        tx.SagaStep = i
        tx.SagaState = "executing_" + step.Name
        
        s.logger.Info("executing saga step",
            zap.String("transaction_id", tx.ID),
            zap.String("step", step.Name),
            zap.Int("step_number", i))
        
        if err := step.Execute(ctx, tx); err != nil {
            s.logger.Error("saga step failed",
                zap.String("transaction_id", tx.ID),
                zap.String("step", step.Name),
                zap.Error(err))
            
            // Compensate in reverse order
            tx.SagaState = "compensating"
            if compErr := s.compensate(ctx, tx, executedSteps); compErr != nil {
                s.logger.Error("compensation failed",
                    zap.String("transaction_id", tx.ID),
                    zap.Error(compErr))
                tx.SagaState = "compensation_failed"
            } else {
                tx.SagaState = "compensated"
            }
            
            return fmt.Errorf("saga failed at step %s: %w", step.Name, err)
        }
        
        executedSteps = append(executedSteps, step)
    }
    
    tx.SagaState = "completed"
    return nil
}

func (s *TransferSaga) buildSteps() []SagaStep {
    return []SagaStep{
        {
            Name: "validate_accounts",
            Execute: func(ctx context.Context, tx *domain.Transaction) error {
                // Validate source account
                fromAccount, err := s.accountClient.GetAccount(ctx, tx.FromAccountID)
                if err != nil {
                    return fmt.Errorf("source account not found: %w", err)
                }
                if fromAccount.Status != "active" {
                    return fmt.Errorf("source account is not active")
                }
                if fromAccount.UserID != tx.FromUserID {
                    return fmt.Errorf("source account not owned by user")
                }
                
                // Validate destination account
                toAccount, err := s.accountClient.GetAccount(ctx, tx.ToAccountID)
                if err != nil {
                    return fmt.Errorf("destination account not found: %w", err)
                }
                if toAccount.Status != "active" {
                    return fmt.Errorf("destination account is not active")
                }
                
                return nil
            },
            Compensate: nil, // Read-only, no compensation needed
        },
        {
            Name: "check_limits",
            Execute: func(ctx context.Context, tx *domain.Transaction) error {
                allowed, err := s.limitService.CheckLimits(ctx, tx.FromUserID, tx.Amount)
                if err != nil {
                    return err
                }
                if !allowed {
                    return fmt.Errorf("transfer limit exceeded")
                }
                return nil
            },
            Compensate: nil,
        },
        {
            Name: "fraud_check",
            Execute: func(ctx context.Context, tx *domain.Transaction) error {
                result, err := s.fraudClient.CheckTransaction(ctx, tx)
                if err != nil {
                    // Log but don't fail on fraud service errors
                    s.logger.Warn("fraud check failed, proceeding",
                        zap.String("transaction_id", tx.ID),
                        zap.Error(err))
                    return nil
                }
                if result.Score > 0.8 {
                    return fmt.Errorf("transaction flagged as high risk")
                }
                return nil
            },
            Compensate: nil,
        },
        {
            Name: "create_hold",
            Execute: func(ctx context.Context, tx *domain.Transaction) error {
                hold, err := s.ledgerClient.CreateHold(ctx, &CreateHoldRequest{
                    IdempotencyKey: tx.IdempotencyKey + "_hold",
                    AccountID:      tx.FromAccountID,
                    Amount:         tx.Amount,
                    HoldType:       "transfer",
                    ReferenceID:    tx.ID,
                })
                if err != nil {
                    return fmt.Errorf("failed to create hold: %w", err)
                }
                tx.Metadata["hold_id"] = hold.HoldID
                return nil
            },
            Compensate: func(ctx context.Context, tx *domain.Transaction) error {
                holdID := tx.Metadata["hold_id"]
                if holdID == "" {
                    return nil
                }
                _, err := s.ledgerClient.ReleaseHold(ctx, holdID)
                return err
            },
        },
        {
            Name: "execute_transfer",
            Execute: func(ctx context.Context, tx *domain.Transaction) error {
                result, err := s.ledgerClient.Transfer(ctx, &TransferRequest{
                    IdempotencyKey: tx.IdempotencyKey,
                    FromAccountID:  tx.FromAccountID,
                    ToAccountID:    tx.ToAccountID,
                    Amount:         tx.Amount,
                    Description:    tx.Description,
                    TransactionID:  tx.ID,
                })
                if err != nil {
                    return fmt.Errorf("ledger transfer failed: %w", err)
                }
                
                tx.JournalEntryID = result.JournalEntryID
                tx.FromBalanceAfter = result.FromBalanceAfter
                tx.ToBalanceAfter = result.ToBalanceAfter
                
                return nil
            },
            Compensate: func(ctx context.Context, tx *domain.Transaction) error {
                // Reverse the transfer
                _, err := s.ledgerClient.Transfer(ctx, &TransferRequest{
                    IdempotencyKey: tx.IdempotencyKey + "_reversal",
                    FromAccountID:  tx.ToAccountID,  // Reverse direction
                    ToAccountID:    tx.FromAccountID,
                    Amount:         tx.Amount,
                    Description:    "Reversal: " + tx.Description,
                    TransactionID:  tx.ID + "_reversal",
                })
                return err
            },
        },
        {
            Name: "capture_hold",
            Execute: func(ctx context.Context, tx *domain.Transaction) error {
                holdID := tx.Metadata["hold_id"]
                if holdID == "" {
                    return nil
                }
                _, err := s.ledgerClient.CaptureHold(ctx, holdID, tx.Amount)
                return err
            },
            Compensate: nil, // Already transferred, no hold to release
        },
        {
            Name: "update_limits",
            Execute: func(ctx context.Context, tx *domain.Transaction) error {
                return s.limitService.IncrementUsage(ctx, tx.FromUserID, tx.Amount)
            },
            Compensate: func(ctx context.Context, tx *domain.Transaction) error {
                return s.limitService.DecrementUsage(ctx, tx.FromUserID, tx.Amount)
            },
        },
        {
            Name: "publish_events",
            Execute: func(ctx context.Context, tx *domain.Transaction) error {
                return s.eventProducer.PublishTransactionCompleted(ctx, tx)
            },
            Compensate: nil,
        },
    }
}

func (s *TransferSaga) compensate(
    ctx context.Context,
    tx *domain.Transaction,
    executedSteps []SagaStep,
) error {
    // Execute compensation in reverse order
    for i := len(executedSteps) - 1; i >= 0; i-- {
        step := executedSteps[i]
        if step.Compensate != nil {
            s.logger.Info("compensating step",
                zap.String("transaction_id", tx.ID),
                zap.String("step", step.Name))
            
            if err := step.Compensate(ctx, tx); err != nil {
                return fmt.Errorf("compensation failed for %s: %w", step.Name, err)
            }
        }
    }
    return nil
}
```

---

## Folder Structure

```
transaction-service/
├── cmd/
│   └── server/
│       └── main.go
├── internal/
│   ├── config/
│   │   └── config.go
│   ├── domain/
│   │   ├── transaction.go
│   │   ├── scheduled.go
│   │   └── limits.go
│   ├── repository/
│   │   ├── transaction.go
│   │   ├── saga.go
│   │   └── limits.go
│   ├── service/
│   │   ├── transfer.go
│   │   ├── limits.go
│   │   └── scheduled.go
│   ├── saga/
│   │   ├── saga.go
│   │   ├── transfer_saga.go
│   │   └── steps.go
│   ├── handler/
│   │   ├── rest/
│   │   │   ├── transfer.go
│   │   │   └── scheduled.go
│   │   └── grpc/
│   │       └── transaction.go
│   ├── client/
│   │   ├── ledger.go
│   │   ├── account.go
│   │   └── fraud.go
│   └── kafka/
│       └── producer.go
├── db/
│   ├── migrations/
│   └── queries/
├── proto/
│   └── transaction/v1/
├── gen/
├── Dockerfile
└── README.md
```

---

## Kafka Events

### Events Published

| Event | Topic | Trigger |
|-------|-------|---------|
| transaction.initiated | banking.transaction.events | New transfer started |
| transaction.processing | banking.transaction.events | Saga in progress |
| transaction.completed | banking.transaction.events | Transfer successful |
| transaction.failed | banking.transaction.events | Transfer failed |
| transaction.reversed | banking.transaction.events | Transfer reversed |

### Event Examples

```json
// transaction.completed
{
  "event_type": "transaction.completed",
  "data": {
    "transaction_id": "txn_123456789",
    "type": "internal_transfer",
    "from_account_id": "acc_111111111",
    "to_account_id": "acc_222222222",
    "amount": {
      "value": "100.00",
      "currency": "USD"
    },
    "from_balance_after": "1400.00",
    "to_balance_after": "1600.00",
    "journal_entry_id": "je_123456789",
    "completed_at": "2024-01-15T10:30:00Z"
  }
}
```

---

## Deployment

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: transaction-service
spec:
  replicas: 3
  template:
    spec:
      containers:
      - name: transaction-service
        image: banking/transaction-service:latest
        ports:
        - containerPort: 8004
        - containerPort: 9004
        resources:
          requests:
            memory: "256Mi"
            cpu: "250m"
          limits:
            memory: "512Mi"
            cpu: "1000m"
```

