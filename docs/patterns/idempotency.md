# Idempotency Pattern

## Overview

Idempotency is **the most critical pattern** in any financial system. An operation is idempotent if executing it multiple times produces the same result as executing it once. In banking, this prevents the nightmare scenario of double-charging a customer or transferring money twice.

---

## Decisions (Day 9)

### Key format and scope

- **Header**: `X-Idempotency-Key` (ADR-004, CLAUDE.md), required on every POST, PUT, PATCH and DELETE.
- **Valid key**: 1–255 characters from `[A-Za-z0-9_-]` (fits the `VARCHAR(255)` key columns). Clients should send a UUID v4 generated once per business intent and resent unchanged on every retry.
- **Opaque**: the server never parses the key. The old `idk_{service}_{operation}_{timestamp}_{random}` format is dropped: a client can write anything into it, so the server could never trust those parts, and a timestamp or user id inside the key only leaks information.
- **Scope**: a key is unique per `(user_id, key)`. `user_id` comes from the validated JWT, never from a client-set header, so user A can never replay or block user B's request.
- **Binding**: the first use of a key stores a fingerprint = SHA-256 of `method + path + request body`. A retry with the same key and the same fingerprint gets the stored response; a different fingerprint is rejected with `422` (see *Request lifecycle and conflicts*).
- **Missing or malformed key** → `400 Bad Request` with an RFC 7807 Problem Details body.

### Storage

- **Source of truth**: an `idempotency_keys` table in each service's own database, with `UNIQUE (user_id, idempotency_key)`. Database-per-service (ADR-002) means there is no shared idempotency store.
- **Same transaction**: the key row and the stored response are written in the **same database transaction** as the business change. Both commit together or both roll back, so a request that left no trace can be retried and a request that committed is always recognised.
- **Why not Redis after commit**: if the business change commits and the process crashes (or Redis is down) before the key is saved in Redis, nothing remembers the request. The client retries, the server sees an unknown key and runs the transfer again: a double charge. Two stores cannot be updated atomically without a distributed transaction.
- **Backstop**: business-level unique keys stay in place for good, e.g. Ledger `journal_entries.idempotency_key UNIQUE`. Even if the HTTP-level check has a bug, the database refuses a second journal entry for the same operation.
- **Redis**: deferred. Later it may be added only as an optional read-through cache in front of the table; losing it must never change the outcome.

### Expiry (24 h)

- **TTL**: 24 hours for every mutation endpoint (CLAUDE.md, ADR-004). It is longer than any client's retry window (mobile retries, next-morning resubmits). Per-operation TTLs are a deferred idea, not a decision (see *4. TTL Configuration*).
- **Who sets `expires_at`**: the claim INSERT, with the **database clock**: `expires_at = now() + interval '24 hours'`. V004 deliberately has no column DEFAULT, so `NOT NULL` forces every insert to state it. Using the DB's `now()` rather than a Java `Instant` means one clock for `created_at`, `expires_at` and the expiry checks; a pod with a skewed clock can't shorten or stretch a key's life.
- **Expired = absent**: every lookup treats `expires_at <= now()` as "no row". An expired row is never replayed and never blocks a request.
- **Reusing a key after expiry**: an expired row still holds the `UNIQUE (user_id, idempotency_key)` slot until cleanup deletes it. The claim takes it over in the same statement instead of waiting for cleanup:
  ```sql
  INSERT INTO idempotency_keys (user_id, idempotency_key, request_method, request_path,
                                request_hash, status, locked_at, expires_at)
  VALUES (:userId, :key, :method, :path, :hash, 'processing', now(), now() + interval '24 hours')
  ON CONFLICT (user_id, idempotency_key) DO UPDATE
      SET request_method = EXCLUDED.request_method, request_path = EXCLUDED.request_path,
          request_hash = EXCLUDED.request_hash, status = 'processing',
          response_status = NULL, response_body = NULL,
          locked_at = now(), created_at = now(), expires_at = EXCLUDED.expires_at
      WHERE idempotency_keys.expires_at <= now()
  RETURNING id;
  ```
  One row back = this request owns the key (new or taken over). Zero rows = a live row exists: replay or reject it (see *Request lifecycle and conflicts*).
- **Cleanup job**: a periodic job deletes expired rows in small batches, so it never holds long locks or bloats one transaction. It repeats until a batch deletes 0 rows; `SKIP LOCKED` keeps it out of the way of rows a request is taking over. It uses `idx_idempotency_keys_expires_at`.
  ```sql
  DELETE FROM idempotency_keys
  WHERE id IN (SELECT id FROM idempotency_keys
               WHERE expires_at <= now()
               ORDER BY expires_at
               LIMIT 1000
               FOR UPDATE SKIP LOCKED);
  ```
  Scheduling, batch size and metrics are deferred to the advanced pass.
- **Hard delete is allowed here**: these rows are request bookkeeping, not financial records, so deleting them does not break the soft-delete rule. The business-level unique keys (e.g. Ledger `journal_entries.idempotency_key`) are **never** expired or deleted; they remain the permanent duplicate guard after the 24 h window.

### Request lifecycle and conflicts

Every mutation runs in **one database transaction**: claim the key (the INSERT in *Expiry*) → run the business change → store the response (`status = 'completed'`) → commit. Nothing about the request is visible to anyone else until that commit.

What a concurrent retry sees follows from that. While the first request's transaction is open, its `processing` row is uncommitted, so the retry's claim INSERT **waits** on the unique index rather than returning. The wait is bounded with `SET LOCAL lock_timeout = '5s'`. If the first request commits, the retry gets 0 rows and finds the `completed` row; if it rolls back, the retry gets 1 row and runs. If the first request's pod dies, PostgreSQL rolls its transaction back when the connection drops, so a stuck `processing` row cannot be left behind.

| Situation | What the server does | HTTP status |
|---|---|---|
| No row (or only an expired one) | Claim the key (`processing`), run the business change, store status + body (`completed`), commit, all in one transaction | the handler's status (`201`, `200`, …) |
| Row `completed`, same `request_hash` | Don't execute. Replay the stored status and body unchanged, with header `X-Idempotent-Replay: true` | the stored status |
| Row exists, **different** `request_hash` (same key, other method, path or body) | Reject without executing and without replaying the first response. Problem type `/problems/idempotency-key-reused` | **`422 Unprocessable Content`** |
| Another request with the same key is still running (claim hits `lock_timeout`, SQLSTATE `55P03`) | Roll back, execute nothing. Problem type `/problems/idempotency-request-in-progress` | **`409 Conflict`** + `Retry-After: 1` |
| Handler fails with a **business 4xx** (e.g. `422` insufficient funds, `409` account frozen) | Roll back the business change, then store the 4xx status + body as `completed` in a separate short transaction; retries replay it | the handler's 4xx |
| Request rejected **before** the handler runs (`400` missing/malformed key or invalid body, `401`, `403`, `429`) | No claim is made, nothing is stored; the client may fix the request and retry with the same key | that status |
| Handler fails with **5xx** (DB down, timeout, bug) | Roll back everything, including the claim. Nothing is stored, so the retry runs again | `500` / `503` |
| Row `processing` with an old `locked_at` | Cannot happen in the one-transaction design above (see below) | — |

**Why `422` for a reused key, not the roadmap's `409`**: the two statuses must tell the client two different things. `409` + `Retry-After` means "your request is fine, it's still running; wait and retry the same request". `422` means "this key already belongs to a different request; retrying will never work, your client has a bug". If both were `409`, a client following `Retry-After` would loop forever on a reused key. This also matches the IETF `Idempotency-Key` draft (`422` for a payload mismatch, `409` for a request still in progress). Every error body is RFC 7807 Problem Details with its own `type` URI.

**Why 5xx is not stored, unlike the roadmap's `failed` state**: the roadmap pseudo-code stores `failed` on any error. A 5xx is usually transient (a DB failover, a timeout). Storing it would replay that error for 24 h, and the customer could never complete the payment with that key. A 4xx is deterministic: the same request gets the same answer, so it's safe and useful to replay.

**Stale `processing` rows (`locked_at`)**: in the one-transaction design no other request ever sees `processing`, and a dead pod's row is rolled back with its transaction, so there is nothing to take over; `locked_at` is kept for diagnostics. A request that must call another service (Transaction/Payment sagas) can't hold one DB transaction across that call. There the claim is committed first and completed later, so a `processing` row *is* visible. Rule for that case: keep returning `409` until `locked_at` is **60 s** old (longer than any request timeout), then let a retry take it over. That's safe only because the same key is forwarded downstream (Ledger `journal_entries.idempotency_key`), so re-running cannot post twice. Building this is deferred to the advanced pass (KAN-211).

```mermaid
sequenceDiagram
    participant C as Client
    participant S as Service
    participant K as idempotency_keys
    participant B as Business tables
    Note over C,B: First request (key K1, amount 100)
    C->>S: POST /v1/transfers, X-Idempotency-Key: K1
    S->>K: BEGIN; INSERT … ON CONFLICT DO UPDATE … RETURNING id
    K-->>S: 1 row (key claimed, processing)
    S->>B: insert transfer, update balances
    S->>K: UPDATE status = completed, response 201 + body
    S->>K: COMMIT
    S-->>C: 201 Created (response lost on the network)
    Note over C,B: Retry (same key K1, same body)
    C->>S: POST /v1/transfers, X-Idempotency-Key: K1
    S->>K: INSERT … ON CONFLICT … RETURNING id
    K-->>S: 0 rows
    S->>K: SELECT status, request_hash, response
    K-->>S: completed, same hash
    S-->>C: 201 Created (stored body), X-Idempotent-Replay: true
```

Example: the same key sent with amount 100, then 150. The second request's hash differs from the stored one, so the server returns `422` and does not run the transfer. The first transfer of 100 stands.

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

Every mutation request must include a unique `X-Idempotency-Key` header:

```
POST /v1/transfers
X-Idempotency-Key: 3f2b8c1e-7a4d-4e9b-9c2a-5d6e7f8a9b0c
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
// One key per business intent (one "Pay $100" click). Store it with the pending
// request and resend the SAME key on every retry; a new click gets a new key.
String idempotencyKey = UUID.randomUUID().toString();
```

### Server-Side Filter (Spring Boot)

> **Outdated, kept for reference; building the filter is deferred to the advanced pass (KAN-211).** This filter keys Redis on method + path + key only (no user, no body fingerprint) and stores the response in Redis after the commit. See *Decisions (Day 9)* above.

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
# Good: UUID v4, generated by the client, opaque to the server
3f2b8c1e-7a4d-4e9b-9c2a-5d6e7f8a9b0c

# Bad: Sequential (predictable, collides across clients)
1, 2, 3

# Bad: Meaning inside the key (leaks data, and the server must not trust it)
usr_123_transfer_1705312200

# Bad: Too short (collision risk)
abc
```

### 2. Key Scope and Request Fingerprint

```java
// Scope: the key is unique per user. userId comes from the validated JWT.
//   UNIQUE (user_id, idempotency_key)
//
// Fingerprint: stored with the key on first use, compared on every retry.
//   same key + same fingerprint      -> genuine retry -> replay stored response
//   same key + different fingerprint -> client bug or misuse -> reject, never execute
MessageDigest sha256 = MessageDigest.getInstance("SHA-256");
sha256.update((request.getMethod() + ":" + request.getRequestURI() + ":")
        .getBytes(StandardCharsets.UTF_8));
sha256.update(requestBody);  // raw request body bytes
String fingerprint = HexFormat.of().formatHex(sha256.digest());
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

**Decision (Day 9)**: one TTL, 24 hours, for every mutation endpoint. See *Decisions (Day 9) → Expiry (24 h)*.

Per-operation TTLs are kept only as a future idea (deferred to the advanced pass), not as a rule. A shorter TTL than the client's retry window would let a late retry run twice; a longer one only costs storage.

| Operation Type | Possible future TTL |
|---------------|-----------------|
| Transfers | 24-48 hours |
| Account Creation | 1 hour |
| Password Reset | 15 minutes |
| Login | No idempotency key (see below) |

### Endpoints without an idempotency key

**Decision (Day 12)**: every `POST`, `PUT`, `PATCH` and `DELETE` takes `X-Idempotency-Key`, except these. This table is the one list; ADR-004, ADR-011 and ADR-012 point here.

| Endpoint | Why no key |
|---|---|
| `POST /v1/auth/register` | No JWT to scope the key to. Idempotent by its data: `email` is unique, and the response is the same for a new or existing address |
| `POST /v1/auth/verify-email` | No JWT. The token works once |
| `POST /v1/auth/login` | No JWT. Changes no business state; a retry just issues a fresh token pair |
| `POST /v1/auth/mfa-verifications` | No JWT. The `mfa_token` is single-use, so a retry can't log in twice |
| `POST /v1/auth/refresh` | No JWT (the access token may have expired). The refresh token is single-use; a cached response would hand out a refresh token twice |
| `POST /v1/auth/logout` | Naturally idempotent: revoking a revoked session changes nothing, always `204` |
| `POST /v1/auth/logout-all` | Naturally idempotent, same reason |

(`docs/security/jwt-design.md` has the design of each.)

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

### ❌ Don't: Save the key in another store after the commit
```java
// BAD: two stores, no atomicity. A crash or a Redis outage between
// the commit and the Redis write forgets the request; the retry runs it again.
@Transactional
public Transfer createTransfer(...) { return transferRepository.save(transfer); }
// ...later, in a filter, after the commit:
redisTemplate.opsForValue().set("idempotency:" + key, response, Duration.ofHours(24));
```

### ✓ Do: Save the key in the same DB transaction as the business change
```java
// GOOD: the key row and the transfer commit or roll back together.
// A rollback removes both, which is correct: the request never happened,
// so a retry with the same key must be allowed to run.
@Transactional
public Transfer createTransfer(...) {
    Transfer saved = transferRepository.save(transfer);
    idempotencyKeyRepository.save(record); // same transaction, same database
    return saved;
}
```
See *Decisions (Day 9) → Storage*. Redis may later sit in front of this table as a cache only.

---

## Metrics

| Metric | Type | Description |
|--------|------|-------------|
| `idempotency_key_hits` | Counter | Requests replayed from cache |
| `idempotency_key_misses` | Counter | New requests processed |
| `idempotency_lock_conflicts` | Counter | Concurrent request conflicts |
| `idempotency_store_errors` | Counter | Failures writing to the `idempotency_keys` table |

