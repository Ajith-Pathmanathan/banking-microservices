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

## Implementation in Go

### Basic Circuit Breaker

```go
// circuitbreaker/circuitbreaker.go
package circuitbreaker

import (
    "errors"
    "sync"
    "time"
)

var (
    ErrCircuitOpen = errors.New("circuit breaker is open")
)

type State int

const (
    StateClosed State = iota
    StateOpen
    StateHalfOpen
)

type CircuitBreaker struct {
    name          string
    maxFailures   int
    timeout       time.Duration
    halfOpenMax   int
    
    mu            sync.RWMutex
    state         State
    failures      int
    successes     int
    lastFailure   time.Time
    halfOpenCalls int
}

type Config struct {
    Name            string
    MaxFailures     int           // Failures before opening
    Timeout         time.Duration // Time before trying half-open
    HalfOpenMaxCalls int          // Calls allowed in half-open
}

func New(cfg Config) *CircuitBreaker {
    return &CircuitBreaker{
        name:        cfg.Name,
        maxFailures: cfg.MaxFailures,
        timeout:     cfg.Timeout,
        halfOpenMax: cfg.HalfOpenMaxCalls,
        state:       StateClosed,
    }
}

func (cb *CircuitBreaker) Execute(fn func() error) error {
    if !cb.allowRequest() {
        return ErrCircuitOpen
    }
    
    err := fn()
    
    cb.recordResult(err)
    
    return err
}

func (cb *CircuitBreaker) allowRequest() bool {
    cb.mu.Lock()
    defer cb.mu.Unlock()
    
    switch cb.state {
    case StateClosed:
        return true
        
    case StateOpen:
        // Check if timeout has passed
        if time.Since(cb.lastFailure) > cb.timeout {
            cb.toHalfOpen()
            return true
        }
        return false
        
    case StateHalfOpen:
        // Limit calls in half-open state
        if cb.halfOpenCalls < cb.halfOpenMax {
            cb.halfOpenCalls++
            return true
        }
        return false
    }
    
    return false
}

func (cb *CircuitBreaker) recordResult(err error) {
    cb.mu.Lock()
    defer cb.mu.Unlock()
    
    if err != nil {
        cb.onFailure()
    } else {
        cb.onSuccess()
    }
}

func (cb *CircuitBreaker) onFailure() {
    cb.failures++
    cb.lastFailure = time.Now()
    
    switch cb.state {
    case StateClosed:
        if cb.failures >= cb.maxFailures {
            cb.toOpen()
        }
    case StateHalfOpen:
        cb.toOpen()
    }
}

func (cb *CircuitBreaker) onSuccess() {
    switch cb.state {
    case StateClosed:
        cb.failures = 0
    case StateHalfOpen:
        cb.successes++
        if cb.successes >= cb.halfOpenMax {
            cb.toClosed()
        }
    }
}

func (cb *CircuitBreaker) toOpen() {
    cb.state = StateOpen
    cb.failures = 0
    cb.successes = 0
}

func (cb *CircuitBreaker) toHalfOpen() {
    cb.state = StateHalfOpen
    cb.halfOpenCalls = 0
    cb.successes = 0
}

func (cb *CircuitBreaker) toClosed() {
    cb.state = StateClosed
    cb.failures = 0
    cb.successes = 0
    cb.halfOpenCalls = 0
}

func (cb *CircuitBreaker) State() State {
    cb.mu.RLock()
    defer cb.mu.RUnlock()
    return cb.state
}
```

### Enhanced Circuit Breaker with Metrics

```go
// circuitbreaker/enhanced.go
package circuitbreaker

import (
    "context"
    "time"
    
    "github.com/prometheus/client_golang/prometheus"
)

type EnhancedCircuitBreaker struct {
    *CircuitBreaker
    
    // Metrics
    requestsTotal    *prometheus.CounterVec
    stateGauge       prometheus.Gauge
    latencyHistogram prometheus.Histogram
    
    // Callbacks
    onStateChange func(from, to State)
    
    // Fallback
    fallback func(ctx context.Context) (interface{}, error)
}

type EnhancedConfig struct {
    Config
    OnStateChange func(from, to State)
    Fallback      func(ctx context.Context) (interface{}, error)
}

func NewEnhanced(cfg EnhancedConfig) *EnhancedCircuitBreaker {
    ecb := &EnhancedCircuitBreaker{
        CircuitBreaker: New(cfg.Config),
        onStateChange:  cfg.OnStateChange,
        fallback:       cfg.Fallback,
    }
    
    ecb.initMetrics(cfg.Name)
    
    return ecb
}

func (ecb *EnhancedCircuitBreaker) initMetrics(name string) {
    ecb.requestsTotal = prometheus.NewCounterVec(
        prometheus.CounterOpts{
            Name: "circuit_breaker_requests_total",
            Help: "Total requests by circuit breaker",
        },
        []string{"circuit", "result"},
    )
    
    ecb.stateGauge = prometheus.NewGauge(
        prometheus.GaugeOpts{
            Name:        "circuit_breaker_state",
            Help:        "Current state (0=closed, 1=open, 2=half-open)",
            ConstLabels: prometheus.Labels{"circuit": name},
        },
    )
    
    ecb.latencyHistogram = prometheus.NewHistogram(
        prometheus.HistogramOpts{
            Name:        "circuit_breaker_latency_seconds",
            Help:        "Request latency",
            ConstLabels: prometheus.Labels{"circuit": name},
            Buckets:     []float64{.005, .01, .025, .05, .1, .25, .5, 1, 2.5, 5},
        },
    )
    
    prometheus.MustRegister(ecb.requestsTotal, ecb.stateGauge, ecb.latencyHistogram)
}

func (ecb *EnhancedCircuitBreaker) ExecuteWithFallback(
    ctx context.Context,
    fn func(ctx context.Context) (interface{}, error),
) (interface{}, error) {
    start := time.Now()
    
    if !ecb.allowRequest() {
        ecb.requestsTotal.WithLabelValues(ecb.name, "circuit_open").Inc()
        
        if ecb.fallback != nil {
            return ecb.fallback(ctx)
        }
        return nil, ErrCircuitOpen
    }
    
    result, err := fn(ctx)
    
    ecb.latencyHistogram.Observe(time.Since(start).Seconds())
    ecb.recordResult(err)
    ecb.stateGauge.Set(float64(ecb.state))
    
    if err != nil {
        ecb.requestsTotal.WithLabelValues(ecb.name, "failure").Inc()
        
        // Try fallback on failure
        if ecb.fallback != nil {
            return ecb.fallback(ctx)
        }
        return nil, err
    }
    
    ecb.requestsTotal.WithLabelValues(ecb.name, "success").Inc()
    return result, nil
}
```

---

## Using Sony's gobreaker Library

For production, use battle-tested libraries:

```go
// client/ledger_client.go
package client

import (
    "context"
    "time"
    
    "github.com/sony/gobreaker"
)

type LedgerClient struct {
    grpcClient LedgerServiceClient
    cb         *gobreaker.CircuitBreaker
}

func NewLedgerClient(grpcClient LedgerServiceClient) *LedgerClient {
    settings := gobreaker.Settings{
        Name:        "ledger-service",
        MaxRequests: 3,                    // Max requests in half-open
        Interval:    10 * time.Second,     // Interval to clear counts
        Timeout:     30 * time.Second,     // Time in open state
        ReadyToTrip: func(counts gobreaker.Counts) bool {
            // Open when failure ratio > 50% with at least 10 requests
            failureRatio := float64(counts.TotalFailures) / float64(counts.Requests)
            return counts.Requests >= 10 && failureRatio >= 0.5
        },
        OnStateChange: func(name string, from, to gobreaker.State) {
            log.Printf("Circuit breaker %s: %s -> %s", name, from, to)
            // Emit metric
            circuitBreakerState.WithLabelValues(name).Set(float64(to))
        },
        IsSuccessful: func(err error) bool {
            // Only count certain errors as failures
            if err == nil {
                return true
            }
            // Don't count client errors (4xx) as circuit breaker failures
            if isClientError(err) {
                return true
            }
            return false
        },
    }
    
    return &LedgerClient{
        grpcClient: grpcClient,
        cb:         gobreaker.NewCircuitBreaker(settings),
    }
}

func (c *LedgerClient) GetBalance(ctx context.Context, accountID string) (*Balance, error) {
    result, err := c.cb.Execute(func() (interface{}, error) {
        return c.grpcClient.GetBalance(ctx, &GetBalanceRequest{
            AccountId: accountID,
        })
    })
    
    if err != nil {
        if errors.Is(err, gobreaker.ErrOpenState) {
            // Return cached value or error
            return c.getCachedBalance(accountID)
        }
        return nil, err
    }
    
    balance := result.(*Balance)
    c.cacheBalance(accountID, balance)
    
    return balance, nil
}

func (c *LedgerClient) getCachedBalance(accountID string) (*Balance, error) {
    // Try to return cached value
    cached, err := c.cache.Get(ctx, "balance:"+accountID)
    if err == nil {
        return cached, nil
    }
    
    return nil, fmt.Errorf("ledger service unavailable and no cached balance")
}
```

---

## Spring Boot Implementation with Resilience4j

```kotlin
// config/ResilienceConfig.kt
@Configuration
class ResilienceConfig {
    
    @Bean
    fun ledgerCircuitBreaker(registry: CircuitBreakerRegistry): CircuitBreaker {
        val config = CircuitBreakerConfig.custom()
            .failureRateThreshold(50f)              // Open at 50% failure rate
            .slowCallRateThreshold(50f)             // Also open on slow calls
            .slowCallDurationThreshold(Duration.ofSeconds(2))
            .waitDurationInOpenState(Duration.ofSeconds(30))
            .permittedNumberOfCallsInHalfOpenState(3)
            .slidingWindowType(SlidingWindowType.COUNT_BASED)
            .slidingWindowSize(10)
            .minimumNumberOfCalls(5)
            .recordExceptions(IOException::class.java, TimeoutException::class.java)
            .ignoreExceptions(BusinessException::class.java)
            .build()
        
        return registry.circuitBreaker("ledger-service", config)
    }
}
```

```kotlin
// client/LedgerClient.kt
@Service
class LedgerClient(
    private val webClient: WebClient,
    @Qualifier("ledgerCircuitBreaker") private val circuitBreaker: CircuitBreaker,
    private val redisTemplate: RedisTemplate<String, Balance>
) {
    
    private val logger = LoggerFactory.getLogger(LedgerClient::class.java)
    
    suspend fun getBalance(accountId: String): Balance {
        return try {
            circuitBreaker.executeSupplier {
                runBlocking {
                    webClient.get()
                        .uri("/v1/balances/$accountId")
                        .retrieve()
                        .awaitBody<Balance>()
                        .also { cacheBalance(accountId, it) }
                }
            }
        } catch (e: CallNotPermittedException) {
            logger.warn("Circuit breaker open for ledger service, using cached balance")
            getCachedBalance(accountId)
                ?: throw ServiceUnavailableException("Ledger service unavailable")
        }
    }
    
    private fun cacheBalance(accountId: String, balance: Balance) {
        redisTemplate.opsForValue().set(
            "balance:$accountId",
            balance,
            Duration.ofMinutes(5)
        )
    }
    
    private fun getCachedBalance(accountId: String): Balance? {
        return redisTemplate.opsForValue().get("balance:$accountId")
    }
}
```

```kotlin
// Using annotations
@Service
class PaymentService(
    private val paymentProvider: PaymentProvider
) {
    
    @CircuitBreaker(name = "payment-provider", fallbackMethod = "processPaymentFallback")
    @Retry(name = "payment-provider")
    @TimeLimiter(name = "payment-provider")
    suspend fun processPayment(request: PaymentRequest): PaymentResponse {
        return paymentProvider.process(request)
    }
    
    private fun processPaymentFallback(request: PaymentRequest, e: Exception): PaymentResponse {
        logger.error("Payment provider failed, returning pending status", e)
        return PaymentResponse(
            status = PaymentStatus.PENDING,
            message = "Payment queued for processing"
        )
    }
}
```

---

## Circuit Breaker per Service

Each external service should have its own circuit breaker:

```go
// client/clients.go
package client

type ServiceClients struct {
    Ledger      *LedgerClient
    Account     *AccountClient
    Payment     *PaymentClient
    Notification *NotificationClient
}

func NewServiceClients(cfg Config) *ServiceClients {
    return &ServiceClients{
        Ledger: NewLedgerClient(
            newGRPCClient(cfg.LedgerURL),
            circuitBreakerConfig{
                Name:        "ledger",
                MaxFailures: 5,
                Timeout:     30 * time.Second,
            },
        ),
        Account: NewAccountClient(
            newGRPCClient(cfg.AccountURL),
            circuitBreakerConfig{
                Name:        "account",
                MaxFailures: 5,
                Timeout:     30 * time.Second,
            },
        ),
        Payment: NewPaymentClient(
            newHTTPClient(cfg.PaymentURL),
            circuitBreakerConfig{
                Name:        "payment",
                MaxFailures: 3,     // Stricter for payment
                Timeout:     60 * time.Second,
            },
        ),
        Notification: NewNotificationClient(
            newGRPCClient(cfg.NotificationURL),
            circuitBreakerConfig{
                Name:        "notification",
                MaxFailures: 10,    // More lenient for non-critical
                Timeout:     15 * time.Second,
            },
        ),
    }
}
```

---

## Fallback Strategies

### 1. Return Cached Data
```go
func (c *LedgerClient) getBalanceWithFallback(accountID string) (*Balance, error) {
    result, err := c.cb.Execute(func() (interface{}, error) {
        return c.grpcClient.GetBalance(ctx, accountID)
    })
    
    if err != nil {
        // Return cached balance (may be slightly stale)
        return c.cache.Get("balance:" + accountID)
    }
    
    return result.(*Balance), nil
}
```

### 2. Return Default Value
```go
func (c *NotificationClient) sendWithFallback(notif *Notification) error {
    err := c.cb.Execute(func() error {
        return c.send(notif)
    })
    
    if err != nil {
        // Queue for later delivery
        return c.queue.Push(notif)
    }
    
    return nil
}
```

### 3. Alternative Service
```go
func (c *PaymentClient) processWithFallback(payment *Payment) (*Result, error) {
    // Try primary provider
    result, err := c.primaryCB.Execute(func() (interface{}, error) {
        return c.primaryProvider.Process(payment)
    })
    
    if err != nil {
        // Fall back to secondary provider
        return c.secondaryCB.Execute(func() (interface{}, error) {
            return c.secondaryProvider.Process(payment)
        })
    }
    
    return result.(*Result), nil
}
```

### 4. Graceful Degradation
```go
func (h *TransactionHandler) getTransactionDetails(id string) (*TransactionDetails, error) {
    details := &TransactionDetails{
        ID: id,
    }
    
    // Core data - must succeed
    txn, err := h.txnService.Get(id)
    if err != nil {
        return nil, err
    }
    details.Transaction = txn
    
    // Enrichment data - circuit breaker with degradation
    if balance, err := h.ledgerClient.GetBalance(txn.AccountID); err == nil {
        details.CurrentBalance = balance
    } else {
        details.CurrentBalance = nil  // Omit rather than fail
        details.Warnings = append(details.Warnings, "Balance temporarily unavailable")
    }
    
    if account, err := h.accountClient.GetAccount(txn.AccountID); err == nil {
        details.AccountName = account.Name
    } else {
        details.AccountName = "Account " + txn.AccountID[:8]  // Use ID as fallback
    }
    
    return details, nil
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

### 1. Don't Circuit Break on Client Errors

```go
IsSuccessful: func(err error) bool {
    if err == nil {
        return true
    }
    // 4xx errors are client's fault, don't count them
    if httpErr, ok := err.(*HTTPError); ok {
        return httpErr.StatusCode >= 400 && httpErr.StatusCode < 500
    }
    return false
}
```

### 2. Use Bulkhead Pattern Together

Limit concurrent calls to prevent thread exhaustion:

```go
type BulkheadConfig struct {
    MaxConcurrent int
    MaxWait       time.Duration
}

type BulkheadCircuitBreaker struct {
    cb       *gobreaker.CircuitBreaker
    sem      *semaphore.Weighted
    maxWait  time.Duration
}

func (bcb *BulkheadCircuitBreaker) Execute(fn func() error) error {
    // First, try to acquire bulkhead slot
    ctx, cancel := context.WithTimeout(context.Background(), bcb.maxWait)
    defer cancel()
    
    if err := bcb.sem.Acquire(ctx, 1); err != nil {
        return ErrBulkheadFull
    }
    defer bcb.sem.Release(1)
    
    // Then execute through circuit breaker
    _, err := bcb.cb.Execute(func() (interface{}, error) {
        return nil, fn()
    })
    
    return err
}
```

### 3. Log State Changes

```go
OnStateChange: func(name string, from, to gobreaker.State) {
    logger.Warn("Circuit breaker state change",
        zap.String("circuit", name),
        zap.String("from", from.String()),
        zap.String("to", to.String()),
    )
    
    // Alert on-call if circuit opens
    if to == gobreaker.StateOpen {
        alerting.Send(Alert{
            Severity: "warning",
            Title:    fmt.Sprintf("Circuit breaker %s opened", name),
            Message:  fmt.Sprintf("Circuit changed from %s to %s", from, to),
        })
    }
}
```

### 4. Test Circuit Breaker Behavior

```go
func TestCircuitBreaker_OpensOnFailures(t *testing.T) {
    cb := gobreaker.NewCircuitBreaker(gobreaker.Settings{
        Name:        "test",
        MaxRequests: 1,
        Timeout:     100 * time.Millisecond,
        ReadyToTrip: func(counts gobreaker.Counts) bool {
            return counts.ConsecutiveFailures >= 3
        },
    })
    
    // Cause 3 failures
    for i := 0; i < 3; i++ {
        cb.Execute(func() (interface{}, error) {
            return nil, errors.New("failure")
        })
    }
    
    // Circuit should be open
    assert.Equal(t, gobreaker.StateOpen, cb.State())
    
    // Next call should fail immediately
    _, err := cb.Execute(func() (interface{}, error) {
        t.Fatal("Should not execute")
        return nil, nil
    })
    assert.ErrorIs(t, err, gobreaker.ErrOpenState)
}
```

