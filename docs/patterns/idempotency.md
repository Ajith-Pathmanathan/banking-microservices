# Idempotency Pattern

## Overview

Idempotency is **the most critical pattern** in any financial system. An operation is idempotent if executing it multiple times produces the same result as executing it once. In banking, this prevents the nightmare scenario of double-charging a customer or transferring money twice.

---

## Why Idempotency is Critical

### The Double-Charge Problem

```
User clicks "Send $100" → Request sent → Wi-Fi drops → User clicks again
                                                      ↓
Without idempotency: User is charged $200 😱
With idempotency:    Second request is ignored ✓
```

### Real-World Failure Scenarios

1. **Network timeouts**: Request succeeds but response never arrives
2. **Mobile connectivity**: Flaky connections cause retries
3. **Load balancer retries**: Automatic retry on 5xx errors
4. **Message queue redelivery**: Kafka consumer restarts
5. **User impatience**: Double-clicks on submit button

---

## How It Works

Every mutation request must include a unique `Idempotency-Key` header:

```
POST /v1/transfers
X-Idempotency-Key: idk_abc123xyz789
Content-Type: application/json

{
  "from_account": "acc_111",
  "to_account": "acc_222",
  "amount": "100.00"
}
```

### Flow

```
┌─────────────────────────────────────────────────────────────────────────┐
│                        Idempotency Flow                                  │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                          │
│  Request with Key ─────────► Check Key in Store                         │
│                                    │                                     │
│                         ┌──────────┴──────────┐                         │
│                         │                     │                         │
│                    Key Exists?           Key Not Found                  │
│                         │                     │                         │
│                         ▼                     ▼                         │
│                  Return Stored          Process Request                 │
│                    Response              │                              │
│                         ▲                │                              │
│                         │                ▼                              │
│                         │          Store Response                       │
│                         │          with Key                             │
│                         │                │                              │
│                         │                ▼                              │
│                         └──────── Return Response                       │
│                                                                          │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## Implementation

### Idempotency Key Generation (Client)

```go
// client/idempotency.go
package client

import (
    "crypto/rand"
    "encoding/hex"
    "fmt"
    "time"
)

// GenerateIdempotencyKey creates a unique key for a request
// Format: idk_{timestamp}_{random_bytes}
func GenerateIdempotencyKey() string {
    timestamp := time.Now().UnixNano()
    randomBytes := make([]byte, 16)
    rand.Read(randomBytes)
    
    return fmt.Sprintf("idk_%d_%s", timestamp, hex.EncodeToString(randomBytes))
}

// Alternative: Use UUID v4
func GenerateIdempotencyKeyUUID() string {
    return "idk_" + uuid.New().String()
}

// For user-facing operations, include user context
func GenerateUserIdempotencyKey(userID, operation string) string {
    timestamp := time.Now().UnixNano()
    return fmt.Sprintf("idk_%s_%s_%d", userID, operation, timestamp)
}
```

### Server-Side Middleware (Go)

```go
// middleware/idempotency.go
package middleware

import (
    "context"
    "crypto/sha256"
    "encoding/hex"
    "encoding/json"
    "net/http"
    "time"
    
    "github.com/gin-gonic/gin"
    "github.com/redis/go-redis/v9"
)

const (
    IdempotencyKeyHeader = "X-Idempotency-Key"
    IdempotencyTTL       = 24 * time.Hour
)

type IdempotencyMiddleware struct {
    redis  *redis.Client
    prefix string
}

type StoredResponse struct {
    StatusCode int               `json:"status_code"`
    Headers    map[string]string `json:"headers"`
    Body       json.RawMessage   `json:"body"`
    CreatedAt  time.Time         `json:"created_at"`
}

func NewIdempotencyMiddleware(redis *redis.Client) *IdempotencyMiddleware {
    return &IdempotencyMiddleware{
        redis:  redis,
        prefix: "idempotency:",
    }
}

func (m *IdempotencyMiddleware) Handle() gin.HandlerFunc {
    return func(c *gin.Context) {
        // Only apply to mutating methods
        if !isMutatingMethod(c.Request.Method) {
            c.Next()
            return
        }
        
        idempotencyKey := c.GetHeader(IdempotencyKeyHeader)
        if idempotencyKey == "" {
            c.AbortWithStatusJSON(http.StatusBadRequest, gin.H{
                "error": "X-Idempotency-Key header is required for this operation",
                "code":  "IDEMPOTENCY_KEY_REQUIRED",
            })
            return
        }
        
        // Create storage key (hash includes request fingerprint)
        storageKey := m.createStorageKey(c, idempotencyKey)
        
        // Check if we've seen this key before
        ctx := c.Request.Context()
        stored, err := m.getStoredResponse(ctx, storageKey)
        
        if err != nil && err != redis.Nil {
            c.AbortWithStatusJSON(http.StatusInternalServerError, gin.H{
                "error": "Failed to check idempotency key",
                "code":  "IDEMPOTENCY_CHECK_FAILED",
            })
            return
        }
        
        if stored != nil {
            // Return the stored response
            c.Header("X-Idempotent-Replay", "true")
            for k, v := range stored.Headers {
                c.Header(k, v)
            }
            c.Data(stored.StatusCode, "application/json", stored.Body)
            c.Abort()
            return
        }
        
        // Try to acquire lock (prevents concurrent requests with same key)
        lockKey := storageKey + ":lock"
        acquired, err := m.redis.SetNX(ctx, lockKey, "1", 30*time.Second).Result()
        if err != nil || !acquired {
            c.AbortWithStatusJSON(http.StatusConflict, gin.H{
                "error": "Request with this idempotency key is already being processed",
                "code":  "IDEMPOTENCY_KEY_IN_USE",
            })
            return
        }
        defer m.redis.Del(ctx, lockKey)
        
        // Create response writer wrapper to capture response
        writer := &responseCapture{
            ResponseWriter: c.Writer,
            body:          &bytes.Buffer{},
        }
        c.Writer = writer
        
        // Process request
        c.Next()
        
        // Store response for future replays
        if c.Writer.Status() >= 200 && c.Writer.Status() < 500 {
            m.storeResponse(ctx, storageKey, StoredResponse{
                StatusCode: c.Writer.Status(),
                Headers:    extractHeaders(c.Writer),
                Body:       writer.body.Bytes(),
                CreatedAt:  time.Now(),
            })
        }
    }
}

func (m *IdempotencyMiddleware) createStorageKey(c *gin.Context, key string) string {
    // Include request fingerprint to detect misuse
    fingerprint := fmt.Sprintf("%s:%s:%s", 
        c.Request.Method,
        c.Request.URL.Path,
        key,
    )
    hash := sha256.Sum256([]byte(fingerprint))
    return m.prefix + hex.EncodeToString(hash[:])
}

func (m *IdempotencyMiddleware) getStoredResponse(ctx context.Context, key string) (*StoredResponse, error) {
    data, err := m.redis.Get(ctx, key).Bytes()
    if err != nil {
        return nil, err
    }
    
    var stored StoredResponse
    if err := json.Unmarshal(data, &stored); err != nil {
        return nil, err
    }
    
    return &stored, nil
}

func (m *IdempotencyMiddleware) storeResponse(ctx context.Context, key string, response StoredResponse) error {
    data, err := json.Marshal(response)
    if err != nil {
        return err
    }
    
    return m.redis.Set(ctx, key, data, IdempotencyTTL).Err()
}

func isMutatingMethod(method string) bool {
    return method == "POST" || method == "PUT" || method == "PATCH" || method == "DELETE"
}

// responseCapture wraps ResponseWriter to capture the response body
type responseCapture struct {
    gin.ResponseWriter
    body *bytes.Buffer
}

func (r *responseCapture) Write(b []byte) (int, error) {
    r.body.Write(b)
    return r.ResponseWriter.Write(b)
}
```

### Database-Level Idempotency (Ledger)

For critical financial operations, also enforce at database level:

```sql
-- Ledger journal entries table with idempotency
CREATE TABLE journal_entries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    idempotency_key VARCHAR(255) UNIQUE NOT NULL,  -- Unique constraint!
    -- ... other fields
);

-- Function to ensure idempotent entry creation
CREATE OR REPLACE FUNCTION create_journal_entry(
    p_idempotency_key VARCHAR(255),
    p_amount DECIMAL(19, 4),
    p_from_account UUID,
    p_to_account UUID,
    p_description TEXT
) RETURNS UUID AS $$
DECLARE
    v_entry_id UUID;
BEGIN
    -- Try to find existing entry
    SELECT id INTO v_entry_id
    FROM journal_entries
    WHERE idempotency_key = p_idempotency_key;
    
    IF v_entry_id IS NOT NULL THEN
        -- Already exists, return existing ID
        RETURN v_entry_id;
    END IF;
    
    -- Create new entry
    INSERT INTO journal_entries (idempotency_key, amount, from_account, to_account, description)
    VALUES (p_idempotency_key, p_amount, p_from_account, p_to_account, p_description)
    RETURNING id INTO v_entry_id;
    
    RETURN v_entry_id;
    
EXCEPTION
    WHEN unique_violation THEN
        -- Race condition: another request created it first
        SELECT id INTO v_entry_id
        FROM journal_entries
        WHERE idempotency_key = p_idempotency_key;
        RETURN v_entry_id;
END;
$$ LANGUAGE plpgsql;
```

---

## Best Practices

### 1. Key Format
```
# Good: Includes context and timestamp
idk_usr_123_transfer_1705312200_abc123xyz

# Good: UUID-based
idk_550e8400-e29b-41d4-a716-446655440000

# Bad: Sequential (predictable)
idk_1, idk_2, idk_3

# Bad: Too short (collision risk)
idk_abc
```

### 2. What to Include in Key Hash

Include request fingerprint to prevent misuse:

```go
// A single idempotency key should only work for the same:
// - HTTP method (POST)
// - Endpoint (/v1/transfers)
// - User (from JWT)
// - Request body hash (optional, catches different payloads)

fingerprint := fmt.Sprintf("%s:%s:%s:%s",
    method,
    path,
    userID,
    idempotencyKey,
)
```

### 3. Error Handling

```go
// When to store the response (and replay on retry):
// ✓ 2xx Success - Always store
// ✓ 4xx Client errors - Store (same request = same error)
// ✗ 5xx Server errors - DON'T store (transient, should retry)

if statusCode >= 200 && statusCode < 500 {
    storeResponse(key, response)
}
```

### 4. TTL Configuration

| Operation Type | Recommended TTL |
|---------------|-----------------|
| Transfers | 24-48 hours |
| Account Creation | 1 hour |
| Password Reset | 15 minutes |
| Login | Don't use idempotency |

---

## Spring Boot Implementation

```kotlin
// IdempotencyFilter.kt
@Component
@Order(Ordered.HIGHEST_PRECEDENCE)
class IdempotencyFilter(
    private val redisTemplate: RedisTemplate<String, String>,
    private val objectMapper: ObjectMapper
) : OncePerRequestFilter() {
    
    private val logger = LoggerFactory.getLogger(IdempotencyFilter::class.java)
    
    override fun doFilterInternal(
        request: HttpServletRequest,
        response: HttpServletResponse,
        filterChain: FilterChain
    ) {
        if (!isMutatingRequest(request)) {
            filterChain.doFilter(request, response)
            return
        }
        
        val idempotencyKey = request.getHeader("X-Idempotency-Key")
        if (idempotencyKey.isNullOrBlank()) {
            response.sendError(
                HttpStatus.BAD_REQUEST.value(),
                "X-Idempotency-Key header required"
            )
            return
        }
        
        val storageKey = createStorageKey(request, idempotencyKey)
        
        // Check for existing response
        val storedJson = redisTemplate.opsForValue().get(storageKey)
        if (storedJson != null) {
            val stored = objectMapper.readValue(storedJson, StoredResponse::class.java)
            response.addHeader("X-Idempotent-Replay", "true")
            response.status = stored.statusCode
            response.contentType = "application/json"
            response.writer.write(stored.body)
            return
        }
        
        // Acquire lock
        val lockKey = "$storageKey:lock"
        val acquired = redisTemplate.opsForValue()
            .setIfAbsent(lockKey, "1", Duration.ofSeconds(30)) ?: false
            
        if (!acquired) {
            response.sendError(
                HttpStatus.CONFLICT.value(),
                "Request with this idempotency key is being processed"
            )
            return
        }
        
        try {
            // Wrap response to capture body
            val wrappedResponse = ContentCachingResponseWrapper(response)
            filterChain.doFilter(request, wrappedResponse)
            
            // Store successful responses
            if (wrappedResponse.status in 200..499) {
                val stored = StoredResponse(
                    statusCode = wrappedResponse.status,
                    body = String(wrappedResponse.contentAsByteArray),
                    createdAt = Instant.now()
                )
                redisTemplate.opsForValue().set(
                    storageKey,
                    objectMapper.writeValueAsString(stored),
                    Duration.ofHours(24)
                )
            }
            
            wrappedResponse.copyBodyToResponse()
        } finally {
            redisTemplate.delete(lockKey)
        }
    }
    
    private fun isMutatingRequest(request: HttpServletRequest): Boolean {
        return request.method in listOf("POST", "PUT", "PATCH", "DELETE")
    }
    
    private fun createStorageKey(request: HttpServletRequest, key: String): String {
        val fingerprint = "${request.method}:${request.requestURI}:$key"
        val hash = MessageDigest.getInstance("SHA-256")
            .digest(fingerprint.toByteArray())
            .toHex()
        return "idempotency:$hash"
    }
}

data class StoredResponse(
    val statusCode: Int,
    val body: String,
    val createdAt: Instant
)
```

---

## Testing Idempotency

```go
// idempotency_test.go
func TestIdempotency_DuplicateRequests(t *testing.T) {
    // Setup
    key := "idk_test_" + uuid.New().String()
    
    // First request
    resp1 := makeTransferRequest(t, key, TransferRequest{
        FromAccount: "acc_111",
        ToAccount:   "acc_222",
        Amount:      "100.00",
    })
    assert.Equal(t, 201, resp1.StatusCode)
    
    var result1 TransferResponse
    json.Unmarshal(resp1.Body, &result1)
    
    // Second request with SAME key
    resp2 := makeTransferRequest(t, key, TransferRequest{
        FromAccount: "acc_111",
        ToAccount:   "acc_222",
        Amount:      "100.00",
    })
    
    // Should return same response
    assert.Equal(t, 201, resp2.StatusCode)
    assert.Equal(t, "true", resp2.Header.Get("X-Idempotent-Replay"))
    
    var result2 TransferResponse
    json.Unmarshal(resp2.Body, &result2)
    
    // Transaction IDs should be identical
    assert.Equal(t, result1.TransactionID, result2.TransactionID)
    
    // Verify only ONE transfer was created
    balance := getAccountBalance(t, "acc_111")
    assert.Equal(t, "900.00", balance) // Only deducted once
}

func TestIdempotency_ConcurrentRequests(t *testing.T) {
    key := "idk_concurrent_" + uuid.New().String()
    
    var wg sync.WaitGroup
    results := make([]TransferResponse, 10)
    errors := make([]error, 10)
    
    // Send 10 concurrent requests with same key
    for i := 0; i < 10; i++ {
        wg.Add(1)
        go func(idx int) {
            defer wg.Done()
            resp, err := makeTransferRequest(t, key, TransferRequest{
                FromAccount: "acc_111",
                ToAccount:   "acc_222",
                Amount:      "50.00",
            })
            if err != nil {
                errors[idx] = err
                return
            }
            json.Unmarshal(resp.Body, &results[idx])
        }(i)
    }
    
    wg.Wait()
    
    // All successful responses should have same transaction ID
    var successCount int
    var transactionID string
    for i, r := range results {
        if errors[i] == nil && r.TransactionID != "" {
            successCount++
            if transactionID == "" {
                transactionID = r.TransactionID
            } else {
                assert.Equal(t, transactionID, r.TransactionID)
            }
        }
    }
    
    // Only ONE transaction should have been created
    assert.GreaterOrEqual(t, successCount, 1)
}
```

---

## Common Mistakes

### ❌ Don't: Use idempotency key as transaction ID
```go
// BAD: Exposes internal ID
transactionID := idempotencyKey
```

### ✓ Do: Generate separate transaction ID
```go
// GOOD: Independent IDs
transactionID := uuid.New().String()
storeIdempotencyMapping(idempotencyKey, transactionID)
```

### ❌ Don't: Store idempotency in same transaction
```go
// BAD: If transaction rolls back, idempotency record is lost
tx.Begin()
createTransfer(...)
storeIdempotency(...) // In same transaction
tx.Commit()
```

### ✓ Do: Store idempotency before transaction
```go
// GOOD: Idempotency survives rollback
storeIdempotencyStatus(key, "processing")
tx.Begin()
createTransfer(...)
tx.Commit()
updateIdempotencyStatus(key, "completed", response)
```

---

## Metrics

| Metric | Type | Description |
|--------|------|-------------|
| `idempotency_key_hits` | Counter | Requests replayed from cache |
| `idempotency_key_misses` | Counter | New requests processed |
| `idempotency_lock_conflicts` | Counter | Concurrent request conflicts |
| `idempotency_store_errors` | Counter | Redis storage failures |

