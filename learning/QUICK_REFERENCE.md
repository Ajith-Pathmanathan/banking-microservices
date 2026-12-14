# 🎯 Enterprise Banking - Quick Reference Guide

This document provides quick lookups for concepts you'll encounter frequently during development.

---

## Core Banking Concepts

### Double-Entry Bookkeeping

**Rule**: Every transaction has equal debits and credits.

```
Transfer $100 from Account A to Account B:

Debit:  Account A  $100  (money leaving)
Credit: Account B  $100  (money entering)

Sum(Debits) = Sum(Credits) = $100 ✓
```

**Account Types:**

- **Assets** (banks owe you): Checking, Savings
  - Debit increases, Credit decreases
- **Liabilities** (you owe bank): Loans, Credit cards
  - Credit increases, Debit decreases

---

### Balance Types

```
total_balance = all money in account
pending_balance = transactions processing
hold_balance = reserved funds (not yet captured)
available_balance = total - pending - hold

Example:
Total: $1000
Pending: $100 (check deposited, not cleared)
Hold: $50 (restaurant pre-authorization)
Available: $850 (can withdraw this much)
```

---

### ACID Properties

Database transactions must be:

| Property       | Meaning                                 | Banking Example                                            |
| -------------- | --------------------------------------- | ---------------------------------------------------------- |
| **Atomic**     | All-or-nothing                          | Transfer debits source AND credits destination, or neither |
| **Consistent** | Valid state to valid state              | Balance never goes negative (if disallowed)                |
| **Isolated**   | Concurrent transactions don't interfere | Two simultaneous withdrawals won't overdraw                |
| **Durable**    | Committed data survives crashes         | Once transfer confirms, it's permanent                     |

---

## Critical Design Patterns

### Idempotency

**Problem**: Network failures cause retries. User gets charged twice.

**Solution**: Every mutation request includes unique `Idempotency-Key`.

```
POST /v1/transfers
X-Idempotency-Key: idk_abc123xyz

First request:  Process transfer → Return result → Store result
Second request: Find stored result → Return cached result (don't re-process)
```

**Implementation**:

```
if idempotencyKey exists in store:
    return stored_response
else:
    result = process_request()
    store(idempotencyKey, result, ttl=24hours)
    return result
```

**Where to apply**: ALL mutation operations (POST, PUT, PATCH, DELETE)

---

### Saga Pattern

**Problem**: Microservices can't use distributed transactions (2PC is slow/unreliable).

**Solution**: Sequence of local transactions with compensating actions.

```
Transfer Saga Steps:
1. Validate accounts        → Compensation: None (read-only)
2. Hold funds               → Compensation: Release hold
3. Debit source             → Compensation: Credit back
4. Credit destination       → Compensation: Debit back
5. Release hold             → Compensation: None (desired state)
6. Send notification        → Compensation: None (can't unsend)

If Step 4 fails:
- Execute compensation for Step 3 (credit back source)
- Execute compensation for Step 2 (release hold)
- Mark saga as "failed"
```

**Types**:

- **Choreography**: Services react to events (decentralized)
- **Orchestration**: Central coordinator (recommended for banking - easier audit trail)

---

### Optimistic Locking

**Problem**: Two requests try to update same account simultaneously.

**Solution**: Version field on every row.

```sql
-- Table has version column
UPDATE accounts
SET balance = 500, version = version + 1
WHERE id = 'acc_123' AND version = 5;

-- If version mismatch: UPDATE affects 0 rows → Retry or fail
```

**When to use**: High-contention resources (account balance, inventory)

---

### Circuit Breaker

**Problem**: Dependency fails. Keep calling it wastes resources and delays error reporting.

**Solution**: After N failures, stop calling for timeout period.

```
States:
CLOSED (normal) → OPEN (failing) → HALF_OPEN (testing) → CLOSED or OPEN

If 5 failures in 30 seconds:
- Open circuit
- Fast-fail for next 60 seconds (don't call service)
- After 60 seconds: Try 1 request (half-open)
- If succeeds: Close circuit
- If fails: Stay open
```

**Libraries**: Resilience4j (Spring Boot / Java)

---

## Security Patterns

### JWT (JSON Web Token)

**Structure**: `header.payload.signature`

```json
// Header
{
  "alg": "RS256",  // Algorithm
  "typ": "JWT"
}

// Payload (claims)
{
  "sub": "user_123",       // Subject (user ID)
  "email": "user@bank.com",
  "roles": ["customer"],
  "exp": 1679385820,       // Expiration (Unix timestamp)
  "iat": 1679384920        // Issued at
}

// Signature = sign(base64(header) + "." + base64(payload), private_key)
```

**Verification**:

```
1. Decode header and payload (base64)
2. Verify signature with public key
3. Check expiration: now < exp
4. Extract claims for authorization
```

**Why use asymmetric (RS256)?**

- Private key: IAM service signs tokens
- Public key: All services verify tokens (no shared secret)
- If service compromised: Can't forge tokens

---

### Password Hashing

❌ **NEVER**:

```java
password_hash = sha256(password)  // BAD: Fast, no salt, rainbow table attack
```

✅ **ALWAYS**:

```java
password_hash = bcrypt(password, work_factor=12)  // SLOW by design, auto-salted
```

**Why bcrypt?**

- Intentionally slow (100ms per hash)
- Prevents brute force (attacker can only try 10 passwords/second)
- Auto-salted (same password → different hash each time)
- Work factor increases over time (as CPUs get faster)

**Verification**:

```java
bcrypt.compare(input_password, stored_hash)  // Constant-time comparison
```

---

### Rate Limiting

**Algorithms**:

**Token Bucket** (Recommended):

```
Bucket holds N tokens
Every request consumes 1 token
Tokens refill at rate R per second
If bucket empty: Reject request (429 Too Many Requests)

Example: 100 tokens, refill 10/sec
- Allows bursts (100 requests immediately)
- Sustained rate: 10 req/sec
```

**Implementation (Redis)**, as one atomic Lua script:

```
tokens, last = GET bucket            // missing bucket = full
tokens = min(capacity, tokens + (now - last) * rate)
allowed = tokens >= cost
if allowed: tokens = tokens - cost
SET bucket = tokens, now  (TTL = 2 * capacity / rate)
if not allowed: return 429 + Retry-After
```

Limits of this project: `docs/security/rate-limiting.md`.

**Common mistake** (a plain counter): `INCR key` + `EXPIRE key 60` on **every** request. Each call restarts the
60 seconds, so a client that never pauses is never counted from zero again and stays blocked.

---

## Database Patterns

### Pagination

**Offset-based** (Simple but slow):

```sql
SELECT * FROM transactions
ORDER BY created_at DESC
LIMIT 50 OFFSET 1000;  -- Page 21

Problem: Scans 1000 rows even though we skip them
```

**Cursor-based** (Fast):

```sql
SELECT * FROM transactions
WHERE created_at < '2026-03-28T10:00:00Z'  -- cursor
ORDER BY created_at DESC
LIMIT 50;

-- Next page: Use last item's created_at as cursor
```

---

### Soft Delete vs Hard Delete

**Hard Delete**: Actually remove row

```sql
DELETE FROM accounts WHERE id = 'acc_123';
Problem: Gone forever, no audit trail
```

**Soft Delete**: Mark as deleted

```sql
UPDATE accounts SET deleted_at = NOW() WHERE id = 'acc_123';
-- All queries exclude deleted: WHERE deleted_at IS NULL
```

**When to use soft delete**: Financial records (must keep for 7-10 years)

---

### Database Indexes

```sql
-- Without index: Full table scan (slow for large tables)
SELECT * FROM transactions WHERE account_id = 'acc_123';

-- With index: Direct lookup (fast)
CREATE INDEX idx_transactions_account ON transactions(account_id);

-- Composite index (for multi-column queries)
CREATE INDEX idx_transactions_account_date
ON transactions(account_id, created_at DESC);
```

**When to index**:

- Foreign keys
- Columns in WHERE clauses
- Columns in ORDER BY
- Columns in JOIN conditions

**Cost**: Slower writes (index must be updated), more storage

---

## API Design

### HTTP Status Codes

| Code    | Meaning               | When to Use                                    |
| ------- | --------------------- | ---------------------------------------------- |
| **200** | OK                    | Successful GET/PUT/PATCH                       |
| **201** | Created               | Successful POST (resource created)             |
| **204** | No Content            | Successful DELETE                              |
| **400** | Bad Request           | Invalid input (missing fields, invalid format) |
| **401** | Unauthorized          | Missing or invalid token                       |
| **403** | Forbidden             | Valid token but insufficient permissions       |
| **404** | Not Found             | Resource doesn't exist                         |
| **409** | Conflict              | Resource already exists, version mismatch      |
| **422** | Unprocessable Entity  | Valid format but business logic rejected       |
| **429** | Too Many Requests     | Rate limit exceeded                            |
| **500** | Internal Server Error | Unexpected server error                        |
| **503** | Service Unavailable   | Service down or overloaded                     |

---

### REST Conventions

```
GET    /v1/accounts          → List accounts (200)
GET    /v1/accounts/{id}     → Get account (200)
POST   /v1/accounts          → Create account (201)
PUT    /v1/accounts/{id}     → Replace account (200)
PATCH  /v1/accounts/{id}     → Update account (200)
DELETE /v1/accounts/{id}     → Delete account (204)

POST   /v1/accounts/{id}/close    → Action (not CRUD)
POST   /v1/accounts/{id}/freeze   → Action
```

**URL Structure**:

- Use nouns, not verbs: `/accounts` not `/getAccounts`
- Use plural: `/accounts` not `/account`
- Nest resources: `/accounts/{id}/transactions`
- Use hyphens, not underscores: `/account-statements`

---

### Error Response Format

**RFC 7807 Problem Details**:

```json
{
  "type": "https://bank.com/errors/insufficient-funds",
  "title": "Insufficient Funds",
  "status": 400,
  "detail": "Available balance $50.00 is less than transfer amount $100.00",
  "instance": "/v1/transfers/txn_123",
  "available_balance": "50.00",
  "requested_amount": "100.00"
}
```

---

## Event-Driven Architecture

### Event Types

**Domain Events** (what happened):

```json
{
  "event_type": "account.created",
  "event_id": "evt_123",
  "timestamp": "2026-03-28T10:30:00Z",
  "data": {
    "account_id": "acc_456",
    "user_id": "user_789",
    "account_type": "checking",
    "currency": "USD"
  }
}
```

**Command Events** (what should happen):

```json
{
  "event_type": "notification.send",
  "event_id": "evt_124",
  "timestamp": "2026-03-28T10:30:01Z",
  "data": {
    "user_id": "user_789",
    "template": "welcome_email",
    "channel": "email"
  }
}
```

---

### Kafka Topics

**Naming**: `<domain>.<entity>.<event>`

```
user.events         → user.registered, user.updated, user.deleted
account.events      → account.created, account.frozen, account.closed
transaction.events  → transaction.initiated, transaction.completed
audit.events        → All system events (for compliance)
```

**Partitioning Strategy**:

```
Partition by: user_id or account_id
Why: All events for same user go to same partition (ordering guaranteed)

partition = hash(user_id) % num_partitions
```

---

## Monitoring & Observability

### The Four Golden Signals

1. **Latency**: How long does it take?
   - Measure: P50, P95, P99, P99.9
   - Alert: P99 > 1 second

2. **Traffic**: How much demand?
   - Measure: Requests per second
   - Alert: Unusual spike or drop

3. **Errors**: What's failing?
   - Measure: Error rate (%)
   - Alert: Error rate > 1%

4. **Saturation**: How full is the system?
   - Measure: CPU, memory, disk, connections
   - Alert: CPU > 80% sustained

---

### Prometheus Metrics

**Counter** (only increases): Total requests, total errors

```
requests_total{service="iam", method="POST", endpoint="/login"} 1523
```
```java
registry.counter("requests_total", "service", "iam",
                 "method", "POST", "endpoint", "/login").increment();
```

**Gauge** (can increase/decrease): Active connections, queue size

```
active_connections{service="ledger"} 42
```
```java
Gauge.builder("active_connections", pool, HikariDataSource::getActiveConnections)
     .tag("service", "ledger").register(registry);
```

**Histogram** (distribution): Request duration, response size

```
http_request_duration_seconds_bucket{le="0.1"} 8000
http_request_duration_seconds_bucket{le="0.5"} 9500
http_request_duration_seconds_bucket{le="1.0"} 10000
```
```java
Timer.builder("http_request_duration_seconds")
     .publishPercentileHistogram()      // required for cross-instance P99
     .register(registry);
```

---

### Distributed Tracing

**Trace**: End-to-end request flow
**Span**: Single operation within trace

```
Trace ID: abc123

Span 1: API Gateway      [--------------------] 500ms
  Span 2: IAM Service    [-----] 50ms
  Span 3: Account Service      [----] 100ms
  Span 4: Ledger Service            [--------] 200ms
  Span 5: Notification Service         [---] 80ms
```

**Implementation**: Pass `trace_id` in headers, log with every operation.

---

## Common Pitfalls & Solutions

### Problem: Floating-Point Arithmetic

```java
❌ double balance = 0.1 + 0.2;                     // 0.30000000000000004

❌ BigDecimal bad = new BigDecimal(0.1);           // 0.1000000000000000055511151231...
   // Constructing from a double keeps the binary error!

✅ BigDecimal a = new BigDecimal("0.1");           // always the String constructor
   BigDecimal b = new BigDecimal("0.2");
   BigDecimal balance = a.add(b);                  // exactly 0.3

// And beware equals():
new BigDecimal("100.00").equals(new BigDecimal("100.0"))       // false! (scale differs)
new BigDecimal("100.00").compareTo(new BigDecimal("100.0")) == 0 // true - use this
```

**Rule**: NEVER use `float` or `double` for money. Use `Decimal` or store as cents (integer).

---

### Problem: Time Zones

```java
❌ LocalDateTime now = LocalDateTime.now();   // no zone - ambiguous, unorderable

✅ Instant now = Instant.now();               // always UTC, always unambiguous
   // Column type: TIMESTAMP WITH TIME ZONE
   // Convert to the user's zone only at the presentation edge:
   ZonedDateTime shown = now.atZone(ZoneId.of(user.getTimezone()));
```

Set the JVM to UTC too, so a developer laptop behaves like production:
`-Duser.timezone=UTC`

---

### Problem: Password Comparison Timing Attack

```java
❌ if (inputHash.equals(storedHash)) { ... }   // early exit leaks length/prefix

✅ if (passwordEncoder.matches(rawPassword, storedHash)) { ... }
   // BCryptPasswordEncoder compares in constant time

// For comparing raw tokens or HMAC signatures:
✅ MessageDigest.isEqual(expectedBytes, actualBytes);
```

---

### Problem: SQL Injection

```java
❌ String sql = "SELECT * FROM users WHERE email = '" + email + "'";
   // email = "'; DROP TABLE users; --"  → database destroyed

✅ jdbcTemplate.queryForObject(
       "SELECT * FROM users WHERE email = ?", User.class, email);

✅ @Query("select u from User u where u.email = :email")
   Optional<User> findByEmail(@Param("email") String email);

// Spring Data derived queries are parameterized automatically:
✅ Optional<User> findByEmail(String email);
```

---

### Problem: N+1 Query

```java
❌ List<Account> accounts = accountRepository.findByUserId(userId);
   for (Account a : accounts) {
       a.getBalances().size();        // lazy load fires 1 query PER account
   }

✅ @EntityGraph(attributePaths = "balances")
   List<Account> findByUserId(UUID userId);      // one query with a join

// Or an explicit fetch join:
✅ @Query("select distinct a from Account a left join fetch a.balances "
        + "where a.userId = :userId")
   List<Account> findWithBalances(@Param("userId") UUID userId);
```

Turn on `spring.jpa.properties.hibernate.generate_statistics=true` in dev — it prints the
query count per request, which makes N+1 obvious instead of invisible.

---

## Performance Rules of Thumb

| Operation              | Latency  | Notes                    |
| ---------------------- | -------- | ------------------------ |
| L1 cache               | 0.5 ns   |                          |
| L2 cache               | 7 ns     |                          |
| RAM                    | 100 ns   |                          |
| SSD                    | 150 μs   | 1000x slower than RAM    |
| Network (same DC)      | 500 μs   |                          |
| Network (cross-region) | 50 ms    | 100x slower than same DC |
| Database query         | 1-10 ms  | Depends on indexes       |
| Redis GET              | 0.1-1 ms | Fast cache               |

**Implication**:

- Cache in Redis for frequently accessed data
- Use database indexes
- Minimize cross-region calls
- Batch operations when possible

---

## When to Use What

### Database Choice

| Need                | Use                  |
| ------------------- | -------------------- |
| ACID transactions   | PostgreSQL (Oracle for the Ledger — ADR-010) |
| Time-series data    | TimescaleDB          |
| Session storage     | Redis                |
| Full-text search    | Elasticsearch        |
| Analytics           | Clickhouse, BigQuery |
| Graph relationships | Neo4j                |

---

### Communication Pattern

| Need                     | Use          |
| ------------------------ | ------------ |
| Synchronous, low-latency | gRPC         |
| Synchronous, external    | REST API     |
| Asynchronous             | Kafka events |
| Real-time push           | WebSockets   |

---

### Language Choice (for this project)

| Service      | Language         | Why                                   |
| ------------ | ---------------- | ------------------------------------- |
| API Gateway  | Java/Spring Boot | Unified policy enforcement and routing |
| IAM          | Java/Spring Boot | Security libraries, OAuth2 ecosystem   |
| Account      | Java/Spring Boot | Complex business logic, ORM            |
| Ledger       | Java/Spring Boot | BigDecimal precision, ACID integrity   |
| Transaction  | Java/Spring Boot | Saga orchestration, complex workflows  |
| Payment      | Java/Spring Boot | External integrations                  |
| Notification | Java/Spring Boot | Event-driven delivery at scale         |
| Audit        | Java/Spring Boot | Complex queries, compliance            |

---

## Useful Commands

### Docker

```bash
# Start all services
docker-compose up -d

# View logs
docker-compose logs -f [service_name]

# Restart service
docker-compose restart [service_name]

# Clean up
docker-compose down -v  # -v removes volumes
```

### PostgreSQL

```bash
# Connect to database
psql -h localhost -U banking_user -d iam_db

# List tables
\dt

# Describe table
\d table_name

# Execute SQL file
\i /path/to/script.sql

# Dump database
pg_dump -h localhost -U banking_user iam_db > backup.sql
```

### Oracle (Ledger Service)

```bash
# Connect (SQL*Plus inside the container)
docker exec -it oracle-ledger sqlplus ledger/<password>@FREEPDB1
```

```sql
-- List tables / describe one
SELECT table_name FROM user_tables;
DESC journal_lines

-- Who holds row locks right now?
SELECT sid, serial#, blocking_session, event, seconds_in_wait
  FROM v$session WHERE blocking_session IS NOT NULL;

-- Plan of the last statement actually executed
SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(format => 'ALLSTATS LAST'));

-- Logical export of the schema (not a substitute for RMAN backups)
-- expdp ledger/<password>@FREEPDB1 schemas=LEDGER directory=DATA_PUMP_DIR dumpfile=ledger.dmp
```

| PostgreSQL | Oracle |
|------------|--------|
| `UUID` | `RAW(16)` |
| `DECIMAL(19,4)` | `NUMBER(19,4)` |
| `NOW()` | `SYSTIMESTAMP` |
| `TEXT` | `VARCHAR2(4000)` / `CLOB` |
| `LIMIT n` | `FETCH FIRST n ROWS ONLY` |
| `COALESCE` | `COALESCE` / `NVL` |
| `EXPLAIN ANALYZE` | `DBMS_XPLAN.DISPLAY_CURSOR` |
| Error aborts transaction | Error rolls back only the statement |

### Kafka

```bash
# List topics
kafka-topics --bootstrap-server localhost:9092 --list

# Create topic
kafka-topics --bootstrap-server localhost:9092 --create \
  --topic user.events --partitions 3 --replication-factor 1

# Consume messages
kafka-console-consumer --bootstrap-server localhost:9092 \
  --topic user.events --from-beginning

# Produce message
echo '{"user_id":"123","event":"registered"}' | \
kafka-console-producer --bootstrap-server localhost:9092 \
  --topic user.events
```

### Redis

```bash
# Connect
redis-cli

# Get key
GET request_rate_limiter.{user-default.<sub>}.tokens

# Set key with expiry
SETEX session:abc 3600 "session_data"

# Delete key
DEL cache:balance:acc_123

# Clear all
FLUSHALL
```

---

## Additional Resources

### Must-Read Blog Posts

- Stripe: Idempotency Keys https://stripe.com/docs/api/idempotent_requests
- Uber: Schemaless (sharded MySQL) https://eng.uber.com/schemaless-part-one/
- Netflix: Hystrix (Circuit Breaker) https://netflixtechblog.com/
- Airbnb: Chronos (distributed cron) https://airbnb.io/

### Documentation

- PostgreSQL: https://www.postgresql.org/docs/
- Kafka: https://kafka.apache.org/documentation/
- gRPC: https://grpc.io/docs/
- Spring Boot: https://spring.io/guides

### Tools

- Postman: API testing
- k6: Load testing
- DBeaver: Database GUI
- Prometheus: Metrics
- Grafana: Dashboards
- Jaeger: Tracing

---

**Remember**: When stuck, ask yourself:

1. "How would a real bank handle this?"
2. "What could go wrong?" (Design for failure)
3. "Is this secure?" (Security first)
4. "Can I audit this?" (Compliance matters)
5. "Does this scale?" (Think 10x growth)

Good luck building your banking system! 🚀
