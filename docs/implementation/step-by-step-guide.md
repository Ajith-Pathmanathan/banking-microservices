# Implementation Path

## Step-by-Step Development Guide

This document provides a detailed, step-by-step guide for building the banking microservices system from scratch. Follow this path to build a production-grade system incrementally.

---

## Phase 1: Foundation (Weeks 1-2)

### Step 1.1: Set Up Development Environment

**Day 1-2: Install Prerequisites**

```bash
# Install JDK 21 (every service in this system is Java - see DECISION.md)
sudo apt install openjdk-21-jdk
java -version   # expect 21.x

# Install Maven 3.9+
sudo apt install maven
mvn -version

# Install Docker
sudo apt install docker.io docker-compose-v2

# Install PostgreSQL client
sudo apt install postgresql-client

# Install protobuf compiler
# Note: you do NOT need protoc installed globally for Java.
# protobuf-maven-plugin downloads the right protoc per project.
# Install it anyway for ad-hoc inspection of .proto files:
sudo apt install protobuf-compiler
```

**Day 3: Project Structure Setup**

```bash
# Create project root
mkdir -p banking-microservices
cd banking-microservices

# Create service directories
mkdir -p src/{api-gateway,iam-service,account-service,ledger-service,transaction-service,payment-service,notification-service,audit-service}

# Create shared directories
mkdir -p src/shared/{proto,libraries}

# Create infrastructure directories
mkdir -p infrastructure/{docker,kubernetes,terraform}

# Create scripts directory
mkdir -p scripts
```

### Step 1.2: Set Up Local Infrastructure

**docker-compose.yml for development:**

```yaml
# infrastructure/docker/docker-compose.yml
version: '3.8'

services:
  postgres:
    image: postgres:15-alpine
    environment:
      POSTGRES_USER: banking
      POSTGRES_PASSWORD: banking_dev_password
      POSTGRES_DB: banking
    ports:
      - "5432:5432"
    volumes:
      - postgres_data:/var/lib/postgresql/data
      - ./init-db.sql:/docker-entrypoint-initdb.d/init.sql
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U banking"]
      interval: 5s
      timeout: 5s
      retries: 5

  redis:
    image: redis:7-alpine
    ports:
      - "6379:6379"
    command: redis-server --appendonly yes
    volumes:
      - redis_data:/data

  zookeeper:
    image: confluentinc/cp-zookeeper:7.5.0
    environment:
      ZOOKEEPER_CLIENT_PORT: 2181
    ports:
      - "2181:2181"

  kafka:
    image: confluentinc/cp-kafka:7.5.0
    depends_on:
      - zookeeper
    ports:
      - "9092:9092"
    environment:
      KAFKA_BROKER_ID: 1
      KAFKA_ZOOKEEPER_CONNECT: zookeeper:2181
      KAFKA_ADVERTISED_LISTENERS: PLAINTEXT://localhost:9092
      KAFKA_OFFSETS_TOPIC_REPLICATION_FACTOR: 1

  kafka-ui:
    image: provectuslabs/kafka-ui:latest
    ports:
      - "8080:8080"
    environment:
      KAFKA_CLUSTERS_0_NAME: local
      KAFKA_CLUSTERS_0_BOOTSTRAPSERVERS: kafka:9092

volumes:
  postgres_data:
  redis_data:
```

**Database initialization:**

```sql
-- infrastructure/docker/init-db.sql

-- Create separate databases for each service
CREATE DATABASE iam_db;
CREATE DATABASE account_db;
-- No ledger_db: the Ledger Service runs on Oracle (ADR-010, docs/infrastructure/docker/docker-setup.md)
CREATE DATABASE transaction_db;
CREATE DATABASE payment_db;
CREATE DATABASE notification_db;
CREATE DATABASE audit_db;

-- Create service users with limited permissions
CREATE USER iam_user WITH PASSWORD 'iam_password';
CREATE USER account_user WITH PASSWORD 'account_password';
CREATE USER transaction_user WITH PASSWORD 'transaction_password';
CREATE USER payment_user WITH PASSWORD 'payment_password';
CREATE USER notification_user WITH PASSWORD 'notification_password';
CREATE USER audit_user WITH PASSWORD 'audit_password';

-- Grant permissions
GRANT ALL PRIVILEGES ON DATABASE iam_db TO iam_user;
GRANT ALL PRIVILEGES ON DATABASE account_db TO account_user;
GRANT ALL PRIVILEGES ON DATABASE transaction_db TO transaction_user;
GRANT ALL PRIVILEGES ON DATABASE payment_db TO payment_user;
GRANT ALL PRIVILEGES ON DATABASE notification_db TO notification_user;
GRANT ALL PRIVILEGES ON DATABASE audit_db TO audit_user;
```

### Step 1.3: Define Proto Files

```protobuf
// src/shared/proto/common/v1/common.proto
syntax = "proto3";

package common.v1;

option java_package = "com.yourbank.banking.common.v1";
option java_multiple_files = true;

import "google/protobuf/timestamp.proto";

message Money {
  string amount = 1;      // Decimal as string: "100.00"
  string currency = 2;    // ISO 4217: "USD"
}

message PaginationRequest {
  int32 page_size = 1;
  string page_token = 2;
}

message PaginationResponse {
  string next_page_token = 1;
  int32 total_count = 2;
}

message Error {
  string code = 1;
  string message = 2;
  map<string, string> details = 3;
}
```

---

## Phase 2: IAM Service - Spring Boot (Weeks 3-4)

### Step 2.1: Initialize Spring Boot Project

```bash
cd src/iam-service

# Create Spring Boot project with Spring Initializr
curl https://start.spring.io/starter.zip \
  -d dependencies=web,security,data-jpa,validation,actuator \
  -d type=maven-project \
  -d language=java \
  -d javaVersion=21 \
  -d bootVersion=3.2.0 \
  -d name=iam-service \
  -d packageName=com.yourbank.iam \
  -o iam-service.zip

unzip iam-service.zip
rm iam-service.zip
```

### Step 2.2: Implement Core Authentication

**pom.xml:**

```xml
<parent>
    <groupId>org.springframework.boot</groupId>
    <artifactId>spring-boot-starter-parent</artifactId>
    <version>3.2.0</version>
</parent>

<properties>
    <java.version>21</java.version>
</properties>

<dependencies>
    <!-- Spring Boot -->
    <dependency>
        <groupId>org.springframework.boot</groupId>
        <artifactId>spring-boot-starter-web</artifactId>
    </dependency>
    <dependency>
        <groupId>org.springframework.boot</groupId>
        <artifactId>spring-boot-starter-data-jpa</artifactId>
    </dependency>
    <dependency>
        <groupId>org.springframework.boot</groupId>
        <artifactId>spring-boot-starter-data-redis</artifactId>
    </dependency>
    <dependency>
        <groupId>org.springframework.boot</groupId>
        <artifactId>spring-boot-starter-security</artifactId>
    </dependency>
    <dependency>
        <groupId>org.springframework.boot</groupId>
        <artifactId>spring-boot-starter-validation</artifactId>
    </dependency>
    <dependency>
        <groupId>org.springframework.boot</groupId>
        <artifactId>spring-boot-starter-actuator</artifactId>
    </dependency>

    <!-- Database -->
    <dependency>
        <groupId>org.postgresql</groupId>
        <artifactId>postgresql</artifactId>
        <scope>runtime</scope>
    </dependency>
    <dependency>
        <groupId>org.flywaydb</groupId>
        <artifactId>flyway-core</artifactId>
    </dependency>

    <!-- JWT (RS256 - see security-overview.md) -->
    <dependency>
        <groupId>io.jsonwebtoken</groupId>
        <artifactId>jjwt-api</artifactId>
        <version>0.12.3</version>
    </dependency>
    <dependency>
        <groupId>io.jsonwebtoken</groupId>
        <artifactId>jjwt-impl</artifactId>
        <version>0.12.3</version>
        <scope>runtime</scope>
    </dependency>
    <dependency>
        <groupId>io.jsonwebtoken</groupId>
        <artifactId>jjwt-jackson</artifactId>
        <version>0.12.3</version>
        <scope>runtime</scope>
    </dependency>

    <!-- TOTP / 2FA -->
    <dependency>
        <groupId>com.warrenstrange</groupId>
        <artifactId>googleauth</artifactId>
        <version>1.5.0</version>
    </dependency>

    <!-- Kafka -->
    <dependency>
        <groupId>org.springframework.kafka</groupId>
        <artifactId>spring-kafka</artifactId>
    </dependency>

    <!-- Resilience4j (circuit breaker) -->
    <dependency>
        <groupId>io.github.resilience4j</groupId>
        <artifactId>resilience4j-spring-boot3</artifactId>
        <version>2.2.0</version>
    </dependency>

    <!-- Testing -->
    <dependency>
        <groupId>org.springframework.boot</groupId>
        <artifactId>spring-boot-starter-test</artifactId>
        <scope>test</scope>
    </dependency>
    <dependency>
        <groupId>org.springframework.security</groupId>
        <artifactId>spring-security-test</artifactId>
        <scope>test</scope>
    </dependency>
    <dependency>
        <groupId>org.testcontainers</groupId>
        <artifactId>postgresql</artifactId>
        <scope>test</scope>
    </dependency>
    <dependency>
        <groupId>org.testcontainers</groupId>
        <artifactId>junit-jupiter</artifactId>
        <scope>test</scope>
    </dependency>
</dependencies>
```

**Key files to implement:**

1. `domain/entity/User.java` - User entity
2. `repository/UserRepository.java` - Spring Data JPA repository
3. `service/AuthService.java` - Authentication logic
4. `service/TokenService.java` - JWT generation (RS256)
5. `controller/AuthController.java` - REST endpoints
6. `security/JwtAuthFilter.java` - JWT validation filter

### Step 2.3: Database Migration

```sql
-- src/iam-service/src/main/resources/db/migration/V1__create_users.sql
CREATE TABLE users (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email VARCHAR(255) UNIQUE NOT NULL,
    email_verified BOOLEAN DEFAULT FALSE,
    password_hash VARCHAR(255) NOT NULL,
    first_name VARCHAR(100) NOT NULL,
    last_name VARCHAR(100) NOT NULL,
    status VARCHAR(20) DEFAULT 'pending_verification',
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);
```

### Step 2.4: Run and Test

```bash
# Start infrastructure
cd infrastructure/docker
docker-compose up -d

# Run IAM service
cd src/iam-service
./mvnw spring-boot:run

# Test registration
curl -X POST http://localhost:8001/v1/auth/register \
  -H "Content-Type: application/json" \
  -d '{"email":"test@example.com","password":"SecureP@ss123!","first_name":"John","last_name":"Doe"}'

# Test login
curl -X POST http://localhost:8001/v1/auth/login \
  -H "Content-Type: application/json" \
  -d '{"email":"test@example.com","password":"SecureP@ss123!"}'
```

---

## Phase 3: Ledger Service (Weeks 5-6)

### Step 3.1: Initialize the Project

```bash
cd src/ledger-service

curl https://start.spring.io/starter.zip \
  -d dependencies=web,jdbc,oracle,flyway,validation,actuator,kafka \
  -d type=maven-project \
  -d language=java \
  -d javaVersion=21 \
  -d bootVersion=3.2.0 \
  -d name=ledger-service \
  -d packageName=com.yourbank.ledger \
  -o ledger-service.zip

unzip ledger-service.zip && rm ledger-service.zip
```

Note: `jdbc`, **not** `data-jpa` — the Ledger uses plain Spring JDBC on Oracle (ADR-010).

Add to `pom.xml` beyond the starters: `flyway-database-oracle`, `grpc-spring-boot-starter`,
`micrometer-registry-prometheus`, and Testcontainers `oracle-free`.

### Step 3.2: Project Structure

```
ledger-service/
├── src/main/java/com/yourbank/ledger/
│   ├── LedgerServiceApplication.java
│   ├── config/
│   │   └── LedgerConfig.java
│   ├── domain/
│   │   ├── LedgerAccount.java
│   │   ├── JournalEntry.java
│   │   ├── JournalLine.java
│   │   ├── BalanceHold.java
│   │   └── Money.java
│   ├── repository/                 # classes with hand-written SQL (JdbcTemplate)
│   │   ├── UuidBytes.java
│   │   ├── LedgerAccountRepository.java
│   │   ├── JournalEntryRepository.java
│   │   └── JournalLineRepository.java
│   ├── service/
│   │   ├── LedgerService.java
│   │   └── BalanceService.java
│   ├── web/
│   │   └── LedgerController.java
│   └── grpc/
│       └── LedgerGrpcService.java
├── src/main/resources/
│   ├── application.yml
│   └── db/migration/
│       └── V1__create_ledger_tables.sql
├── src/main/proto/
│   └── ledger/v1/ledger.proto
├── src/test/java/com/yourbank/ledger/
│   └── LedgerServiceTest.java
├── Dockerfile
└── pom.xml
```

### Step 3.3: Implement Double-Entry Bookkeeping

Two things make this code correct, and both are easy to get wrong:

- **`BigDecimal`, never `double`.** Binary floating point cannot represent `0.10`. Using
  `double` for money guarantees a cent of drift, and in a ledger a cent of drift is a
  reconciliation break.
- **Lock accounts in a deterministic order.** Two simultaneous transfers, A→B and B→A,
  that each lock their own source first will deadlock. Sorting the IDs before locking
  makes that impossible.

```java
// service/LedgerService.java
package com.yourbank.ledger.service;

import java.math.BigDecimal;
import java.util.List;
import java.util.UUID;

@Service
public class LedgerService {

    private final LedgerAccountRepository accounts;
    private final JournalEntryRepository entries;
    private final JournalLineRepository lines;

    public LedgerService(LedgerAccountRepository accounts,
                         JournalEntryRepository entries,
                         JournalLineRepository lines) {
        this.accounts = accounts;
        this.entries = entries;
        this.lines = lines;
    }

    @Transactional
    public JournalEntry transfer(TransferRequest req) {

        // 1. Idempotency: a retry must return the original result, not post twice.
        return entries.findByIdempotencyKey(req.idempotencyKey())
                .orElseGet(() -> post(req));
    }

    private JournalEntry post(TransferRequest req) {

        // 2. Lock both accounts in a stable order to avoid deadlock.
        List<UUID> ordered = Stream.of(req.fromAccountId(), req.toAccountId())
                .sorted()
                .toList();
        Map<UUID, LedgerAccount> locked = ordered.stream()
                .map(accounts::findByIdForUpdate)     // SELECT ... FOR UPDATE
                .map(o -> o.orElseThrow(AccountNotFoundException::new))
                .collect(toMap(LedgerAccount::getId, identity()));

        LedgerAccount source = locked.get(req.fromAccountId());
        LedgerAccount dest   = locked.get(req.toAccountId());

        // 3. Business rule check, inside the lock.
        BigDecimal amount = req.amount();
        if (source.getAvailableBalance().compareTo(amount) < 0) {
            throw new InsufficientFundsException(source.getId(), amount);
        }

        // 4. One journal entry, always two lines that sum to zero.
        JournalEntry entry = entries.save(JournalEntry.builder()
                .idempotencyKey(req.idempotencyKey())
                .transactionId(req.transactionId())
                .entryType("transfer")
                .description(req.description())
                .build());

        BigDecimal newSourceBalance = source.getAvailableBalance().subtract(amount);
        BigDecimal newDestBalance   = dest.getAvailableBalance().add(amount);

        lines.save(JournalLine.debit(entry, source, amount, req.currency(), newSourceBalance));
        lines.save(JournalLine.credit(entry, dest, amount, req.currency(), newDestBalance));

        // 5. Update balances. @Version on the entity gives optimistic locking on top
        //    of the pessimistic lock above - belt and braces on money.
        source.setAvailableBalance(newSourceBalance);
        source.setTotalBalance(source.getTotalBalance().subtract(amount));
        dest.setAvailableBalance(newDestBalance);
        dest.setTotalBalance(dest.getTotalBalance().add(amount));

        // 6. The invariant. If this ever throws, stop everything and investigate.
        assertBalanced(entry);

        return entry;
    }

    private void assertBalanced(JournalEntry entry) {
        BigDecimal debits  = lines.sumByEntryAndType(entry.getId(), EntryType.DEBIT);
        BigDecimal credits = lines.sumByEntryAndType(entry.getId(), EntryType.CREDIT);
        if (debits.compareTo(credits) != 0) {
            throw new LedgerImbalanceException(entry.getId(), debits, credits);
        }
    }
}
```

The repository method that does the locking:

```java
public interface LedgerAccountRepository extends JpaRepository<LedgerAccount, UUID> {

    @Lock(LockModeType.PESSIMISTIC_WRITE)
    @Query("select a from LedgerAccount a where a.id = :id")
    Optional<LedgerAccount> findByIdForUpdate(@Param("id") UUID id);
}
```

---

## Phase 4: Transaction Service (Week 7)

### Step 4.1: Implement Saga Orchestration

The Transaction Service orchestrates multi-service operations using the Saga pattern.
Note that each step registers its own compensation *before* executing, so an unexpected
failure still unwinds correctly.

```java
// saga/TransferSagaOrchestrator.java
package com.yourbank.transaction.saga;

@Component
public class TransferSagaOrchestrator {

    private static final Logger log =
            LoggerFactory.getLogger(TransferSagaOrchestrator.class);

    private final AccountClient accountClient;
    private final LedgerClient ledgerClient;
    private final SagaStateRepository sagaStates;
    private final ApplicationEventPublisher events;

    public Transaction execute(TransferRequest req) {

        TransferSaga saga = TransferSaga.start(req);
        sagaStates.save(saga);                       // survives a restart mid-flight

        Deque<Runnable> compensations = new ArrayDeque<>();

        try {
            // Step 1: Validate accounts (Account Service). Nothing to compensate.
            accountClient.validate(saga.getFromAccountId(), saga.getToAccountId());
            saga.advance(Step.VALIDATED);

            // Step 2: Place hold (Ledger Service)
            UUID holdId = ledgerClient.placeHold(saga.getFromAccountId(), saga.getAmount());
            compensations.push(() -> ledgerClient.releaseHold(holdId));
            saga.advance(Step.HELD);

            // Step 3: Debit source (Ledger Service)
            UUID debitId = ledgerClient.debit(saga.getFromAccountId(), saga.getAmount());
            compensations.push(() -> ledgerClient.reverse(debitId));
            saga.advance(Step.DEBITED);

            // Step 4: Credit destination (Ledger Service)
            ledgerClient.credit(saga.getToAccountId(), saga.getAmount());
            saga.advance(Step.CREDITED);

            // Step 5: Release the hold and complete.
            ledgerClient.releaseHold(holdId);
            saga.complete();

        } catch (Exception failure) {
            log.error("Transfer saga {} failed at {} - compensating",
                    saga.getId(), saga.getCurrentStep(), failure);
            compensate(compensations, saga);
            saga.fail(failure.getMessage());
            throw new TransferFailedException(saga.getId(), failure);

        } finally {
            sagaStates.save(saga);
        }

        // Step 6: Publish the event (async, via the outbox - never inline)
        events.publishEvent(new TransferCompleted(saga.getTransaction()));

        return saga.getTransaction();
    }

    private void compensate(Deque<Runnable> compensations, TransferSaga saga) {
        // Unwind in reverse order. A compensation that fails must not stop the rest.
        while (!compensations.isEmpty()) {
            try {
                compensations.pop().run();
            } catch (Exception e) {
                log.error("Compensation failed for saga {} - MANUAL INTERVENTION REQUIRED",
                        saga.getId(), e);
                saga.flagForManualReview();
            }
        }
    }
}
```

---

## Phase 5: API Gateway (Week 8)

The gateway is **Spring Cloud Gateway on WebFlux** — a reactive, non-blocking stack. Do
not add `spring-boot-starter-web` to this service; mixing the servlet stack in will cause
Spring Boot to start Tomcat instead of Netty and the routes will not work.

### Step 5.1: Implement Gateway

```java
// config/GatewayRoutes.java
package com.yourbank.gateway.config;

@Configuration
public class GatewayRoutes {

    @Bean
    public RouteLocator routes(RouteLocatorBuilder builder,
                               JwtAuthFilter jwtAuth,
                               RequireMfaFilter requireMfa) {
        return builder.routes()

            // Public routes - no authentication
            .route("auth", r -> r
                .path("/v1/auth/register", "/v1/auth/login", "/v1/auth/refresh")
                .uri("lb://iam-service"))

            // Protected routes
            .route("users", r -> r
                .path("/v1/users/**")
                .filters(f -> f.filter(jwtAuth))
                .uri("lb://iam-service"))

            .route("accounts", r -> r
                .path("/v1/accounts/**")
                .filters(f -> f.filter(jwtAuth))
                .uri("lb://account-service"))

            .route("balances", r -> r
                .path("/v1/balances/**")
                .filters(f -> f.filter(jwtAuth))
                .uri("lb://ledger-service"))

            // Transfers additionally require step-up authentication
            .route("transfers", r -> r
                .path("/v1/transfers/**")
                .filters(f -> f.filter(jwtAuth).filter(requireMfa))
                .uri("lb://transaction-service"))

            .build();
    }
}
```

Global filters — order matters, and this order is deliberate:

```java
// config/GlobalFilters.java
@Bean
@Order(-1)
public GlobalFilter requestId() { ... }        // first: every log line needs it

@Bean
@Order(0)
public GlobalFilter userRateLimiter() { ... }  // per user: gateway filters always run AFTER authentication

@Bean
@Order(1)
public GlobalFilter securityHeaders() { ... }
```

The limit **per IP** must run *before* authentication, and no gateway filter can: Spring Security is a `WebFilter`, and those
all run first. Build it as an own `WebFilter` ordered before Spring Security (`docs/security/rate-limiting.md`, "Layers").

`application.yml`:

```yaml
server:
  port: 8000

spring:
  cloud:
    gateway:
      default-filters:
        - name: Retry
          args:
            retries: 2
            methods: GET          # NEVER retry POST without an idempotency key
        - name: CircuitBreaker
          args:
            name: default
            fallbackUri: forward:/fallback
```

---

## Phase 6: Remaining Services (Weeks 9-12)

### Week 9: Account Service (Spring Boot)
- Account creation and lifecycle
- KYC integration
- Beneficiary management

### Week 10: Payment Service (Spring Boot)
- ACH integration
- Wire transfers
- Card processing

### Week 11: Notification Service (Spring Boot)
- Push notifications
- Email/SMS delivery
- User preferences

### Week 12: Audit Service (Spring Boot)
- Event logging
- Compliance reporting
- Pattern detection

---

## Phase 7: Testing (Weeks 13-14)

### Unit Tests

JUnit 5 + AssertJ. Note `usingComparator(BigDecimal::compareTo)` — `isEqualTo` on
`BigDecimal` compares scale too, so `100.00` and `100.0` would fail a naive assertion.

```java
// src/test/java/com/yourbank/ledger/LedgerServiceTest.java
@SpringBootTest
@Testcontainers
class LedgerServiceTest {

    @Container
    static PostgreSQLContainer<?> postgres =
            new PostgreSQLContainer<>("postgres:15-alpine");

    @DynamicPropertySource
    static void datasource(DynamicPropertyRegistry registry) {
        registry.add("spring.datasource.url", postgres::getJdbcUrl);
        registry.add("spring.datasource.username", postgres::getUsername);
        registry.add("spring.datasource.password", postgres::getPassword);
    }

    @Autowired LedgerService service;
    @Autowired TestDataFactory factory;

    @Test
    void transferMovesMoneyAndKeepsLedgerBalanced() {
        LedgerAccount source = factory.accountWithBalance("1000.00");
        LedgerAccount dest   = factory.accountWithBalance("0.00");

        JournalEntry entry = service.transfer(new TransferRequest(
                UUID.randomUUID().toString(),   // idempotency key
                source.getId(), dest.getId(),
                new BigDecimal("100.00"), "USD", "test transfer"));

        assertThat(entry).isNotNull();
        assertThat(factory.balanceOf(source))
                .usingComparator(BigDecimal::compareTo)
                .isEqualTo(new BigDecimal("900.00"));
        assertThat(factory.balanceOf(dest))
                .usingComparator(BigDecimal::compareTo)
                .isEqualTo(new BigDecimal("100.00"));

        // The invariant that must hold after every single operation
        assertThat(factory.totalDebits())
                .usingComparator(BigDecimal::compareTo)
                .isEqualTo(factory.totalCredits());
    }

    @Test
    void transferIsRejectedWhenFundsAreInsufficient() {
        LedgerAccount source = factory.accountWithBalance("50.00");
        LedgerAccount dest   = factory.accountWithBalance("0.00");

        assertThatThrownBy(() -> service.transfer(new TransferRequest(
                UUID.randomUUID().toString(),
                source.getId(), dest.getId(),
                new BigDecimal("100.00"), "USD", "should fail")))
            .isInstanceOf(InsufficientFundsException.class);

        assertThat(factory.balanceOf(source))
                .usingComparator(BigDecimal::compareTo)
                .isEqualTo(new BigDecimal("50.00"));
    }

    @Test
    void replayingTheSameIdempotencyKeyPostsOnlyOnce() {
        LedgerAccount source = factory.accountWithBalance("1000.00");
        LedgerAccount dest   = factory.accountWithBalance("0.00");
        String key = UUID.randomUUID().toString();

        TransferRequest req = new TransferRequest(
                key, source.getId(), dest.getId(),
                new BigDecimal("100.00"), "USD", "retry me");

        JournalEntry first  = service.transfer(req);
        JournalEntry second = service.transfer(req);   // the retry

        assertThat(second.getId()).isEqualTo(first.getId());
        assertThat(factory.balanceOf(source))
                .usingComparator(BigDecimal::compareTo)
                .isEqualTo(new BigDecimal("900.00"));   // debited once, not twice
    }

    @Test
    void concurrentTransfersCannotOverdrawTheAccount() throws Exception {
        LedgerAccount source = factory.accountWithBalance("100.00");
        LedgerAccount dest   = factory.accountWithBalance("0.00");

        // Both threads try to move the entire balance. Exactly one may win.
        ExecutorService pool = Executors.newFixedThreadPool(2);
        List<Future<?>> results = pool.invokeAll(List.of(
                transferTask(source, dest, "100.00"),
                transferTask(source, dest, "100.00")));

        long succeeded = results.stream().filter(this::completedNormally).count();

        assertThat(succeeded).isEqualTo(1);
        assertThat(factory.balanceOf(source))
                .usingComparator(BigDecimal::compareTo)
                .isEqualTo(BigDecimal.ZERO);
    }
}
```

That last test is the one worth writing first. If it ever passes with `succeeded == 2`,
your locking is wrong and the system creates money out of nothing.

### Integration Tests

```java
// src/test/java/com/yourbank/e2e/EndToEndTransferTest.java
@SpringBootTest(webEnvironment = RANDOM_PORT)
@Testcontainers
class EndToEndTransferTest {

    @Autowired TestRestTemplate http;
    @Autowired TestEnvironment env;

    @Test
    void transferFlowsThroughEveryServiceAndNotifiesTheRecipient() {
        var user1 = env.createUser("user1@test.com");
        var user2 = env.createUser("user2@test.com");

        var account1 = env.createAccount(user1.id(), "1000.00");
        var account2 = env.createAccount(user2.id(), "0.00");

        String token = env.login(user1.email(), "SecureP@ss123!");

        HttpHeaders headers = new HttpHeaders();
        headers.setBearerAuth(token);
        headers.set("X-Idempotency-Key", UUID.randomUUID().toString());

        var response = http.exchange("/v1/transfers", POST,
                new HttpEntity<>(Map.of(
                        "from_account_id", account1.id(),
                        "to_account_id",   account2.id(),
                        "amount",          "100.00",
                        "currency",        "USD"), headers),
                TransferResponse.class);

        assertThat(response.getStatusCode()).isEqualTo(HttpStatus.CREATED);
        assertThat(response.getBody().status()).isEqualTo("completed");

        assertThat(env.balanceOf(account1)).isEqualTo("900.00");
        assertThat(env.balanceOf(account2)).isEqualTo("100.00");

        // The notification is asynchronous - poll, never Thread.sleep()
        await().atMost(Duration.ofSeconds(5)).untilAsserted(() -> {
            var notifications = env.notificationsFor(user2.id());
            assertThat(notifications).hasSize(1);
            assertThat(notifications.get(0).body()).contains("received $100.00");
        });
    }
}
```

---

## Phase 8: Deployment (Weeks 15-16)

### Kubernetes Manifests

```yaml
# infrastructure/kubernetes/ledger-service/deployment.yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: ledger-service
  namespace: banking
spec:
  replicas: 3
  selector:
    matchLabels:
      app: ledger-service
  template:
    metadata:
      labels:
        app: ledger-service
    spec:
      containers:
        - name: ledger-service
          image: yourbank/ledger-service:latest
          ports:
            - containerPort: 8003
            - containerPort: 50053
          env:
            - name: DATABASE_URL
              valueFrom:
                secretKeyRef:
                  name: ledger-secrets
                  key: database-url
          resources:
            requests:
              memory: "256Mi"
              cpu: "250m"
            limits:
              memory: "512Mi"
              cpu: "500m"
          livenessProbe:
            httpGet:
              path: /health
              port: 8003
            initialDelaySeconds: 10
            periodSeconds: 10
          readinessProbe:
            httpGet:
              path: /ready
              port: 8003
            initialDelaySeconds: 5
            periodSeconds: 5
```

---

## Development Milestones Checklist

### Phase 1: Foundation
- [ ] Development environment set up
- [ ] Docker Compose running
- [ ] Proto files defined
- [ ] Shared libraries created

### Phase 2: IAM Service
- [ ] User registration working
- [ ] Login with JWT working
- [ ] Password reset working
- [ ] 2FA implemented
- [ ] Unit tests passing

### Phase 3: Ledger Service
- [ ] Double-entry bookkeeping working
- [ ] Balance queries working
- [ ] Hold management working
- [ ] Idempotency working
- [ ] Unit tests passing

### Phase 4: Transaction Service
- [ ] Saga orchestration working
- [ ] Transfer flow complete
- [ ] Rollback working
- [ ] Unit tests passing

### Phase 5: API Gateway
- [ ] JWT validation working
- [ ] Rate limiting working
- [ ] Request routing working
- [ ] Circuit breakers working

### Phase 6: Supporting Services
- [ ] Account Service complete
- [ ] Payment Service complete
- [ ] Notification Service complete
- [ ] Audit Service complete

### Phase 7: Testing
- [ ] Unit test coverage >80%
- [ ] Integration tests passing
- [ ] E2E tests passing
- [ ] Load tests completed

### Phase 8: Deployment
- [ ] Docker images built
- [ ] Kubernetes manifests ready
- [ ] CI/CD pipeline working
- [ ] Monitoring set up
- [ ] Alerts configured

---

## Next Steps After Core Build

1. **Security Hardening**
   - Penetration testing
   - Security audit
   - Compliance review

2. **Performance Optimization**
   - Database query optimization
   - Caching strategy
   - Connection pooling

3. **Advanced Features**
   - Multi-currency support
   - International payments
   - Mobile app APIs

4. **Operations**
   - Runbooks
   - Incident response
   - On-call procedures

