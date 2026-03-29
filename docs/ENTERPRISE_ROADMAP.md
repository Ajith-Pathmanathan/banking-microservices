# 🏦 Enterprise Banking Microservices - 120-Day Roadmap

**Duration**: 120 days × 2 hours = 240 hours  
**Approach**: Learn by building - Research, Design, Implement Iteratively  
**Philosophy**: Struggle through implementation, understand the "Why"

---

## How to Use This Roadmap

- **Each day is standalone**: You can complete tasks out of order if needed
- **2-hour time-box**: Stop after 2 hours, even if incomplete. Resume next day.
- **Research First**: Always understand the concept before coding
- **No Copy-Paste**: Type everything yourself to build muscle memory
- **Pseudo-code provided**: Translate to your chosen language
- **Document learnings**: Keep a daily log of what you learned and struggled with

---

# Phase 1: Foundation & Infrastructure (Days 1-15)

## Day 1: Project Structure & Development Environment

**Goal**: Set up a professional Java Spring Boot microservices workspace

**Theory**: Standardizing on Java + Spring Boot simplifies onboarding, deployment, and operations while still supporting enterprise-grade throughput and reliability. A single-language platform reduces cognitive load and makes cross-service patterns (security, observability, resilience) consistent.

**Task** (2 hours):

1. Install prerequisites: Docker, PostgreSQL client, JDK 21, Maven or Gradle
2. Create professional directory structure:
   ```
   banking-microservices/
   ├── services/
   │   ├── api-gateway/
   │   ├── iam-service/
   │   ├── ledger-service/
   │   └── ...
   ├── shared/
   │   ├── proto/
   │   └── libraries/
   ├── infrastructure/
   └── scripts/
   ```
3. Initialize Git with proper `.gitignore`
4. Create a `DECISIONS.md` to log architectural decisions (ADR format)

**Research Questions**:

- Why do some fintech teams standardize on one language for all services?
- What is an ADR (Architecture Decision Record)?

---

## Day 2: Infrastructure as Code - Database Setup

**Goal**: Understand multi-tenant database architecture

**Theory**: Real banks NEVER share databases between services. Each service owns its data completely. This enables independent scaling, deployment, and prevents cascade failures. One compromised service can't access another's data.

**Task** (2 hours):

1. Create `docker-compose.yml` with:
   - PostgreSQL container
   - 8 separate databases (one per service)
   - 8 separate database users with ONLY permissions to their own DB
2. Write `init-databases.sql` script
3. Add health checks to all containers
4. Document WHY we use separate databases in `DECISIONS.md`

**Research Questions**:

- What is database-per-service pattern?
- What are the tradeoffs vs shared database?
- How do banks handle GDPR right-to-erasure across services?

**Pseudo-code**:

```sql
-- For each service:
CREATE DATABASE {service}_db WITH OWNER {service}_user ENCODING 'UTF8';
CREATE USER {service}_user WITH PASSWORD 'secure_password';
GRANT ALL PRIVILEGES ON DATABASE {service}_db TO {service}_user;
-- Critical: REVOKE access from other users
```

---

## Day 3: Infrastructure - Message Queue Setup

**Goal**: Understand event-driven architecture foundations

**Theory**: Banks process millions of transactions daily. Synchronous service calls create tight coupling and cascade failures. Event-driven architecture using Kafka provides: audit trail (immutable log), replay capability (disaster recovery), and loose coupling (services evolve independently).

**Task** (2 hours):

1. Add Kafka + Zookeeper to `docker-compose.yml`
2. Add Kafka UI tool for debugging
3. Create initial topic structure:
   - `user.events` (user registration, updates)
   - `account.events` (account creation, status changes)
   - `transaction.events` (money movements)
   - `audit.events` (all system events)
4. Configure topic partitions (research optimal count)
5. Test with kafka-console-producer/consumer

**Research Questions**:

- What is event sourcing? How is it different from event-driven?
- Why do banks need immutable event logs?
- What are Kafka partitions and how do they affect ordering?
- What is idempotent consumer pattern?

---

## Day 4: Observability Stack - Monitoring Setup

**Goal**: Build production-grade observability from day 1

**Theory**: You can't manage what you can't measure. Real financial systems require:

- **Metrics** (Prometheus): Response times, error rates, throughput
- **Logs** (ELK Stack): Structured logs for debugging
- **Traces** (Jaeger): Track requests across multiple services
- **Dashboards** (Grafana): Business and technical metrics

**Task** (2 hours):

1. Add to `docker-compose.yml`:
   - Prometheus (scrape configs for all services)
   - Grafana (with datasource pre-configured)
   - Jaeger (distributed tracing)
2. Create initial Grafana dashboard structure
3. Define SLOs (Service Level Objectives) for banking:
   - P99 latency < 100ms for balance checks
   - P99 latency < 500ms for transfers
   - 99.99% uptime (4 nines = 52 minutes downtime/year)
   - Zero data loss tolerance

**Research Questions**:

- What are the four golden signals of monitoring?
- What's the difference between SLA, SLO, and SLI?
- How do banks measure availability vs uptime?

---

## Day 5: Security Foundation - Secrets Management

**Goal**: Never commit secrets to version control

**Theory**: Banks lose licenses and face lawsuits when credentials leak. Production systems use:

- **Development**: Environment variables + .env files (git-ignored)
- **Staging/Production**: HashiCorp Vault, AWS Secrets Manager, or Kubernetes Secrets
- **Principle**: Secrets are injected at runtime, never stored in code

**Task** (2 hours):

1. Research HashiCorp Vault vs AWS Secrets Manager
2. Add Vault to `docker-compose.yml` for local dev
3. Create secrets structure:
   ```
   secret/
   ├── databases/
   │   ├── iam-db
   │   ├── ledger-db
   │   └── ...
   ├── api-keys/
   │   ├── stripe
   │   └── twilio
   └── jwt/
       ├── private-key
       └── public-key
   ```
4. Write script to seed Vault with dev secrets
5. Document secret rotation policy

**Research Questions**:

- How often should database passwords be rotated?
- What is the difference between encryption at-rest vs in-transit?
- How do banks handle key rotation without downtime?

---

## Day 6: Protocol Buffers - Service Contracts

**Goal**: Define service interfaces before implementation

**Theory**: In microservices, the API contract is THE most important artifact. Protocol Buffers provide:

- Strongly-typed interfaces (catches errors at compile-time)
- Language-agnostic contracts with Java-generated server/client stubs
- Backward/forward compatibility (services can deploy independently)
- Auto-generated client libraries

**Task** (2 hours):

1. Install `protoc` compiler + plugins
2. Create `shared/proto/` structure:
   ```
   proto/
   ├── common/v1/
   │   ├── money.proto
   │   ├── pagination.proto
   │   └── errors.proto
   ├── iam/v1/
   │   └── iam.proto
   └── ledger/v1/
       └── ledger.proto
   ```
3. Define `Money` message type (critical for banking):
   ```protobuf
   message Money {
     string amount = 1;  // Use string, not float!
     string currency = 2; // ISO 4217 code
   }
   ```
4. Research WHY we use strings for money amounts

**Research Questions**:

- Why do banks never use `float` or `double` for money?
- What is the Banker's Rounding rule?
- What are the risks of floating-point arithmetic in finance?
- How do you represent negative balances?

**Key Learning**: `0.1 + 0.2 = 0.30000000000000004` in floating point. This is CATASTROPHIC in banking.

---

## Day 7: Data Modeling - Account Service Schema

**Goal**: Design a banking account schema that handles real-world complexity

**Theory**: Account management is harder than it looks. Real banks support:

- Multiple account types (checking, savings, investment, loan)
- Joint accounts (multiple owners)
- Account hierarchies (business with sub-accounts)
- Freezing/unfreezing (legal holds)
- State transitions (pending → active → closed)

**Task** (2 hours):

1. Design `accounts` table schema
2. Add critical constraints:
   - Account numbers must be unique
   - Closed accounts cannot be reopened
   - Status transitions must be valid (FSM)
3. Design `account_owners` junction table (many-to-many)
4. Add audit columns (created_by, updated_by, deleted_at)
5. Define indexes for common queries

**Research Questions**:

- What is a Finite State Machine (FSM)?
- What is soft delete vs hard delete? When to use each?
- What is optimistic locking? Why do banks need it?

**Pseudo-schema**:

```sql
CREATE TABLE accounts (
    id UUID PRIMARY KEY,
    account_number VARCHAR(20) UNIQUE NOT NULL,
    account_type VARCHAR(20) NOT NULL, -- checking, savings, etc
    status VARCHAR(20) NOT NULL,       -- pending, active, frozen, closed
    currency VARCHAR(3) NOT NULL DEFAULT 'USD',
    opened_at TIMESTAMP NOT NULL,
    closed_at TIMESTAMP,
    closed_reason TEXT,
    version BIGINT NOT NULL DEFAULT 0, -- For optimistic locking
    created_at TIMESTAMP NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMP NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_status CHECK (status IN (...)),
    CONSTRAINT closed_immutable CHECK (closed_at IS NULL OR status = 'closed')
);
```

---

## Day 8: Data Modeling - Ledger Schema (Double-Entry)

**Goal**: Implement the foundation of all banking: double-entry bookkeeping

**Theory**: Double-entry bookkeeping has been used since the 14th century. Every transaction has two sides:

- **Debit**: Money leaving (increases assets, decreases liabilities)
- **Credit**: Money entering (decreases assets, increases liabilities)

The fundamental equation: **Assets = Liabilities + Equity**

For every transaction: **Sum(Debits) = Sum(Credits)** (always balanced)

This creates a self-auditing system. If totals don't match, you have a bug.

**Task** (2 hours):

1. Research double-entry bookkeeping (seriously, spend 30 min on this)
2. Design three tables:
   - `ledger_accounts` (stores current balances)
   - `journal_entries` (groups related transactions)
   - `journal_lines` (individual debits/credits)
3. Add check constraint: Each journal entry must balance
4. Design indexes for balance calculations

**Research Questions**:

- What's the difference between a ledger and a journal?
- How do banks calculate available vs pending balance?
- What is a "hold" on funds?
- How do banks handle overdrafts?

**Pseudo-schema**:

```sql
CREATE TABLE journal_entries (
    id UUID PRIMARY KEY,
    entry_type VARCHAR(50) NOT NULL, -- transfer, deposit, fee, etc
    idempotency_key VARCHAR(255) UNIQUE NOT NULL,
    description TEXT,
    created_at TIMESTAMP NOT NULL DEFAULT NOW()
);

CREATE TABLE journal_lines (
    id UUID PRIMARY KEY,
    journal_entry_id UUID NOT NULL REFERENCES journal_entries(id),
    ledger_account_id UUID NOT NULL,
    line_type VARCHAR(10) NOT NULL, -- debit or credit
    amount DECIMAL(19, 4) NOT NULL,

    CONSTRAINT positive_amount CHECK (amount > 0)
);

-- Critical check: Every entry must balance
-- Sum(credits) = Sum(debits) for each journal_entry
```

---

## Day 9: Idempotency Pattern - Theory & Design

**Goal**: Prevent the nightmare of double-charging customers

**Theory**: Idempotency is THE most critical pattern in banking. Network failures, retries, and user double-clicks are inevitable. An idempotent operation produces the same result when called multiple times.

Real example: User clicks "Pay $100". Request times out. User clicks again. Without idempotency: charged $200. With idempotency: second request returns cached response from first request.

**Task** (2 hours):

1. Read your existing `idempotency.md` doc thoroughly
2. Design idempotency key format:
   ```
   idk_{service}_{operation}_{timestamp}_{random}
   Example: idk_payment_create_1679384920_abc123xyz
   ```
3. Design storage strategy:
   - Option A: Redis (fast, TTL-based expiry)
   - Option B: Database table (permanent audit trail)
   - Recommended: Both (Redis for speed, DB for audit)
4. Design TTL policy (how long to store keys)
5. Design conflict resolution (what if key exists but operation still processing?)

**Research Questions**:

- What RFC defines idempotency for HTTP?
- How long should idempotency keys be stored? (24 hours? 7 days?)
- What if user submits same key with DIFFERENT parameters?
- How do you handle idempotency with eventual consistency?

**Pseudo-code**:

```
function handleRequest(request, idempotencyKey):
    stored = checkIdempotencyStore(idempotencyKey)

    if stored exists:
        if stored.status == "processing":
            return 409 Conflict "Request already processing"
        else:
            return stored.response  // Return cached response

    // Mark as processing
    storeIdempotency(idempotencyKey, status="processing")

    try:
        result = processRequest(request)
        storeIdempotency(idempotencyKey, status="completed", response=result)
        return result
    catch error:
        storeIdempotency(idempotencyKey, status="failed", error=error)
        throw error
```

---

## Day 10: Database Migrations Strategy

**Goal**: Learn to evolve database schemas without downtime

**Theory**: Banks cannot have downtime for schema changes. Production databases with millions of rows require careful migration strategies:

- **Backward-compatible changes**: Add new columns (deployed first)
- **Forward-compatible changes**: Remove old columns (deployed last)
- **Zero-downtime pattern**: Expand-Migrate-Contract

**Task** (2 hours):

1. Choose migration tool for Spring Boot services:
   - Preferred: `Flyway`
   - Alternative: `Liquibase`
2. Set up migration framework for all 8 databases
3. Create naming convention:
   ```
   V001__initial_schema.sql
   V002__add_account_status_index.sql
   V003__add_kyc_level_column.sql
   ```
4. Write your first migration: IAM users table
5. Practice rollback procedure

**Research Questions**:

- What is the expand-migrate-contract pattern?
- How do you rename a column without downtime?
- What if a migration fails halfway through?
- How do you test migrations on production-sized data?

---

## Day 11: API Design - RESTful Standards

**Goal**: Design consistent, predictable APIs

**Theory**: Well-designed APIs are a product. They should be:

- **Consistent**: Same patterns across all endpoints
- **Predictable**: Developers can guess the next endpoint
- **Versioned**: Allow evolution without breaking clients
- **Well-documented**: OpenAPI/Swagger specification

**Task** (2 hours):

1. Define API standards document:
   - URL structure: `/v1/accounts/{id}/transactions`
   - HTTP verbs: GET (read), POST (create), PUT (replace), PATCH (update), DELETE
   - Response codes: 200 OK, 201 Created, 400 Bad Request, 401 Unauthorized, 403 Forbidden, 404 Not Found, 409 Conflict, 429 Too Many Requests, 500 Internal Server Error
   - Error format (RFC 7807 Problem Details)
   - Pagination (cursor-based vs offset)
2. Design 10 core endpoints across services
3. Document each with:
   - Purpose
   - Request/response schemas
   - Possible error codes
   - Rate limits

**Research Questions**:

- What is REST? What are the constraints?
- Cursor-based vs offset-based pagination: pros/cons?
- Why do APIs need versioning?
- What is HATEOAS? (Spoiler: you probably don't need it)

**Example Endpoint Design**:

```
POST /v1/transfers
Headers:
  Authorization: Bearer <jwt>
  Idempotency-Key: idk_xxx
  Content-Type: application/json

Request Body:
{
  "from_account": "acc_111",
  "to_account": "acc_222",
  "amount": "100.00",
  "currency": "USD",
  "description": "Rent payment"
}

Response: 201 Created
{
  "transfer_id": "txn_456",
  "status": "pending",
  "created_at": "2026-03-28T10:30:00Z"
}
```

---

## Day 12: Authentication Design - JWT Strategy

**Goal**: Design a secure, scalable token-based authentication system

**Theory**: Banks use short-lived access tokens (15 minutes) + long-lived refresh tokens (30 days). This limits damage if an access token is stolen. The token contains all authorization data (claims), eliminating database lookups on every request.

**Task** (2 hours):

1. Design JWT payload structure:
   ```json
   {
     "sub": "user_123", // User ID
     "email": "user@example.com",
     "roles": ["customer"],
     "permissions": ["read:account", "write:transfer"],
     "kyc_level": "verified",
     "2fa_verified": true,
     "session_id": "sess_abc", // For logout all sessions
     "iat": 1679384920, // Issued at
     "exp": 1679385820 // Expires in 15 min
   }
   ```
2. Design refresh token flow
3. Design token revocation strategy:
   - Problem: JWTs are stateless, can't revoke individual tokens
   - Solution: Maintain blacklist in Redis or tie to session_id
4. Design 2FA integration (token only valid after 2FA)

**Research Questions**:

- Why are JWTs better than session cookies for microservices?
- What's the difference between symmetric (HS256) vs asymmetric (RS256) signing?
- How do you handle key rotation?
- What is a JWT refresh token rotation?

---

## Day 13: Authorization Design - RBAC vs ABAC

**Goal**: Design fine-grained permissions system

**Theory**:

- **RBAC** (Role-Based Access Control): User has roles, roles have permissions
  - Simple, works for most cases
  - Example: "admin" can do everything, "customer" can only access own accounts
- **ABAC** (Attribute-Based Access Control): Decisions based on attributes
  - Flexible, handles complex rules
  - Example: "Allow if user.kyc_level >= 'verified' AND transaction.amount <= user.daily_limit"

Banks use hybrid: RBAC for basic structure + ABAC for business rules.

**Task** (2 hours):

1. Design role hierarchy:
   ```
   admin → can access all accounts, all operations
   support → can view accounts, cannot transfer money
   customer → can only access own accounts
   ```
2. Design permission structure:
   ```
   resource:action
   accounts:read
   accounts:create
   accounts:update
   transfers:create
   transfers:approve (for large amounts)
   ```
3. Design attribute-based rules:
   - Transfers > $10,000 require 2FA
   - International transfers require KYC level 2
   - Weekend transfers require risk review
4. Document cascade: "If user deleted, what happens to their accounts?"

**Research Questions**:

- How do banks handle privileged access (admin actions)?
- What is the principle of least privilege?
- How often should permissions be audited?

---

## Day 14: Rate Limiting & DDoS Protection

**Goal**: Protect services from abuse and overload

**Theory**: Banks face constant attacks: credential stuffing, DoS, scraping. Rate limiting protects both from malicious attacks and from poorly-written client apps that retry too aggressively.

Multiple layers:

1. **Infrastructure layer**: Cloudflare, AWS Shield (DDoS protection)
2. **Gateway layer**: Rate limit by API key / user
3. **Service layer**: Rate limit specific operations (e.g., only 3 password reset requests per hour)

**Task** (2 hours):

1. Design rate limiting tiers:
   ```
   Anonymous:  10 req/min  (login, register)
   Basic user: 100 req/min (normal operations)
   Premium:    1000 req/min
   Partner:    10000 req/min (for integrations)
   ```
2. Choose algorithm:
   - Token Bucket (allows bursts, recommended)
   - Leaky Bucket (smooth traffic)
   - Fixed Window (simple but has boundary issue)
   - Sliding Window (accurate but complex)
3. Design rate limit headers:
   ```
   X-RateLimit-Limit: 100
   X-RateLimit-Remaining: 47
   X-RateLimit-Reset: 1679385820
   ```
4. Design response when limit hit:
   ```
   429 Too Many Requests
   Retry-After: 60
   ```

**Research Questions**:

- What's the difference between throttling and rate limiting?
- How do distributed rate limiters work?
- How do you rate limit by IP vs by user?
- What's the "thundering herd" problem?

---

## Day 15: Audit Logging Design

**Goal**: Design comprehensive audit trail for compliance

**Theory**: Banks are required by law to keep immutable audit logs of all operations:

- Who did what, when, and why
- Logs must be tamper-proof
- Logs must be retained for 7-10 years
- Logs must be searchable for investigations

**Task** (2 hours):

1. Design audit event structure:
   ```json
   {
     "event_id": "evt_123",
     "timestamp": "2026-03-28T10:30:00Z",
     "actor": {
       "type": "user|service|system",
       "id": "user_123",
       "ip_address": "192.168.1.1",
       "user_agent": "..."
     },
     "action": "transfer.create",
     "resource": {
       "type": "transaction",
       "id": "txn_456"
     },
     "result": "success|failure",
     "metadata": {
       "amount": "100.00",
       "from_account": "acc_111",
       "to_account": "acc_222"
     }
   }
   ```
2. Define which events to audit (everything that mutates data)
3. Design storage strategy:
   - Hot storage: PostgreSQL (last 90 days)
   - Warm storage: TimescaleDB (last 2 years)
   - Cold storage: S3 Glacier (7+ years)
4. Design tamper-proof mechanism (append-only, write-once)

**Research Questions**:

- What is the difference between audit logs and application logs?
- What is a CTR (Currency Transaction Report)?
- What is a SAR (Suspicious Activity Report)?
- How do banks detect money laundering in logs?

---

# Phase 2: Core Services (Days 16-45)

## Day 16-20: IAM Service - User Management (5 days)

### Day 16: IAM - User Registration

**Goal**: Implement secure user registration with validation

**Theory**: User registration is the entry point. Must validate:

- Email uniqueness (avoid credential stuffing)
- Password strength (minimum 12 chars, complexity rules)
- Rate limiting (prevent spam registrations)
- Email verification (prove ownership)

**Task** (2 hours):

1. Set up Spring Boot project structure
2. Create `User` entity with fields:
   - id, email, password_hash (NEVER store plain passwords)
   - email_verified, phone_verified
   - kyc_level (none, basic, verified)
   - status (pending, active, suspended, closed)
   - created_at, updated_at
3. Implement POST `/v1/auth/register` endpoint:
   - Validate email format
   - Check email uniqueness
   - Hash password with bcrypt (work factor 12-14)
   - Store user with status='pending'
   - Generate email verification token
   - Send verification email (stub for now)
4. Implement input validation:
   - Email: RFC 5322 compliant
   - Password: Minimum 12 chars, at least 1 uppercase, 1 lowercase, 1 number, 1 special char

**Research Questions**:

- Why bcrypt instead of SHA-256?
- What is a work factor / cost factor?
- How do you prevent email enumeration attacks?
- What is the OWASP password guidelines?

**Pseudo-code**:

```
function register(email, password):
    // Validate input
    if not isValidEmail(email):
        throw BadRequest("Invalid email format")

    if not isStrongPassword(password):
        throw BadRequest("Password too weak")

    // Check uniqueness (prevents timing attack: always check existence)
    existingUser = findUserByEmail(email)
    if existingUser:
        // Don't reveal that email exists! Return generic message
        return "If email is valid, you'll receive verification link"

    // Hash password (NEVER store plaintext)
    passwordHash = bcrypt.hash(password, workFactor=12)

    // Create user
    user = User(
        id=generateUUID(),
        email=email,
        password_hash=passwordHash,
        status='pending',
        email_verified=false
    )

    database.save(user)

    // Generate verification token
    token = generateSecureToken()
    saveVerificationToken(user.id, token, expiresIn=24hours)

    // Send email (async)
    sendVerificationEmail(email, token)

    // Publish event
    publishEvent("user.registered", user.id)

    return "Check your email for verification link"
```

---

### Day 17: IAM - Email Verification

**Goal**: Implement secure email verification flow

**Theory**: Unverified emails lead to account takeovers. The verification token should:

- Be cryptographically random (not guessable)
- Expire after 24 hours
- Be single-use (consumed after verification)

**Task** (2 hours):

1. Create `email_verification_tokens` table
2. Implement token generation:
   - Use `crypto/rand` (NOT `math/rand`)
   - 32 bytes of entropy minimum
   - Store hash of token, not plaintext (prevents DB breach from being useful)
3. Implement GET `/v1/auth/verify-email?token=xxx`
4. Handle edge cases:
   - Token expired
   - Token already used
   - Token doesn't exist
   - User already verified
5. After verification:
   - Update user.email_verified = true
   - Update user.status = 'active'
   - Delete verification token
   - Publish "user.verified" event

**Research Questions**:

- Why store hash of token instead of plaintext?
- What's the difference between random and secure random?
- Should verification links work multiple times? (No!)

---

### Day 18: IAM - Login & JWT Generation

**Goal**: Implement secure login with JWT issuance

**Theory**: Login is high-risk:

- Credential stuffing (attackers use leaked passwords)
- Brute force attacks (try common passwords)
- Rate limiting is critical (max 5 attempts per 15 minutes)

**Task** (2 hours):

1. Implement POST `/v1/auth/login`:
   - Validate email & password
   - Rate limit: 5 attempts per 15 minutes per email
   - Check user exists & email verified
   - Verify password with bcrypt.compare()
   - Generate access token (15 min expiry)
   - Generate refresh token (30 day expiry)
   - Store refresh token in database (for revocation)
   - Return both tokens
2. Implement JWT generation:
   - Sign with RS256 (asymmetric)
   - Include claims: user_id, email, roles, kyc_level
   - Set expiration
3. Handle failed login:
   - Log attempt (for fraud detection)
   - Don't reveal if email exists ("Invalid credentials")
   - Lock account after 10 failed attempts

**Research Questions**:

- Why use bcrypt.compare() instead of comparing hashes?
- What is timing attack in password comparison?
- How do you detect credential stuffing?

**Pseudo-code**:

```
function login(email, password):
    // Check rate limit
    attempts = getLoginAttempts(email, last15Minutes)
    if attempts >= 5:
        throw TooManyRequests("Too many login attempts. Try again in 15 minutes")

    // Find user (constant-time operation)
    user = findUserByEmail(email)

    // Always call bcrypt even if user not found (prevents timing attack)
    if user:
        passwordMatch = bcrypt.compare(password, user.password_hash)
    else:
        bcrypt.compare(password, "$2a$12$fakehashtopreventtimingattack")
        passwordMatch = false

    if not passwordMatch:
        incrementLoginAttempts(email)
        logFailedLogin(email, ip_address)
        throw Unauthorized("Invalid credentials")

    // Check user status
    if not user.email_verified:
        throw Forbidden("Please verify your email")

    if user.status != 'active':
        throw Forbidden("Account is not active")

    // Generate tokens
    accessToken = generateJWT(
        subject=user.id,
        claims={
            email: user.email,
            roles: user.roles,
            kyc_level: user.kyc_level
        },
        expiresIn=15minutes
    )

    refreshToken = generateSecureToken()
    saveRefreshToken(user.id, refreshToken, expiresIn=30days)

    // Clear login attempts
    clearLoginAttempts(email)

    // Log successful login
    logSuccessfulLogin(user.id, ip_address)

    return {
        access_token: accessToken,
        refresh_token: refreshToken,
        expires_in: 900 // 15 minutes in seconds
    }
```

---

### Day 19: IAM - Refresh Token Flow

**Goal**: Implement token refresh without re-authentication

**Theory**: Short-lived access tokens improve security. Refresh tokens allow getting new access tokens without logging in again. If refresh token is stolen, attacker has 30-day window. Mitigation: refresh token rotation (invalidate old token when new one issued).

**Task** (2 hours):

1. Create `refresh_tokens` table:
   - token_hash (hashed value)
   - user_id
   - expires_at
   - revoked_at
   - replaced_by (for rotation)
2. Implement POST `/v1/auth/refresh`:
   - Validate refresh token exists & not expired
   - Check not revoked
   - Generate new access token
   - Generate new refresh token (rotation)
   - Mark old refresh token as replaced
   - Return new tokens
3. Implement token family tracking (detect reuse)
4. If old token reused: revoke entire family (possible attack)

**Research Questions**:

- What is refresh token rotation?
- What is refresh token family?
- How do you handle refresh token theft?

---

### Day 20: IAM - Password Reset Flow

**Goal**: Implement secure password reset

**Theory**: Password reset is high-risk:

- Must verify user identity (send to registered email)
- Token must expire quickly (1 hour max)
- Must be single-use
- New password must be different from old

**Task** (2 hours):

1. Implement POST `/v1/auth/forgot-password`:
   - Rate limit: 3 requests per hour per email
   - Generate reset token (expires in 1 hour)
   - Send email with reset link
   - Don't reveal if email exists
2. Implement POST `/v1/auth/reset-password`:
   - Validate token exists & not expired
   - Validate new password strength
   - Check new password != old password
   - Hash new password
   - Update user
   - Revoke all refresh tokens (force re-login everywhere)
   - Send notification email "Your password was changed"
3. Log all password changes for audit

**Research Questions**:

- Should password reset revoke all sessions?
- How do you prevent password reset phishing?

---

## Day 21-25: Account Service (5 days)

### Day 21: Account Creation with FSM

**Goal**: Implement account lifecycle with finite state machine

**Theory**: Account lifecycle is complex:

```
pending → active → frozen → closed
          ↓
       suspended
```

Not all transitions are valid (can't go from closed → active). FSM prevents invalid state transitions.

**Task** (2 hours):

1. Create `accounts` table (from Day 7 design)
2. Implement state machine:
   ```
   Allowed transitions:
   pending → active (KYC completed)
   active → frozen (legal hold)
   active → suspended (suspicious activity)
   frozen → active (hold released)
   suspended → closed (terminated)
   active → closed (user requested)
   ```
3. Implement POST `/v1/accounts`:
   - Check user authenticated (require JWT)
   - Check user doesn't have too many accounts (limit 5)
   - Validate account type (checking, savings)
   - Generate unique account number
   - Create in 'pending' state
   - Publish "account.created" event
4. Implement validation: User can't create account if KYC not completed

**Research Questions**:

- How do banks generate account numbers?
- What's IBAN vs account number?
- Can account numbers be reused after closure? (NO!)

**Pseudo-code**:

```
enum AccountStatus:
    PENDING
    ACTIVE
    FROZEN
    SUSPENDED
    CLOSED

class AccountStateMachine:
    def allowedTransitions():
        return {
            PENDING: [ACTIVE, CLOSED],
            ACTIVE: [FROZEN, SUSPENDED, CLOSED],
            FROZEN: [ACTIVE, CLOSED],
            SUSPENDED: [CLOSED],
            CLOSED: [] // Terminal state
        }

    def transition(currentStatus, newStatus):
        if newStatus not in allowedTransitions()[currentStatus]:
            throw InvalidStateTransitionError()
        return newStatus

function createAccount(userId, accountType):
    // Validate user
    user = getUser(userId)
    if user.kyc_level == 'none':
        throw Forbidden("Complete KYC before opening account")

    // Check account limit
    existingAccounts = countUserAccounts(userId)
    if existingAccounts >= 5:
        throw BadRequest("Maximum account limit reached")

    // Generate account number (10-12 digits, checksum)
    accountNumber = generateAccountNumber()

    // Create account
    account = Account(
        id=generateUUID(),
        user_id=userId,
        account_number=accountNumber,
        type=accountType,
        status=PENDING,
        currency='USD',
        opened_at=now()
    )

    database.save(account)

    // Create ledger entry (zero balance)
    ledgerService.createLedgerAccount(account.id, currency='USD')

    // Publish event
    publishEvent("account.created", account)

    // Auto-activate if KYC verified
    if user.kyc_level == 'verified':
        account.status = ACTIVE
        database.update(account)
        publishEvent("account.activated", account)

    return account
```

---

### Day 22: Account Operations

**Goal**: Implement account read operations with authorization

**Theory**: Users should only see their own accounts (unless joint account). Support staff might see accounts for support. Must check authorization on EVERY request.

**Task** (2 hours):

1. Implement GET `/v1/accounts`:
   - List current user's accounts only
   - Filter by status (e.g., active only)
   - Pagination (cursor-based)
   - Sort by opened_at
2. Implement GET `/v1/accounts/{id}`:
   - Check user owns account OR is support staff
   - Return full account details
   - Include current balance (call Ledger service)
3. Implement authorization middleware:
   - Extract user_id from JWT
   - Verify account belongs to user
4. Handle errors gracefully:
   - 404 vs 403 (don't leak information)

---

### Day 23: Account Closure

**Goal**: Implement secure account closure

**Theory**: Can't just delete account. Must:

- Check balance is zero
- Move to 'closed' state (soft delete)
- Keep record for auditing (7-10 years)
- Prevent any future transactions

**Task** (2 hours):

1. Implement POST `/v1/accounts/{id}/close`:
   - Verify user owns account
   - Check account status is 'active'
   - Call Ledger service to check balance
   - If balance > 0: reject closure
   - If balance < 0: reject (must be settled first)
   - Update status to 'closed'
   - Set closed_at timestamp
   - Record closure reason
   - Publish "account.closed" event
2. Implement validation: Closed accounts reject all operations
3. Design closure reasons enum:
   - user_requested
   - duplicate
   - fraudulent
   - regulatory
   - dormant

**Research Questions**:

- What happens to interest accrued after closure request?
- Can closed accounts be reopened? (Usually no)

---

### Day 24: Joint Accounts

**Goal**: Implement multi-owner accounts

**Theory**: Joint accounts have multiple owners. Each owner has full access (in most cases). Complex rules:

- All owners must consent to open
- Any owner can transact
- Account closure requires all owners' consent (or one owner can remove self)

**Task** (2 hours):

1. Create `account_owners` table:
   - account_id
   - user_id
   - ownership_type (primary, joint)
   - permissions (view_only, transact)
   - added_at
   - added_by
2. Implement POST `/v1/accounts/{id}/owners`:
   - Add new owner (requires primary owner)
   - Send invitation to new owner
   - New owner must accept
3. Update authorization logic:
   - User can access account if they're an owner
4. Update closure logic:
   - Only primary owner can close
   - OR all owners must consent

**Research Questions**:

- What's the difference between joint vs authorized user?
- How do disputes between joint owners get resolved?

---

### Day 25: Account Freeze/Unfreeze

**Goal**: Implement legal hold functionality

**Theory**: Banks must support freezing accounts:

- Court orders
- Fraud investigation
- Debt collection
  Frozen accounts: no withdrawals, but can receive deposits.

**Task** (2 hours):

1. Implement POST `/v1/accounts/{id}/freeze`:
   - Role check: only support/admin can freeze
   - Transition: active → frozen
   - Record freeze reason (legal_hold, fraud, etc)
   - Record freeze authority (court order number)
   - Publish "account.frozen" event
2. Implement POST `/v1/accounts/{id}/unfreeze`:
   - Role check: only admin
   - Transition: frozen → active
   - Record unfreeze reason
   - Publish event
3. Update Ledger service:
   - Frozen accounts: reject debits, allow credits
4. Design audit trail for freeze/unfreeze actions

---

## Day 26-35: Ledger Service (10 days)

### Day 26: Ledger Account Creation

**Goal**: Set up ledger entries for each banking account

**Theory**: Ledger service is separate from Account service:

- Account service: metadata (account number, type, owner)
- Ledger service: money (balances, transactions)

Separation of concerns allows scaling independently.

**Task** (2 hours):

1. Set up Spring Boot project with:
   - Java 21 + Spring Boot 3.x
   - Spring Web + Spring Data JPA
   - Flyway migrations
   - BigDecimal for precise monetary calculations
   - Java gRPC starter/client for internal service communication
2. Create `ledger_accounts` table (from Day 8 design)
3. Implement gRPC service `CreateLedgerAccount`:
   - Called by Account service when account created
   - Initialize with zero balance
   - Set currency
   - Return ledger_account_id
4. Implement idempotency (account_id is natural idempotency key)

**Research Questions**:

- Why use Decimal type instead of float?
- What precision is needed? (cents: 2 decimals, stock trading: 4 decimals)

**Pseudo-code**:

```
function createLedgerAccount(accountId, currency):
    // Check if already exists (idempotency)
    existing = findLedgerAccountByAccountId(accountId)
    if existing:
        return existing

    ledgerAccount = LedgerAccount(
        id=generateUUID(),
        account_id=accountId,
        currency=currency,
        available_balance=Decimal("0.00"),
        pending_balance=Decimal("0.00"),
        hold_balance=Decimal("0.00"),
        total_balance=Decimal("0.00"),
        version=0
    )

    database.save(ledgerAccount)

    // Record creation in audit log
    auditLog.record("ledger_account.created", ledgerAccount)

    return ledgerAccount
```

---

### Day 27: Balance Inquiry

**Goal**: Implement fast balance checks

**Theory**: Balance inquiries are the most frequent operation (every API call checks balance). Must be:

- Sub-millisecond (cache if needed)
- Strongly consistent (can't return stale balance)
- Show available vs pending

Available balance = total - pending - hold

**Task** (2 hours):

1. Implement GET `/v1/ledger/accounts/{accountId}/balance`:
   - Return all balance types:
     - total_balance (all money)
     - available_balance (can be withdrawn)
     - pending_balance (holds not yet cleared)
     - hold_balance (frozen funds)
2. Add Redis caching:
   - Cache balance for 5 seconds
   - Invalidate cache on any transaction
   - Handle cache stampede (only one worker thread refreshes)
3. Implement optimistic locking (version field):
   - Prevents concurrent updates
4. Add monitoring: P99 latency must be < 10ms

**Research Questions**:

- What's the difference between available and current balance?
- How do banks handle negative balances?

---

### Day 28: Posting Transactions (Credits)

**Goal**: Implement credit operations (adding money)

**Theory**: Credits increase balance. Sources:

- Deposits
- Incoming transfers
- Interest payments
- Refunds

Every credit creates a journal entry with two lines:

- Debit: External account (or suspense account)
- Credit: Customer account

**Task** (2 hours):

1. Implement POST `/v1/ledger/credit`:
   - Parameters: accountId, amount, description, idempotencyKey
   - Validate amount > 0
   - Create journal entry
   - Create two journal lines:
     - Line 1: Debit external account
     - Line 2: Credit customer account
   - Update ledger_account.total_balance
   - Check constraint: Sum(debits) = Sum(credits)
   - Use database transaction (ACID)
2. Implement idempotency (critical!)
3. Publish "balance.updated" event

**Pseudo-code**:

```
function creditAccount(accountId, amount, description, idempotencyKey):
    // Check idempotency
    existing = checkIdempotency(idempotencyKey)
    if existing:
        return existing

    // Validate amount
    if amount <= 0:
        throw BadRequest("Amount must be positive")

    // Start database transaction
    transaction.begin()
    try:
        // Lock ledger account (prevent concurrent updates)
        ledgerAccount = database.selectForUpdate(ledger_accounts, accountId)

        // Create journal entry
        journalEntry = JournalEntry(
            id=generateUUID(),
            idempotency_key=idempotencyKey,
            entry_type='deposit',
            description=description
        )
        database.save(journalEntry)

        // Create journal lines (double-entry)
        debitLine = JournalLine(
            journal_entry_id=journalEntry.id,
            ledger_account_id=EXTERNAL_ACCOUNT_ID,
            line_type='debit',
            amount=amount
        )

        creditLine = JournalLine(
            journal_entry_id=journalEntry.id,
            ledger_account_id=ledgerAccount.id,
            line_type='credit',
            amount=amount
        )

        database.save([debitLine, creditLine])

        // Update balance
        ledgerAccount.total_balance += amount
        ledgerAccount.available_balance += amount
        ledgerAccount.version += 1
        database.update(ledgerAccount)

        // Verify double-entry constraint
        if not verifyBalanced(journalEntry.id):
            throw InternalError("Journal entry not balanced!")

        transaction.commit()

        // Publish event
        publishEvent("balance.updated", {
            account_id: accountId,
            new_balance: ledgerAccount.available_balance
        })

        // Store idempotency
        storeIdempotency(idempotencyKey, journalEntry)

        return journalEntry

    catch error:
        transaction.rollback()
        throw error
```

---

### Day 29: Posting Transactions (Debits)

**Goal**: Implement debit operations with overdraft protection

**Theory**: Debits decrease balance. Must check:

- Sufficient available balance
- Account not frozen
- Within daily limit

**Task** (2 hours):

1. Implement POST `/v1/ledger/debit`:
   - Validate amount > 0
   - Lock account (SELECT FOR UPDATE)
   - Check available balance >= amount
   - If insufficient: reject with specific error
   - Create journal entry (reversed from credit)
   - Update balance
   - Commit transaction
2. Implement overdraft handling:
   - Some accounts allow overdraft (up to limit)
   - Business accounts might have this
   - Personal accounts usually disallow
3. Handle concurrent debits (race condition):
   - Two requests to withdraw $50 each
   - Balance only $60
   - Both should not succeed
   - Solution: Row-level locking

**Research Questions**:

- What is optimistic vs pessimistic locking?
- How do banks handle overdraft fees?

---

### Day 30: Holds (Pending Transactions)

**Goal**: Implement fund holds for pending transactions

**Theory**: When you use a debit card, merchant places a hold:

- Money is not immediately transferred
- Hold reserves the amount (reduces available balance)
- Hold is released or captured within 7 days
- If captured: debit account
- If released: restore available balance

**Task** (2 hours):

1. Implement POST `/v1/ledger/holds`:
   - Place hold on account
   - Check available_balance >= amount
   - Update balances:
     ```
     available_balance -= amount
     hold_balance += amount
     // total_balance unchanged
     ```
   - Create journal entry with status='pending'
   - Set hold expiry (7 days)
2. Implement POST `/v1/ledger/holds/{id}/capture`:
   - Convert hold to actual debit
   - Update balances:
     ```
     hold_balance -= amount
     total_balance -= amount
     ```
   - Update journal entry status='completed'
3. Implement POST `/v1/ledger/holds/{id}/release`:
   - Release hold without capture
   - Restore available balance
4. Implement background job:
   - Auto-release expired holds (after 7 days)

**Research Questions**:

- Why do holds expire?
- What happens if hold amount != capture amount?

---

### Day 31: Reversal & Adjustments

**Goal**: Implement transaction corrections

**Theory**: Sometimes transactions must be reversed:

- Merchant refund
- Bank error
- Fraud reversal
  Reversals create offsetting journal entries (don't delete original).

**Task** (2 hours):

1. Implement POST `/v1/ledger/reverse`:
   - Parameters: originalJournalEntryId, reason
   - Create new journal entry with reversed lines:
     - Original: Debit A, Credit B
     - Reversal: Debit B, Credit A
   - Link reversal to original (reversal_of field)
   - Update balances
   - Mark original as 'reversed'
2. Implement validation:
   - Can't reverse already-reversed entry
   - Can't reverse pending entry (release hold instead)
3. Implement manual adjustments (admin only):
   - For bank errors
   - Requires approval + reason

**Research Questions**:

- Why create reversal instead of deleting transaction?
- What's the difference between reversal and refund?

---

### Day 32: Interest Calculation

**Goal**: Implement interest accrual for savings accounts

**Theory**: Savings accounts earn interest:

- Calculated daily (on daily closing balance)
- Compounded monthly
- Posted monthly (credited to account)

Formula: Interest = Principal × Rate × Time / 365

**Task** (2 hours):

1. Implement daily interest calculation:
   - Run at end of each day
   - For each savings account:
     - Calculate interest: balance × (annual_rate / 365)
     - Store in `accrued_interest` field
2. Implement monthly posting:
   - Run on last day of month
   - Credit accrued_interest to account
   - Reset accrued_interest to 0
3. Create `interest_rates` table:
   - account_type
   - rate (e.g., 0.05 for 5% APY)
   - effective_from
   - effective_to
4. Handle edge cases:
   - Account opened mid-month
   - Account closed mid-month
   - Negative balance (charge interest?)

**Research Questions**:

- What's the difference between APR and APY?
- How is compound interest calculated?

---

### Day 33: Balance Reconciliation

**Goal**: Implement daily balance verification

**Theory**: At end of each day, verify:

- Sum of all account balances = Sum of all journal entries
- No orphaned journal entries
- No accounts with negative balance (unless allowed)

This detects bugs early.

**Task** (2 hours):

1. Implement reconciliation job:

   ```
   reported_balance = sum(ledger_accounts.total_balance)
   calculated_balance = sum(journal_lines where type='credit')
                       - sum(journal_lines where type='debit')

   if reported_balance != calculated_balance:
       ALERT: Balance mismatch!
   ```

2. Implement per-account reconciliation:
   - For each account, recalculate balance from journal entries
   - Compare with stored balance
   - Flag discrepancies
3. Implement repair process (if mismatch found):
   - Lock account
   - Recalculate correct balance
   - Create adjustment entry
   - Update account balance
4. Send alerts to ops team on mismatch

**Research Questions**:

- How often do banks reconcile?
- What causes balance discrepancies?

---

### Day 34: Statement Generation

**Goal**: Implement account statement generation

**Theory**: Banks provide monthly statements with:

- Opening balance
- All transactions
- Closing balance
- Interest earned
- Fees charged

**Task** (2 hours):

1. Implement GET `/v1/ledger/accounts/{id}/statement`:
   - Parameters: startDate, endDate
   - Query journal entries for account in date range
   - Calculate opening balance (balance before startDate)
   - List all transactions chronologically
   - Calculate running balance
   - Calculate closing balance
   - Group by type (deposits, withdrawals, fees, interest)
2. Format as:

   ```
   Account Statement
   Period: Mar 1, 2026 - Mar 31, 2026

   Opening Balance: $1,000.00

   Transactions:
   Mar 5  Deposit          +$500.00   $1,500.00
   Mar 10 ATM Withdrawal   -$100.00   $1,400.00
   Mar 15 Transfer Out     -$200.00   $1,200.00
   Mar 31 Interest Credit  +$5.00     $1,205.00

   Closing Balance: $1,205.00
   ```

3. Implement PDF generation (use library)
4. Store statements in S3

**Research Questions**:

- Are statements legally required?
- How long must banks retain statements?

---

### Day 35: Ledger Performance Testing

**Goal**: Validate ledger performance under load

**Theory**: Ledger is the bottleneck. Must handle:

- 1000+ transactions per second
- Sub-millisecond balance checks
- No lost transactions (ACID)

**Task** (2 hours):

1. Write load test script:
   - Simulate 1000 concurrent users
   - Each performs: balance check, debit, credit
   - Run for 5 minutes
2. Measure:
   - Throughput (transactions/second)
   - Latency (P50, P95, P99)
   - Error rate
   - Database connections
3. Identify bottlenecks:
   - Row-level locks causing contention?
   - Database connection pool exhausted?
   - CPU bound or I/O bound?
4. Implement optimizations:
   - Add indexes on common queries
   - Tune connection pool size
   - Add read replicas for balance checks
5. Set SLOs:
   - P99 < 100ms for balance checks
   - P99 < 500ms for transactions
   - 0% error rate

**Research Questions**:

- What's the difference between latency and throughput?
- How do you scale a ledger horizontally?

---

## Day 36-45: Transaction Service (10 days)

### Day 36: Transaction Service Setup

**Goal**: Set up orchestrator for multi-step transactions

**Theory**: Transaction service coordinates transfers:

- Doesn't store money (that's Ledger's job)
- Orchestrates saga across Account + Ledger + Notification services
- Tracks transaction state

**Task** (2 hours):

1. Set up Spring Boot project
2. Create `transactions` table:
   ```sql
   CREATE TABLE transactions (
       id UUID PRIMARY KEY,
       idempotency_key VARCHAR(255) UNIQUE,
       type VARCHAR(50), -- internal_transfer, external_payment, deposit, withdrawal
       from_account_id UUID,
       to_account_id UUID,
       amount DECIMAL(19, 4),
       currency VARCHAR(3),
       status VARCHAR(20), -- initiated, processing, completed, failed, reversed
       initiated_by UUID, -- user_id
       initiated_at TIMESTAMP,
       completed_at TIMESTAMP,
       error_message TEXT
   );
   ```
3. Create `transaction_steps` table (for saga):
   ```sql
   CREATE TABLE transaction_steps (
       id UUID PRIMARY KEY,
       transaction_id UUID,
       step_name VARCHAR(50), -- validate, hold, debit, credit, notify
       status VARCHAR(20), -- pending, completed, failed, compensated
       started_at TIMESTAMP,
       completed_at TIMESTAMP,
       error_message TEXT
   );
   ```
4. Design transaction state machine

**Research Questions**:

- What's the difference between transaction and transfer?

---

### Day 37: Internal Transfer - Validation Step

**Goal**: Implement pre-flight checks for transfers

**Theory**: Before initiating transfer, validate:

- Source account exists and active
- Destination account exists and active
- Source has sufficient balance
- Transfer within daily limit
- Transfer not to same account
- Amount > 0

**Task** (2 hours):

1. Implement POST `/v1/transfers`:
   - Extract user_id from JWT
   - Validate request payload
   - Check user owns source account
   - Rate limit: 100 transfers per hour per user
2. Implement validation chain:
   ```
   validateAccounts() →
   validateBalance() →
   validateLimits() →
   validateCompliance()
   ```
3. For each validation:
   - If fails: return specific error
   - If passes: continue
4. Create transaction record with status='initiated'
5. Return transaction_id immediately (don't wait for completion)

**Pseudo-code**:

```
function initiateTransfer(fromAccountId, toAccountId, amount, description):
    // Idempotency check
    idempotencyKey = request.headers['X-Idempotency-Key']
    existing = checkIdempotency(idempotencyKey)
    if existing:
        return existing

    // Validate request
    if amount <= 0:
        throw BadRequest("Amount must be positive")

    if fromAccountId == toAccountId:
        throw BadRequest("Cannot transfer to same account")

    // Validate accounts
    fromAccount = accountService.getAccount(fromAccountId)
    if not fromAccount:
        throw NotFound("Source account not found")

    if fromAccount.status != 'active':
        throw BadRequest("Source account is not active")

    toAccount = accountService.getAccount(toAccountId)
    if not toAccount:
        throw NotFound("Destination account not found")

    if toAccount.status != 'active':
        throw BadRequest("Destination account is not active")

    // Validate balance
    balance = ledgerService.getBalance(fromAccountId)
    if balance.available_balance < amount:
        throw BadRequest("Insufficient funds")

    // Check daily limit
    todayTotal = sumTransfersToday(fromAccountId)
    if todayTotal + amount > DAILY_LIMIT:
        throw BadRequest("Daily transfer limit exceeded")

    // Create transaction record
    transaction = Transaction(
        id=generateUUID(),
        idempotency_key=idempotencyKey,
        type='internal_transfer',
        from_account_id=fromAccountId,
        to_account_id=toAccountId,
        amount=amount,
        currency='USD',
        status='initiated',
        initiated_by=current_user_id,
        initiated_at=now()
    )

    database.save(transaction)

    // Execute saga asynchronously
    saga.execute(transaction)

    return {
        transaction_id: transaction.id,
        status: 'initiated',
        message: 'Transfer is being processed'
    }
```

---

### Day 38: Transfer Saga - Hold Step

**Goal**: Implement fund hold as first saga step

**Theory**: Saga pattern for transfer:

1. Hold funds on source account (reserving)
2. Debit source account
3. Credit destination account
4. Release hold
5. Send notifications

If any step fails: execute compensating transactions.

**Task** (2 hours):

1. Implement saga orchestrator:
   ```java
   class TransferSaga {
       steps = [
           new HoldStep(),
           new DebitStep(),
           new CreditStep(),
           new ReleaseHoldStep(),
           new NotifyStep()
       ]

       compensations = {
           HoldStep: ReleaseHoldCompensation,
           DebitStep: CreditBackCompensation,
           CreditStep: DebitBackCompensation
       }
   }
   ```
2. Implement HoldStep:
   - Call ledgerService.placeHold(fromAccountId, amount)
   - If successful: save hold_id, proceed to next step
   - If failed: mark transaction as 'failed'
3. Implement ReleaseHoldCompensation:
   - Call ledgerService.releaseHold(hold_id)
4. Store step progress in transaction_steps table

**Pseudo-code**:

```
class TransferSaga:
    def execute(transaction):
        for step in steps:
            // Record step start
            stepRecord = TransactionStep(
                transaction_id=transaction.id,
                step_name=step.name,
                status='pending',
                started_at=now()
            )
            database.save(stepRecord)

            try:
                result = step.execute(transaction)

                stepRecord.status = 'completed'
                stepRecord.completed_at = now()
                stepRecord.result = result
                database.update(stepRecord)

            catch error:
                stepRecord.status = 'failed'
                stepRecord.error_message = error.message
                database.update(stepRecord)

                // Execute compensations for completed steps
                this.compensate(transaction)

                transaction.status = 'failed'
                database.update(transaction)

                return

        // All steps successful
        transaction.status = 'completed'
        transaction.completed_at = now()
        database.update(transaction)

    def compensate(transaction):
        completedSteps = getCompletedSteps(transaction.id).reverse()

        for stepRecord in completedSteps:
            compensation = compensations[stepRecord.step_name]
            compensation.execute(transaction, stepRecord.result)
```

---

### Day 39: Transfer Saga - Debit/Credit Steps

**Goal**: Complete money movement

**Task** (2 hours):

1. Implement DebitStep:
   - Call ledgerService.debit(fromAccountId, amount)
   - If fails: compensate (release hold)
2. Implement CreditStep:
   - Call ledgerService.credit(toAccountId, amount)
   - If fails: compensate (credit back to source, release hold)
3. Implement ReleaseHoldStep:
   - Call ledgerService.releaseHold(hold_id)
4. Handle partial failures:
   - Debit succeeded but credit failed
   - Must reverse debit (cannot leave money in limbo)
5. Add retry logic:
   - If step fails due to network error: retry 3 times
   - If fails due to business logic: don't retry
6. Test failure scenarios:
   - Destination account closed mid-transfer
   - Network timeout during credit
   - Database deadlock

---

### Day 40: Transaction Notifications

**Goal**: Notify users of transaction events

**Theory**: Users expect real-time notifications:

- "You sent $100 to Alice"
- "You received $50 from Bob"
- "Transfer failed: insufficient funds"

**Task** (2 hours):

1. Create NotifyStep in saga:
   - Call notificationService.send()
   - Send to both sender and recipient
   - Different messages for each
2. Implement async notification:
   - Don't block transaction on notification failure
   - If notification fails: log and retry later
3. Implement notification service (stub):
   - POST `/v1/notifications/send`
   - Store in database
   - Push to Kafka 'notification.requested' topic
   - Worker consumes and sends (email, push, SMS)
4. Design notification payload:
   ```json
   {
     "user_id": "user_123",
     "type": "transfer_sent",
     "channel": "push",
     "title": "Money sent",
     "body": "You sent $100.00 to Alice",
     "data": {
       "transaction_id": "txn_456",
       "amount": "100.00",
       "recipient": "Alice Smith"
     }
   }
   ```

---

### Day 41: Transaction History & Search

**Goal**: Implement transaction queries

**Theory**: Users need to search transactions:

- By date range
- By account
- By type (sent vs received)
- By status

Must be fast (indexed) and paginated.

**Task** (2 hours):

1. Implement GET `/v1/transactions`:
   - Filter by account_id
   - Filter by date range
   - Filter by type
   - Filter by status
   - Sort by date (newest first)
   - Cursor-based pagination
2. Add database indexes:
   ```sql
   CREATE INDEX idx_transactions_from_account ON transactions(from_account_id, initiated_at DESC);
   CREATE INDEX idx_transactions_to_account ON transactions(to_account_id, initiated_at DESC);
   CREATE INDEX idx_transactions_user ON transactions(initiated_by, initiated_at DESC);
   ```
3. Implement search:
   - Search by description (full-text search)
   - Search by amount (exact or range)
4. Add CSV export for date range

**Research Questions**:

- What's the difference between cursor-based and offset-based pagination?
- Why is offset-based pagination slow for large datasets?

---

### Day 42: Transaction Limits & Velocity Checks

**Goal**: Implement fraud prevention

**Theory**: Banks limit transactions to prevent fraud:

- **Per-transaction limit**: $5,000 per transfer
- **Daily limit**: $10,000 per day
- **Velocity checks**: No more than 10 transfers per hour

**Task** (2 hours):

1. Create `transaction_limits` table:
   ```sql
   CREATE TABLE transaction_limits (
       account_id UUID,
       limit_type VARCHAR(50), -- per_transaction, daily, weekly, monthly
       max_amount DECIMAL(19, 4),
       max_count INT,
       effective_from TIMESTAMP,
       effective_to TIMESTAMP
   );
   ```
2. Implement limit checks in validation:
   - Check transaction amount <= per_transaction_limit
   - Calculate today's total transfers
   - Check today's total + amount <= daily_limit
   - Count transfers in last hour
   - Check count <= velocity_limit
3. Implement different limits for:
   - New accounts (lower limits)
   - Verified accounts (higher limits)
   - Business accounts (highest limits)
4. Make limits configurable per account

**Research Questions**:

- How do banks detect unusual spending patterns?
- What's the difference between rule-based and ML-based fraud detection?

---

### Day 43: Scheduled Transfers

**Goal**: Implement recurring transfers

**Theory**: Users want to schedule:

- One-time future transfer ("Pay rent on April 1")
- Recurring transfers ("Pay $1000 every month")

**Task** (2 hours):

1. Create `scheduled_transfers` table:
   ```sql
   CREATE TABLE scheduled_transfers (
       id UUID PRIMARY KEY,
       from_account_id UUID,
       to_account_id UUID,
       amount DECIMAL(19, 4),
       currency VARCHAR(3),
       schedule_type VARCHAR(20), -- once, daily, weekly, monthly
       next_execution_at TIMESTAMP,
       last_execution_at TIMESTAMP,
       status VARCHAR(20), -- active, paused, cancelled, completed
       created_at TIMESTAMP
   );
   ```
2. Implement POST `/v1/scheduled-transfers`:
   - Create scheduled transfer record
   - Calculate next_execution_at
3. Implement background job:
   - Run every minute
   - Find scheduled_transfers where next_execution_at <= now()
   - Execute transfer
   - Update next_execution_at (for recurring)
   - Handle failures (retry? skip? notify user?)
4. Implement pause/resume/cancel operations

**Research Questions**:

- What if scheduled transfer date is weekend?
- What if insufficient funds on scheduled date?

---

### Day 44: Transaction Disputes

**Goal**: Implement dispute resolution process

**Theory**: Users can dispute transactions:

- Unauthorized transaction (fraud)
- Duplicate charge
- Wrong amount
- Service not received

**Task** (2 hours):

1. Create `disputes` table:
   ```sql
   CREATE TABLE disputes (
       id UUID PRIMARY KEY,
       transaction_id UUID,
       raised_by UUID,
       reason VARCHAR(50),
       description TEXT,
       status VARCHAR(20), -- open, investigating, resolved, rejected
       resolution TEXT,
       created_at TIMESTAMP,
       resolved_at TIMESTAMP
   );
   ```
2. Implement POST `/v1/transactions/{id}/dispute`:
   - Create dispute record
   - Freeze related funds (provisional credit)
   - Notify support team
   - Set status to 'investigating'
3. Implement admin endpoints:
   - GET `/v1/disputes` (list all disputes)
   - POST `/v1/disputes/{id}/resolve`
   - POST `/v1/disputes/{id}/reject`
4. Implement resolution actions:
   - If resolved in user's favor: reverse transaction
   - If rejected: unfreeze funds

**Research Questions**:

- What's the chargeback process?
- What's Regulation E (US electronic funds law)?

---

### Day 45: Transaction Analytics

**Goal**: Implement transaction reporting

**Theory**: Banks need analytics:

- Total transaction volume (count and amount)
- Average transaction size
- Peak transaction times
- Most common transaction types
- Geographic distribution

**Task** (2 hours):

1. Implement GET `/v1/analytics/transactions`:
   - Parameters: dateRange, granularity (hourly, daily, monthly)
   - Return aggregated data
2. Implement queries:
   ```sql
   -- Daily transaction volume
   SELECT
       DATE(initiated_at) as date,
       COUNT(*) as count,
       SUM(amount) as total_amount,
       AVG(amount) as avg_amount
   FROM transactions
   WHERE status = 'completed'
   GROUP BY DATE(initiated_at);
   ```
3. Add caching (analytics don't need real-time data)
4. Implement dashboard:
   - Total transactions today
   - Total volume today
   - Failed transaction rate
   - Average processing time

**Research Questions**:

- What's OLTP vs OLAP?
- Should analytics queries run on production database?

---

# Phase 3: External Integrations (Days 46-65)

## Day 46-55: Payment Service (10 days)

### Day 46: Payment Service Architecture

**Goal**: Design external payment integration

**Theory**: Payment service handles:

- ACH transfers (US bank transfers)
- Wire transfers (domestic and international)
- Card payments (debit/credit)
- External payment APIs (Stripe, Plaid, etc.)

Key challenges:

- Each payment rail has different processing times
- Must handle async webhooks
- Must reconcile with external statements

**Task** (2 hours):

1. Research payment rails:
   - ACH: 1-3 business days, low cost
   - Wire: Same day, high cost
   - RTP (Real-Time Payments): Instant, medium cost
   - Cards: Instant authorization, settlement next day
2. Design `external_payments` table:
   ```sql
   CREATE TABLE external_payments (
       id UUID PRIMARY KEY,
       type VARCHAR(50), -- ach, wire, card
       direction VARCHAR(20), -- incoming, outgoing
       internal_account_id UUID,
       external_account TEXT, -- encrypted
       amount DECIMAL(19, 4),
       currency VARCHAR(3),
       status VARCHAR(20), -- initiated, pending, completed, failed, returned
       provider VARCHAR(50), -- stripe, plaid, manual
       provider_payment_id VARCHAR(255),
       initiated_at TIMESTAMP,
       completed_at TIMESTAMP
   );
   ```
3. Design webhook handling:
   - POST `/v1/webhooks/stripe`
   - Verify webhook signature
   - Update payment status
   - Publish event
4. Document integration requirements

---

### Day 47: ACH Integration (Theory)

**Goal**: Understand ACH system

**Theory**: ACH (Automated Clearing House) is the backbone of US banking:

- Batch processing (files sent to Fed Reserve)
- Next-day settlement (or same-day for extra fee)
- Reversible (customer can initiate return within 60 days)
- Low cost (usually free or $0.25-0.50)

ACH credits: Push money (payroll, tax refund)
ACH debits: Pull money (bill payment, mortgage)

**Task** (2 hours):

1. Research ACH deeply:
   - What is NACHA?
   - What are SEC codes (PPD, CCD, WEB)?
   - What is a return code (R01, R03, R29)?
   - What is an addenda record?
2. Read NACHA operating rules (summary)
3. Understand ACH file format (NACHA format):
   - File header
   - Batch header
   - Entry detail records
   - Addenda records
   - Batch trailer
   - File trailer
4. Document ACH flow:
   ```
   Day 0: Submit ACH file → Bank
   Day 1: Bank sends to Fed Reserve
   Day 2: Recipient bank receives
   Day 3: Funds available
   ```

**Research Questions**:

- What happens if ACH debit hits account with insufficient funds?
- Can ACH be reversed? (Yes, by originator or recipient)

---

_[Days 48-55 would continue with Payment Service implementation details: Plaid integration, card processing, reconciliation, etc.]_

---

## Day 56-65: Notification & Audit Services

_[These days would cover notification templates, delivery tracking, audit log storage, compliance reporting, etc.]_

---

# Phase 4: Advanced Features (Days 66-90)

## Day 66-75: Security Hardening

_[Encryption at rest, secrets rotation, penetration testing, security audit, etc.]_

## Day 76-85: Performance & Scaling

_[Database sharding, caching strategy, load testing, horizontal scaling, etc.]_

## Day 86-90: Monitoring & Alerting

_[Custom metrics, SLO dashboards, alerting rules, on-call runbooks, etc.]_

---

# Phase 5: Production Readiness (Days 91-120)

## Day 91-100: Kubernetes Deployment

_[K8s manifests, auto-scaling, secrets management, CI/CD pipeline, etc.]_

## Day 101-110: Disaster Recovery

_[Backup strategy, restore testing, failover procedures, chaos engineering, etc.]_

## Day 111-120: Documentation & Handoff

_[API documentation, operational runbooks, architecture diagrams, video walkthroughs, etc.]_

---

# Appendix: Learning Resources

## Books (Read these alongside development)

1. **"Designing Data-Intensive Applications"** by Martin Kleppmann
2. **"Building Microservices"** by Sam Newman
3. **"Database Internals"** by Alex Petrov
4. **"The Phoenix Project"** by Gene Kim (DevOps novel)

## Must-Read Articles

- Martin Fowler: Microservices patterns
- Netflix Tech Blog: Chaos engineering
- Stripe: API design philosophy
- Monzo: Building a bank from scratch

## YouTube Channels

- Hussein Nasser (database engineering)
- ByteByteGo (system design)
- InfoQ (conference talks)

---

# Daily Workflow

**Every 2-hour session:**

1. **Review (10 min)**: Read the day's goal and theory
2. **Research (30 min)**: Research the concept deeply (articles, videos, docs)
3. **Design (20 min)**: Sketch out design on paper/whiteboard
4. **Implement (50 min)**: Write code (struggle through it!)
5. **Test (10 min)**: Write basic tests, verify it works

**Weekly:**

- Code review your own work (pretend you're reviewing someone else's code)
- Update your `LEARNINGS.md` file
- Refactor one thing you built earlier

**Monthly:**

- Do a full system demo (record yourself explaining it)
- Update architecture diagram
- Write a blog post about what you learned

---

# Rules of Engagement

✅ **DO:**

- Struggle through implementation
- Read error messages carefully
- Debug step-by-step
- Ask "Why would a bank need this?"
- Document decisions and tradeoffs

❌ **DON'T:**

- Copy-paste code from StackOverflow blindly
- Skip understanding to "just make it work"
- Ignore errors and move on
- Build without testing
- Skip documentation

---

# Progress Tracking

Create `PROGRESS.md` in your repo:

```markdown
## Week 1 (Days 1-5)

- [x] Day 1: Project setup ✅
- [x] Day 2: Database setup ✅
- [x] Day 3: Kafka setup ✅
- [ ] Day 4: Monitoring (in progress)
- [ ] Day 5: Secrets (not started)

**Challenges faced:**

- Docker networking confusion (solved by reading docker-compose docs)

**Key learnings:**

- Why database-per-service matters for data ownership

**Questions for later:**

- How to handle database migrations in production?
```

---

# Final Note

This roadmap is aggressive but achievable with consistent 2-hour daily investment. The key is **understanding**, not just implementation. When you finish, you'll have:

✅ Production-grade portfolio project
✅ Deep understanding of financial systems
✅ Real-world microservices experience
✅ Battle-tested patterns (saga, idempotency, etc.)
✅ Knowledge of banking regulations and compliance

**Most importantly**: You'll be able to confidently discuss system design in interviews and explain the "why" behind every architectural decision.

Now, go build something extraordinary! 🚀
