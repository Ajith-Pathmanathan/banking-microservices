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

```java
// util/IdempotencyKeyGenerator.java
public final class IdempotencyKeyGenerator {

    private static final SecureRandom SECURE_RANDOM = new SecureRandom();

    private IdempotencyKeyGenerator() {}

    // Format: idk_{timestamp}_{random_hex}
    public static String generate() {
        byte[] bytes = new byte[16];
        SECURE_RANDOM.nextBytes(bytes);
        return "idk_" + System.currentTimeMillis() + "_" + HexFormat.of().formatHex(bytes);
    }

    // UUID-based alternative
    public static String generateUuid() {
        return "idk_" + UUID.randomUUID();
    }

    // For user-facing operations, include user context
    public static String generateForUser(String userId, String operation) {
        return "idk_" + userId + "_" + operation + "_" + System.currentTimeMillis();
    }
}
```

### Server-Side Filter (Spring Boot)

```java
// filter/IdempotencyFilter.java
@Component
@Order(Ordered.HIGHEST_PRECEDENCE)
@RequiredArgsConstructor
@Slf4j
public class IdempotencyFilter extends OncePerRequestFilter {

    private static final String IDEMPOTENCY_KEY_HEADER = "X-Idempotency-Key";
    private static final Duration IDEMPOTENCY_TTL = Duration.ofHours(24);
    private static final Duration LOCK_TTL = Duration.ofSeconds(30);
    private static final Set<String> MUTATING_METHODS =
            Set.of("POST", "PUT", "PATCH", "DELETE");

    private final StringRedisTemplate redisTemplate;
    private final ObjectMapper objectMapper;

    @Override
    protected void doFilterInternal(HttpServletRequest request,
                                    HttpServletResponse response,
                                    FilterChain filterChain) throws ServletException, IOException {

        if (!MUTATING_METHODS.contains(request.getMethod())) {
            filterChain.doFilter(request, response);
            return;
        }

        String idempotencyKey = request.getHeader(IDEMPOTENCY_KEY_HEADER);
        if (idempotencyKey == null || idempotencyKey.isBlank()) {
            response.sendError(HttpStatus.BAD_REQUEST.value(),
                    "X-Idempotency-Key header is required");
            return;
        }

        String storageKey = buildStorageKey(request, idempotencyKey);

        // Return cached response if key already seen
        String storedJson = redisTemplate.opsForValue().get(storageKey);
        if (storedJson != null) {
            StoredResponse stored = objectMapper.readValue(storedJson, StoredResponse.class);
            response.addHeader("X-Idempotent-Replay", "true");
            response.setStatus(stored.getStatusCode());
            response.setContentType(MediaType.APPLICATION_JSON_VALUE);
            response.getWriter().write(stored.getBody());
            return;
        }

        // Acquire lock to prevent concurrent processing of same key
        String lockKey = storageKey + ":lock";
        Boolean acquired = redisTemplate.opsForValue().setIfAbsent(lockKey, "1", LOCK_TTL);
        if (Boolean.FALSE.equals(acquired)) {
            response.sendError(HttpStatus.CONFLICT.value(),
                    "Request with this idempotency key is already being processed");
            return;
        }

        try {
            ContentCachingResponseWrapper wrappedResponse =
                    new ContentCachingResponseWrapper(response);
            filterChain.doFilter(request, wrappedResponse);

            // Store 2xx and 4xx (client errors are deterministic; don't store 5xx)
            int status = wrappedResponse.getStatus();
            if (status >= 200 && status < 500) {
                String body = new String(wrappedResponse.getContentAsByteArray(),
                        StandardCharsets.UTF_8);
                StoredResponse toStore = new StoredResponse(status, body);
                redisTemplate.opsForValue().set(
                        storageKey,
                        objectMapper.writeValueAsString(toStore),
                        IDEMPOTENCY_TTL);
            }
            wrappedResponse.copyBodyToResponse();
        } finally {
            redisTemplate.delete(lockKey);
        }
    }

    private String buildStorageKey(HttpServletRequest request, String key) {
        String fingerprint = request.getMethod() + ":" + request.getRequestURI() + ":" + key;
        byte[] hash = DigestUtils.sha256(fingerprint);
        return "idempotency:" + HexFormat.of().formatHex(hash);
    }
}

@Data
@AllArgsConstructor
@NoArgsConstructor
class StoredResponse {
    private int statusCode;
    private String body;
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

```java
// A single idempotency key should only work for the same:
// - HTTP method (POST)
// - Endpoint (/v1/transfers)
// - User (from JWT)

String fingerprint = String.format("%s:%s:%s",
    request.getMethod(),
    request.getRequestURI(),
    idempotencyKey);
byte[] hash = DigestUtils.sha256(fingerprint);
String storageKey = "idempotency:" + HexFormat.of().formatHex(hash);
```

### 3. Error Handling

```java
// When to store the response (and replay on retry):
// ✓ 2xx Success  — Always store
// ✓ 4xx Client errors — Store (same request = same deterministic error)
// ✗ 5xx Server errors — DON'T store (transient; client should retry)

if (status >= 200 && status < 500) {
    storeResponse(storageKey, body);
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

## Testing Idempotency

```java
// IdempotencyIntegrationTest.java
@SpringBootTest(webEnvironment = WebEnvironment.RANDOM_PORT)
@Testcontainers
class IdempotencyIntegrationTest {

    @Container
    static RedisContainer redis = new RedisContainer(DockerImageName.parse("redis:7"));

    @Autowired
    TestRestTemplate restTemplate;

    @Test
    void duplicateRequestWithSameKey_returnsIdenticalResponse() {
        String idempotencyKey = "idk_test_" + UUID.randomUUID();
        HttpHeaders headers = new HttpHeaders();
        headers.set("X-Idempotency-Key", idempotencyKey);

        TransferRequest request = new TransferRequest("acc_111", "acc_222",
                new BigDecimal("100.00"));

        // First request
        ResponseEntity<TransferResponse> resp1 =
                restTemplate.exchange("/v1/transfers", HttpMethod.POST,
                        new HttpEntity<>(request, headers), TransferResponse.class);
        assertThat(resp1.getStatusCode()).isEqualTo(HttpStatus.CREATED);
        assertThat(resp1.getHeaders().getFirst("X-Idempotent-Replay")).isNull();

        // Second request with SAME key
        ResponseEntity<TransferResponse> resp2 =
                restTemplate.exchange("/v1/transfers", HttpMethod.POST,
                        new HttpEntity<>(request, headers), TransferResponse.class);
        assertThat(resp2.getStatusCode()).isEqualTo(HttpStatus.CREATED);
        assertThat(resp2.getHeaders().getFirst("X-Idempotent-Replay")).isEqualTo("true");

        // Both responses return the same transaction ID
        assertThat(resp2.getBody().getTransactionId())
                .isEqualTo(resp1.getBody().getTransactionId());
    }

    @Test
    void concurrentRequestsWithSameKey_onlyOneProcessed() throws InterruptedException {
        String idempotencyKey = "idk_concurrent_" + UUID.randomUUID();
        int concurrency = 10;
        CountDownLatch latch = new CountDownLatch(concurrency);
        List<String> transactionIds = Collections.synchronizedList(new ArrayList<>());

        ExecutorService executor = Executors.newFixedThreadPool(concurrency);
        for (int i = 0; i < concurrency; i++) {
            executor.submit(() -> {
                try {
                    HttpHeaders headers = new HttpHeaders();
                    headers.set("X-Idempotency-Key", idempotencyKey);
                    ResponseEntity<TransferResponse> resp =
                            restTemplate.exchange("/v1/transfers", HttpMethod.POST,
                                    new HttpEntity<>(request, headers), TransferResponse.class);
                    if (resp.getBody() != null) {
                        transactionIds.add(resp.getBody().getTransactionId());
                    }
                } finally {
                    latch.countDown();
                }
            });
        }

        latch.await(10, TimeUnit.SECONDS);
        executor.shutdown();

        // All successful responses should have the same transaction ID
        Set<String> uniqueIds = new HashSet<>(transactionIds);
        assertThat(uniqueIds).hasSize(1);
    }
}
```

---

## Common Mistakes

### ❌ Don't: Use idempotency key as transaction ID
```java
// BAD: Exposes internal ID and couples key to business entity
String transactionId = idempotencyKey;
```

### ✓ Do: Generate separate transaction ID
```java
// GOOD: Independent IDs — idempotency key maps to transaction ID
String transactionId = UUID.randomUUID().toString();
redisTemplate.opsForValue().set("idempotency:mapping:" + idempotencyKey,
        transactionId, Duration.ofHours(24));
```

### ❌ Don't: Store idempotency in same transaction
```java
// BAD: If the transaction rolls back, the idempotency record is lost
@Transactional
public void createTransfer(...) {
    transferRepository.save(transfer);
    idempotencyRepository.save(record); // same transaction — rolls back together
}
```

### ✓ Do: Use Redis for idempotency (outside DB transaction)
```java
// GOOD: Redis write is outside the DB transaction; survives rollback
// IdempotencyFilter handles this at the HTTP layer before the service is called
// The filter stores the HTTP response in Redis after the transaction commits
```

---

## Metrics

| Metric | Type | Description |
|--------|------|-------------|
| `idempotency_key_hits` | Counter | Requests replayed from cache |
| `idempotency_key_misses` | Counter | New requests processed |
| `idempotency_lock_conflicts` | Counter | Concurrent request conflicts |
| `idempotency_store_errors` | Counter | Redis storage failures |

