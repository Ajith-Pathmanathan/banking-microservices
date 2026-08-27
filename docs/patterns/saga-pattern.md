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

## Implementation (Spring Boot / Java)

### Saga Domain Model

```java
// domain/entity/Saga.java
package com.yourbank.transaction.saga.domain;

import jakarta.persistence.*;
import lombok.*;
import org.hibernate.annotations.JdbcTypeCode;
import org.hibernate.type.SqlTypes;

import java.time.Instant;
import java.util.*;

@Entity
@Table(name = "sagas")
@Getter @Setter
@NoArgsConstructor
public class Saga {

    @Id
    private UUID id;

    @Column(nullable = false)
    private String type;

    @Enumerated(EnumType.STRING)
    @Column(nullable = false)
    private SagaStatus status = SagaStatus.INITIATED;

    @Column(name = "current_step")
    private int currentStep = 0;

    @JdbcTypeCode(SqlTypes.JSON)
    private Map<String, Object> data = new HashMap<>();

    private String error;

    @Column(name = "created_at")
    private Instant createdAt = Instant.now();

    @Column(name = "updated_at")
    private Instant updatedAt = Instant.now();

    @Column(name = "completed_at")
    private Instant completedAt;

    @OneToMany(mappedBy = "saga", cascade = CascadeType.ALL, fetch = FetchType.EAGER)
    @OrderBy("stepNumber ASC")
    private List<SagaStep> steps = new ArrayList<>();

    @PreUpdate
    void onUpdate() { this.updatedAt = Instant.now(); }
}

public enum SagaStatus {
    INITIATED, EXECUTING, COMPLETED, FAILED, COMPENSATING, COMPENSATED
}
```

### Step Executor Interface

```java
// saga/StepExecutor.java
package com.yourbank.transaction.saga;

import java.util.Map;

public interface StepExecutor {
    String stepName();
    Map<String, Object> execute(Map<String, Object> data);
    void compensate(Map<String, Object> data);
}
```

### Saga Orchestrator

```java
// saga/SagaOrchestrator.java
package com.yourbank.transaction.saga;

import com.yourbank.transaction.saga.domain.*;
import com.yourbank.transaction.saga.repository.SagaRepository;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;

import java.time.Instant;
import java.util.*;

@Slf4j
@Service
@RequiredArgsConstructor
public class SagaOrchestrator {

    private final SagaRepository sagaRepository;
    private final Map<String, StepExecutor> executors; // Spring autowires by bean name

    @Transactional(propagation = Propagation.REQUIRES_NEW)
    public void execute(Saga saga) {
        log.info("Starting saga: {} type={}", saga.getId(), saga.getType());
        saga.setStatus(SagaStatus.EXECUTING);
        sagaRepository.save(saga);

        for (int i = saga.getCurrentStep(); i < saga.getSteps().size(); i++) {
            SagaStep step = saga.getSteps().get(i);
            saga.setCurrentStep(i);

            log.info("Executing saga step {} name={}", i, step.getName());
            step.setStatus(SagaStepStatus.EXECUTING);
            step.setStartedAt(Instant.now());
            sagaRepository.save(saga);

            StepExecutor executor = executors.get(step.getName());
            if (executor == null) {
                failSaga(saga, step, "No executor for step: " + step.getName());
                compensate(saga);
                return;
            }

            try {
                Map<String, Object> result = executor.execute(saga.getData());
                saga.getData().putAll(result); // Pass output to next step
                step.setStatus(SagaStepStatus.COMPLETED);
                step.setCompletedAt(Instant.now());
                sagaRepository.save(saga);
            } catch (Exception e) {
                log.warn("Saga step failed: {} error={}", step.getName(), e.getMessage());
                failSaga(saga, step, e.getMessage());
                compensate(saga);
                return;
            }
        }

        saga.setStatus(SagaStatus.COMPLETED);
        saga.setCompletedAt(Instant.now());
        sagaRepository.save(saga);
        log.info("Saga completed: {}", saga.getId());
    }

    @Transactional(propagation = Propagation.REQUIRES_NEW)
    public void compensate(Saga saga) {
        log.warn("Compensating saga: {}", saga.getId());
        saga.setStatus(SagaStatus.COMPENSATING);
        sagaRepository.save(saga);

        // Compensate in reverse order from the failed step
        List<SagaStep> completedSteps = saga.getSteps().stream()
            .filter(s -> s.getStatus() == SagaStepStatus.COMPLETED)
            .sorted(Comparator.comparingInt(SagaStep::getStepNumber).reversed())
            .toList();

        for (SagaStep step : completedSteps) {
            step.setStatus(SagaStepStatus.COMPENSATING);
            sagaRepository.save(saga);

            StepExecutor executor = executors.get(step.getName());
            if (executor == null) {
                log.error("No executor for compensation step: {}", step.getName());
                continue;
            }

            try {
                executor.compensate(saga.getData());
                step.setStatus(SagaStepStatus.COMPENSATED);
                step.setCompensatedAt(Instant.now());
            } catch (Exception e) {
                log.error("Compensation failed for step {}: {}", step.getName(), e.getMessage());
                step.setCompensationAttempts(step.getCompensationAttempts() + 1);
                // Background recovery job will retry
            }
            sagaRepository.save(saga);
        }

        saga.setStatus(SagaStatus.COMPENSATED);
        sagaRepository.save(saga);
    }

    private void failSaga(Saga saga, SagaStep step, String error) {
        step.setStatus(SagaStepStatus.FAILED);
        step.setError(error);
        saga.setStatus(SagaStatus.FAILED);
        saga.setError(error);
        sagaRepository.save(saga);
    }
}
```

### Transfer Saga Factory

```java
// saga/TransferSagaFactory.java
package com.yourbank.transaction.saga;

import com.yourbank.transaction.saga.domain.*;
import org.springframework.stereotype.Component;

import java.util.*;

@Component
public class TransferSagaFactory {

    public Saga createTransferSaga(TransferRequest request) {
        Saga saga = new Saga();
        saga.setId(UUID.randomUUID());
        saga.setType("internal_transfer");
        saga.setStatus(SagaStatus.INITIATED);

        saga.setData(new HashMap<>(Map.of(
            "from_account_id", request.getFromAccountId().toString(),
            "to_account_id",   request.getToAccountId().toString(),
            "amount",          request.getAmount().toPlainString(),
            "currency",        request.getCurrency(),
            "idempotency_key", request.getIdempotencyKey(),
            "user_id",         request.getUserId().toString()
        )));

        saga.setSteps(List.of(
            step(0, "validateAccounts"),
            step(1, "checkBalance"),
            step(2, "createHold"),
            step(3, "debitSource"),
            step(4, "creditDestination"),
            step(5, "releaseHold"),
            step(6, "completeTransaction")
        ));

        return saga;
    }

    private SagaStep step(int number, String name) {
        SagaStep s = new SagaStep();
        s.setStepNumber(number);
        s.setName(name);
        s.setStatus(SagaStepStatus.PENDING);
        return s;
    }
}
```

### Step Executor Examples

```java
// saga/steps/ValidateAccountsStep.java
package com.yourbank.transaction.saga.steps;

import com.yourbank.transaction.saga.StepExecutor;
import com.yourbank.transaction.client.AccountServiceClient;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Component;

import java.util.Map;

@Component("validateAccounts")  // bean name must match saga step name
@RequiredArgsConstructor
public class ValidateAccountsStep implements StepExecutor {

    private final AccountServiceClient accountClient;

    @Override
    public String stepName() { return "validateAccounts"; }

    @Override
    public Map<String, Object> execute(Map<String, Object> data) {
        String fromAccountId = (String) data.get("from_account_id");
        String toAccountId   = (String) data.get("to_account_id");
        String userId        = (String) data.get("user_id");

        var fromAccount = accountClient.getAccount(fromAccountId);
        if (!fromAccount.getUserId().toString().equals(userId)) {
            throw new IllegalStateException("Source account does not belong to user");
        }
        if (!"active".equals(fromAccount.getStatus())) {
            throw new IllegalStateException("Source account is not active: " + fromAccount.getStatus());
        }

        var toAccount = accountClient.getAccount(toAccountId);
        if (!"active".equals(toAccount.getStatus())) {
            throw new IllegalStateException("Destination account is not active");
        }

        return Map.of("from_account_validated", true, "to_account_validated", true);
    }

    @Override
    public void compensate(Map<String, Object> data) {
        // No compensation needed for read-only validation
    }
}
```

```java
// saga/steps/CreateHoldStep.java
@Component("createHold")
@RequiredArgsConstructor
public class CreateHoldStep implements StepExecutor {

    private final LedgerServiceClient ledgerClient;

    @Override
    public String stepName() { return "createHold"; }

    @Override
    public Map<String, Object> execute(Map<String, Object> data) {
        var hold = ledgerClient.createHold(
            (String) data.get("from_account_id"),
            (String) data.get("amount"),
            (String) data.get("currency"),
            "transfer_pending",
            (String) data.get("idempotency_key")
        );
        return Map.of("hold_id", hold.getHoldId());
    }

    @Override
    public void compensate(Map<String, Object> data) {
        String holdId = (String) data.get("hold_id");
        if (holdId != null) {
            ledgerClient.releaseHold(holdId);
        }
    }
}
```

```java
// saga/steps/DebitSourceStep.java
@Component("debitSource")
@RequiredArgsConstructor
public class DebitSourceStep implements StepExecutor {

    private final LedgerServiceClient ledgerClient;

    @Override
    public String stepName() { return "debitSource"; }

    @Override
    public Map<String, Object> execute(Map<String, Object> data) {
        String idempotencyKey = (String) data.get("idempotency_key");
        var entry = ledgerClient.createJournalEntry(
            idempotencyKey + "_debit",
            (String) data.get("from_account_id"),
            "debit",
            (String) data.get("amount"),
            (String) data.get("currency"),
            "Transfer debit"
        );
        return Map.of("debit_entry_id", entry.getJournalEntryId());
    }

    @Override
    public void compensate(Map<String, Object> data) {
        String entryId = (String) data.get("debit_entry_id");
        if (entryId != null) {
            // Compensating transaction: credit back the debited amount
            ledgerClient.createJournalEntry(
                (String) data.get("idempotency_key") + "_debit_reversal",
                (String) data.get("from_account_id"),
                "credit",
                (String) data.get("amount"),
                (String) data.get("currency"),
                "Transfer debit reversal - compensating transaction"
            );
        }
    }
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

A saga that dies mid-flight — the pod is killed, the JVM OOMs — leaves money in an
intermediate state. Nothing recovers it unless a job goes looking. This is the difference
between a saga that works in a demo and one that works in production.

```java
// saga/SagaRecoveryJob.java
package com.yourbank.transaction.saga;

@Component
public class SagaRecoveryJob {

    private static final Logger log = LoggerFactory.getLogger(SagaRecoveryJob.class);
    private static final Duration STUCK_THRESHOLD = Duration.ofMinutes(5);

    private final SagaRepository sagas;
    private final SagaOrchestrator orchestrator;
    private final MeterRegistry metrics;

    @Scheduled(fixedDelay = 60_000)          // every minute
    @SchedulerLock(name = "sagaRecovery")    // ShedLock: only one instance may run this
    public void recoverStuckSagas() {

        List<Saga> stuck = sagas.findStuck(Instant.now().minus(STUCK_THRESHOLD));
        metrics.gauge("saga_stuck_count", stuck.size());

        for (Saga saga : stuck) {
            log.warn("Recovering stuck saga id={} status={} step={}",
                    saga.getId(), saga.getStatus(), saga.getCurrentStep());

            try {
                switch (saga.getStatus()) {
                    // Resume forward from the last completed step
                    case EXECUTING    -> orchestrator.resume(saga);

                    // Compensation itself was interrupted - finish unwinding
                    case COMPENSATING -> orchestrator.compensate(saga);

                    // Compensation previously failed - retry it
                    case FAILED       -> orchestrator.compensate(saga);

                    default -> log.debug("Saga {} needs no recovery", saga.getId());
                }
            } catch (Exception e) {
                // One bad saga must never stop the others from being recovered
                log.error("Recovery failed for saga {}", saga.getId(), e);
                saga.incrementRecoveryAttempts();
                if (saga.getRecoveryAttempts() > 5) {
                    saga.flagForManualReview();
                    metrics.counter("saga_manual_review_total").increment();
                }
                sagas.save(saga);
            }
        }
    }
}
```

> **`@SchedulerLock` is not optional.** With three replicas running, three recovery jobs
> would try to resume the same saga simultaneously and you would compensate twice — which
> in a ledger means creating money. Use ShedLock, or a `SELECT ... FOR UPDATE SKIP LOCKED`
> claim on the row.

### Saga Timeout Handling

```java
// saga/SagaOrchestrator.java

private static final Duration SAGA_TIMEOUT = Duration.ofSeconds(30);

public Transaction executeWithTimeout(Saga saga) {
    CompletableFuture<Transaction> future =
            CompletableFuture.supplyAsync(() -> execute(saga), sagaExecutor);

    try {
        return future.orTimeout(SAGA_TIMEOUT.toSeconds(), TimeUnit.SECONDS).join();

    } catch (CompletionException e) {
        if (e.getCause() instanceof TimeoutException) {
            log.error("Saga {} timed out after {}", saga.getId(), SAGA_TIMEOUT);
            saga.fail("saga timed out");
            sagas.save(saga);
            compensate(saga);            // must run outside the timed-out scope
            throw new SagaTimeoutException(saga.getId());
        }
        throw e;
    }
}
```

> **The ambiguity trap**: a timeout does not tell you the step did not happen — only that
> you did not hear back. Before compensating a step that crossed a service boundary, query
> it by idempotency key to find out whether it actually completed. Compensating a step that
> never ran is just as damaging as failing to compensate one that did.

---

## Event-Based Saga (Alternative)

For systems preferring choreography. Note there is no coordinator — each participant
reacts to events and emits the next one. That is the appeal, and also the problem: no
single place tells you where a transfer is.

```java
// saga/TransferSagaParticipant.java
package com.yourbank.transaction.saga;

@Component
public class TransferSagaParticipant {

    private static final Logger log =
            LoggerFactory.getLogger(TransferSagaParticipant.class);

    private final LedgerService ledgerService;
    private final TransactionService transactionService;
    private final KafkaTemplate<String, Object> kafka;

    @KafkaListener(topics = "banking.transfer.initiated")
    public void onTransferInitiated(TransferInitiatedEvent event) {
        try {
            Hold hold = ledgerService.createHold(
                    event.fromAccountId(), event.amount(),
                    idempotencyKey(event, "create_hold"));

            kafka.send("banking.transfer.hold_created",
                    event.userId().toString(),
                    new HoldCreatedEvent(event.transferId(), hold.getId()));

        } catch (Exception e) {
            log.error("Hold failed for transfer {}", event.transferId(), e);
            kafka.send("banking.transfer.failed", event.userId().toString(),
                    new TransferFailedEvent(event.transferId(), e.getMessage(), "create_hold"));
        }
    }

    @KafkaListener(topics = "banking.transfer.hold_created")
    public void onHoldCreated(HoldCreatedEvent event) {
        try {
            ledgerService.debit(event.fromAccountId(), event.amount(),
                    idempotencyKey(event, "debit"));

            kafka.send("banking.transfer.debited", event.userId().toString(),
                    new TransferDebitedEvent(event.transferId()));

        } catch (Exception e) {
            // Compensate locally, then announce the failure
            ledgerService.releaseHold(event.holdId());
            kafka.send("banking.transfer.failed", event.userId().toString(),
                    new TransferFailedEvent(event.transferId(), e.getMessage(), "debit"));
        }
    }

    @KafkaListener(topics = "banking.transfer.failed")
    public void onTransferFailed(TransferFailedEvent event) {
        // Compensate everything that had already succeeded before this step
        switch (event.step()) {
            case "credit" -> {
                ledgerService.credit(event.fromAccountId(), event.amount(),
                        idempotencyKey(event, "reverse_debit"));
                ledgerService.releaseHold(event.holdId());
            }
            case "debit"       -> ledgerService.releaseHold(event.holdId());
            case "create_hold" -> { /* nothing had succeeded yet */ }
            default -> log.error("Unknown failure step '{}' for transfer {} "
                               + "- MANUAL REVIEW", event.step(), event.transferId());
        }

        transactionService.markFailed(event.transferId(), event.reason());
    }

    /** Stable per saga *and* per step, so a redelivery is a no-op rather than a repeat. */
    private String idempotencyKey(SagaEvent event, String step) {
        return event.transferId() + "_" + step;
    }
}
```

**Why this project uses orchestration instead** (see `DECISION.md`): with choreography,
answering "where is transfer X right now?" means reading six services' logs, and the
compensation logic is smeared across every participant — as the `onTransferFailed` switch
above shows. Orchestration keeps both in one file you can read.

---

## Best Practices

### 1. Make Steps Idempotent
Each step must be idempotent in case of retries. Derive the key from the saga and step so
it is identical on every retry — a random UUID here defeats the entire mechanism:

```java
JournalEntry entry = ledgerClient.createJournalEntry(CreateJournalEntryRequest.builder()
        .idempotencyKey(saga.getId() + "_step_" + stepNumber)   // stable across retries
        .transactionId(saga.getTransactionId())
        .amount(saga.getAmount())
        .build());
```

### 2. Log Every State Change
```java
log.info("Saga state changed sagaId={} from={} to={} step={}",
        saga.getId(), oldStatus, newStatus, saga.getCurrentStep());
```

Use structured logging (`logstash-logback-encoder`) so these are queryable in ELK, and
always include the trace id so the saga joins up with the rest of the request in Jaeger.

### 3. Use Timeouts
Every outbound call needs one. A step with no timeout is a saga that can hang forever:

```java
@Bean
public RestClient ledgerClient() {
    return RestClient.builder()
            .requestFactory(ClientHttpRequestFactoryBuilder.simple()
                    .withCustomizer(f -> {
                        f.setConnectTimeout(Duration.ofSeconds(2));
                        f.setReadTimeout(Duration.ofSeconds(5));
                    }).build())
            .build();
}
```

### 4. Handle Partial Failures
If compensation fails, don't lose track of it:

```java
step.incrementCompensationAttempts();
step.setLastCompensationError(e.getMessage());
step.setStatus(StepStatus.COMPENSATION_FAILED);
sagas.save(saga);
// The recovery job above will retry; after N attempts it flags for manual review.
```

A saga stuck in `COMPENSATION_FAILED` means money is in an inconsistent state right now.
Alert on it — `saga_compensation_failed_total > 0` is a page, not a dashboard tile.

### 5. Avoid Long-Running Sagas
- Set a maximum duration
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

