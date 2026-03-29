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

### Go Services

```go
// internal/service/ledger_service_test.go
package service

import (
    "context"
    "testing"
    
    "github.com/shopspring/decimal"
    "github.com/stretchr/testify/assert"
    "github.com/stretchr/testify/require"
    "github.com/yourbank/ledger-service/internal/domain"
    "github.com/yourbank/ledger-service/internal/repository/mocks"
)

func TestLedgerService_GetBalance(t *testing.T) {
    tests := []struct {
        name          string
        accountID     string
        mockSetup     func(*mocks.MockRepository)
        expectedBal   string
        expectedError bool
    }{
        {
            name:      "successful balance retrieval",
            accountID: "acc-123",
            mockSetup: func(m *mocks.MockRepository) {
                m.EXPECT().GetLedgerAccount(gomock.Any(), "acc-123").Return(&domain.LedgerAccount{
                    ID:               "acc-123",
                    AvailableBalance: decimal.NewFromFloat(1000.00),
                    PendingBalance:   decimal.NewFromFloat(50.00),
                    Currency:         "USD",
                }, nil)
            },
            expectedBal:   "1000.00",
            expectedError: false,
        },
        {
            name:      "account not found",
            accountID: "invalid-id",
            mockSetup: func(m *mocks.MockRepository) {
                m.EXPECT().GetLedgerAccount(gomock.Any(), "invalid-id").Return(nil, repository.ErrNotFound)
            },
            expectedError: true,
        },
    }
    
    for _, tt := range tests {
        t.Run(tt.name, func(t *testing.T) {
            ctrl := gomock.NewController(t)
            defer ctrl.Finish()
            
            mockRepo := mocks.NewMockRepository(ctrl)
            tt.mockSetup(mockRepo)
            
            service := NewLedgerService(mockRepo, nil)
            balance, err := service.GetBalance(context.Background(), tt.accountID)
            
            if tt.expectedError {
                assert.Error(t, err)
            } else {
                require.NoError(t, err)
                assert.Equal(t, tt.expectedBal, balance.Available)
            }
        })
    }
}

func TestLedgerService_Transfer(t *testing.T) {
    t.Run("successful transfer", func(t *testing.T) {
        ctrl := gomock.NewController(t)
        defer ctrl.Finish()
        
        mockRepo := mocks.NewMockRepository(ctrl)
        mockTx := mocks.NewMockTransaction(ctrl)
        
        sourceAccount := &domain.LedgerAccount{
            ID:               "source-123",
            AvailableBalance: decimal.NewFromFloat(1000.00),
            Version:          1,
        }
        destAccount := &domain.LedgerAccount{
            ID:               "dest-456",
            AvailableBalance: decimal.NewFromFloat(0),
            Version:          1,
        }
        
        // Setup expectations
        mockRepo.EXPECT().BeginTx(gomock.Any()).Return(mockTx, nil)
        mockRepo.EXPECT().GetLedgerAccountForUpdate(gomock.Any(), "source-123").Return(sourceAccount, nil)
        mockRepo.EXPECT().GetLedgerAccountForUpdate(gomock.Any(), "dest-456").Return(destAccount, nil)
        mockRepo.EXPECT().CreateJournalEntry(gomock.Any(), gomock.Any()).Return(&domain.JournalEntry{ID: "entry-1"}, nil)
        mockRepo.EXPECT().CreateJournalLine(gomock.Any(), gomock.Any()).Return(nil).Times(2)
        mockRepo.EXPECT().UpdateLedgerAccountBalance(gomock.Any(), gomock.Any()).Return(nil).Times(2)
        mockTx.EXPECT().Commit().Return(nil)
        
        service := NewLedgerService(mockRepo, nil)
        
        entry, err := service.Transfer(context.Background(), TransferRequest{
            IdempotencyKey: "idk-123",
            FromAccountID:  "source-123",
            ToAccountID:    "dest-456",
            Amount:         "100.00",
            Currency:       "USD",
        })
        
        require.NoError(t, err)
        assert.Equal(t, "entry-1", entry.ID)
    })
    
    t.Run("insufficient funds", func(t *testing.T) {
        ctrl := gomock.NewController(t)
        defer ctrl.Finish()
        
        mockRepo := mocks.NewMockRepository(ctrl)
        mockTx := mocks.NewMockTransaction(ctrl)
        
        sourceAccount := &domain.LedgerAccount{
            ID:               "source-123",
            AvailableBalance: decimal.NewFromFloat(50.00), // Only $50
        }
        
        mockRepo.EXPECT().BeginTx(gomock.Any()).Return(mockTx, nil)
        mockRepo.EXPECT().GetLedgerAccountForUpdate(gomock.Any(), "source-123").Return(sourceAccount, nil)
        mockTx.EXPECT().Rollback().Return(nil)
        
        service := NewLedgerService(mockRepo, nil)
        
        _, err := service.Transfer(context.Background(), TransferRequest{
            IdempotencyKey: "idk-456",
            FromAccountID:  "source-123",
            ToAccountID:    "dest-456",
            Amount:         "100.00", // Trying to transfer $100
            Currency:       "USD",
        })
        
        assert.ErrorIs(t, err, ErrInsufficientFunds)
    })
}
```

### Spring Boot Services (Kotlin)

```kotlin
// src/test/kotlin/com/yourbank/iam/service/AuthServiceTest.kt
@ExtendWith(MockKExtension::class)
class AuthServiceTest {
    
    @MockK
    lateinit var userRepository: UserRepository
    
    @MockK
    lateinit var passwordEncoder: PasswordEncoder
    
    @MockK
    lateinit var tokenService: TokenService
    
    @MockK
    lateinit var eventPublisher: EventPublisher
    
    @InjectMockKs
    lateinit var authService: AuthService
    
    @Test
    fun `register creates new user successfully`() {
        // Given
        val request = RegisterRequest(
            email = "test@example.com",
            password = "SecureP@ss123!",
            firstName = "John",
            lastName = "Doe"
        )
        
        every { userRepository.existsByEmail(any()) } returns false
        every { passwordEncoder.encode(any()) } returns "hashedPassword"
        every { userRepository.save(any()) } answers { firstArg() }
        every { eventPublisher.publish(any()) } just Runs
        
        // When
        val result = authService.register(request)
        
        // Then
        assertThat(result.email).isEqualTo("test@example.com")
        assertThat(result.status).isEqualTo(UserStatus.PENDING_VERIFICATION)
        
        verify { userRepository.save(match { it.email == "test@example.com" }) }
        verify { eventPublisher.publish(any<UserCreatedEvent>()) }
    }
    
    @Test
    fun `register throws when email exists`() {
        // Given
        val request = RegisterRequest(
            email = "existing@example.com",
            password = "SecureP@ss123!",
            firstName = "John",
            lastName = "Doe"
        )
        
        every { userRepository.existsByEmail("existing@example.com") } returns true
        
        // When/Then
        assertThrows<EmailAlreadyExistsException> {
            authService.register(request)
        }
    }
    
    @Test
    fun `login returns tokens for valid credentials`() {
        // Given
        val user = User(
            id = UUID.randomUUID(),
            email = "test@example.com",
            passwordHash = "hashedPassword",
            status = UserStatus.ACTIVE,
            emailVerified = true
        )
        
        every { userRepository.findByEmail("test@example.com") } returns user
        every { passwordEncoder.matches("password123", "hashedPassword") } returns true
        every { tokenService.generateAccessToken(user) } returns "access_token"
        every { tokenService.generateRefreshToken(user) } returns "refresh_token"
        every { userRepository.save(any()) } answers { firstArg() }
        every { eventPublisher.publish(any()) } just Runs
        
        // When
        val result = authService.login(LoginRequest("test@example.com", "password123"))
        
        // Then
        assertThat(result.accessToken).isEqualTo("access_token")
        assertThat(result.refreshToken).isEqualTo("refresh_token")
    }
    
    @Test
    fun `login fails for wrong password`() {
        // Given
        val user = User(
            id = UUID.randomUUID(),
            email = "test@example.com",
            passwordHash = "hashedPassword",
            status = UserStatus.ACTIVE
        )
        
        every { userRepository.findByEmail("test@example.com") } returns user
        every { passwordEncoder.matches("wrongpassword", "hashedPassword") } returns false
        every { userRepository.save(any()) } answers { firstArg() }
        every { eventPublisher.publish(any()) } just Runs
        
        // When/Then
        assertThrows<InvalidCredentialsException> {
            authService.login(LoginRequest("test@example.com", "wrongpassword"))
        }
        
        verify { userRepository.save(match { it.failedLoginAttempts == 1 }) }
    }
}
```

---

## Integration Testing

### Database Integration Tests

```go
// tests/integration/ledger_db_test.go
package integration

import (
    "context"
    "testing"
    
    "github.com/stretchr/testify/suite"
    "github.com/testcontainers/testcontainers-go"
    "github.com/testcontainers/testcontainers-go/modules/postgres"
)

type LedgerDBTestSuite struct {
    suite.Suite
    container testcontainers.Container
    db        *pgxpool.Pool
    service   *service.LedgerService
}

func (s *LedgerDBTestSuite) SetupSuite() {
    ctx := context.Background()
    
    // Start PostgreSQL container
    container, err := postgres.RunContainer(ctx,
        testcontainers.WithImage("postgres:15-alpine"),
        postgres.WithDatabase("ledger_test"),
        postgres.WithUsername("test"),
        postgres.WithPassword("test"),
    )
    s.Require().NoError(err)
    s.container = container
    
    // Get connection string
    connStr, err := container.ConnectionString(ctx)
    s.Require().NoError(err)
    
    // Connect and run migrations
    s.db, err = pgxpool.New(ctx, connStr)
    s.Require().NoError(err)
    
    runMigrations(s.db)
    
    s.service = service.NewLedgerService(s.db)
}

func (s *LedgerDBTestSuite) TearDownSuite() {
    s.db.Close()
    s.container.Terminate(context.Background())
}

func (s *LedgerDBTestSuite) SetupTest() {
    // Clean tables before each test
    s.db.Exec(context.Background(), "TRUNCATE ledger_accounts, journal_entries, journal_lines CASCADE")
}

func (s *LedgerDBTestSuite) TestTransfer_PersistsCorrectly() {
    ctx := context.Background()
    
    // Create accounts
    source := s.createAccount("1000.00")
    dest := s.createAccount("0.00")
    
    // Execute transfer
    _, err := s.service.Transfer(ctx, service.TransferRequest{
        IdempotencyKey: "test-key-1",
        FromAccountID:  source.ID,
        ToAccountID:    dest.ID,
        Amount:         "250.00",
        Currency:       "USD",
    })
    s.Require().NoError(err)
    
    // Verify balances in database
    var sourceBalance, destBalance decimal.Decimal
    s.db.QueryRow(ctx, "SELECT available_balance FROM ledger_accounts WHERE id = $1", source.ID).Scan(&sourceBalance)
    s.db.QueryRow(ctx, "SELECT available_balance FROM ledger_accounts WHERE id = $1", dest.ID).Scan(&destBalance)
    
    s.Equal("750.00", sourceBalance.String())
    s.Equal("250.00", destBalance.String())
    
    // Verify journal entries
    var entryCount int
    s.db.QueryRow(ctx, "SELECT COUNT(*) FROM journal_entries WHERE idempotency_key = $1", "test-key-1").Scan(&entryCount)
    s.Equal(1, entryCount)
    
    // Verify journal lines (should be 2: debit and credit)
    var lineCount int
    s.db.QueryRow(ctx, "SELECT COUNT(*) FROM journal_lines").Scan(&lineCount)
    s.Equal(2, lineCount)
}

func (s *LedgerDBTestSuite) TestTransfer_Idempotency() {
    ctx := context.Background()
    
    source := s.createAccount("1000.00")
    dest := s.createAccount("0.00")
    
    req := service.TransferRequest{
        IdempotencyKey: "idempotent-key",
        FromAccountID:  source.ID,
        ToAccountID:    dest.ID,
        Amount:         "100.00",
        Currency:       "USD",
    }
    
    // Execute same transfer twice
    entry1, err1 := s.service.Transfer(ctx, req)
    entry2, err2 := s.service.Transfer(ctx, req)
    
    s.Require().NoError(err1)
    s.Require().NoError(err2)
    
    // Same entry returned
    s.Equal(entry1.ID, entry2.ID)
    
    // Only one debit happened
    var sourceBalance decimal.Decimal
    s.db.QueryRow(ctx, "SELECT available_balance FROM ledger_accounts WHERE id = $1", source.ID).Scan(&sourceBalance)
    s.Equal("900.00", sourceBalance.String())
}

func TestLedgerDBSuite(t *testing.T) {
    suite.Run(t, new(LedgerDBTestSuite))
}
```

### Kafka Integration Tests

```kotlin
// src/test/kotlin/com/yourbank/payment/integration/PaymentEventTest.kt
@SpringBootTest
@Testcontainers
@EmbeddedKafka(topics = ["banking.payment.events", "banking.transaction.events"])
class PaymentEventTest {
    
    @Autowired
    lateinit var paymentService: PaymentService
    
    @Autowired
    lateinit var kafkaTemplate: KafkaTemplate<String, String>
    
    @Autowired
    lateinit var embeddedKafka: EmbeddedKafkaBroker
    
    private lateinit var consumer: Consumer<String, String>
    
    @BeforeEach
    fun setup() {
        val props = KafkaTestUtils.consumerProps("test-group", "true", embeddedKafka)
        consumer = DefaultKafkaConsumerFactory<String, String>(props).createConsumer()
        consumer.subscribe(listOf("banking.payment.events"))
    }
    
    @AfterEach
    fun teardown() {
        consumer.close()
    }
    
    @Test
    fun `payment completion publishes event`() {
        // Given
        val payment = Payment(
            id = UUID.randomUUID(),
            amount = BigDecimal("100.00"),
            status = PaymentStatus.PROCESSING
        )
        
        // When
        paymentService.completePayment(payment.id)
        
        // Then
        val records = KafkaTestUtils.getRecords(consumer, Duration.ofSeconds(10))
        val events = records.records("banking.payment.events").toList()
        
        assertThat(events).hasSize(1)
        
        val event = objectMapper.readValue(events[0].value(), PaymentEvent::class.java)
        assertThat(event.type).isEqualTo("payment.settled")
        assertThat(event.payload.paymentId).isEqualTo(payment.id.toString())
    }
    
    @Test
    fun `transaction event triggers payment creation`() {
        // Given
        val transactionEvent = TransactionEvent(
            type = "transaction.external_initiated",
            payload = TransactionPayload(
                transactionId = UUID.randomUUID().toString(),
                amount = "500.00",
                currency = "USD",
                paymentType = "ach_push"
            )
        )
        
        // When
        kafkaTemplate.send("banking.transaction.events", objectMapper.writeValueAsString(transactionEvent))
        
        // Then - verify payment was created
        await().atMost(Duration.ofSeconds(10)).untilAsserted {
            val payment = paymentRepository.findByTransactionId(UUID.fromString(transactionEvent.payload.transactionId))
            assertThat(payment).isNotNull
            assertThat(payment!!.amount).isEqualTo(BigDecimal("500.00"))
        }
    }
}
```

---

## Contract Testing

### Consumer-Driven Contract Testing with Pact

```go
// tests/contract/ledger_consumer_test.go
package contract

import (
    "testing"
    
    "github.com/pact-foundation/pact-go/v2/consumer"
    "github.com/pact-foundation/pact-go/v2/matchers"
)

func TestTransactionServiceConsumer(t *testing.T) {
    mockProvider, err := consumer.NewV2Pact(consumer.MockHTTPProviderConfig{
        Consumer: "transaction-service",
        Provider: "ledger-service",
    })
    require.NoError(t, err)
    
    t.Run("get balance", func(t *testing.T) {
        mockProvider.
            AddInteraction().
            Given("account acc-123 exists with balance 1000.00").
            UponReceiving("a request to get balance").
            WithRequest("GET", "/v1/balances/acc-123").
            WillRespondWith(200, func(b *consumer.V2ResponseBuilder) {
                b.Header("Content-Type", "application/json")
                b.JSONBody(matchers.Map{
                    "data": matchers.Map{
                        "account_id":        matchers.String("acc-123"),
                        "available_balance": matchers.Decimal(1000.00),
                        "pending_balance":   matchers.Decimal(0.00),
                        "currency":          matchers.String("USD"),
                    },
                })
            })
        
        err := mockProvider.ExecuteTest(t, func(config consumer.MockServerConfig) error {
            client := NewLedgerClient(config.Host, config.Port)
            balance, err := client.GetBalance(context.Background(), "acc-123")
            if err != nil {
                return err
            }
            
            assert.Equal(t, "1000.00", balance.Available)
            return nil
        })
        
        assert.NoError(t, err)
    })
    
    t.Run("create debit entry", func(t *testing.T) {
        mockProvider.
            AddInteraction().
            Given("account acc-123 exists with sufficient balance").
            UponReceiving("a request to create debit entry").
            WithRequest("POST", "/v1/entries", func(b *consumer.V2RequestBuilder) {
                b.Header("Content-Type", "application/json")
                b.Header("X-Idempotency-Key", matchers.Regex("idk-.*", "idk-test"))
                b.JSONBody(matchers.Map{
                    "account_id": matchers.String("acc-123"),
                    "type":       matchers.String("debit"),
                    "amount":     matchers.Decimal(100.00),
                    "currency":   matchers.String("USD"),
                })
            }).
            WillRespondWith(201, func(b *consumer.V2ResponseBuilder) {
                b.JSONBody(matchers.Map{
                    "data": matchers.Map{
                        "entry_id":      matchers.UUID(),
                        "balance_after": matchers.Decimal(900.00),
                    },
                })
            })
        
        err := mockProvider.ExecuteTest(t, func(config consumer.MockServerConfig) error {
            client := NewLedgerClient(config.Host, config.Port)
            entry, err := client.CreateDebit(context.Background(), DebitRequest{
                IdempotencyKey: "idk-test",
                AccountID:      "acc-123",
                Amount:         "100.00",
                Currency:       "USD",
            })
            if err != nil {
                return err
            }
            
            assert.Equal(t, "900.00", entry.BalanceAfter)
            return nil
        })
        
        assert.NoError(t, err)
    })
}
```

### Provider Verification

```go
// tests/contract/ledger_provider_test.go
package contract

func TestLedgerServiceProvider(t *testing.T) {
    pact.VerifyProvider(t, pact.VerifyRequest{
        Provider:        "ledger-service",
        ProviderBaseURL: "http://localhost:8003",
        PactFiles:       []string{"./pacts/transaction-service-ledger-service.json"},
        StateHandlers: map[string]pact.StateHandler{
            "account acc-123 exists with balance 1000.00": func(setup bool, state pact.ProviderState) error {
                if setup {
                    // Create test account
                    _, err := db.Exec(`
                        INSERT INTO ledger_accounts (id, account_id, available_balance, currency)
                        VALUES ('acc-123', 'acc-123', 1000.00, 'USD')
                        ON CONFLICT (account_id) DO UPDATE SET available_balance = 1000.00
                    `)
                    return err
                }
                // Cleanup
                db.Exec("DELETE FROM ledger_accounts WHERE account_id = 'acc-123'")
                return nil
            },
        },
    })
}
```

---

## End-to-End Testing

### Full Flow Tests

```go
// tests/e2e/transfer_e2e_test.go
package e2e

import (
    "testing"
    "time"
    
    "github.com/stretchr/testify/suite"
)

type TransferE2ETestSuite struct {
    suite.Suite
    client *APIClient
    env    *TestEnvironment
}

func (s *TransferE2ETestSuite) SetupSuite() {
    s.env = NewTestEnvironment()
    s.env.Start()
    s.client = NewAPIClient(s.env.GatewayURL())
}

func (s *TransferE2ETestSuite) TearDownSuite() {
    s.env.Stop()
}

func (s *TransferE2ETestSuite) TestCompleteTransferFlow() {
    // 1. Register two users
    user1 := s.registerUser("alice@test.com", "Alice", "Smith")
    user2 := s.registerUser("bob@test.com", "Bob", "Jones")
    
    // 2. Verify emails
    s.verifyEmail(user1.Email)
    s.verifyEmail(user2.Email)
    
    // 3. Login and get tokens
    token1 := s.login(user1.Email, "TestPassword123!")
    token2 := s.login(user2.Email, "TestPassword123!")
    
    // 4. Create accounts
    account1 := s.createAccount(token1)
    account2 := s.createAccount(token2)
    
    // 5. Fund account1 (simulated deposit)
    s.fundAccount(account1.ID, "1000.00")
    
    // 6. Verify initial balances
    balance1 := s.getBalance(token1, account1.ID)
    balance2 := s.getBalance(token2, account2.ID)
    s.Equal("1000.00", balance1.Available)
    s.Equal("0.00", balance2.Available)
    
    // 7. Execute transfer
    transferResp := s.client.POST("/v1/transfers",
        WithAuth(token1),
        WithIdempotencyKey(),
        WithJSON(map[string]interface{}{
            "from_account_id": account1.ID,
            "to_account_id":   account2.ID,
            "amount":          "250.00",
            "currency":        "USD",
            "description":     "E2E test transfer",
        }),
    )
    s.Equal(201, transferResp.StatusCode)
    
    var transfer TransferResponse
    s.client.ParseJSON(transferResp, &transfer)
    s.Equal("completed", transfer.Status)
    
    // 8. Verify final balances
    balance1 = s.getBalance(token1, account1.ID)
    balance2 = s.getBalance(token2, account2.ID)
    s.Equal("750.00", balance1.Available)
    s.Equal("250.00", balance2.Available)
    
    // 9. Verify transaction appears in history
    history := s.getTransactionHistory(token1, account1.ID)
    s.Len(history, 1)
    s.Equal("-250.00", history[0].Amount)
    
    // 10. Verify notifications sent
    time.Sleep(2 * time.Second) // Allow async processing
    notifications := s.getNotifications(token2)
    s.Len(notifications, 1)
    s.Contains(notifications[0].Body, "250.00")
    s.Contains(notifications[0].Body, "Alice")
}

func (s *TransferE2ETestSuite) TestTransferInsufficientFunds() {
    user := s.registerAndVerify("lowfunds@test.com")
    token := s.login(user.Email, "TestPassword123!")
    
    sourceAccount := s.createAccount(token)
    destAccount := s.createAccount(token)
    
    // Fund with only $50
    s.fundAccount(sourceAccount.ID, "50.00")
    
    // Try to transfer $100
    resp := s.client.POST("/v1/transfers",
        WithAuth(token),
        WithIdempotencyKey(),
        WithJSON(map[string]interface{}{
            "from_account_id": sourceAccount.ID,
            "to_account_id":   destAccount.ID,
            "amount":          "100.00",
            "currency":        "USD",
        }),
    )
    
    s.Equal(400, resp.StatusCode)
    
    var errResp ErrorResponse
    s.client.ParseJSON(resp, &errResp)
    s.Equal("INSUFFICIENT_FUNDS", errResp.Code)
    
    // Verify no balance changed
    balance := s.getBalance(token, sourceAccount.ID)
    s.Equal("50.00", balance.Available)
}

func (s *TransferE2ETestSuite) TestTransferIdempotency() {
    user := s.registerAndVerify("idempotent@test.com")
    token := s.login(user.Email, "TestPassword123!")
    
    sourceAccount := s.createAccount(token)
    destAccount := s.createAccount(token)
    s.fundAccount(sourceAccount.ID, "1000.00")
    
    idempotencyKey := uuid.NewString()
    
    // Send same request twice
    for i := 0; i < 2; i++ {
        resp := s.client.POST("/v1/transfers",
            WithAuth(token),
            WithHeader("X-Idempotency-Key", idempotencyKey),
            WithJSON(map[string]interface{}{
                "from_account_id": sourceAccount.ID,
                "to_account_id":   destAccount.ID,
                "amount":          "100.00",
                "currency":        "USD",
            }),
        )
        s.Equal(201, resp.StatusCode)
    }
    
    // Verify only one transfer happened
    balance := s.getBalance(token, sourceAccount.ID)
    s.Equal("900.00", balance.Available) // Not 800.00
}

func TestTransferE2ESuite(t *testing.T) {
    if testing.Short() {
        t.Skip("Skipping E2E tests in short mode")
    }
    suite.Run(t, new(TransferE2ETestSuite))
}
```

---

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
        service: [ledger-service, transaction-service, api-gateway]
    steps:
      - uses: actions/checkout@v3
      - uses: actions/setup-go@v4
        with:
          go-version: '1.22'
      - name: Run unit tests
        run: |
          cd src/${{ matrix.service }}
          go test -v -race -coverprofile=coverage.out ./...
      - name: Check coverage
        run: |
          coverage=$(go tool cover -func=coverage.out | grep total | awk '{print $3}' | sed 's/%//')
          if (( $(echo "$coverage < 80" | bc -l) )); then
            echo "Coverage $coverage% is below 80%"
            exit 1
          fi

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

```go
// tests/fixtures/fixtures.go
package fixtures

type TestUser struct {
    ID        string
    Email     string
    Token     string
    AccountID string
}

func CreateStandardTestUser(t *testing.T, client *APIClient) *TestUser {
    email := fmt.Sprintf("test-%s@example.com", uuid.NewString()[:8])
    
    // Register
    resp := client.POST("/v1/auth/register", WithJSON(map[string]interface{}{
        "email":      email,
        "password":   "TestPassword123!",
        "first_name": "Test",
        "last_name":  "User",
    }))
    require.Equal(t, 201, resp.StatusCode)
    
    var regResp RegisterResponse
    client.ParseJSON(resp, &regResp)
    
    // Verify email (using test helper)
    verifyEmail(t, email)
    
    // Login
    loginResp := client.POST("/v1/auth/login", WithJSON(map[string]interface{}{
        "email":    email,
        "password": "TestPassword123!",
    }))
    require.Equal(t, 200, loginResp.StatusCode)
    
    var authResp AuthResponse
    client.ParseJSON(loginResp, &authResp)
    
    // Create account
    accResp := client.POST("/v1/accounts", 
        WithAuth(authResp.AccessToken),
        WithJSON(map[string]interface{}{
            "type": "checking",
        }),
    )
    require.Equal(t, 201, accResp.StatusCode)
    
    var accResult AccountResponse
    client.ParseJSON(accResp, &accResult)
    
    return &TestUser{
        ID:        regResp.UserID,
        Email:     email,
        Token:     authResp.AccessToken,
        AccountID: accResult.AccountID,
    }
}

func CleanupTestUser(t *testing.T, user *TestUser) {
    // Cleanup in test database
    db.Exec("DELETE FROM users WHERE id = $1", user.ID)
}
```

