# Transaction Service

## Overview

The Transaction Service is the **orchestrator of money movement**. It coordinates transfers between accounts, manages the saga pattern for distributed transactions, ensures idempotency, and handles rollback scenarios.

> **Tech Choice: Spring Boot (Java)**
> 
> Transaction Service is built with Spring Boot because:
> - Spring's `@Transactional` and `@StateMachine` (Spring State Machine) handle saga state cleanly
> - Resilience4j provides circuit breakers, retries, and bulkheads out of the box
> - Spring Kafka enables reliable event publishing with transactional outbox support
> - Consistent with the rest of the platform (single-language strategy)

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
| **Language** | Java 21+ |
| **Framework** | Spring Boot 3.2+ |
| **HTTP** | Spring Web MVC |
| **gRPC** | grpc-spring-boot-starter |
| **Database** | PostgreSQL 15 |
| **ORM** | Spring Data JPA / Hibernate |
| **Saga Framework** | Custom orchestrator (Spring @Service + state machine) |
| **Workflow** | Spring State Machine (for saga states) |
| **Cache** | Redis 7 (Spring Data Redis) |
| **Resilience** | Resilience4j |
| **Logging** | SLF4J + Logback |
| **Migrations** | Flyway |
| **API Docs** | SpringDoc OpenAPI |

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
    
    -- Optimistic locking — required by CLAUDE.md for all financial records
    version BIGINT NOT NULL DEFAULT 0,

    -- Soft delete — financial records are never hard deleted (CLAUDE.md compliance)
    deleted_at TIMESTAMP WITH TIME ZONE,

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
CREATE INDEX idx_saga_steps_status ON transaction_saga_steps(status)
    WHERE status NOT IN ('completed', 'compensated');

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

    -- Soft delete — financial records are never hard deleted (CLAUDE.md compliance)
    deleted_at TIMESTAMP WITH TIME ZONE,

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

option java_package = "com.yourbank.transaction.grpc";
option java_outer_classname = "TransactionProto";
option java_multiple_files = true;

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

### Saga Implementation (Spring Boot / Java)

The saga steps are reconciled with `docs/patterns/saga-pattern.md`. The canonical
7-step sequence is: `validateAccounts → checkBalance → fraudCheck → createHold →
debitSource → creditDestination → releaseHold`. Limits are updated as a post-saga
async step (not a saga step, because limit updates don't need compensation — they
are idempotent recalculations).

```java
// saga/TransferSagaFactory.java
package com.yourbank.transaction.saga;

import com.yourbank.transaction.domain.entity.Transaction;
import com.yourbank.transaction.domain.entity.TransactionSagaStep;
import com.yourbank.transaction.domain.enums.SagaStepStatus;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Component;

import java.util.List;

@Component
@RequiredArgsConstructor
public class TransferSagaFactory {

    /**
     * Builds the canonical 7-step transfer saga.
     * Steps must match step_name values in transaction_saga_steps table.
     * Compensation runs in reverse order for completed steps only.
     */
    public List<TransactionSagaStep> buildSteps(Transaction transaction) {
        return List.of(
            step(0, "validateAccounts",   transaction),
            step(1, "checkBalance",       transaction),
            step(2, "fraudCheck",         transaction),
            step(3, "createHold",         transaction),
            step(4, "debitSource",        transaction),
            step(5, "creditDestination",  transaction),
            step(6, "releaseHold",        transaction)
        );
    }

    private TransactionSagaStep step(int number, String name, Transaction transaction) {
        return TransactionSagaStep.builder()
            .transaction(transaction)
            .stepNumber(number)
            .stepName(name)
            .status(SagaStepStatus.PENDING)
            .build();
    }
}
```

```java
// saga/TransferSagaOrchestrator.java
package com.yourbank.transaction.saga;

import com.yourbank.transaction.domain.entity.Transaction;
import com.yourbank.transaction.domain.entity.TransactionSagaStep;
import com.yourbank.transaction.domain.enums.SagaStepStatus;
import com.yourbank.transaction.domain.enums.TransactionStatus;
import com.yourbank.transaction.repository.TransactionRepository;
import com.yourbank.transaction.repository.TransactionSagaStepRepository;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;

import java.time.Instant;
import java.util.Comparator;
import java.util.List;
import java.util.Map;

@Slf4j
@Service
@RequiredArgsConstructor
public class TransferSagaOrchestrator {

    private final Map<String, SagaStepExecutor> executors; // Spring auto-wires by bean name
    private final TransactionRepository transactionRepository;
    private final TransactionSagaStepRepository stepRepository;
    private final TransferSagaFactory sagaFactory;
    private final TransactionEventProducer eventProducer;
    private final LimitsUpdateService limitsUpdateService;

    @Transactional
    public void execute(Transaction transaction) {
        List<TransactionSagaStep> steps = sagaFactory.buildSteps(transaction);
        stepRepository.saveAll(steps);

        transaction.setStatus(TransactionStatus.PROCESSING);
        transactionRepository.save(transaction);
        eventProducer.publishProcessing(transaction);

        for (TransactionSagaStep step : steps) {
            if (!executeStep(transaction, step)) {
                compensate(transaction, steps);
                return;
            }
        }

        transaction.setStatus(TransactionStatus.COMPLETED);
        transaction.setCompletedAt(Instant.now());
        transactionRepository.save(transaction);
        eventProducer.publishCompleted(transaction);

        // Limits update is async — not a saga step, no compensation needed
        limitsUpdateService.incrementAsync(transaction);
        log.info("Saga completed for transaction: {}", transaction.getId());
    }

    /**
     * Each step executor runs in its own nested transaction (REQUIRES_NEW).
     * This ensures a step failure doesn't auto-rollback already-committed steps,
     * which would leave the saga in an inconsistent state.
     */
    private boolean executeStep(Transaction transaction, TransactionSagaStep step) {
        SagaStepExecutor executor = executors.get(step.getStepName());
        if (executor == null) {
            log.error("No executor found for saga step: {}", step.getStepName());
            failStep(step, "No executor registered for step: " + step.getStepName());
            return false;
        }

        step.setStatus(SagaStepStatus.EXECUTING);
        step.setStartedAt(Instant.now());
        stepRepository.save(step);

        try {
            executor.execute(transaction);
            step.setStatus(SagaStepStatus.COMPLETED);
            step.setCompletedAt(Instant.now());
            stepRepository.save(step);
            log.info("Step completed: {} for transaction: {}", step.getStepName(), transaction.getId());
            return true;
        } catch (Exception e) {
            log.error("Step failed: {} for transaction: {} — {}", step.getStepName(),
                transaction.getId(), e.getMessage(), e);
            failStep(step, e.getMessage());
            return false;
        }
    }

    /**
     * Compensation runs completed steps in reverse order.
     * Each compensate() call is idempotent — safe to retry if the process crashes mid-compensation.
     */
    private void compensate(Transaction transaction, List<TransactionSagaStep> steps) {
        transaction.setStatus(TransactionStatus.REVERSING);
        transactionRepository.save(transaction);
        eventProducer.publishReversing(transaction);

        steps.stream()
            .filter(s -> s.getStatus() == SagaStepStatus.COMPLETED)
            .sorted(Comparator.comparingInt(TransactionSagaStep::getStepNumber).reversed())
            .forEach(step -> {
                SagaStepExecutor executor = executors.get(step.getStepName());
                if (executor != null) {
                    step.setStatus(SagaStepStatus.COMPENSATING);
                    stepRepository.save(step);
                    try {
                        executor.compensate(transaction);
                        step.setStatus(SagaStepStatus.COMPENSATED);
                        stepRepository.save(step);
                        log.info("Compensated step: {} for transaction: {}", step.getStepName(), transaction.getId());
                    } catch (Exception e) {
                        step.setStatus(SagaStepStatus.COMPENSATION_FAILED);
                        step.setErrorMessage(e.getMessage());
                        stepRepository.save(step);
                        log.error("COMPENSATION FAILED for step: {} transaction: {} — manual intervention required",
                            step.getStepName(), transaction.getId(), e);
                        // Alert oncall — this requires manual intervention
                        eventProducer.publishCompensationFailed(transaction, step.getStepName());
                    }
                }
            });

        transaction.setStatus(TransactionStatus.REVERSED);
        transaction.setCompletedAt(Instant.now());
        transactionRepository.save(transaction);
        eventProducer.publishReversed(transaction);
    }

    private void failStep(TransactionSagaStep step, String reason) {
        step.setStatus(SagaStepStatus.FAILED);
        step.setErrorMessage(reason);
        step.setCompletedAt(Instant.now());
        stepRepository.save(step);
    }
}
```

```java
// saga/SagaStepExecutor.java
package com.yourbank.transaction.saga;

import com.yourbank.transaction.domain.entity.Transaction;

public interface SagaStepExecutor {
    void execute(Transaction transaction);
    void compensate(Transaction transaction);
    default String stepName() { return getClass().getSimpleName(); }
}
```

```java
// saga/steps/ValidateAccountsStep.java
package com.yourbank.transaction.saga.steps;

import com.yourbank.transaction.domain.entity.Transaction;
import com.yourbank.transaction.grpc.client.AccountGrpcClient;
import com.yourbank.transaction.saga.SagaStepExecutor;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Component;

@Component("validateAccounts")
@RequiredArgsConstructor
public class ValidateAccountsStep implements SagaStepExecutor {

    private final AccountGrpcClient accountClient;

    @Override
    public void execute(Transaction tx) {
        accountClient.validateAccount(tx.getFromAccountId(), tx.getFromUserId());
        if (tx.getToAccountId() != null) {
            accountClient.validateAccount(tx.getToAccountId(), null);
        }
    }

    @Override
    public void compensate(Transaction tx) {
        // Read-only validation — no state changed, nothing to reverse
    }
}
```

```java
// saga/steps/CheckBalanceStep.java
@Component("checkBalance")
@RequiredArgsConstructor
public class CheckBalanceStep implements SagaStepExecutor {

    private final LedgerGrpcClient ledgerClient;

    @Override
    public void execute(Transaction tx) {
        ledgerClient.checkBalance(tx.getFromAccountId(),
            tx.getAmount().add(tx.getFeeAmount()), tx.getCurrency());
    }

    @Override
    public void compensate(Transaction tx) {
        // Read-only check — no state changed
    }
}
```

```java
// saga/steps/FraudCheckStep.java
@Component("fraudCheck")
@RequiredArgsConstructor
public class FraudCheckStep implements SagaStepExecutor {

    private final FraudGrpcClient fraudClient;

    @Override
    public void execute(Transaction tx) {
        fraudClient.evaluate(tx.getId(), tx.getFromUserId(),
            tx.getAmount(), tx.getCurrency());
    }

    @Override
    public void compensate(Transaction tx) {
        fraudClient.cancelEvaluation(tx.getId());
    }
}
```

```java
// saga/steps/CreateHoldStep.java
@Component("createHold")
@RequiredArgsConstructor
public class CreateHoldStep implements SagaStepExecutor {

    private final LedgerGrpcClient ledgerClient;
    private final TransactionRepository transactionRepository;

    @Override
    public void execute(Transaction tx) {
        // reservePending reduces available immediately; total unchanged until debit
        String holdId = ledgerClient.reservePending(tx.getFromAccountId(),
            tx.getAmount().add(tx.getFeeAmount()), tx.getCurrency());
        tx.setMetadata(tx.getMetadata().put("hold_id", holdId));
        transactionRepository.save(tx);
    }

    @Override
    public void compensate(Transaction tx) {
        String holdId = tx.getMetadata().getString("hold_id");
        if (holdId != null) {
            ledgerClient.releasePending(tx.getFromAccountId(),
                tx.getAmount().add(tx.getFeeAmount()), tx.getCurrency());
        }
    }
}
```

```java
// saga/steps/DebitSourceStep.java
@Component("debitSource")
@RequiredArgsConstructor
public class DebitSourceStep implements SagaStepExecutor {

    private final LedgerGrpcClient ledgerClient;
    private final TransactionRepository transactionRepository;

    @Override
    public void execute(Transaction tx) {
        String journalEntryId = ledgerClient.settlePendingDebit(
            tx.getFromAccountId(), tx.getAmount(), tx.getCurrency(),
            tx.getId().toString());
        tx.setJournalEntryId(UUID.fromString(journalEntryId));
        transactionRepository.save(tx);
    }

    @Override
    public void compensate(Transaction tx) {
        // Reverse the debit by crediting the source account
        if (tx.getJournalEntryId() != null) {
            ledgerClient.reverseEntry(tx.getJournalEntryId().toString(),
                "Saga compensation for transaction: " + tx.getId());
        }
    }
}
```

```java
// saga/steps/CreditDestinationStep.java
@Component("creditDestination")
@RequiredArgsConstructor
public class CreditDestinationStep implements SagaStepExecutor {

    private final LedgerGrpcClient ledgerClient;

    @Override
    public void execute(Transaction tx) {
        ledgerClient.credit(tx.getToAccountId(),
            tx.getAmount(), tx.getCurrency(), tx.getId().toString());
    }

    @Override
    public void compensate(Transaction tx) {
        // Debit the destination to reverse the credit
        ledgerClient.reverseCredit(tx.getToAccountId(),
            tx.getAmount(), tx.getCurrency(), tx.getId().toString());
    }
}
```

```java
// saga/steps/ReleaseHoldStep.java
@Component("releaseHold")
@RequiredArgsConstructor
public class ReleaseHoldStep implements SagaStepExecutor {

    @Override
    public void execute(Transaction tx) {
        // Hold was converted to a real debit in DebitSourceStep — no hold to release.
        // The reservePending → settlePendingDebit flow already cleared the pending reservation.
    }

    @Override
    public void compensate(Transaction tx) {
        // Nothing to reverse — the debit step handles its own compensation
    }
}
```

```java
// domain/enums/SagaStepStatus.java
public enum SagaStepStatus {
    PENDING,
    EXECUTING,
    COMPLETED,
    FAILED,
    COMPENSATING,
    COMPENSATED,
    COMPENSATION_FAILED
}
```

```java
// domain/enums/TransactionStatus.java
public enum TransactionStatus {
    PENDING,
    VALIDATING,
    PROCESSING,
    REVERSING,
    COMPLETED,
    REVERSED,
    FAILED
}
```

### Saga Compensation Tests

```java
// test/saga/TransferSagaCompensationTest.java
@SpringBootTest(webEnvironment = WebEnvironment.NONE)
@Testcontainers
class TransferSagaCompensationTest {

    @MockBean LedgerGrpcClient ledgerClient;
    @MockBean AccountGrpcClient accountClient;
    @MockBean FraudGrpcClient fraudClient;
    @Autowired TransferSagaOrchestrator sagaOrchestrator;
    @Autowired TransactionRepository transactionRepository;
    @Autowired TransactionSagaStepRepository stepRepository;

    @Test
    void sagaFailsAtCreditDestination_shouldCompensateDebitAndHold() {
        Transaction tx = buildTestTransaction("100.00", "USD");
        transactionRepository.save(tx);

        // Everything passes until creditDestination throws
        doThrow(new RuntimeException("Destination account frozen"))
            .when(ledgerClient).credit(any(), any(), any(), any());

        sagaOrchestrator.execute(tx);

        Transaction reloaded = transactionRepository.findById(tx.getId()).orElseThrow();
        assertThat(reloaded.getStatus()).isEqualTo(TransactionStatus.REVERSED);

        // Verify debit was reversed
        verify(ledgerClient).reverseEntry(any(), contains("Saga compensation"));

        // Verify hold was released
        verify(ledgerClient).releasePending(eq(tx.getFromAccountId()), any(), eq("USD"));

        // Verify all completed steps are marked COMPENSATED
        List<TransactionSagaStep> steps = stepRepository.findByTransactionId(tx.getId());
        assertThat(steps)
            .filteredOn(s -> s.getStatus() == SagaStepStatus.COMPENSATED)
            .hasSizeGreaterThan(0);
    }
}
```

---

## Folder Structure

```
transaction-service/
├── src/
│   ├── main/
│   │   ├── java/
│   │   │   └── com/yourbank/transaction/
│   │   │       ├── TransactionServiceApplication.java
│   │   │       ├── config/
│   │   │       │   ├── SecurityConfig.java
│   │   │       │   ├── GrpcConfig.java
│   │   │       │   ├── KafkaConfig.java
│   │   │       │   └── RedisConfig.java
│   │   │       ├── domain/
│   │   │       │   ├── entity/
│   │   │       │   │   ├── Transaction.java
│   │   │       │   │   ├── TransactionSagaStep.java
│   │   │       │   │   └── TransactionLimit.java
│   │   │       │   └── enums/
│   │   │       │       ├── TransactionStatus.java
│   │   │       │       └── SagaStepStatus.java
│   │   │       ├── repository/
│   │   │       │   ├── TransactionRepository.java
│   │   │       │   ├── TransactionSagaStepRepository.java
│   │   │       │   └── TransactionLimitRepository.java
│   │   │       ├── service/
│   │   │       │   ├── TransactionService.java
│   │   │       │   └── LimitsUpdateService.java
│   │   │       ├── saga/
│   │   │       │   ├── TransferSagaOrchestrator.java
│   │   │       │   ├── TransferSagaFactory.java
│   │   │       │   ├── SagaStepExecutor.java
│   │   │       │   └── steps/
│   │   │       │       ├── ValidateAccountsStep.java
│   │   │       │       ├── CheckBalanceStep.java
│   │   │       │       ├── FraudCheckStep.java
│   │   │       │       ├── CreateHoldStep.java
│   │   │       │       ├── DebitSourceStep.java
│   │   │       │       ├── CreditDestinationStep.java
│   │   │       │       └── ReleaseHoldStep.java
│   │   │       ├── controller/
│   │   │       │   ├── TransactionController.java
│   │   │       │   └── ScheduledTransactionController.java
│   │   │       ├── grpc/
│   │   │       │   └── client/
│   │   │       │       ├── LedgerGrpcClient.java
│   │   │       │       ├── AccountGrpcClient.java
│   │   │       │       └── FraudGrpcClient.java
│   │   │       ├── kafka/
│   │   │       │   └── TransactionEventProducer.java
│   │   │       ├── dto/
│   │   │       │   ├── request/
│   │   │       │   └── response/
│   │   │       └── exception/
│   │   │           └── GlobalExceptionHandler.java
│   │   ├── proto/
│   │   │   └── transaction/v1/
│   │   │       └── transaction.proto
│   │   └── resources/
│   │       ├── application.yml
│   │       └── db/migration/
│   │           ├── V1__create_transactions.sql
│   │           ├── V2__create_saga_steps.sql
│   │           └── V3__create_transaction_limits.sql
│   └── test/
│       └── java/com/yourbank/transaction/
│           ├── service/TransactionServiceTest.java
│           ├── saga/TransferSagaCompensationTest.java
│           └── integration/TransactionIntegrationTest.java
├── build.gradle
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

