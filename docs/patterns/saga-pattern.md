# Saga Pattern

## Overview

The Saga Pattern is essential for managing distributed transactions across multiple microservices. In a banking system, a simple transfer might involve multiple services (Account, Ledger, Transaction, Notification). The Saga pattern coordinates these operations and handles failures gracefully through compensating transactions.

---

## Why Sagas Are Needed

### The Problem with Distributed Transactions

In a monolith, you'd use a database transaction:

```sql
BEGIN;
  UPDATE accounts SET balance = balance - 100 WHERE id = 'acc_111';
  UPDATE accounts SET balance = balance + 100 WHERE id = 'acc_222';
  INSERT INTO transactions (...);
COMMIT;
```

In microservices, each service has its own database. Traditional ACID transactions don't work across services. We need a different approach.

---

## How Sagas Work

A Saga is a sequence of local transactions. Each step either:
1. **Succeeds** → Move to next step
2. **Fails** → Execute compensating transactions for all previous steps

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                              SAGA: Internal Transfer                         │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                              │
│  Step 1: Validate        Step 2: Hold         Step 3: Debit                 │
│  ┌─────────────────┐    ┌─────────────────┐   ┌─────────────────┐           │
│  │ Check balance   │ →  │ Place hold on   │ → │ Debit source    │           │
│  │ Check limits    │    │ source account  │   │ account         │           │
│  │ Check account   │    │                 │   │                 │           │
│  └────────┬────────┘    └────────┬────────┘   └────────┬────────┘           │
│           │                      │                      │                    │
│           │              ┌───────┴───────┐      ┌──────┴──────┐             │
│           │              │ Compensation: │      │Compensation:│             │
│           │              │ Release hold  │      │Credit back  │             │
│           │              └───────────────┘      └─────────────┘             │
│           │                                                                  │
│           ▼                                              │                   │
│  Step 4: Credit         Step 5: Complete                ▼                   │
│  ┌─────────────────┐    ┌─────────────────┐    ┌─────────────────┐          │
│  │ Credit dest     │ →  │ Release hold    │ →  │ Send notif      │          │
│  │ account         │    │ Mark complete   │    │ Publish event   │          │
│  └────────┬────────┘    └─────────────────┘    └─────────────────┘          │
│           │                                                                  │
│   ┌───────┴───────┐                                                         │
│   │ Compensation: │                                                         │
│   │ Debit back    │                                                         │
│   └───────────────┘                                                         │
│                                                                              │
└─────────────────────────────────────────────────────────────────────────────┘
```

---

## Saga Types

### 1. Choreography (Event-Driven)

Each service listens for events and triggers the next step:

```
Account Service        Ledger Service         Notification Service
      │                      │                        │
      │    balance.held      │                        │
      │──────────────────────►                        │
      │                      │                        │
      │                      │   transfer.completed   │
      │                      │────────────────────────►
      │                      │                        │
      │                      │                        │  notification.sent
      │                      │                        │────────────►
```

**Pros:**
- Loose coupling
- Each service is autonomous
- No single point of failure

**Cons:**
- Harder to understand flow
- Difficult to debug
- Risk of cyclic dependencies

### 2. Orchestration (Central Coordinator)

A central orchestrator controls the saga:

```
                    Transaction Service
                    (Saga Orchestrator)
                           │
          ┌────────────────┼────────────────┐
          │                │                │
          ▼                ▼                ▼
    Account Service   Ledger Service   Notification
```

**Pros:**
- Clear flow, easy to understand
- Centralized error handling
- Easy to modify and debug

**Cons:**
- Orchestrator can be a bottleneck
- Tighter coupling to orchestrator

**Recommended for banking**: Orchestration (clearer audit trail, easier compliance)

---

## Implementation

### Saga State Machine

```go
// domain/saga.go
package domain

type SagaStatus string

const (
    SagaStatusInitiated    SagaStatus = "initiated"
    SagaStatusExecuting    SagaStatus = "executing"
    SagaStatusCompleted    SagaStatus = "completed"
    SagaStatusFailed       SagaStatus = "failed"
    SagaStatusCompensating SagaStatus = "compensating"
    SagaStatusCompensated  SagaStatus = "compensated"
)

type SagaStepStatus string

const (
    StepStatusPending     SagaStepStatus = "pending"
    StepStatusExecuting   SagaStepStatus = "executing"
    StepStatusCompleted   SagaStepStatus = "completed"
    StepStatusFailed      SagaStepStatus = "failed"
    StepStatusCompensating SagaStepStatus = "compensating"
    StepStatusCompensated SagaStepStatus = "compensated"
)

type Saga struct {
    ID              string
    Type            string
    Status          SagaStatus
    CurrentStep     int
    Data            map[string]interface{}
    Steps           []SagaStep
    Error           string
    CreatedAt       time.Time
    UpdatedAt       time.Time
    CompletedAt     *time.Time
}

type SagaStep struct {
    Number          int
    Name            string
    Status          SagaStepStatus
    Request         []byte
    Response        []byte
    Error           string
    StartedAt       *time.Time
    CompletedAt     *time.Time
    CompensatedAt   *time.Time
}
```

### Saga Orchestrator

```go
// saga/orchestrator.go
package saga

import (
    "context"
    "fmt"
    "time"
)

type SagaOrchestrator struct {
    repo      SagaRepository
    executors map[string]StepExecutor
    logger    *zap.Logger
}

type StepExecutor interface {
    Execute(ctx context.Context, data map[string]interface{}) ([]byte, error)
    Compensate(ctx context.Context, data map[string]interface{}) error
}

func (o *SagaOrchestrator) Execute(ctx context.Context, saga *Saga) error {
    o.logger.Info("Starting saga execution",
        zap.String("saga_id", saga.ID),
        zap.String("type", saga.Type),
    )
    
    saga.Status = SagaStatusExecuting
    o.repo.Update(ctx, saga)
    
    for i := saga.CurrentStep; i < len(saga.Steps); i++ {
        step := &saga.Steps[i]
        saga.CurrentStep = i
        
        o.logger.Info("Executing saga step",
            zap.String("saga_id", saga.ID),
            zap.Int("step", i),
            zap.String("step_name", step.Name),
        )
        
        step.Status = StepStatusExecuting
        now := time.Now()
        step.StartedAt = &now
        o.repo.Update(ctx, saga)
        
        executor, ok := o.executors[step.Name]
        if !ok {
            return fmt.Errorf("no executor for step: %s", step.Name)
        }
        
        response, err := executor.Execute(ctx, saga.Data)
        if err != nil {
            step.Status = StepStatusFailed
            step.Error = err.Error()
            saga.Status = SagaStatusFailed
            saga.Error = err.Error()
            o.repo.Update(ctx, saga)
            
            // Trigger compensation
            o.logger.Warn("Saga step failed, starting compensation",
                zap.String("saga_id", saga.ID),
                zap.Int("step", i),
                zap.Error(err),
            )
            return o.Compensate(ctx, saga)
        }
        
        step.Response = response
        step.Status = StepStatusCompleted
        completed := time.Now()
        step.CompletedAt = &completed
        
        // Merge response data into saga data for next steps
        o.mergeResponseData(saga.Data, response)
        o.repo.Update(ctx, saga)
    }
    
    saga.Status = SagaStatusCompleted
    now := time.Now()
    saga.CompletedAt = &now
    o.repo.Update(ctx, saga)
    
    o.logger.Info("Saga completed successfully",
        zap.String("saga_id", saga.ID),
    )
    
    return nil
}

func (o *SagaOrchestrator) Compensate(ctx context.Context, saga *Saga) error {
    saga.Status = SagaStatusCompensating
    o.repo.Update(ctx, saga)
    
    // Compensate in reverse order
    for i := saga.CurrentStep; i >= 0; i-- {
        step := &saga.Steps[i]
        
        // Only compensate completed steps
        if step.Status != StepStatusCompleted {
            continue
        }
        
        o.logger.Info("Compensating saga step",
            zap.String("saga_id", saga.ID),
            zap.Int("step", i),
            zap.String("step_name", step.Name),
        )
        
        step.Status = StepStatusCompensating
        o.repo.Update(ctx, saga)
        
        executor, ok := o.executors[step.Name]
        if !ok {
            o.logger.Error("No executor for compensation",
                zap.String("step_name", step.Name),
            )
            continue
        }
        
        if err := executor.Compensate(ctx, saga.Data); err != nil {
            o.logger.Error("Compensation failed",
                zap.String("saga_id", saga.ID),
                zap.Int("step", i),
                zap.Error(err),
            )
            // Continue compensating other steps even if one fails
            // This should be retried by a background job
        }
        
        step.Status = StepStatusCompensated
        now := time.Now()
        step.CompensatedAt = &now
        o.repo.Update(ctx, saga)
    }
    
    saga.Status = SagaStatusCompensated
    o.repo.Update(ctx, saga)
    
    return fmt.Errorf("saga compensated: %s", saga.Error)
}
```

### Transfer Saga Definition

```go
// saga/transfer_saga.go
package saga

func NewTransferSaga(req TransferRequest) *Saga {
    return &Saga{
        ID:   uuid.New().String(),
        Type: "internal_transfer",
        Status: SagaStatusInitiated,
        CurrentStep: 0,
        Data: map[string]interface{}{
            "from_account_id": req.FromAccountID,
            "to_account_id":   req.ToAccountID,
            "amount":          req.Amount,
            "currency":        req.Currency,
            "idempotency_key": req.IdempotencyKey,
            "user_id":         req.UserID,
        },
        Steps: []SagaStep{
            {Number: 0, Name: "validate_accounts", Status: StepStatusPending},
            {Number: 1, Name: "check_balance", Status: StepStatusPending},
            {Number: 2, Name: "create_hold", Status: StepStatusPending},
            {Number: 3, Name: "debit_source", Status: StepStatusPending},
            {Number: 4, Name: "credit_destination", Status: StepStatusPending},
            {Number: 5, Name: "release_hold", Status: StepStatusPending},
            {Number: 6, Name: "complete_transaction", Status: StepStatusPending},
        },
        CreatedAt: time.Now(),
        UpdatedAt: time.Now(),
    }
}
```

### Step Executors

```go
// saga/steps/validate_accounts.go
package steps

type ValidateAccountsExecutor struct {
    accountClient AccountServiceClient
}

func (e *ValidateAccountsExecutor) Execute(ctx context.Context, data map[string]interface{}) ([]byte, error) {
    fromAccountID := data["from_account_id"].(string)
    toAccountID := data["to_account_id"].(string)
    userID := data["user_id"].(string)
    
    // Check source account exists and belongs to user
    fromAccount, err := e.accountClient.GetAccount(ctx, fromAccountID)
    if err != nil {
        return nil, fmt.Errorf("source account not found: %w", err)
    }
    
    if fromAccount.UserID != userID {
        return nil, fmt.Errorf("source account does not belong to user")
    }
    
    if fromAccount.Status != "active" {
        return nil, fmt.Errorf("source account is not active: %s", fromAccount.Status)
    }
    
    // Check destination account exists
    toAccount, err := e.accountClient.GetAccount(ctx, toAccountID)
    if err != nil {
        return nil, fmt.Errorf("destination account not found: %w", err)
    }
    
    if toAccount.Status != "active" {
        return nil, fmt.Errorf("destination account is not active: %s", toAccount.Status)
    }
    
    return json.Marshal(map[string]interface{}{
        "from_account_validated": true,
        "to_account_validated":   true,
    })
}

func (e *ValidateAccountsExecutor) Compensate(ctx context.Context, data map[string]interface{}) error {
    // No compensation needed for validation
    return nil
}
```

```go
// saga/steps/create_hold.go
package steps

type CreateHoldExecutor struct {
    ledgerClient LedgerServiceClient
}

func (e *CreateHoldExecutor) Execute(ctx context.Context, data map[string]interface{}) ([]byte, error) {
    accountID := data["from_account_id"].(string)
    amount := data["amount"].(string)
    currency := data["currency"].(string)
    
    hold, err := e.ledgerClient.CreateHold(ctx, &CreateHoldRequest{
        AccountID:   accountID,
        Amount:      amount,
        Currency:    currency,
        HoldType:    "transfer_pending",
        ReferenceID: data["idempotency_key"].(string),
    })
    if err != nil {
        return nil, fmt.Errorf("failed to create hold: %w", err)
    }
    
    // Store hold ID in saga data for compensation
    data["hold_id"] = hold.ID
    
    return json.Marshal(map[string]interface{}{
        "hold_id": hold.ID,
    })
}

func (e *CreateHoldExecutor) Compensate(ctx context.Context, data map[string]interface{}) error {
    holdID, ok := data["hold_id"].(string)
    if !ok {
        return nil // No hold was created
    }
    
    return e.ledgerClient.ReleaseHold(ctx, holdID)
}
```

```go
// saga/steps/debit_source.go
package steps

type DebitSourceExecutor struct {
    ledgerClient LedgerServiceClient
}

func (e *DebitSourceExecutor) Execute(ctx context.Context, data map[string]interface{}) ([]byte, error) {
    accountID := data["from_account_id"].(string)
    amount := data["amount"].(string)
    currency := data["currency"].(string)
    idempotencyKey := data["idempotency_key"].(string)
    
    entry, err := e.ledgerClient.CreateJournalEntry(ctx, &CreateJournalEntryRequest{
        IdempotencyKey: idempotencyKey + "_debit",
        AccountID:      accountID,
        EntryType:      "debit",
        Amount:         amount,
        Currency:       currency,
        Description:    "Transfer debit",
    })
    if err != nil {
        return nil, fmt.Errorf("failed to debit source: %w", err)
    }
    
    data["debit_entry_id"] = entry.ID
    
    return json.Marshal(map[string]interface{}{
        "debit_entry_id":   entry.ID,
        "new_balance":      entry.BalanceAfter,
    })
}

func (e *DebitSourceExecutor) Compensate(ctx context.Context, data map[string]interface{}) error {
    entryID, ok := data["debit_entry_id"].(string)
    if !ok {
        return nil
    }
    
    _, err := e.ledgerClient.CreateJournalEntry(ctx, &CreateJournalEntryRequest{
        IdempotencyKey: data["idempotency_key"].(string) + "_debit_reversal",
        AccountID:      data["from_account_id"].(string),
        EntryType:      "credit",
        Amount:         data["amount"].(string),
        Currency:       data["currency"].(string),
        Description:    "Transfer debit reversal",
        ReversesEntry:  entryID,
    })
    
    return err
}
```

---

## Database Schema

```sql
-- Saga state persistence
CREATE TABLE sagas (
    id UUID PRIMARY KEY,
    type VARCHAR(100) NOT NULL,
    status VARCHAR(50) NOT NULL,
    current_step INT DEFAULT 0,
    data JSONB NOT NULL,
    error TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    completed_at TIMESTAMP WITH TIME ZONE
);

CREATE INDEX idx_sagas_status ON sagas(status);
CREATE INDEX idx_sagas_type ON sagas(type);
CREATE INDEX idx_sagas_created ON sagas(created_at);

-- Saga steps
CREATE TABLE saga_steps (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    saga_id UUID NOT NULL REFERENCES sagas(id) ON DELETE CASCADE,
    step_number INT NOT NULL,
    name VARCHAR(100) NOT NULL,
    status VARCHAR(50) NOT NULL,
    request JSONB,
    response JSONB,
    error TEXT,
    started_at TIMESTAMP WITH TIME ZONE,
    completed_at TIMESTAMP WITH TIME ZONE,
    compensated_at TIMESTAMP WITH TIME ZONE,
    
    UNIQUE(saga_id, step_number)
);

CREATE INDEX idx_saga_steps_saga ON saga_steps(saga_id);
CREATE INDEX idx_saga_steps_status ON saga_steps(status);
```

---

## Retry and Recovery

### Background Recovery Job

```go
// saga/recovery.go
package saga

type SagaRecoveryJob struct {
    repo         SagaRepository
    orchestrator *SagaOrchestrator
    logger       *zap.Logger
}

// Run periodically (e.g., every minute)
func (j *SagaRecoveryJob) Run(ctx context.Context) error {
    // Find stuck sagas
    stuckSagas, err := j.repo.FindStuck(ctx, 5*time.Minute)
    if err != nil {
        return err
    }
    
    for _, saga := range stuckSagas {
        j.logger.Info("Recovering stuck saga",
            zap.String("saga_id", saga.ID),
            zap.String("status", string(saga.Status)),
        )
        
        switch saga.Status {
        case SagaStatusExecuting:
            // Resume execution from current step
            go j.orchestrator.Execute(ctx, saga)
            
        case SagaStatusCompensating:
            // Resume compensation
            go j.orchestrator.Compensate(ctx, saga)
            
        case SagaStatusFailed:
            // Retry compensation
            go j.orchestrator.Compensate(ctx, saga)
        }
    }
    
    return nil
}
```

### Saga Timeout Handling

```go
func (o *SagaOrchestrator) ExecuteWithTimeout(ctx context.Context, saga *Saga) error {
    ctx, cancel := context.WithTimeout(ctx, 30*time.Second)
    defer cancel()
    
    done := make(chan error, 1)
    go func() {
        done <- o.Execute(ctx, saga)
    }()
    
    select {
    case err := <-done:
        return err
    case <-ctx.Done():
        saga.Status = SagaStatusFailed
        saga.Error = "saga timed out"
        o.repo.Update(context.Background(), saga)
        return o.Compensate(context.Background(), saga)
    }
}
```

---

## Event-Based Saga (Alternative)

For systems preferring choreography:

```kotlin
// Kotlin/Spring example
@Component
class TransferSagaParticipant(
    private val kafkaTemplate: KafkaTemplate<String, String>
) {
    
    @KafkaListener(topics = ["transfer.initiated"])
    fun onTransferInitiated(event: TransferInitiatedEvent) {
        try {
            // Validate and create hold
            val hold = ledgerService.createHold(event.fromAccountId, event.amount)
            
            // Emit success event
            kafkaTemplate.send("transfer.hold_created", HoldCreatedEvent(
                transferId = event.transferId,
                holdId = hold.id
            ))
        } catch (e: Exception) {
            // Emit failure event
            kafkaTemplate.send("transfer.failed", TransferFailedEvent(
                transferId = event.transferId,
                reason = e.message,
                step = "create_hold"
            ))
        }
    }
    
    @KafkaListener(topics = ["transfer.hold_created"])
    fun onHoldCreated(event: HoldCreatedEvent) {
        try {
            // Debit source account
            ledgerService.debit(event.fromAccountId, event.amount)
            
            kafkaTemplate.send("transfer.debited", TransferDebitedEvent(
                transferId = event.transferId
            ))
        } catch (e: Exception) {
            // Compensate: release hold
            ledgerService.releaseHold(event.holdId)
            
            kafkaTemplate.send("transfer.failed", TransferFailedEvent(
                transferId = event.transferId,
                reason = e.message,
                step = "debit"
            ))
        }
    }
    
    @KafkaListener(topics = ["transfer.failed"])
    fun onTransferFailed(event: TransferFailedEvent) {
        // Orchestrate compensation based on which step failed
        when (event.step) {
            "credit" -> {
                // Reverse debit
                ledgerService.credit(event.fromAccountId, event.amount)
                ledgerService.releaseHold(event.holdId)
            }
            "debit" -> {
                // Just release hold
                ledgerService.releaseHold(event.holdId)
            }
            "create_hold" -> {
                // Nothing to compensate
            }
        }
        
        // Mark transaction as failed
        transactionService.markFailed(event.transferId, event.reason)
    }
}
```

---

## Best Practices

### 1. Make Steps Idempotent
Each step must be idempotent in case of retries:
```go
entry, err := ledger.CreateJournalEntry(ctx, &CreateJournalEntryRequest{
    IdempotencyKey: sagaID + "_step_" + stepNumber,  // Unique per step
    // ...
})
```

### 2. Log Every State Change
```go
logger.Info("Saga state changed",
    zap.String("saga_id", saga.ID),
    zap.String("from_status", string(oldStatus)),
    zap.String("to_status", string(newStatus)),
    zap.Int("step", saga.CurrentStep),
)
```

### 3. Use Timeouts
```go
ctx, cancel := context.WithTimeout(ctx, 30*time.Second)
defer cancel()
```

### 4. Handle Partial Failures
If compensation fails, don't lose track:
```go
step.CompensationAttempts++
step.LastCompensationError = err.Error()
step.Status = StepStatusCompensationFailed
// Background job will retry
```

### 5. Avoid Long-Running Sagas
- Set maximum duration
- Use async processing where possible
- Consider breaking into smaller sagas

---

## Monitoring

| Metric | Type | Description |
|--------|------|-------------|
| `saga_started_total` | Counter | Sagas started by type |
| `saga_completed_total` | Counter | Successfully completed sagas |
| `saga_failed_total` | Counter | Failed sagas |
| `saga_compensated_total` | Counter | Compensated sagas |
| `saga_duration_seconds` | Histogram | Saga execution time |
| `saga_step_duration_seconds` | Histogram | Individual step duration |
| `saga_stuck_count` | Gauge | Currently stuck sagas |

