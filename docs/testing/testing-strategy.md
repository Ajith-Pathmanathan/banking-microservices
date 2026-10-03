# Testing Strategy

## Overview

Testing in a banking microservices system requires a comprehensive, multi-layered approach. Financial systems demand higher test coverage and more rigorous testing than typical applications. This document covers the complete testing strategy from unit tests to production validation.

---

## Testing Pyramid

```
                        ┌─────────────────┐
                        │   E2E Tests     │  ← Fewer, slower, expensive
                        │   (5-10%)       │
                    ┌───┴─────────────────┴───┐
                    │   Integration Tests     │
                    │        (20-30%)         │
                ┌───┴─────────────────────────┴───┐
                │        Contract Tests           │
                │           (10-15%)              │
            ┌───┴─────────────────────────────────┴───┐
            │            Unit Tests                   │  ← Many, fast, cheap
            │             (50-60%)                    │
            └─────────────────────────────────────────┘
```

---

## Unit Testing

### Framework

Every service is Java 21 + Spring Boot, so every test is **JUnit 5 + AssertJ + Mockito**.
Testcontainers supplies real Postgres (Oracle for the Ledger Service — ADR-010) and Kafka wherever a fake would hide a bug.

Add to each service `pom.xml`:

```xml
<dependency>
    <groupId>org.springframework.boot</groupId>
    <artifactId>spring-boot-starter-test</artifactId>
    <scope>test</scope>
</dependency>
<dependency>
    <groupId>org.testcontainers</groupId>
    <artifactId>junit-jupiter</artifactId>
    <scope>test</scope>
</dependency>
<dependency>
    <groupId>org.testcontainers</groupId>
    <artifactId>postgresql</artifactId>   <!-- Ledger Service: oracle-free instead -->
    <scope>test</scope>
</dependency>
```

### Service Layer Unit Tests

Pure unit tests — collaborators mocked, no Spring context, no database. These should run
in milliseconds so you can keep them on a watch loop while you work.

```java
// src/test/java/com/yourbank/ledger/service/LedgerServiceTest.java
@ExtendWith(MockitoExtension.class)
class LedgerServiceTest {

    @Mock LedgerAccountRepository accounts;
    @Mock JournalEntryRepository  entries;
    @Mock JournalLineRepository   lines;

    @InjectMocks LedgerService service;

    @Test
    void debitsAndCreditsAlwaysBalance() {
        LedgerAccount source = account("1000.00");
        LedgerAccount dest   = account("0.00");
        givenAccountsExist(source, dest);

        service.transfer(request(source, dest, "100.00"));

        ArgumentCaptor<JournalLine> captor = ArgumentCaptor.forClass(JournalLine.class);
        verify(lines, times(2)).save(captor.capture());

        List<JournalLine> saved = captor.getAllValues();
        BigDecimal debits  = sumOf(saved, EntryType.DEBIT);
        BigDecimal credits = sumOf(saved, EntryType.CREDIT);

        assertThat(debits).usingComparator(BigDecimal::compareTo).isEqualTo(credits);
    }

    @Test
    void rejectsTransferWhenAvailableBalanceIsTooLow() {
        LedgerAccount source = account("50.00");
        LedgerAccount dest   = account("0.00");
        givenAccountsExist(source, dest);

        assertThatThrownBy(() -> service.transfer(request(source, dest, "100.00")))
            .isInstanceOf(InsufficientFundsException.class);

        verify(lines, never()).save(any());   // nothing was written
    }

    @Test
    void rejectsNegativeAndZeroAmounts() {
        LedgerAccount source = account("1000.00");
        LedgerAccount dest   = account("0.00");

        assertThatThrownBy(() -> service.transfer(request(source, dest, "-100.00")))
            .isInstanceOf(InvalidAmountException.class);
        assertThatThrownBy(() -> service.transfer(request(source, dest, "0.00")))
            .isInstanceOf(InvalidAmountException.class);
    }
}
```

> **Assertion trap**: `assertThat(new BigDecimal("100.00")).isEqualTo(new BigDecimal("100.0"))`
> **fails** — `BigDecimal.equals` compares scale as well as value. Always use
> `.usingComparator(BigDecimal::compareTo)` for money, or you will chase phantom failures.

### Authentication Unit Tests

```java
// src/test/java/com/yourbank/iam/service/AuthServiceTest.java
@ExtendWith(MockitoExtension.class)
class AuthServiceTest {

    @Mock UserRepository users;
    @Mock PasswordEncoder passwordEncoder;
    @Mock TokenService tokenService;
    @Mock ApplicationEventPublisher events;

    @InjectMocks AuthService authService;

    @Test
    void registrationStoresAHashAndNeverThePlaintextPassword() {
        given(users.findByEmail("new@test.com")).willReturn(Optional.empty());
        given(passwordEncoder.encode("SecureP@ss123!")).willReturn("$2a$12$hashed");

        authService.register(new RegisterRequest("new@test.com", "SecureP@ss123!"));

        ArgumentCaptor<User> saved = ArgumentCaptor.forClass(User.class);
        verify(users).save(saved.capture());
        assertThat(saved.getValue().getPasswordHash()).isEqualTo("$2a$12$hashed");
        assertThat(saved.getValue().getPasswordHash()).doesNotContain("SecureP@ss123!");
        assertThat(saved.getValue().getStatus()).isEqualTo(UserStatus.PENDING);
    }

    @Test
    void registrationWithAnExistingEmailDoesNotRevealThatItExists() {
        given(users.findByEmail("taken@test.com"))
                .willReturn(Optional.of(new User()));

        // Must NOT throw a distinguishable error - that is an enumeration oracle.
        RegisterResponse response =
                authService.register(new RegisterRequest("taken@test.com", "SecureP@ss123!"));

        assertThat(response.message()).isEqualTo(AuthService.GENERIC_REGISTRATION_MESSAGE);
        verify(users, never()).save(any());
    }

    @Test
    void loginFailsClosedWhenTheEmailIsNotVerified() {
        User unverified = userWith(UserStatus.PENDING);
        given(users.findByEmail("pending@test.com")).willReturn(Optional.of(unverified));
        given(passwordEncoder.matches(any(), any())).willReturn(true);

        assertThatThrownBy(() ->
                authService.login(new LoginRequest("pending@test.com", "SecureP@ss123!")))
            .isInstanceOf(EmailNotVerifiedException.class);

        verify(tokenService, never()).issue(any());
    }
}
```

---

## Integration Testing

### Database Integration Tests

Use the real engine via Testcontainers — PostgreSQL for most services, **Oracle Free for the
Ledger**. An in-memory database (H2) does not implement `SELECT ... FOR UPDATE`, `NUMBER(19,4)`
/ `DECIMAL(19,4)` semantics, Oracle's statement-level rollback, or its isolation levels the same
way — so it will pass tests that production would fail.

The Ledger test below runs on Oracle. The Oracle container needs ~1-2 GB RAM and takes longer
to start than Postgres; the `slim-faststart` image tag keeps that to seconds rather than minutes.

```java
// src/test/java/com/yourbank/ledger/integration/LedgerRepositoryIT.java
@SpringBootTest
@Testcontainers
@Transactional
class LedgerRepositoryIT {

    // org.testcontainers.oracle.OracleContainer (module: oracle-free)
    @Container
    static OracleContainer oracle =
            new OracleContainer("gvenzl/oracle-free:23-slim-faststart")
                    .withUsername("ledger")              // schema owner; Flyway and the test both use it
                    .withPassword("test_only");

    @DynamicPropertySource
    static void props(DynamicPropertyRegistry registry) {
        registry.add("spring.datasource.url", oracle::getJdbcUrl);
        registry.add("spring.datasource.username", oracle::getUsername);
        registry.add("spring.datasource.password", oracle::getPassword);
        registry.add("spring.flyway.enabled", () -> true);
        registry.add("spring.flyway.user", oracle::getUsername);
        registry.add("spring.flyway.password", oracle::getPassword);
        // Grants to LEDGER_APP live in db/grants (that user only exists in real environments),
        // so tests run only the schema migrations:
        registry.add("spring.flyway.locations", () -> "classpath:db/migration");
    }

    @Autowired LedgerService service;
    @Autowired JdbcTemplate jdbc;

    @Test
    void theLedgerBalancesAfterAThousandRandomPostings() {
        List<LedgerAccount> pool = createAccounts(10, "10000.00");
        Random random = new Random(42);          // seeded: failures are reproducible

        for (int i = 0; i < 1000; i++) {
            LedgerAccount from = pool.get(random.nextInt(pool.size()));
            LedgerAccount to   = pool.get(random.nextInt(pool.size()));
            if (from.equals(to)) continue;
            try {
                service.transfer(request(from, to, randomAmount(random)));
            } catch (InsufficientFundsException expected) {
                // a rejected transfer is a valid outcome - it must still leave us balanced
            }
        }

        BigDecimal debits  = jdbc.queryForObject(
            "SELECT COALESCE(SUM(amount),0) FROM journal_lines WHERE entry_type='debit'",
            BigDecimal.class);
        BigDecimal credits = jdbc.queryForObject(
            "SELECT COALESCE(SUM(amount),0) FROM journal_lines WHERE entry_type='credit'",
            BigDecimal.class);

        assertThat(debits).usingComparator(BigDecimal::compareTo).isEqualTo(credits);
    }

    @Test
    @Commit
    void concurrentTransfersFromOneAccountCannotOverdrawIt() throws Exception {
        LedgerAccount source = createAccount("100.00");
        LedgerAccount dest   = createAccount("0.00");

        int threads = 10;
        CountDownLatch startGate = new CountDownLatch(1);
        ExecutorService pool = Executors.newFixedThreadPool(threads);
        AtomicInteger succeeded = new AtomicInteger();

        for (int i = 0; i < threads; i++) {
            pool.submit(() -> {
                startGate.await();                       // fire all at once
                try {
                    service.transfer(request(source, dest, "100.00"));
                    succeeded.incrementAndGet();
                } catch (InsufficientFundsException
                       | CannotAcquireLockException expected) { }   // FOR UPDATE WAIT 5 timed out (ORA-30006)
                return null;
            });
        }
        startGate.countDown();
        pool.shutdown();
        pool.awaitTermination(30, TimeUnit.SECONDS);

        assertThat(succeeded.get()).isEqualTo(1);
        assertThat(balanceOf(source))
                .usingComparator(BigDecimal::compareTo).isEqualTo(BigDecimal.ZERO);
    }

    @Test
    void aDuplicateIdempotencyKeyIsRejectedByTheDatabaseItself() {
        LedgerAccount source = createAccount("1000.00");
        LedgerAccount dest   = createAccount("0.00");
        String key = UUID.randomUUID().toString();

        service.transfer(request(key, source, dest, "100.00"));

        // Enforced by the UNIQUE constraint, not by application code (ORA-00001 -> DuplicateKeyException)
        assertThatThrownBy(() -> jdbc.update(
                "INSERT INTO journal_entries (id, idempotency_key, entry_type) "
              + "VALUES (?, ?, 'transfer')", UuidBytes.toBytes(UUID.randomUUID()), key))
            .isInstanceOf(DuplicateKeyException.class);
    }

    @Test
    void journalLinesCannotBeUpdatedOrDeleted() {
        LedgerAccount source = createAccount("100.00");
        LedgerAccount dest   = createAccount("0.00");
        service.transfer(request(source, dest, "10.00"));

        // trg_journal_lines_immutable raises ORA-20001 even for the schema owner
        assertThatThrownBy(() -> jdbc.update("UPDATE journal_lines SET amount = 1"))
            .isInstanceOf(DataAccessException.class)
            .hasMessageContaining("ORA-20001");
    }
}
```

### Kafka Integration Tests

```java
// src/test/java/com/yourbank/payment/integration/PaymentEventIT.java
@SpringBootTest
@Testcontainers
class PaymentEventIT {

    @Container
    static KafkaContainer kafka =
            new KafkaContainer(DockerImageName.parse("confluentinc/cp-kafka:7.5.0"));

    @DynamicPropertySource
    static void props(DynamicPropertyRegistry registry) {
        registry.add("spring.kafka.bootstrap-servers", kafka::getBootstrapServers);
    }

    @Autowired PaymentService paymentService;
    @Autowired NotificationRepository notifications;

    @Test
    void aCompletedPaymentPublishesAnEventOnTheCorrectPartition() {
        Payment payment = paymentService.complete(existingPaymentId());

        await().atMost(Duration.ofSeconds(10)).untilAsserted(() -> {
            ConsumerRecord<String, PaymentEvent> record =
                    consumeOne("banking.payment.events");

            assertThat(record.value().paymentId()).isEqualTo(payment.getId());
            assertThat(record.value().status()).isEqualTo("completed");

            // Topics are partitioned by user_id so one user's events stay ordered
            assertThat(record.key()).isEqualTo(payment.getUserId().toString());
        });
    }

    @Test
    void replayingTheSameEventCreatesOnlyOneNotification() {
        PaymentEvent event = paymentEvent();

        publish("banking.payment.events", event.userId().toString(), event);
        publish("banking.payment.events", event.userId().toString(), event);  // duplicate
        publish("banking.payment.events", event.userId().toString(), event);  // and again

        await().during(Duration.ofSeconds(3)).atMost(Duration.ofSeconds(10))
               .untilAsserted(() ->
                   assertThat(notifications.findByEventId(event.eventId())).hasSize(1));
    }
}
```

> `await().during(...)` matters in that last test: without it the assertion could pass
> immediately, before the duplicates were even consumed. You must give the wrong behaviour
> a chance to happen before concluding it did not.

## Contract Testing

### Consumer-Driven Contract Testing with Pact

Contract tests catch the failure integration tests miss: the Transaction Service deploys
fine, the Ledger Service deploys fine, and together they are broken because one renamed a
field. The **consumer** writes the contract; the **provider** must prove it still honours it.

```java
// src/test/java/com/yourbank/transaction/contract/LedgerConsumerPactTest.java
@ExtendWith(PactConsumerTestExt.class)
@PactTestFor(providerName = "ledger-service", pactVersion = PactSpecVersion.V4)
class LedgerConsumerPactTest {

    @Pact(consumer = "transaction-service")
    public V4Pact placeHoldSucceeds(PactDslWithProvider builder) {
        return builder
            .given("an account with an available balance of 1000.00")
            .uponReceiving("a request to hold 100.00")
                .path("/v1/holds")
                .method("POST")
                .headers(Map.of("Content-Type", "application/json",
                                "X-Idempotency-Key", "hold-key-1"))
                .body(new PactDslJsonBody()
                        .uuid("account_id")
                        .stringMatcher("amount", "\\d+\\.\\d{2}", "100.00")
                        .stringValue("currency", "USD"))
            .willRespondWith()
                .status(201)
                .body(new PactDslJsonBody()
                        .uuid("hold_id")
                        .stringValue("status", "active")
                        .stringMatcher("available_balance", "\\d+\\.\\d{2}", "900.00"))
            .toPact(V4Pact.class);
    }

    @Test
    @PactTestFor(pactMethod = "placeHoldSucceeds")
    void theClientCanPlaceAHold(MockServer mockServer) {
        LedgerClient client = new LedgerClient(mockServer.getUrl());

        HoldResponse response = client.placeHold(
                UUID.randomUUID(), new BigDecimal("100.00"), "USD", "hold-key-1");

        assertThat(response.status()).isEqualTo("active");
        assertThat(response.availableBalance())
                .usingComparator(BigDecimal::compareTo)
                .isEqualTo(new BigDecimal("900.00"));
    }

    @Pact(consumer = "transaction-service")
    public V4Pact insufficientFundsIsRfc7807(PactDslWithProvider builder) {
        return builder
            .given("an account with an available balance of 50.00")
            .uponReceiving("a request to hold 100.00")
                .path("/v1/holds").method("POST")
            .willRespondWith()
                .status(422)
                .headers(Map.of("Content-Type", "application/problem+json"))
                .body(new PactDslJsonBody()
                        .stringValue("type", "https://yourbank.com/problems/insufficient-funds")
                        .stringValue("title", "Insufficient funds")
                        .integerType("status", 422))
            .toPact(V4Pact.class);
    }
}
```

### Provider Verification

The provider replays every published contract against the real service. This is the step
that actually prevents the breakage — writing the contract alone proves nothing.

```java
// src/test/java/com/yourbank/ledger/contract/LedgerProviderPactTest.java
@Provider("ledger-service")
@PactBroker(url = "${PACT_BROKER_URL}")
@SpringBootTest(webEnvironment = RANDOM_PORT)
@Testcontainers
class LedgerProviderPactTest {

    @Container
    static OracleContainer oracle =
            new OracleContainer("gvenzl/oracle-free:23-slim-faststart");   // Ledger runs on Oracle

    @LocalServerPort int port;
    @Autowired TestDataFactory factory;

    @BeforeEach
    void setTarget(PactVerificationContext context) {
        context.setTarget(new HttpTestTarget("localhost", port));
    }

    @TestTemplate
    @ExtendWith(PactVerificationInvocationContextProvider.class)
    void verifyContract(PactVerificationContext context) {
        context.verifyInteraction();
    }

    // Each @State recreates the world the consumer said it assumed.
    @State("an account with an available balance of 1000.00")
    void accountWithBalance1000() {
        factory.reset();
        factory.accountWithBalance("1000.00");
    }

    @State("an account with an available balance of 50.00")
    void accountWithBalance50() {
        factory.reset();
        factory.accountWithBalance("50.00");
    }
}
```

## End-to-End Testing

### Full Flow Tests

One test that exercises every service the way a real client would. Slow, few in number,
and the highest-value tests you own.

```java
// src/test/java/com/yourbank/e2e/TransferE2ETest.java
@SpringBootTest(webEnvironment = RANDOM_PORT)
@Testcontainers
@TestMethodOrder(OrderAnnotation.class)
class TransferE2ETest {

    @Container
    static DockerComposeContainer<?> stack =
            new DockerComposeContainer<>(new File("docker-compose.test.yml"))
                .withExposedService("api-gateway", 8000,
                        Wait.forHttp("/actuator/health").forStatusCode(200))
                .withLocalCompose(true);

    static ApiClient client;
    static TestUser sender;
    static TestUser recipient;

    @Test @Order(1)
    void twoUsersCanRegisterVerifyAndFundAccounts() {
        sender    = client.registerVerifiedUser("sender@test.com");
        recipient = client.registerVerifiedUser("recipient@test.com");

        client.fund(sender.accountId(), "1000.00");

        assertThat(client.balanceOf(sender.accountId())).isEqualTo("1000.00");
        assertThat(client.balanceOf(recipient.accountId())).isEqualTo("0.00");
    }

    @Test @Order(2)
    void aTransferMovesMoneyAndReachesEverySubsystem() {
        String idempotencyKey = UUID.randomUUID().toString();

        TransferResponse transfer = client.transfer(sender, new TransferRequest(
                sender.accountId(), recipient.accountId(), "100.00", "USD"), idempotencyKey);

        assertThat(transfer.status()).isEqualTo("completed");

        // 1. Balances moved
        assertThat(client.balanceOf(sender.accountId())).isEqualTo("900.00");
        assertThat(client.balanceOf(recipient.accountId())).isEqualTo("100.00");

        // 2. The ledger balanced
        assertThat(client.ledgerImbalance()).isEqualTo("0.00");

        // 3. The recipient was notified (async - poll, never sleep)
        await().atMost(Duration.ofSeconds(15)).untilAsserted(() ->
                assertThat(client.notificationsFor(recipient))
                        .anyMatch(n -> n.body().contains("received $100.00")));

        // 4. It is in the audit log, joined by trace id
        await().atMost(Duration.ofSeconds(15)).untilAsserted(() ->
                assertThat(client.auditTrail(transfer.traceId()))
                        .extracting(AuditEntry::action)
                        .contains("transfer.initiated", "hold.placed",
                                  "ledger.debited", "ledger.credited",
                                  "transfer.completed"));
    }

    @Test @Order(3)
    void retryingWithTheSameIdempotencyKeyDoesNotMoveMoneyTwice() {
        String key = UUID.randomUUID().toString();
        TransferRequest req = new TransferRequest(
                sender.accountId(), recipient.accountId(), "50.00", "USD");

        TransferResponse first  = client.transfer(sender, req, key);
        TransferResponse second = client.transfer(sender, req, key);   // the retry

        assertThat(second.id()).isEqualTo(first.id());
        assertThat(client.balanceOf(sender.accountId())).isEqualTo("850.00");
    }

    @Test @Order(4)
    void aFailedTransferLeavesNoMoneyBehindAndNoHoldsOpen() {
        // More than the balance - must fail at the validation step
        assertThatThrownBy(() -> client.transfer(sender, new TransferRequest(
                sender.accountId(), recipient.accountId(), "999999.00", "USD"),
                UUID.randomUUID().toString()))
            .isInstanceOf(ApiException.class)
            .hasFieldOrPropertyWithValue("status", 422);

        assertThat(client.balanceOf(sender.accountId())).isEqualTo("850.00");
        assertThat(client.openHoldsFor(sender.accountId())).isEmpty();  // compensation ran
        assertThat(client.ledgerImbalance()).isEqualTo("0.00");
    }
}
```

## Load Testing

### k6 Load Test

```javascript
// tests/load/transfer_load_test.js
import http from 'k6/http';
import { check, sleep } from 'k6';
import { Rate, Trend } from 'k6/metrics';

const errorRate = new Rate('errors');
const transferDuration = new Trend('transfer_duration');

export const options = {
    stages: [
        { duration: '30s', target: 10 },   // Ramp up to 10 users
        { duration: '1m', target: 50 },    // Ramp up to 50 users
        { duration: '2m', target: 50 },    // Stay at 50 users
        { duration: '30s', target: 100 },  // Peak at 100 users
        { duration: '1m', target: 100 },   // Stay at peak
        { duration: '30s', target: 0 },    // Ramp down
    ],
    thresholds: {
        http_req_duration: ['p(95)<500'],  // 95% of requests under 500ms
        errors: ['rate<0.01'],              // Error rate under 1%
        transfer_duration: ['p(99)<1000'],  // 99% of transfers under 1s
    },
};

const BASE_URL = __ENV.BASE_URL || 'http://localhost:8000';

export function setup() {
    // Create test users and accounts
    const users = [];
    for (let i = 0; i < 100; i++) {
        const user = createUser(`loadtest${i}@test.com`);
        const account = createAccount(user.token);
        fundAccount(account.id, '10000.00');
        users.push({ token: user.token, accountId: account.id });
    }
    return { users };
}

export default function(data) {
    const userIndex = __VU % data.users.length;
    const user = data.users[userIndex];
    const targetIndex = (userIndex + 1) % data.users.length;
    const targetAccount = data.users[targetIndex].accountId;
    
    const startTime = Date.now();
    
    const response = http.post(`${BASE_URL}/v1/transfers`, JSON.stringify({
        from_account_id: user.accountId,
        to_account_id: targetAccount,
        amount: '1.00',
        currency: 'USD',
        description: 'Load test transfer',
    }), {
        headers: {
            'Content-Type': 'application/json',
            'Authorization': `Bearer ${user.token}`,
            'X-Idempotency-Key': `load-${__VU}-${__ITER}-${Date.now()}`,
        },
    });
    
    const duration = Date.now() - startTime;
    transferDuration.add(duration);
    
    const success = check(response, {
        'status is 201': (r) => r.status === 201,
        'has transaction id': (r) => JSON.parse(r.body).data.transaction_id !== undefined,
    });
    
    errorRate.add(!success);
    
    sleep(Math.random() * 2 + 1); // Random sleep 1-3 seconds
}
```

Run with:
```bash
k6 run tests/load/transfer_load_test.js
```

---

## Test Coverage Requirements

| Service | Minimum Coverage | Critical Paths |
|---------|------------------|----------------|
| **Ledger Service** | 90% | Balance calculations, double-entry |
| **Transaction Service** | 85% | Saga orchestration, compensation |
| **IAM Service** | 80% | Authentication, token validation |
| **Payment Service** | 85% | External integrations, ACH/Wire |
| **Account Service** | 75% | Account lifecycle, KYC |
| **Notification Service** | 70% | Event consumption |
| **Audit Service** | 75% | Event logging, compliance |

---

## CI/CD Integration

```yaml
# .github/workflows/test.yml
name: Test Suite

on:
  push:
    branches: [main, develop]
  pull_request:
    branches: [main]

jobs:
  unit-tests:
    runs-on: ubuntu-latest
    strategy:
      matrix:
        service: [api-gateway, iam-service, account-service, ledger-service,
                  transaction-service, payment-service, notification-service, audit-service]
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with:
          java-version: '21'
          distribution: 'temurin'
          cache: maven
      - name: Run unit tests
        run: mvn -B -pl services/${{ matrix.service }} -am test
      - name: Enforce coverage gate
        run: mvn -B -pl services/${{ matrix.service }} jacoco:check
      - uses: actions/upload-artifact@v4
        if: failure()
        with:
          name: surefire-${{ matrix.service }}
          path: services/${{ matrix.service }}/target/surefire-reports/

  integration-tests:
    runs-on: ubuntu-latest
    services:
      postgres:
        image: postgres:15
        env:
          POSTGRES_DB: test
          POSTGRES_USER: test
          POSTGRES_PASSWORD: test
        ports:
          - 5432:5432
      redis:
        image: redis:7
        ports:
          - 6379:6379
    steps:
      - uses: actions/checkout@v3
      - name: Run integration tests
        run: |
          make test-integration

  e2e-tests:
    runs-on: ubuntu-latest
    needs: [unit-tests, integration-tests]
    steps:
      - uses: actions/checkout@v3
      - name: Start services
        run: docker-compose -f docker-compose.test.yml up -d
      - name: Wait for services
        run: sleep 30
      - name: Run E2E tests
        run: make test-e2e
      - name: Collect logs on failure
        if: failure()
        run: docker-compose logs > e2e-logs.txt
      - uses: actions/upload-artifact@v3
        if: failure()
        with:
          name: e2e-logs
          path: e2e-logs.txt
```

---

## Test Data Management

Build test data with a factory, not with SQL scattered through your tests. When the schema
changes you want to fix one file, not two hundred assertions.

```java
// src/test/java/com/yourbank/testsupport/TestDataFactory.java
@TestComponent
public class TestDataFactory {

    private final ApiClient client;
    private final JdbcTemplate jdbc;

    /** Registers, verifies, logs in, and opens a funded account. */
    public TestUser verifiedUserWithAccount(String email, String openingBalance) {
        RegisterResponse registered = client.register(email, DEFAULT_PASSWORD);

        // Pull the token straight from the DB rather than parsing a test inbox
        String verificationToken = jdbc.queryForObject(
                "SELECT token FROM email_verification_tokens WHERE user_id = ?",
                String.class, registered.userId());
        client.verifyEmail(verificationToken);

        AuthResponse auth = client.login(email, DEFAULT_PASSWORD);
        AccountResponse account = client.createAccount(auth.accessToken(), "checking");

        if (new BigDecimal(openingBalance).signum() > 0) {
            client.fund(account.accountId(), openingBalance);
        }

        return new TestUser(registered.userId(), email,
                            auth.accessToken(), account.accountId());
    }

    public LedgerAccount accountWithBalance(String balance) { ... }

    public BigDecimal totalDebits() {
        return jdbc.queryForObject(
            "SELECT COALESCE(SUM(amount),0) FROM journal_lines WHERE entry_type='debit'",
            BigDecimal.class);
    }

    public BigDecimal totalCredits() {
        return jdbc.queryForObject(
            "SELECT COALESCE(SUM(amount),0) FROM journal_lines WHERE entry_type='credit'",
            BigDecimal.class);
    }
}
```

### Cleaning up between tests

Prefer isolation over deletion. In order of preference:

1. **A fresh Testcontainer per test class** — slowest, perfectly isolated.
2. **`@Transactional` on the test** — Spring rolls back after each method. Free and fast,
   but it hides commit-time behaviour, so it cannot be used for the concurrency tests.
3. **Truncate between tests** — respect FK order, and never let this code near a real
   database:

Each service truncates only **its own** tables — there is no shared database to reset.

```java
// Account Service (PostgreSQL)
@AfterEach
void resetDatabase() {
    jdbc.execute("TRUNCATE account_holders, accounts RESTART IDENTITY CASCADE");
}
```

```java
// Ledger Service (Oracle), children before parents.
// - journal_lines: TRUNCATE, because the append-only trigger blocks DELETE. TRUNCATE is DDL and
//   fires no DML trigger — which is exactly why the runtime user must never own the tables.
// - parents: DELETE, because Oracle refuses to TRUNCATE a table referenced by an enabled
//   foreign key (ORA-02266), even when the child table is empty.
@AfterEach
void resetDatabase() {
    jdbc.execute("TRUNCATE TABLE journal_lines");
    for (String table : List.of("balance_holds", "journal_entries", "daily_balances",
                                "ledger_outbox", "ledger_accounts")) {
        jdbc.execute("DELETE FROM " + table);
    }
}
```

**Never** point a test suite at a shared or production database, and never copy production
data into a test environment — it carries real PII and puts you in breach. Generate
synthetic data with the factory above instead.
