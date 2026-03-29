# Payment Service

## Overview

The Payment Service handles all external payment processing - ACH transfers, wire transfers, card payments, and integrations with payment rails like SWIFT, SEPA, and card networks. It acts as the bridge between your internal banking system and the outside financial world.

> **Tech Choice: Spring Boot (Kotlin)**
> 
> Payment Service is built with Spring Boot because:
> - Complex external integrations benefit from rich HTTP client libraries
> - Retry mechanisms and resilience patterns via Spring Retry
> - Strong transaction management for payment workflows
> - Integration with payment SDKs (Stripe, Plaid, etc.)
> - Complex business rules and compliance requirements

---

## Responsibilities

| Responsibility | Description |
|----------------|-------------|
| **ACH Transfers** | Domestic bank transfers (US) |
| **Wire Transfers** | High-value domestic and international transfers |
| **Card Processing** | Debit/credit card transactions |
| **SWIFT/SEPA** | International payment rails |
| **Payment Routing** | Select optimal payment rail |
| **FX Conversion** | Foreign exchange for cross-border |
| **Payment Status** | Track payment lifecycle |
| **Refunds** | Process payment refunds |
| **Reconciliation** | Match settlements with payments |
| **Provider Failover** | Switch between payment providers |

---

## Tech Stack

| Component | Technology |
|-----------|------------|
| **Language** | Kotlin (JDK 21+) |
| **Framework** | Spring Boot 3.2+ |
| **Database** | PostgreSQL 15 |
| **ORM** | Spring Data JPA |
| **HTTP Client** | WebClient (reactive) |
| **Retry** | Spring Retry / Resilience4j |
| **Scheduling** | Spring Scheduler |
| **Kafka** | Spring Kafka |
| **gRPC** | grpc-spring-boot-starter |
| **Encryption** | Jasypt / Spring Vault |
| **API Docs** | SpringDoc OpenAPI |

---

## Payment Flow Architecture

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                              PAYMENT SERVICE                                 │
│                                                                              │
│  ┌─────────────────────────────────────────────────────────────────────┐   │
│  │                        Payment Orchestrator                          │   │
│  │                                                                      │   │
│  │   Request → Validate → Route → Execute → Confirm → Notify          │   │
│  └──────────────────────────────────┬──────────────────────────────────┘   │
│                                     │                                       │
│  ┌──────────────────────────────────┴──────────────────────────────────┐   │
│  │                        Payment Router                                │   │
│  │                                                                      │   │
│  │   ┌─────────────┐ ┌─────────────┐ ┌─────────────┐ ┌─────────────┐  │   │
│  │   │    ACH      │ │    Wire     │ │    Card     │ │   SWIFT     │  │   │
│  │   │  Provider   │ │  Provider   │ │  Provider   │ │  Provider   │  │   │
│  │   └──────┬──────┘ └──────┬──────┘ └──────┬──────┘ └──────┬──────┘  │   │
│  │          │               │               │               │          │   │
│  └──────────┼───────────────┼───────────────┼───────────────┼──────────┘   │
│             │               │               │               │              │
└─────────────┼───────────────┼───────────────┼───────────────┼──────────────┘
              │               │               │               │
              ▼               ▼               ▼               ▼
       ┌──────────┐    ┌──────────┐    ┌──────────┐    ┌──────────┐
       │  Plaid   │    │  Fed     │    │  Stripe  │    │  SWIFT   │
       │  ACH     │    │  Wire    │    │  Cards   │    │  Network │
       └──────────┘    └──────────┘    └──────────┘    └──────────┘
```

---

## Database Schema

```sql
-- Payment providers configuration
CREATE TABLE payment_providers (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(100) UNIQUE NOT NULL,
    type VARCHAR(50) NOT NULL,
    -- ach, wire, card, swift, sepa, real_time
    status VARCHAR(20) DEFAULT 'active',
    priority INT DEFAULT 100,
    -- Lower = higher priority
    
    -- Configuration (encrypted)
    config_encrypted JSONB NOT NULL,
    -- Contains: api_key, api_secret, merchant_id, etc.
    
    -- Capabilities
    supported_currencies TEXT[] DEFAULT ARRAY['USD'],
    supported_countries TEXT[] DEFAULT ARRAY['US'],
    min_amount DECIMAL(19, 4) DEFAULT 0.01,
    max_amount DECIMAL(19, 4) DEFAULT 1000000,
    
    -- Fees
    fixed_fee DECIMAL(19, 4) DEFAULT 0,
    percentage_fee DECIMAL(5, 4) DEFAULT 0,
    
    -- Limits
    daily_limit DECIMAL(19, 4),
    monthly_limit DECIMAL(19, 4),
    
    -- Health
    last_health_check TIMESTAMP WITH TIME ZONE,
    failure_count INT DEFAULT 0,
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

INSERT INTO payment_providers (name, type, config_encrypted, supported_currencies) VALUES
    ('plaid_ach', 'ach', '{"encrypted": true}', ARRAY['USD']),
    ('stripe_cards', 'card', '{"encrypted": true}', ARRAY['USD', 'EUR', 'GBP']),
    ('swift_transfers', 'swift', '{"encrypted": true}', ARRAY['USD', 'EUR', 'GBP', 'JPY']);

-- Payments
CREATE TABLE payments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    idempotency_key VARCHAR(255) UNIQUE NOT NULL,
    transaction_id UUID,
    -- Reference to Transaction Service
    
    -- Type & Direction
    payment_type VARCHAR(50) NOT NULL,
    -- ach_push, ach_pull, wire_domestic, wire_international, card_charge, card_refund
    direction VARCHAR(10) NOT NULL,
    -- inbound, outbound
    
    -- Status
    status VARCHAR(50) NOT NULL DEFAULT 'pending',
    -- pending, processing, submitted, settled, failed, reversed, refunded
    status_history JSONB DEFAULT '[]',
    
    -- Amount
    amount DECIMAL(19, 4) NOT NULL,
    currency VARCHAR(3) NOT NULL,
    fee_amount DECIMAL(19, 4) DEFAULT 0,
    fx_rate DECIMAL(19, 8),
    settlement_amount DECIMAL(19, 4),
    settlement_currency VARCHAR(3),
    
    -- Source (internal account)
    source_account_id UUID NOT NULL,
    source_user_id UUID NOT NULL,
    
    -- Destination (external)
    destination_type VARCHAR(50) NOT NULL,
    -- bank_account, card, wallet
    destination_details_encrypted JSONB NOT NULL,
    -- Contains: bank_name, routing_number, account_number (encrypted)
    
    -- Provider
    provider_id UUID REFERENCES payment_providers(id),
    provider_reference VARCHAR(255),
    provider_status VARCHAR(100),
    provider_response JSONB,
    
    -- Timing
    initiated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    submitted_at TIMESTAMP WITH TIME ZONE,
    expected_settlement_at TIMESTAMP WITH TIME ZONE,
    settled_at TIMESTAMP WITH TIME ZONE,
    failed_at TIMESTAMP WITH TIME ZONE,
    
    -- Metadata
    description TEXT,
    reference VARCHAR(255),
    memo VARCHAR(500),
    metadata JSONB DEFAULT '{}',
    
    -- Error handling
    failure_reason TEXT,
    retry_count INT DEFAULT 0,
    last_retry_at TIMESTAMP WITH TIME ZONE,
    
    -- Compliance
    compliance_status VARCHAR(50) DEFAULT 'pending',
    -- pending, approved, review, rejected
    compliance_checked_at TIMESTAMP WITH TIME ZONE,
    compliance_notes TEXT,
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_payments_idempotency ON payments(idempotency_key);
CREATE INDEX idx_payments_transaction ON payments(transaction_id);
CREATE INDEX idx_payments_status ON payments(status);
CREATE INDEX idx_payments_source ON payments(source_account_id);
CREATE INDEX idx_payments_created ON payments(created_at);
CREATE INDEX idx_payments_settlement ON payments(expected_settlement_at) 
    WHERE status = 'submitted';

-- Payment events (webhook handling)
CREATE TABLE payment_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    payment_id UUID REFERENCES payments(id),
    provider_id UUID REFERENCES payment_providers(id),
    
    event_type VARCHAR(100) NOT NULL,
    -- payment.created, payment.submitted, payment.settled, payment.failed
    event_id VARCHAR(255),
    -- Provider's event ID
    
    payload JSONB NOT NULL,
    processed BOOLEAN DEFAULT FALSE,
    processed_at TIMESTAMP WITH TIME ZONE,
    error_message TEXT,
    
    received_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_payment_events_payment ON payment_events(payment_id);
CREATE INDEX idx_payment_events_processed ON payment_events(processed) 
    WHERE processed = FALSE;

-- ACH specific tables
CREATE TABLE ach_transfers (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    payment_id UUID UNIQUE NOT NULL REFERENCES payments(id),
    
    -- ACH specific fields
    sec_code VARCHAR(3) NOT NULL DEFAULT 'WEB',
    -- WEB, PPD, CCD, TEL
    entry_class_code VARCHAR(3) NOT NULL,
    
    -- Bank details
    routing_number VARCHAR(9) NOT NULL,
    account_number_encrypted VARCHAR(255) NOT NULL,
    account_type VARCHAR(20) NOT NULL,
    -- checking, savings
    bank_name VARCHAR(200),
    
    -- NACHA file details
    batch_id VARCHAR(50),
    trace_number VARCHAR(15),
    file_id VARCHAR(50),
    
    -- Return handling
    return_code VARCHAR(10),
    return_reason TEXT,
    returned_at TIMESTAMP WITH TIME ZONE,
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_ach_payment ON ach_transfers(payment_id);
CREATE INDEX idx_ach_trace ON ach_transfers(trace_number);

-- Wire transfers
CREATE TABLE wire_transfers (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    payment_id UUID UNIQUE NOT NULL REFERENCES payments(id),
    
    -- Wire type
    wire_type VARCHAR(20) NOT NULL,
    -- domestic, international
    
    -- Beneficiary
    beneficiary_name VARCHAR(200) NOT NULL,
    beneficiary_address JSONB,
    beneficiary_account_encrypted VARCHAR(255) NOT NULL,
    
    -- Bank details
    bank_name VARCHAR(200) NOT NULL,
    bank_address JSONB,
    routing_number VARCHAR(20),
    -- ABA for domestic
    swift_code VARCHAR(11),
    -- BIC for international
    iban VARCHAR(34),
    
    -- Intermediary bank (for international)
    intermediary_bank_name VARCHAR(200),
    intermediary_swift_code VARCHAR(11),
    
    -- Reference
    reference_for_beneficiary VARCHAR(140),
    bank_reference VARCHAR(50),
    
    -- OFAC/Sanctions screening
    ofac_checked BOOLEAN DEFAULT FALSE,
    ofac_cleared BOOLEAN,
    ofac_checked_at TIMESTAMP WITH TIME ZONE,
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_wire_payment ON wire_transfers(payment_id);

-- Card transactions
CREATE TABLE card_transactions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    payment_id UUID UNIQUE NOT NULL REFERENCES payments(id),
    
    -- Card details (tokenized)
    card_token VARCHAR(255) NOT NULL,
    -- Stripe/provider token
    card_last_four VARCHAR(4),
    card_brand VARCHAR(20),
    card_exp_month INT,
    card_exp_year INT,
    
    -- Transaction type
    transaction_type VARCHAR(20) NOT NULL,
    -- charge, refund, authorization, capture
    
    -- Authorization
    auth_code VARCHAR(20),
    avs_code VARCHAR(10),
    cvv_check VARCHAR(10),
    
    -- 3D Secure
    three_d_secure_status VARCHAR(20),
    three_d_secure_version VARCHAR(10),
    
    -- Decline handling
    decline_code VARCHAR(50),
    decline_message TEXT,
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_card_payment ON card_transactions(payment_id);
CREATE INDEX idx_card_token ON card_transactions(card_token);

-- FX rates cache
CREATE TABLE fx_rates (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    source_currency VARCHAR(3) NOT NULL,
    target_currency VARCHAR(3) NOT NULL,
    rate DECIMAL(19, 8) NOT NULL,
    provider VARCHAR(50) NOT NULL,
    valid_from TIMESTAMP WITH TIME ZONE NOT NULL,
    valid_until TIMESTAMP WITH TIME ZONE NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    
    UNIQUE(source_currency, target_currency, valid_from)
);

CREATE INDEX idx_fx_rates_currencies ON fx_rates(source_currency, target_currency);
CREATE INDEX idx_fx_rates_valid ON fx_rates(valid_until);

-- Settlement batches
CREATE TABLE settlement_batches (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    provider_id UUID REFERENCES payment_providers(id),
    batch_date DATE NOT NULL,
    
    total_debits DECIMAL(19, 4) NOT NULL,
    total_credits DECIMAL(19, 4) NOT NULL,
    net_amount DECIMAL(19, 4) NOT NULL,
    
    payment_count INT NOT NULL,
    status VARCHAR(20) DEFAULT 'pending',
    -- pending, reconciled, discrepancy
    
    reconciled_at TIMESTAMP WITH TIME ZONE,
    reconciled_by UUID,
    discrepancy_notes TEXT,
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_settlement_date ON settlement_batches(batch_date);
```

---

## REST API Specification

### Base URL
```
https://api.yourbank.com/v1
```

### External Payments

#### POST /payments/ach
Initiate ACH transfer (US domestic).

**Headers:**
```
Authorization: Bearer <jwt_token>
X-Idempotency-Key: <unique_key>
```

**Request:**
```json
{
  "from_account_id": "acc_111111111",
  "amount": "1500.00",
  "currency": "USD",
  "direction": "outbound",
  "destination": {
    "account_holder_name": "John Smith",
    "account_number": "987654321",
    "routing_number": "021000021",
    "account_type": "checking",
    "bank_name": "Chase Bank"
  },
  "description": "Rent payment",
  "memo": "March 2024 rent"
}
```

**Response (201 Created):**
```json
{
  "data": {
    "payment_id": "pmt_abc123def456",
    "status": "pending",
    "amount": "1500.00",
    "currency": "USD",
    "fee_amount": "0.50",
    "expected_settlement": "2024-01-18T00:00:00Z",
    "destination": {
      "bank_name": "Chase Bank",
      "account_last_four": "4321"
    },
    "created_at": "2024-01-15T10:30:00Z"
  }
}
```

**ACH Timeline:**
| Day | Event |
|-----|-------|
| Day 0 | Payment initiated, funds held |
| Day 1 | Submitted to ACH network |
| Day 2-3 | Settlement (credit to recipient) |
| Day 5+ | Return window (potential returns) |

---

#### POST /payments/wire
Initiate wire transfer.

**Request:**
```json
{
  "from_account_id": "acc_111111111",
  "amount": "50000.00",
  "currency": "USD",
  "wire_type": "international",
  "beneficiary": {
    "name": "Hans Mueller GmbH",
    "address": {
      "street": "Hauptstrasse 123",
      "city": "Frankfurt",
      "country": "DE",
      "postal_code": "60311"
    }
  },
  "bank_details": {
    "bank_name": "Deutsche Bank",
    "swift_code": "DEUTDEFF",
    "iban": "DE89370400440532013000"
  },
  "intermediary_bank": {
    "bank_name": "Citibank NY",
    "swift_code": "CITIUS33"
  },
  "reference": "Invoice #INV-2024-001",
  "purpose": "Trade payment"
}
```

**Response (201 Created):**
```json
{
  "data": {
    "payment_id": "pmt_wire_789xyz",
    "status": "compliance_review",
    "amount": "50000.00",
    "currency": "USD",
    "fee_amount": "35.00",
    "fx_rate": null,
    "expected_settlement": "2024-01-17T00:00:00Z",
    "compliance_status": "pending",
    "created_at": "2024-01-15T10:30:00Z"
  },
  "meta": {
    "message": "Wire transfer requires compliance review for amounts over $10,000"
  }
}
```

---

#### POST /payments/card/charge
Process card payment.

**Request:**
```json
{
  "to_account_id": "acc_111111111",
  "amount": "99.99",
  "currency": "USD",
  "card_token": "tok_visa_4242",
  "description": "Premium subscription",
  "metadata": {
    "subscription_id": "sub_123"
  }
}
```

**Response (201 Created):**
```json
{
  "data": {
    "payment_id": "pmt_card_abc123",
    "status": "settled",
    "amount": "99.99",
    "currency": "USD",
    "fee_amount": "3.19",
    "card": {
      "brand": "visa",
      "last_four": "4242",
      "exp_month": 12,
      "exp_year": 2025
    },
    "auth_code": "ABC123",
    "settled_at": "2024-01-15T10:30:05Z"
  }
}
```

---

#### GET /payments/{payment_id}
Get payment details.

**Response (200 OK):**
```json
{
  "data": {
    "payment_id": "pmt_abc123def456",
    "transaction_id": "txn_original_123",
    "type": "ach_push",
    "direction": "outbound",
    "status": "settled",
    "status_history": [
      {"status": "pending", "at": "2024-01-15T10:30:00Z"},
      {"status": "submitted", "at": "2024-01-15T11:00:00Z"},
      {"status": "settled", "at": "2024-01-17T08:00:00Z"}
    ],
    "amount": "1500.00",
    "currency": "USD",
    "fee_amount": "0.50",
    "destination": {
      "bank_name": "Chase Bank",
      "account_last_four": "4321"
    },
    "description": "Rent payment",
    "settled_at": "2024-01-17T08:00:00Z"
  }
}
```

---

#### POST /payments/{payment_id}/refund
Refund a payment.

**Request:**
```json
{
  "amount": "99.99",
  "reason": "Customer requested refund"
}
```

**Response (201 Created):**
```json
{
  "data": {
    "refund_id": "ref_xyz789",
    "original_payment_id": "pmt_card_abc123",
    "amount": "99.99",
    "status": "pending",
    "expected_arrival": "2024-01-18T00:00:00Z"
  }
}
```

---

### FX Rates

#### GET /fx/rates
Get current exchange rates.

**Query Parameters:**
- `from`: Source currency (required)
- `to`: Target currency (required)
- `amount`: Amount to convert (optional)

**Response (200 OK):**
```json
{
  "data": {
    "from": "USD",
    "to": "EUR",
    "rate": 0.9234,
    "inverse_rate": 1.0830,
    "converted_amount": "923.40",
    "valid_until": "2024-01-15T11:00:00Z",
    "provider": "xe_rates"
  }
}
```

---

## gRPC Service Definition

```protobuf
// payment/v1/payment.proto
syntax = "proto3";

package payment.v1;

option go_package = "github.com/yourbank/banking/gen/payment/v1";

import "google/protobuf/timestamp.proto";

service PaymentService {
  // Create external payment (called by Transaction Service)
  rpc CreatePayment(CreatePaymentRequest) returns (CreatePaymentResponse);
  
  // Get payment status
  rpc GetPaymentStatus(GetPaymentStatusRequest) returns (GetPaymentStatusResponse);
  
  // Cancel pending payment
  rpc CancelPayment(CancelPaymentRequest) returns (CancelPaymentResponse);
  
  // Process refund
  rpc RefundPayment(RefundPaymentRequest) returns (RefundPaymentResponse);
  
  // Get FX quote
  rpc GetFXQuote(GetFXQuoteRequest) returns (GetFXQuoteResponse);
}

message CreatePaymentRequest {
  string idempotency_key = 1;
  string transaction_id = 2;
  string payment_type = 3; // ach, wire, card
  string direction = 4; // inbound, outbound
  string source_account_id = 5;
  string amount = 6;
  string currency = 7;
  PaymentDestination destination = 8;
  string description = 9;
  map<string, string> metadata = 10;
}

message PaymentDestination {
  string type = 1; // bank_account, card
  string account_holder_name = 2;
  string account_number = 3;
  string routing_number = 4;
  string account_type = 5;
  string swift_code = 6;
  string iban = 7;
}

message CreatePaymentResponse {
  string payment_id = 1;
  string status = 2;
  string fee_amount = 3;
  google.protobuf.Timestamp expected_settlement = 4;
}

message GetPaymentStatusRequest {
  string payment_id = 1;
}

message GetPaymentStatusResponse {
  string payment_id = 1;
  string status = 2;
  string failure_reason = 3;
  google.protobuf.Timestamp settled_at = 4;
}

message CancelPaymentRequest {
  string payment_id = 1;
  string reason = 2;
}

message CancelPaymentResponse {
  bool success = 1;
  string message = 2;
}

message RefundPaymentRequest {
  string payment_id = 1;
  string amount = 2;
  string reason = 3;
}

message RefundPaymentResponse {
  string refund_id = 1;
  string status = 2;
}

message GetFXQuoteRequest {
  string from_currency = 1;
  string to_currency = 2;
  string amount = 3;
}

message GetFXQuoteResponse {
  string rate = 1;
  string converted_amount = 2;
  google.protobuf.Timestamp valid_until = 3;
  string quote_id = 4;
}
```

---

## Kafka Events

### Events Published

| Event | Topic | Description |
|-------|-------|-------------|
| payment.initiated | banking.payment.events | Payment created |
| payment.submitted | banking.payment.events | Sent to provider |
| payment.settled | banking.payment.events | Funds settled |
| payment.failed | banking.payment.events | Payment failed |
| payment.returned | banking.payment.events | ACH return received |
| payment.refunded | banking.payment.events | Refund processed |

### Event Schema

```json
{
  "event_id": "evt_123456",
  "event_type": "payment.settled",
  "timestamp": "2024-01-17T08:00:00Z",
  "payload": {
    "payment_id": "pmt_abc123def456",
    "transaction_id": "txn_original_123",
    "type": "ach_push",
    "amount": "1500.00",
    "currency": "USD",
    "settled_at": "2024-01-17T08:00:00Z"
  }
}
```

### Events Consumed

| Event | Topic | Action |
|-------|-------|--------|
| transaction.external_initiated | banking.transaction.events | Create payment |

---

## External Provider Integration

### Provider Abstraction

```kotlin
// domain/PaymentProvider.kt
interface PaymentProvider {
    val name: String
    val supportedTypes: List<PaymentType>
    
    suspend fun createPayment(request: ProviderPaymentRequest): ProviderPaymentResponse
    suspend fun getStatus(providerReference: String): ProviderStatusResponse
    suspend fun cancelPayment(providerReference: String): Boolean
    suspend fun refund(providerReference: String, amount: BigDecimal): ProviderRefundResponse
    
    fun healthCheck(): HealthStatus
}
```

### Plaid ACH Provider

```kotlin
// provider/PlaidAchProvider.kt
@Service
class PlaidAchProvider(
    private val plaidClient: PlaidClient,
    private val config: PlaidConfig
) : PaymentProvider {
    
    override val name = "plaid_ach"
    override val supportedTypes = listOf(PaymentType.ACH_PUSH, PaymentType.ACH_PULL)
    
    override suspend fun createPayment(request: ProviderPaymentRequest): ProviderPaymentResponse {
        val plaidRequest = TransferCreateRequest()
            .accessToken(request.accessToken)
            .accountId(request.sourceAccountId)
            .type(mapType(request.type))
            .network(TransferNetwork.ACH)
            .amount(request.amount.toString())
            .description(request.description)
            .user(TransferUserInRequest().legalName(request.beneficiaryName))
            .achClass(ACHClass.WEB)
            .idempotencyKey(request.idempotencyKey)
        
        val response = plaidClient.transferCreate(plaidRequest).execute()
        
        if (!response.isSuccessful) {
            throw PaymentProviderException(
                provider = name,
                errorCode = response.errorBody()?.string() ?: "UNKNOWN",
                message = "Failed to create ACH transfer"
            )
        }
        
        val transfer = response.body()!!.transfer
        
        return ProviderPaymentResponse(
            providerReference = transfer.id,
            status = mapStatus(transfer.status),
            fee = BigDecimal.ZERO
        )
    }
}
```

### Stripe Card Provider

```kotlin
// provider/StripeCardProvider.kt
@Service
class StripeCardProvider(
    private val stripeClient: Stripe,
    private val config: StripeConfig
) : PaymentProvider {
    
    override val name = "stripe_cards"
    override val supportedTypes = listOf(PaymentType.CARD_CHARGE, PaymentType.CARD_REFUND)
    
    override suspend fun createPayment(request: ProviderPaymentRequest): ProviderPaymentResponse {
        val chargeParams = PaymentIntentCreateParams.builder()
            .setAmount((request.amount * BigDecimal(100)).toLong())
            .setCurrency(request.currency.lowercase())
            .setPaymentMethod(request.cardToken)
            .setConfirm(true)
            .setDescription(request.description)
            .putMetadata("idempotency_key", request.idempotencyKey)
            .build()
        
        val paymentIntent = withContext(Dispatchers.IO) {
            PaymentIntent.create(chargeParams, RequestOptions.builder()
                .setIdempotencyKey(request.idempotencyKey)
                .build())
        }
        
        return ProviderPaymentResponse(
            providerReference = paymentIntent.id,
            status = mapStatus(paymentIntent.status),
            fee = calculateStripeFee(request.amount),
            authCode = paymentIntent.charges.data.firstOrNull()?.authorizationCode
        )
    }
}
```

---

## Payment Routing Logic

```kotlin
// service/PaymentRouter.kt
@Service
class PaymentRouter(
    private val providerRepository: PaymentProviderRepository,
    private val providers: List<PaymentProvider>
) {
    
    fun selectProvider(request: PaymentRequest): PaymentProvider {
        val eligibleProviders = providerRepository.findActiveByType(request.type)
            .filter { config ->
                config.supportedCurrencies.contains(request.currency) &&
                config.minAmount <= request.amount &&
                config.maxAmount >= request.amount &&
                config.failureCount < 5 // Circuit breaker threshold
            }
            .sortedBy { it.priority }
        
        if (eligibleProviders.isEmpty()) {
            throw NoAvailableProviderException(request.type, request.currency)
        }
        
        val selectedConfig = eligibleProviders.first()
        
        return providers.find { it.name == selectedConfig.name }
            ?: throw ProviderNotFoundException(selectedConfig.name)
    }
}
```

---

## ACH Return Handling

ACH returns can occur up to 60 days after settlement. Here's how we handle them:

```kotlin
// service/AchReturnHandler.kt
@Service
class AchReturnHandler(
    private val paymentRepository: PaymentRepository,
    private val ledgerService: LedgerServiceClient,
    private val eventPublisher: EventPublisher
) {
    
    private val logger = LoggerFactory.getLogger(AchReturnHandler::class.java)
    
    @Transactional
    suspend fun handleReturn(returnEvent: AchReturnEvent) {
        val payment = paymentRepository.findByProviderReference(returnEvent.traceNumber)
            ?: throw PaymentNotFoundException(returnEvent.traceNumber)
        
        if (payment.status == PaymentStatus.RETURNED) {
            logger.warn("Duplicate return event for payment: ${payment.id}")
            return
        }
        
        // Update payment status
        payment.status = PaymentStatus.RETURNED
        payment.failureReason = mapReturnCode(returnEvent.returnCode)
        paymentRepository.save(payment)
        
        // Reverse the ledger entry
        ledgerService.reverseEntry(
            originalEntryId = payment.journalEntryId,
            reason = "ACH Return: ${returnEvent.returnCode}"
        )
        
        // Publish event for notification
        eventPublisher.publish(PaymentReturnedEvent(
            paymentId = payment.id,
            amount = payment.amount,
            returnCode = returnEvent.returnCode,
            returnReason = mapReturnCode(returnEvent.returnCode)
        ))
    }
    
    private fun mapReturnCode(code: String): String {
        return when (code) {
            "R01" -> "Insufficient Funds"
            "R02" -> "Account Closed"
            "R03" -> "No Account/Unable to Locate Account"
            "R04" -> "Invalid Account Number"
            "R05" -> "Unauthorized Debit to Consumer Account"
            "R06" -> "Returned per ODFIs Request"
            "R07" -> "Authorization Revoked by Customer"
            "R08" -> "Payment Stopped"
            "R09" -> "Uncollected Funds"
            "R10" -> "Customer Advises Not Authorized"
            else -> "Unknown Return Code: $code"
        }
    }
}
```

---

## Compliance Integration

```kotlin
// service/ComplianceService.kt
@Service
class ComplianceService(
    private val ofacClient: OfacClient,
    private val amlClient: AmlClient,
    private val sanctionsClient: SanctionsClient
) {
    
    private val logger = LoggerFactory.getLogger(ComplianceService::class.java)
    
    suspend fun screenPayment(payment: Payment): ComplianceResult {
        // Amount thresholds
        if (payment.amount >= BigDecimal("10000")) {
            // CTR reporting required for $10,000+
            return ComplianceResult(
                status = ComplianceStatus.MANUAL_REVIEW,
                reason = "CTR threshold exceeded",
                requiresCtr = true
            )
        }
        
        // OFAC screening for international wires
        if (payment.type == PaymentType.WIRE_INTERNATIONAL) {
            val ofacResult = ofacClient.screen(
                name = payment.beneficiaryName,
                country = payment.beneficiaryCountry
            )
            
            if (ofacResult.matchScore > 0.85) {
                logger.warn("High OFAC match score for payment ${payment.id}: ${ofacResult.matchScore}")
                return ComplianceResult(
                    status = ComplianceStatus.BLOCKED,
                    reason = "Potential OFAC match",
                    ofacMatchScore = ofacResult.matchScore
                )
            }
            
            if (ofacResult.matchScore > 0.5) {
                return ComplianceResult(
                    status = ComplianceStatus.MANUAL_REVIEW,
                    reason = "OFAC match requires review",
                    ofacMatchScore = ofacResult.matchScore
                )
            }
        }
        
        // Sanctions screening
        val sanctionsResult = sanctionsClient.screen(payment.beneficiaryCountry)
        if (sanctionsResult.isSanctioned) {
            return ComplianceResult(
                status = ComplianceStatus.BLOCKED,
                reason = "Sanctioned country: ${payment.beneficiaryCountry}"
            )
        }
        
        return ComplianceResult(status = ComplianceStatus.APPROVED)
    }
}
```

---

## Folder Structure

```
payment-service/
├── src/
│   ├── main/
│   │   ├── kotlin/
│   │   │   └── com/yourbank/payment/
│   │   │       ├── PaymentServiceApplication.kt
│   │   │       ├── config/
│   │   │       │   ├── AppConfig.kt
│   │   │       │   ├── ProviderConfig.kt
│   │   │       │   ├── KafkaConfig.kt
│   │   │       │   └── SecurityConfig.kt
│   │   │       ├── domain/
│   │   │       │   ├── entity/
│   │   │       │   │   ├── Payment.kt
│   │   │       │   │   ├── AchTransfer.kt
│   │   │       │   │   ├── WireTransfer.kt
│   │   │       │   │   ├── CardTransaction.kt
│   │   │       │   │   └── PaymentProvider.kt
│   │   │       │   ├── enum/
│   │   │       │   │   ├── PaymentStatus.kt
│   │   │       │   │   └── PaymentType.kt
│   │   │       │   └── event/
│   │   │       │       ├── PaymentEvent.kt
│   │   │       │       └── PaymentSettledEvent.kt
│   │   │       ├── repository/
│   │   │       │   ├── PaymentRepository.kt
│   │   │       │   └── ProviderRepository.kt
│   │   │       ├── service/
│   │   │       │   ├── PaymentService.kt
│   │   │       │   ├── PaymentRouter.kt
│   │   │       │   ├── AchService.kt
│   │   │       │   ├── WireService.kt
│   │   │       │   ├── CardService.kt
│   │   │       │   ├── ComplianceService.kt
│   │   │       │   ├── FxService.kt
│   │   │       │   └── ReconciliationService.kt
│   │   │       ├── provider/
│   │   │       │   ├── PaymentProvider.kt
│   │   │       │   ├── PlaidAchProvider.kt
│   │   │       │   ├── StripeCardProvider.kt
│   │   │       │   └── SwiftProvider.kt
│   │   │       ├── controller/
│   │   │       │   ├── PaymentController.kt
│   │   │       │   └── WebhookController.kt
│   │   │       ├── grpc/
│   │   │       │   └── PaymentGrpcService.kt
│   │   │       ├── kafka/
│   │   │       │   ├── PaymentEventProducer.kt
│   │   │       │   └── TransactionEventConsumer.kt
│   │   │       ├── dto/
│   │   │       │   ├── request/
│   │   │       │   └── response/
│   │   │       └── exception/
│   │   │           ├── PaymentException.kt
│   │   │           └── GlobalExceptionHandler.kt
│   │   ├── proto/
│   │   │   └── payment/v1/payment.proto
│   │   └── resources/
│   │       ├── application.yml
│   │       └── db/migration/
│   └── test/
├── build.gradle.kts
├── Dockerfile
└── README.md
```

---

## Error Handling

| Error Code | HTTP Status | Description |
|------------|-------------|-------------|
| PAYMENT_FAILED | 400 | Payment could not be processed |
| INSUFFICIENT_FUNDS | 400 | Source account has insufficient balance |
| INVALID_DESTINATION | 400 | Destination bank details invalid |
| PROVIDER_ERROR | 502 | Payment provider returned error |
| COMPLIANCE_BLOCKED | 403 | Payment blocked for compliance |
| CURRENCY_NOT_SUPPORTED | 400 | Currency not supported |
| AMOUNT_LIMIT_EXCEEDED | 400 | Amount exceeds limits |
| DUPLICATE_PAYMENT | 409 | Idempotency key already used |

---

## Monitoring Metrics

| Metric | Type | Description |
|--------|------|-------------|
| `payment_requests_total` | Counter | Total payment requests by type |
| `payment_success_total` | Counter | Successful payments |
| `payment_failed_total` | Counter | Failed payments by error code |
| `payment_processing_seconds` | Histogram | Payment processing duration |
| `payment_amount_total` | Counter | Total amount processed |
| `provider_latency_seconds` | Histogram | Provider API latency |
| `provider_errors_total` | Counter | Provider errors by provider |
| `fx_rate_requests_total` | Counter | FX rate requests |

---

## Edge Cases & Considerations

### 1. ACH Returns
- Returns can happen up to 60 days after settlement
- Must handle late returns gracefully
- May need to initiate collection if user has negative balance

### 2. Wire Cutoff Times
- Domestic wires: Usually 5 PM ET cutoff
- International wires: Varies by country
- Next business day processing after cutoff

### 3. FX Rate Volatility
- Lock rates at time of quote
- Provide quote expiration (typically 30 seconds)
- Handle rate expiration gracefully

### 4. Provider Failover
- Monitor provider health
- Automatic failover to backup provider
- Circuit breaker pattern for failing providers

### 5. Compliance Holds
- Some payments require manual review
- Large amounts trigger CTR filing
- International payments need sanctions screening

