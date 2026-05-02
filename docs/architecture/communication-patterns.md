# Communication Patterns

## Overview

In a microservices architecture, services need to communicate with each other to fulfill business operations. This document covers the communication patterns used in our banking system.

---

## Communication Types

### 1. Synchronous Communication

Request-response pattern where the client waits for a response.

#### REST (External APIs)

Used for client-facing APIs (mobile app, web app, partners).

```
┌──────────┐         HTTP/REST         ┌─────────────┐
│  Client  │ ───────────────────────►  │ API Gateway │
│          │ ◄───────────────────────  │             │
└──────────┘        JSON Response      └─────────────┘
```

**Characteristics:**
- Human-readable (JSON)
- Stateless
- Cacheable
- Wide tooling support

#### gRPC (Internal APIs)

Used for service-to-service communication within the cluster.

```
┌───────────────┐        gRPC/Protobuf        ┌───────────────┐
│  Transaction  │ ─────────────────────────►  │    Ledger     │
│   Service     │ ◄─────────────────────────  │   Service     │
└───────────────┘     Binary Response         └───────────────┘
```

**Characteristics:**
- Binary protocol (faster)
- Strongly typed (Protobuf)
- Bidirectional streaming
- Built-in code generation

### 2. Asynchronous Communication

Fire-and-forget or publish-subscribe patterns.

#### Event-Driven (Kafka)

```
┌───────────────┐      Publish Event      ┌─────────────┐
│  Transaction  │ ─────────────────────►  │    Kafka    │
│   Service     │                         │   Broker    │
└───────────────┘                         └──────┬──────┘
                                                 │
                    ┌────────────────────────────┼────────────────────────────┐
                    │                            │                            │
                    ▼                            ▼                            ▼
           ┌───────────────┐           ┌───────────────┐           ┌───────────────┐
           │ Notification  │           │    Audit      │           │   Analytics   │
           │   Service     │           │   Service     │           │   Service     │
           └───────────────┘           └───────────────┘           └───────────────┘
```

**Characteristics:**
- Decoupled services
- Scalable consumers
- Event replay capability
- Built-in persistence

---

## REST API Standards

### URL Structure

```
https://api.yourbank.com/v1/{resource}/{id}/{sub-resource}
```

### HTTP Methods

| Method | Usage | Idempotent |
|--------|-------|------------|
| GET | Retrieve resource | Yes |
| POST | Create resource | No |
| PUT | Full update | Yes |
| PATCH | Partial update | No |
| DELETE | Remove resource | Yes |

### Request/Response Format

**Request Headers:**
```http
POST /v1/transfers HTTP/1.1
Host: api.yourbank.com
Content-Type: application/json
Authorization: Bearer <jwt_token>
X-Idempotency-Key: 550e8400-e29b-41d4-a716-446655440000
X-Request-ID: req_123456789
Accept: application/json
```

**Response Format:**
```json
{
  "data": {
    "id": "txn_123456789",
    "type": "transfer",
    "attributes": {
      "amount": 10000,
      "currency": "USD",
      "status": "completed"
    }
  },
  "meta": {
    "request_id": "req_123456789",
    "timestamp": "2024-01-15T10:30:00Z"
  }
}
```

**Error Response:**
```json
{
  "error": {
    "code": "INSUFFICIENT_FUNDS",
    "message": "Account balance is insufficient for this transaction",
    "details": {
      "available_balance": 5000,
      "requested_amount": 10000,
      "currency": "USD"
    }
  },
  "meta": {
    "request_id": "req_123456789",
    "timestamp": "2024-01-15T10:30:00Z"
  }
}
```

### HTTP Status Codes

| Code | Meaning | Usage |
|------|---------|-------|
| 200 | OK | Successful GET, PUT, PATCH |
| 201 | Created | Successful POST |
| 202 | Accepted | Async operation accepted |
| 204 | No Content | Successful DELETE |
| 400 | Bad Request | Validation errors |
| 401 | Unauthorized | Missing/invalid auth |
| 403 | Forbidden | Insufficient permissions |
| 404 | Not Found | Resource doesn't exist |
| 409 | Conflict | Duplicate, state conflict |
| 422 | Unprocessable | Business rule violation |
| 429 | Too Many Requests | Rate limited |
| 500 | Internal Error | Server error |
| 503 | Service Unavailable | Maintenance, overload |

---

## gRPC Specifications

### Proto File Structure

```protobuf
// ledger/v1/ledger.proto

syntax = "proto3";

package ledger.v1;

option java_package = "com.yourbank.ledger.grpc";
option java_outer_classname = "LedgerProto";
option java_multiple_files = true;

import "google/protobuf/timestamp.proto";

// LedgerService handles all balance and journal operations
service LedgerService {
  // GetBalance returns the current balance for an account
  rpc GetBalance(GetBalanceRequest) returns (GetBalanceResponse);
  
  // CreateJournalEntry creates a double-entry journal record
  rpc CreateJournalEntry(CreateJournalEntryRequest) returns (CreateJournalEntryResponse);
  
  // TransferFunds atomically moves money between accounts
  rpc TransferFunds(TransferFundsRequest) returns (TransferFundsResponse);
}

message GetBalanceRequest {
  string account_id = 1;
  string currency = 2;
}

message GetBalanceResponse {
  string account_id = 1;
  Money available_balance = 2;
  Money pending_balance = 3;
  google.protobuf.Timestamp as_of = 4;
}

message Money {
  int64 amount = 1;       // Amount in smallest unit (cents)
  string currency = 2;    // ISO 4217 currency code
}

message CreateJournalEntryRequest {
  string idempotency_key = 1;
  repeated JournalLine lines = 2;
  string description = 3;
  map<string, string> metadata = 4;
}

message JournalLine {
  string account_id = 1;
  Money amount = 2;
  EntryType type = 3;
}

enum EntryType {
  ENTRY_TYPE_UNSPECIFIED = 0;
  ENTRY_TYPE_DEBIT = 1;
  ENTRY_TYPE_CREDIT = 2;
}

message CreateJournalEntryResponse {
  string journal_id = 1;
  google.protobuf.Timestamp created_at = 2;
}

message TransferFundsRequest {
  string idempotency_key = 1;
  string from_account_id = 2;
  string to_account_id = 3;
  Money amount = 4;
  string description = 5;
}

message TransferFundsResponse {
  string transaction_id = 1;
  TransactionStatus status = 2;
  google.protobuf.Timestamp completed_at = 3;
}

enum TransactionStatus {
  TRANSACTION_STATUS_UNSPECIFIED = 0;
  TRANSACTION_STATUS_PENDING = 1;
  TRANSACTION_STATUS_COMPLETED = 2;
  TRANSACTION_STATUS_FAILED = 3;
}
```

### gRPC Error Handling

```java
// Standard gRPC status codes (io.grpc.Status)
throw Status.NOT_FOUND
    .withDescription("account not found").asRuntimeException();
throw Status.INVALID_ARGUMENT
    .withDescription("amount must be positive").asRuntimeException();
throw Status.FAILED_PRECONDITION
    .withDescription("insufficient funds").asRuntimeException();
throw Status.ALREADY_EXISTS
    .withDescription("duplicate idempotency key").asRuntimeException();
throw Status.UNAVAILABLE
    .withDescription("ledger service unavailable").asRuntimeException();
```

### gRPC Interceptors

```java
// grpc/interceptor/LoggingInterceptor.java
@GrpcGlobalServerInterceptor
@RequiredArgsConstructor
@Slf4j
public class LoggingInterceptor implements ServerInterceptor {

    private final MeterRegistry meterRegistry;

    @Override
    public <Req, Resp> ServerCall.Listener<Req> interceptCall(
            ServerCall<Req, Resp> call,
            Metadata headers,
            ServerCallHandler<Req, Resp> next) {

        String method = call.getMethodDescriptor().getFullMethodName();
        String requestId = Optional.ofNullable(headers.get(
                Metadata.Key.of("x-request-id", Metadata.ASCII_STRING_MARSHALLER)
        )).orElse(UUID.randomUUID().toString());

        long startTime = System.currentTimeMillis();
        log.info("gRPC request method={} requestId={}", method, requestId);

        return new ForwardingServerCallListener.SimpleForwardingServerCallListener<>(
                next.startCall(new ForwardingServerCall.SimpleForwardingServerCall<>(call) {
                    @Override
                    public void close(Status status, Metadata trailers) {
                        long duration = System.currentTimeMillis() - startTime;
                        log.info("gRPC response method={} status={} durationMs={}",
                                method, status.getCode(), duration);
                        meterRegistry.timer("grpc.server.requests",
                                "method", method,
                                "status", status.getCode().name())
                                .record(duration, TimeUnit.MILLISECONDS);
                        super.close(status, trailers);
                    }
                }, headers)) {
        };
    }
}
```

---

## Service Mesh (Istio) Integration

### Traffic Management

```yaml
# Virtual Service for Transaction Service
apiVersion: networking.istio.io/v1beta1
kind: VirtualService
metadata:
  name: transaction-service
spec:
  hosts:
  - transaction-service
  http:
  - match:
    - headers:
        x-canary:
          exact: "true"
    route:
    - destination:
        host: transaction-service
        subset: canary
      weight: 100
  - route:
    - destination:
        host: transaction-service
        subset: stable
      weight: 100
```

### Retry Policy

```yaml
apiVersion: networking.istio.io/v1beta1
kind: VirtualService
metadata:
  name: ledger-service
spec:
  hosts:
  - ledger-service
  http:
  - route:
    - destination:
        host: ledger-service
    retries:
      attempts: 3
      perTryTimeout: 2s
      retryOn: connect-failure,refused-stream,unavailable,cancelled,resource-exhausted
```

### Circuit Breaker

```yaml
apiVersion: networking.istio.io/v1beta1
kind: DestinationRule
metadata:
  name: ledger-service
spec:
  host: ledger-service
  trafficPolicy:
    connectionPool:
      tcp:
        maxConnections: 100
      http:
        h2UpgradePolicy: UPGRADE
        http1MaxPendingRequests: 100
        http2MaxRequests: 1000
    outlierDetection:
      consecutive5xxErrors: 5
      interval: 30s
      baseEjectionTime: 30s
      maxEjectionPercent: 50
```

---

## Communication Matrix

| From ↓ / To → | API GW | IAM | Account | Ledger | Transaction | Payment | Notification | Audit |
|---------------|--------|-----|---------|--------|-------------|---------|--------------|-------|
| **Client** | REST | - | - | - | - | - | - | - |
| **API Gateway** | - | gRPC | gRPC | gRPC | gRPC | gRPC | - | - |
| **IAM** | - | - | Kafka | - | - | - | Kafka | Kafka |
| **Account** | - | gRPC | - | gRPC | - | - | Kafka | Kafka |
| **Ledger** | - | - | - | - | - | - | Kafka | Kafka |
| **Transaction** | - | gRPC | gRPC | gRPC | - | gRPC | Kafka | Kafka |
| **Payment** | - | - | - | gRPC | - | - | Kafka | Kafka |
| **Notification** | - | - | - | - | - | - | - | Kafka |
| **Audit** | - | - | - | - | - | - | - | - |

---

## Timeouts and SLAs

| Communication Type | Timeout | Retry | SLA |
|-------------------|---------|-------|-----|
| Client → API Gateway | 30s | Client-side | 99.9% |
| API Gateway → Services | 10s | 3 retries | 99.95% |
| Service → Service (gRPC) | 5s | 3 retries | 99.99% |
| Service → Database | 3s | No retry* | 99.99% |
| Service → Kafka | 5s | 5 retries | 99.99% |
| Service → Redis | 1s | 3 retries | 99.99% |

*Database operations should be retried at application level with proper transaction handling

---

## Best Practices

### 1. Always Use Idempotency Keys

```java
// Every mutating operation should accept an idempotency key
@Data
public class TransferRequest {
    @NotBlank
    private String idempotencyKey;

    @NotBlank
    private String fromAccountId;

    @NotBlank
    private String toAccountId;

    @NotNull @Positive
    private BigDecimal amount;
}
```

### 2. Propagate Trace Context

```java
// grpc/client/LedgerGrpcClient.java — trace headers propagate automatically
// via OpenTelemetry's GrpcTelemetry instrumentation configured in GrpcConfig

@GrpcClient("ledger-service")
private LedgerServiceGrpc.LedgerServiceBlockingStub ledgerStub;

public GetBalanceResponse getBalance(String accountId) {
    return ledgerStub.getBalance(
        GetBalanceRequest.newBuilder()
            .setAccountId(accountId)
            .build()
    );
}
```

### 3. Use Deadlines

```java
// Always set deadlines on outgoing gRPC calls
try {
    GetBalanceResponse response = ledgerStub
        .withDeadlineAfter(5, TimeUnit.SECONDS)
        .getBalance(request);
} catch (StatusRuntimeException e) {
    if (e.getStatus().getCode() == Status.Code.DEADLINE_EXCEEDED) {
        throw new ServiceTimeoutException("Ledger service timed out");
    }
    throw e;
}
```

### 4. Graceful Degradation

```java
// Provide fallback when dependencies fail
@Transactional(readOnly = true)
public AccountWithBalanceResponse getAccountWithBalance(UUID accountId) {
    Account account = accountRepository.findById(accountId)
        .orElseThrow(() -> new AccountNotFoundException(accountId));

    // Try to get balance, but don't fail if ledger is down
    Balance balance;
    try {
        balance = ledgerClient.getBalance(accountId);
    } catch (Exception e) {
        log.warn("Failed to get balance from ledger, using cached value: {}", e.getMessage());
        balance = balanceCache.getOrDefault(accountId, Balance.zero());
        return AccountWithBalanceResponse.from(account, balance, true); // stale=true
    }

    return AccountWithBalanceResponse.from(account, balance, false);
}
```

---

## Next Steps

1. Review [Event-Driven Architecture](./event-driven-architecture.md)
2. Understand [Idempotency Pattern](../patterns/idempotency.md)
3. Explore [Service API Specs](../services/)

