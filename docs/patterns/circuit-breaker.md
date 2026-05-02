# Circuit Breaker Pattern

## Overview

The Circuit Breaker pattern prevents cascade failures in distributed systems. When a service starts failing, the circuit breaker "trips" and stops making calls to that service, allowing it to recover. Without this pattern, a single failing service can bring down your entire banking system.

---

## The Problem

```
Without Circuit Breaker:
┌─────────────────────────────────────────────────────────────────────────┐
│                                                                          │
│  API Gateway → Transaction Svc → Ledger Svc (DOWN) ← retrying...        │
│       ↑              ↑                                                   │
│       │              │                                                   │
│   Requests       Threads                                                 │
│   pile up        exhausted                                               │
│       │              │                                                   │
│       ▼              ▼                                                   │
│   GATEWAY        TRANSACTION                                             │
│    DOWN!           DOWN!                                                 │
│                                                                          │
│   Result: One service failure → Complete system outage                  │
└─────────────────────────────────────────────────────────────────────────┘
```

```
With Circuit Breaker:
┌─────────────────────────────────────────────────────────────────────────┐
│                                                                          │
│  API Gateway → Transaction Svc ──X──→ Ledger Svc (DOWN)                 │
│       │              │          │                                        │
│       │              │     Circuit OPEN                                  │
│       │              │     (fast fail)                                   │
│       │              │          │                                        │
│       │              │          ▼                                        │
│       │              └──→ Return cached balance / fallback               │
│       │                                                                  │
│   Still serving        Still serving                                     │
│   other requests!      other operations!                                 │
│                                                                          │
│   Result: Graceful degradation, system stays up                         │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## Circuit Breaker States

```
                    ┌─────────────────────────────────────────┐
                    │                                         │
                    │              CLOSED                     │
                    │         (Normal operation)              │
                    │                                         │
                    │    Failure threshold exceeded?          │
                    └─────────────────┬───────────────────────┘
                                      │ Yes
                                      ▼
                    ┌─────────────────────────────────────────┐
                    │                                         │
                    │               OPEN                      │
                    │       (Failing fast, no calls)          │
                    │                                         │
                    │         Wait timeout elapsed?           │
                    └─────────────────┬───────────────────────┘
                                      │ Yes
                                      ▼
                    ┌─────────────────────────────────────────┐
                    │                                         │
                    │            HALF-OPEN                    │
                    │      (Testing if service recovered)     │
                    │                                         │
                    │   ┌─────────────────────────────────┐   │
                    │   │  Test request succeeds?         │   │
                    │   │  Yes → Go to CLOSED             │   │
                    │   │  No  → Go back to OPEN          │   │
                    │   └─────────────────────────────────┘   │
                    └─────────────────────────────────────────┘
```

### State Definitions

| State | Behavior | Transition To |
|-------|----------|---------------|
| **CLOSED** | All requests pass through normally | OPEN (when failure threshold hit) |
| **OPEN** | All requests fail immediately (fast fail) | HALF-OPEN (after timeout) |
| **HALF-OPEN** | Limited requests allowed to test recovery | CLOSED (on success) or OPEN (on failure) |

---

## Implementation with Resilience4j (Spring Boot)

Resilience4j is the standard circuit breaker library for Spring Boot. There is no need to implement circuit breaker logic manually.

### Maven Dependency

```xml
<dependency>
    <groupId>io.github.resilience4j</groupId>
    <artifactId>resilience4j-spring-boot3</artifactId>
    <version>2.2.0</version>
</dependency>
<dependency>
    <groupId>org.springframework.boot</groupId>
    <artifactId>spring-boot-starter-aop</artifactId>
</dependency>
```

### Configuration

```yaml
# application.yml
resilience4j:
  circuitbreaker:
    instances:
      ledger-service:
        failure-rate-threshold: 50           # Open at 50% failure rate
        slow-call-rate-threshold: 50         # Also count slow calls as failures
        slow-call-duration-threshold: 2s
        wait-duration-in-open-state: 30s
        permitted-number-of-calls-in-half-open-state: 3
        sliding-window-type: COUNT_BASED
        sliding-window-size: 10
        minimum-number-of-calls: 5
        record-exceptions:
          - java.io.IOException
          - java.util.concurrent.TimeoutException
          - io.grpc.StatusRuntimeException
        ignore-exceptions:
          - com.yourbank.exception.BusinessException

      payment-provider:
        failure-rate-threshold: 30           # Stricter for payment
        wait-duration-in-open-state: 60s
        permitted-number-of-calls-in-half-open-state: 2

      notification-service:
        failure-rate-threshold: 70           # More lenient for non-critical
        wait-duration-in-open-state: 15s

  retry:
    instances:
      ledger-service:
        max-attempts: 3
        wait-duration: 500ms
        exponential-backoff-multiplier: 2
        retry-exceptions:
          - io.grpc.StatusRuntimeException

  timelimiter:
    instances:
      payment-provider:
        timeout-duration: 5s
```

### Annotation-Based Usage

```java
// service/PaymentService.java
@Service
@RequiredArgsConstructor
@Slf4j
public class PaymentService {

    private final PaymentProvider paymentProvider;

    @CircuitBreaker(name = "payment-provider", fallbackMethod = "processPaymentFallback")
    @Retry(name = "payment-provider")
    @TimeLimiter(name = "payment-provider")
    public CompletableFuture<PaymentResponse> processPayment(PaymentRequest request) {
        return CompletableFuture.supplyAsync(() -> paymentProvider.process(request));
    }

    // Fallback must have same return type and accept the exception as last parameter
    private CompletableFuture<PaymentResponse> processPaymentFallback(
            PaymentRequest request, Exception e) {
        log.error("Payment provider failed, queuing for retry: {}", e.getMessage());
        return CompletableFuture.completedFuture(PaymentResponse.builder()
                .status(PaymentStatus.PENDING)
                .message("Payment queued for processing")
                .build());
    }
}
```

### Programmatic Usage with Cached Fallback

```java
// grpc/client/LedgerGrpcClient.java
@Service
@RequiredArgsConstructor
@Slf4j
public class LedgerGrpcClient {

    @GrpcClient("ledger-service")
    private LedgerServiceGrpc.LedgerServiceBlockingStub ledgerStub;

    private final CircuitBreakerRegistry circuitBreakerRegistry;
    private final StringRedisTemplate redisTemplate;
    private final ObjectMapper objectMapper;

    public Balance getBalance(UUID accountId) {
        CircuitBreaker cb = circuitBreakerRegistry.circuitBreaker("ledger-service");

        try {
            return cb.executeSupplier(() -> {
                GetBalanceResponse resp = ledgerStub
                    .withDeadlineAfter(5, TimeUnit.SECONDS)
                    .getBalance(GetBalanceRequest.newBuilder()
                            .setAccountId(accountId.toString())
                            .build());
                Balance balance = Balance.fromProto(resp);
                cacheBalance(accountId, balance);
                return balance;
            });
        } catch (CallNotPermittedException e) {
            log.warn("Circuit breaker open for ledger-service, using cached balance");
            return getCachedBalance(accountId)
                    .orElseThrow(() -> new ServiceUnavailableException("Ledger service unavailable"));
        }
    }

    private void cacheBalance(UUID accountId, Balance balance) {
        try {
            redisTemplate.opsForValue().set(
                "balance:" + accountId,
                objectMapper.writeValueAsString(balance),
                Duration.ofMinutes(5));
        } catch (JsonProcessingException ignored) {}
    }

    private Optional<Balance> getCachedBalance(UUID accountId) {
        String cached = redisTemplate.opsForValue().get("balance:" + accountId);
        if (cached == null) return Optional.empty();
        try {
            return Optional.of(objectMapper.readValue(cached, Balance.class));
        } catch (JsonProcessingException e) {
            return Optional.empty();
        }
    }
}
```

### State Change Listener (for Alerting)

```java
// config/ResilienceConfig.java
@Configuration
@RequiredArgsConstructor
@Slf4j
public class ResilienceConfig {

    private final MeterRegistry meterRegistry;

    @Bean
    public CircuitBreakerRegistry circuitBreakerRegistry() {
        CircuitBreakerRegistry registry = CircuitBreakerRegistry.ofDefaults();

        registry.getEventPublisher().onEntryAdded(event -> {
            CircuitBreaker cb = event.getAddedEntry();
            cb.getEventPublisher().onStateTransition(transition -> {
                String name = transition.getCircuitBreakerName();
                String from = transition.getStateTransition().getFromState().name();
                String to = transition.getStateTransition().getToState().name();
                log.warn("Circuit breaker {} transitioned {} → {}", name, from, to);

                // Expose to Prometheus
                meterRegistry.gauge("circuit_breaker_state",
                        Tags.of("name", name),
                        transition.getStateTransition().getToState().ordinal());
            });
        });

        return registry;
    }
}
```

---

## Circuit Breaker per Service

Each external service should have its own circuit breaker, configured by criticality in `application.yml`. The names in `@CircuitBreaker(name = "...")` annotations must match the instance names in `resilience4j.circuitbreaker.instances`.

```yaml
# application.yml — per-service circuit breaker instances
resilience4j:
  circuitbreaker:
    instances:
      ledger-service:
        failure-rate-threshold: 50
        wait-duration-in-open-state: 30s
      account-service:
        failure-rate-threshold: 50
        wait-duration-in-open-state: 30s
      payment-provider:
        failure-rate-threshold: 30      # Stricter for payment
        wait-duration-in-open-state: 60s
      notification-service:
        failure-rate-threshold: 70      # More lenient for non-critical
        wait-duration-in-open-state: 15s
      audit-service:
        failure-rate-threshold: 80      # Very lenient for audit writes
        wait-duration-in-open-state: 10s
```

---

## Fallback Strategies

### 1. Return Cached Data

```java
// In LedgerGrpcClient — fallback to Redis cached balance
@CircuitBreaker(name = "ledger-service", fallbackMethod = "getCachedBalance")
public Balance getBalance(UUID accountId) {
    return Balance.fromProto(ledgerStub.getBalance(
        GetBalanceRequest.newBuilder().setAccountId(accountId.toString()).build()));
}

private Balance getCachedBalance(UUID accountId, Exception e) {
    log.warn("Ledger CB open, using cached balance for {}: {}", accountId, e.getMessage());
    return Optional.ofNullable(redisTemplate.opsForValue().get("balance:" + accountId))
            .map(json -> parseBalance(json))
            .orElseThrow(() -> new ServiceUnavailableException("Ledger unavailable, no cached balance"));
}
```

### 2. Queue for Later Delivery

```java
// In NotificationGrpcClient — queue notification when CB is open
@CircuitBreaker(name = "notification-service", fallbackMethod = "queueNotification")
public void sendNotification(NotificationRequest request) {
    notificationStub.send(request.toProto());
}

private void queueNotification(NotificationRequest request, Exception e) {
    log.warn("Notification CB open, queuing: {}", e.getMessage());
    kafkaTemplate.send("banking.notification.retry", request);
}
```

### 3. Secondary Provider Fallback

```java
// In PaymentService — try secondary provider when primary CB is open
@CircuitBreaker(name = "stripe-provider", fallbackMethod = "processWithSecondaryProvider")
public PaymentResult processWithPrimaryProvider(PaymentRequest request) {
    return stripeProvider.process(request);
}

@CircuitBreaker(name = "plaid-provider", fallbackMethod = "rejectPayment")
private PaymentResult processWithSecondaryProvider(PaymentRequest request, Exception e) {
    log.warn("Primary provider CB open, trying secondary: {}", e.getMessage());
    return plaidProvider.process(request);
}

private PaymentResult rejectPayment(PaymentRequest request, Exception e) {
    log.error("Both payment providers unavailable: {}", e.getMessage());
    return PaymentResult.pending("All payment providers temporarily unavailable");
}
```

### 4. Graceful Degradation

```java
// Return partial response when non-critical enrichment fails
@Transactional(readOnly = true)
public TransactionDetailResponse getTransactionDetails(UUID transactionId) {
    // Core data — must succeed
    Transaction txn = transactionRepository.findById(transactionId)
            .orElseThrow(() -> new TransactionNotFoundException(transactionId));

    TransactionDetailResponse.Builder builder = TransactionDetailResponse.builder()
            .transaction(txn);

    // Enrichment — circuit breaker with graceful degradation
    try {
        Balance balance = ledgerClient.getBalance(txn.getFromAccountId());
        builder.currentBalance(balance);
    } catch (Exception e) {
        log.warn("Could not enrich with balance: {}", e.getMessage());
        builder.balanceUnavailable(true);
    }

    try {
        Account account = accountClient.getAccount(txn.getFromAccountId());
        builder.accountName(account.getNickname());
    } catch (Exception e) {
        log.warn("Could not enrich with account name: {}", e.getMessage());
        builder.accountName("Account " + txn.getFromAccountId().toString().substring(0, 8));
    }

    return builder.build();
}
```

---

## Configuration by Service Criticality

| Service | Failure Threshold | Timeout | Fallback Strategy |
|---------|-------------------|---------|-------------------|
| **Ledger** | 50% / 10 calls | 30s | Cached balance |
| **Account** | 50% / 10 calls | 30s | Cached account info |
| **Payment** | 30% / 5 calls | 60s | Secondary provider |
| **Notification** | 70% / 20 calls | 15s | Queue for retry |
| **Audit** | 80% / 20 calls | 10s | Local buffer |

---

## Monitoring Circuit Breakers

### Metrics to Track

| Metric | Type | Description |
|--------|------|-------------|
| `circuit_breaker_state` | Gauge | Current state (0=closed, 1=open, 2=half-open) |
| `circuit_breaker_calls_total` | Counter | Total calls by result |
| `circuit_breaker_open_duration_seconds` | Histogram | Time spent in open state |
| `circuit_breaker_failures_total` | Counter | Failure count |

### Alerting Rules

```yaml
# prometheus/alerts.yml
groups:
  - name: circuit_breakers
    rules:
      - alert: CircuitBreakerOpen
        expr: circuit_breaker_state == 1
        for: 1m
        labels:
          severity: warning
        annotations:
          summary: "Circuit breaker {{ $labels.circuit }} is OPEN"
          description: "The circuit breaker for {{ $labels.circuit }} has been open for more than 1 minute"
      
      - alert: CircuitBreakerFlapping
        expr: changes(circuit_breaker_state[5m]) > 4
        labels:
          severity: warning
        annotations:
          summary: "Circuit breaker {{ $labels.circuit }} is flapping"
          description: "The circuit breaker state has changed more than 4 times in 5 minutes"
```

---

## Best Practices

### 1. Don't Circuit Break on Client Errors (4xx)

```yaml
# application.yml — ignore 4xx gRPC status codes (client's fault, not service failure)
resilience4j:
  circuitbreaker:
    instances:
      ledger-service:
        ignore-exceptions:
          - com.yourbank.exception.BusinessException   # maps to gRPC INVALID_ARGUMENT
          - com.yourbank.exception.NotFoundException   # maps to gRPC NOT_FOUND
        record-exceptions:
          - io.grpc.StatusRuntimeException             # records server/network errors
```

### 2. Use Bulkhead Pattern Together

Resilience4j's `@Bulkhead` limits concurrent calls to prevent thread exhaustion:

```yaml
resilience4j:
  bulkhead:
    instances:
      ledger-service:
        max-concurrent-calls: 20
        max-wait-duration: 100ms
```

```java
@CircuitBreaker(name = "ledger-service", fallbackMethod = "getBalanceFallback")
@Bulkhead(name = "ledger-service", type = Bulkhead.Type.SEMAPHORE)
public Balance getBalance(UUID accountId) {
    return Balance.fromProto(ledgerStub.getBalance(...));
}
```

### 3. Log State Changes

State change logging is wired in `ResilienceConfig` (see above). Use Prometheus alerts to page on-call:

```yaml
# prometheus/alerts.yml
groups:
  - name: circuit_breakers
    rules:
      - alert: CircuitBreakerOpen
        expr: resilience4j_circuitbreaker_state{state="open"} == 1
        for: 1m
        labels:
          severity: warning
        annotations:
          summary: "Circuit breaker {{ $labels.name }} is OPEN for > 1 minute"
```

### 4. Test Circuit Breaker Behavior

```java
// CircuitBreakerTest.java
@SpringBootTest
class CircuitBreakerTest {

    @Autowired
    CircuitBreakerRegistry registry;

    @Autowired
    LedgerGrpcClient ledgerClient;

    @MockBean
    LedgerServiceGrpc.LedgerServiceBlockingStub ledgerStub;

    @Test
    void circuitBreaker_opensAfterConsecutiveFailures() {
        // Force failures to open the circuit
        when(ledgerStub.getBalance(any()))
                .thenThrow(new StatusRuntimeException(Status.UNAVAILABLE));

        CircuitBreaker cb = registry.circuitBreaker("ledger-service");

        // Trigger minimum-number-of-calls failures
        for (int i = 0; i < 10; i++) {
            try { ledgerClient.getBalance(UUID.randomUUID()); } catch (Exception ignored) {}
        }

        assertThat(cb.getState()).isEqualTo(CircuitBreaker.State.OPEN);
    }

    @Test
    void circuitBreaker_returnsFallbackWhenOpen() {
        CircuitBreaker cb = registry.circuitBreaker("ledger-service");
        cb.transitionToOpenState();

        // Should return cached balance from fallback, not throw
        assertThatNoException().isThrownBy(
                () -> ledgerClient.getBalance(UUID.randomUUID()));
    }
}
```

