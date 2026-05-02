# Payment Service

## Overview

The Payment Service handles all external payment processing - ACH transfers, wire transfers, card payments, and integrations with payment rails like SWIFT, SEPA, and card networks. It acts as the bridge between your internal banking system and the outside financial world.

> **Tech Choice: Spring Boot (Java)**
> 
> Payment Service is built with Spring Boot because:
> - Complex external integrations benefit from rich HTTP client libraries (WebClient)
> - Retry mechanisms and resilience patterns via Resilience4j
> - Strong transaction management for payment workflows
> - Integration with payment SDKs (Stripe, Plaid, etc.)
> - Complex business rules and compliance requirements
> - Consistent with the rest of the platform (single-language strategy)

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
| **Language** | Java 21+ |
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

    -- Ledger reference — set after the journal entry is created
    journal_entry_id UUID,

    -- Optimistic locking — required by CLAUDE.md for all financial records
    version BIGINT NOT NULL DEFAULT 0,

    -- Soft delete — financial records are never hard deleted (CLAUDE.md compliance)
    deleted_at TIMESTAMP WITH TIME ZONE,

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

```java
// provider/PaymentProvider.java
package com.yourbank.payment.provider;

import java.math.BigDecimal;
import java.util.List;

public interface PaymentProvider {

    String getName();
    List<PaymentType> getSupportedTypes();

    ProviderPaymentResponse createPayment(ProviderPaymentRequest request);
    ProviderStatusResponse getStatus(String providerReference);
    boolean cancelPayment(String providerReference);
    ProviderRefundResponse refund(String providerReference, BigDecimal amount);
    HealthStatus healthCheck();
}
```

### Plaid ACH Provider

```java
// provider/PlaidAchProvider.java
package com.yourbank.payment.provider;

import com.plaid.client.PlaidClient;
import com.plaid.client.request.TransferCreateRequest;
import com.plaid.client.model.*;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.math.BigDecimal;
import java.util.List;

@Slf4j
@Service
@RequiredArgsConstructor
public class PlaidAchProvider implements PaymentProvider {

    private final PlaidClient plaidClient;
    private final PlaidConfig config;

    @Override
    public String getName() { return "plaid_ach"; }

    @Override
    public List<PaymentType> getSupportedTypes() {
        return List.of(PaymentType.ACH_PUSH, PaymentType.ACH_PULL);
    }

    @Override
    public ProviderPaymentResponse createPayment(ProviderPaymentRequest request) {
        TransferCreateRequest plaidRequest = new TransferCreateRequest()
            .accessToken(request.getAccessToken())
            .accountId(request.getSourceAccountId())
            .type(mapType(request.getType()))
            .network(TransferNetwork.ACH)
            .amount(request.getAmount().toPlainString())
            .description(request.getDescription())
            .user(new TransferUserInRequest().legalName(request.getBeneficiaryName()))
            .achClass(ACHClass.WEB)
            .idempotencyKey(request.getIdempotencyKey());

        try {
            var response = plaidClient.transferCreate(plaidRequest).execute();
            if (!response.isSuccessful()) {
                throw new PaymentProviderException(getName(),
                    response.errorBody() != null ? response.errorBody().string() : "UNKNOWN",
                    "Failed to create ACH transfer");
            }
            Transfer transfer = response.body().getTransfer();
            return ProviderPaymentResponse.builder()
                .providerReference(transfer.getId())
                .status(mapStatus(transfer.getStatus()))
                .fee(BigDecimal.ZERO)
                .build();
        } catch (Exception e) {
            throw new PaymentProviderException(getName(), "IO_ERROR", e.getMessage());
        }
    }
}
```

### Stripe Card Provider

```java
// provider/StripeCardProvider.java
package com.yourbank.payment.provider;

import com.stripe.model.PaymentIntent;
import com.stripe.net.RequestOptions;
import com.stripe.param.PaymentIntentCreateParams;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.List;

@Slf4j
@Service
@RequiredArgsConstructor
public class StripeCardProvider implements PaymentProvider {

    private final StripeConfig config;

    @Override
    public String getName() { return "stripe_cards"; }

    @Override
    public List<PaymentType> getSupportedTypes() {
        return List.of(PaymentType.CARD_CHARGE, PaymentType.CARD_REFUND);
    }

    @Override
    public ProviderPaymentResponse createPayment(ProviderPaymentRequest request) {
        try {
            long amountInCents = request.getAmount()
                .multiply(new BigDecimal("100"))
                .setScale(0, RoundingMode.HALF_EVEN)
                .longValue();

            PaymentIntentCreateParams params = PaymentIntentCreateParams.builder()
                .setAmount(amountInCents)
                .setCurrency(request.getCurrency().toLowerCase())
                .setPaymentMethod(request.getCardToken())
                .setConfirm(true)
                .setDescription(request.getDescription())
                .putMetadata("idempotency_key", request.getIdempotencyKey())
                .build();

            RequestOptions options = RequestOptions.builder()
                .setIdempotencyKey(request.getIdempotencyKey())
                .build();

            PaymentIntent intent = PaymentIntent.create(params, options);

            String authCode = intent.getCharges().getData().isEmpty()
                ? null
                : intent.getCharges().getData().get(0).getAuthorizationCode();

            return ProviderPaymentResponse.builder()
                .providerReference(intent.getId())
                .status(mapStatus(intent.getStatus()))
                .fee(calculateStripeFee(request.getAmount()))
                .authCode(authCode)
                .build();
        } catch (Exception e) {
            throw new PaymentProviderException(getName(), "STRIPE_ERROR", e.getMessage());
        }
    }

    private BigDecimal calculateStripeFee(BigDecimal amount) {
        // 2.9% + $0.30 standard Stripe fee
        return amount.multiply(new BigDecimal("0.029"))
            .add(new BigDecimal("0.30"))
            .setScale(2, RoundingMode.HALF_EVEN);
    }
}
```

---

## Payment Routing Logic

```java
// service/PaymentRouter.java
package com.yourbank.payment.service;

import com.yourbank.payment.provider.PaymentProvider;
import com.yourbank.payment.repository.PaymentProviderRepository;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;

import java.util.List;

@Service
@RequiredArgsConstructor
public class PaymentRouter {

    private final PaymentProviderRepository providerRepository;
    private final List<PaymentProvider> providers;

    public PaymentProvider selectProvider(PaymentRequest request) {
        var eligibleConfig = providerRepository.findActiveByType(request.getType()).stream()
            .filter(config ->
                config.getSupportedCurrencies().contains(request.getCurrency()) &&
                config.getMinAmount().compareTo(request.getAmount()) <= 0 &&
                config.getMaxAmount().compareTo(request.getAmount()) >= 0 &&
                config.getFailureCount() < 5)
            .min(Comparator.comparingInt(PaymentProviderConfig::getPriority))
            .orElseThrow(() -> new NoAvailableProviderException(
                request.getType(), request.getCurrency()));

        return providers.stream()
            .filter(p -> p.getName().equals(eligibleConfig.getName()))
            .findFirst()
            .orElseThrow(() -> new ProviderNotFoundException(eligibleConfig.getName()));
    }
}
```

---

## ACH Return Handling

ACH returns can occur up to 60 days after settlement. Here's how we handle them:

```java
// service/AchReturnHandler.java
package com.yourbank.payment.service;

import com.yourbank.payment.domain.entity.Payment;
import com.yourbank.payment.domain.enums.PaymentStatus;
import com.yourbank.payment.kafka.PaymentEventProducer;
import com.yourbank.payment.repository.PaymentRepository;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.Map;

@Slf4j
@Service
@RequiredArgsConstructor
public class AchReturnHandler {

    private static final Map<String, String> RETURN_CODES = Map.of(
        "R01", "Insufficient Funds",
        "R02", "Account Closed",
        "R03", "No Account/Unable to Locate Account",
        "R04", "Invalid Account Number",
        "R05", "Unauthorized Debit to Consumer Account",
        "R07", "Authorization Revoked by Customer",
        "R08", "Payment Stopped",
        "R09", "Uncollected Funds",
        "R10", "Customer Advises Not Authorized"
    );

    private final PaymentRepository paymentRepository;
    private final LedgerServiceClient ledgerService;
    private final PaymentEventProducer eventProducer;

    @Transactional
    public void handleReturn(AchReturnEvent returnEvent) {
        Payment payment = paymentRepository
            .findByProviderReference(returnEvent.getTraceNumber())
            .orElseThrow(() -> new PaymentNotFoundException(returnEvent.getTraceNumber()));

        if (payment.getStatus() == PaymentStatus.RETURNED) {
            log.warn("Duplicate ACH return for payment: {}", payment.getId());
            return;
        }

        payment.setStatus(PaymentStatus.RETURNED);
        payment.setFailureReason(mapReturnCode(returnEvent.getReturnCode()));
        paymentRepository.save(payment);

        ledgerService.reverseEntry(
            payment.getJournalEntryId(),
            "ACH Return: " + returnEvent.getReturnCode()
        );

        eventProducer.publishPaymentReturned(payment, returnEvent.getReturnCode());
        log.info("ACH return processed for payment: {} code: {}",
            payment.getId(), returnEvent.getReturnCode());
    }

    private String mapReturnCode(String code) {
        return RETURN_CODES.getOrDefault(code, "Unknown Return Code: " + code);
    }
}
```

---

## Compliance Integration

```java
// service/ComplianceService.java
package com.yourbank.payment.service;

import com.yourbank.payment.domain.entity.Payment;
import com.yourbank.payment.domain.enums.*;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.math.BigDecimal;

@Slf4j
@Service
@RequiredArgsConstructor
public class ComplianceService {

    private static final BigDecimal CTR_THRESHOLD = new BigDecimal("10000");
    private static final double OFAC_BLOCK_THRESHOLD = 0.85;
    private static final double OFAC_REVIEW_THRESHOLD = 0.50;

    private final OfacClient ofacClient;
    private final SanctionsClient sanctionsClient;

    public ComplianceResult screenPayment(Payment payment) {
        // CTR filing required for cash transactions >= $10,000 (BSA requirement)
        if (payment.getAmount().compareTo(CTR_THRESHOLD) >= 0) {
            return ComplianceResult.builder()
                .status(ComplianceStatus.MANUAL_REVIEW)
                .reason("CTR threshold exceeded")
                .requiresCtr(true)
                .build();
        }

        // OFAC sanctions screening for international wires
        if (payment.getType() == PaymentType.WIRE_INTERNATIONAL) {
            OfacResult ofacResult = ofacClient.screen(
                payment.getBeneficiaryName(),
                payment.getBeneficiaryCountry()
            );

            if (ofacResult.getMatchScore() > OFAC_BLOCK_THRESHOLD) {
                log.warn("High OFAC match score for payment {}: {}",
                    payment.getId(), ofacResult.getMatchScore());
                return ComplianceResult.builder()
                    .status(ComplianceStatus.BLOCKED)
                    .reason("Potential OFAC match")
                    .ofacMatchScore(ofacResult.getMatchScore())
                    .build();
            }

            if (ofacResult.getMatchScore() > OFAC_REVIEW_THRESHOLD) {
                return ComplianceResult.builder()
                    .status(ComplianceStatus.MANUAL_REVIEW)
                    .reason("OFAC match requires review")
                    .ofacMatchScore(ofacResult.getMatchScore())
                    .build();
            }

            // Country-level sanctions check
            if (sanctionsClient.isCountrySanctioned(payment.getBeneficiaryCountry())) {
                return ComplianceResult.builder()
                    .status(ComplianceStatus.BLOCKED)
                    .reason("Sanctioned country: " + payment.getBeneficiaryCountry())
                    .build();
            }
        }

        return ComplianceResult.builder()
            .status(ComplianceStatus.APPROVED)
            .build();
    }
}
```

---

## Folder Structure

```
payment-service/
├── src/
│   ├── main/
│   │   ├── java/
│   │   │   └── com/yourbank/payment/
│   │   │       ├── PaymentServiceApplication.java
│   │   │       ├── config/
│   │   │       │   ├── AppConfig.java
│   │   │       │   ├── ProviderConfig.java
│   │   │       │   ├── KafkaConfig.java
│   │   │       │   └── SecurityConfig.java
│   │   │       ├── domain/
│   │   │       │   ├── entity/
│   │   │       │   │   ├── Payment.java
│   │   │       │   │   ├── AchTransfer.java
│   │   │       │   │   ├── WireTransfer.java
│   │   │       │   │   ├── CardTransaction.java
│   │   │       │   │   └── PaymentProviderConfig.java
│   │   │       │   └── enums/
│   │   │       │       ├── PaymentStatus.java
│   │   │       │       └── PaymentType.java
│   │   │       ├── repository/
│   │   │       │   ├── PaymentRepository.java
│   │   │       │   └── PaymentProviderRepository.java
│   │   │       ├── service/
│   │   │       │   ├── PaymentService.java
│   │   │       │   ├── PaymentRouter.java
│   │   │       │   ├── AchService.java
│   │   │       │   ├── WireService.java
│   │   │       │   ├── CardService.java
│   │   │       │   ├── ComplianceService.java
│   │   │       │   ├── FxService.java
│   │   │       │   └── AchReturnHandler.java
│   │   │       ├── provider/
│   │   │       │   ├── PaymentProvider.java
│   │   │       │   ├── PlaidAchProvider.java
│   │   │       │   ├── StripeCardProvider.java
│   │   │       │   └── SwiftProvider.java
│   │   │       ├── controller/
│   │   │       │   ├── PaymentController.java
│   │   │       │   └── WebhookController.java
│   │   │       ├── grpc/
│   │   │       │   └── PaymentGrpcService.java
│   │   │       ├── kafka/
│   │   │       │   ├── PaymentEventProducer.java
│   │   │       │   └── TransactionEventConsumer.java
│   │   │       ├── dto/
│   │   │       │   ├── request/
│   │   │       │   └── response/
│   │   │       └── exception/
│   │   │           ├── PaymentException.java
│   │   │           └── GlobalExceptionHandler.java
│   │   ├── proto/
│   │   │   └── payment/v1/payment.proto
│   │   └── resources/
│   │       ├── application.yml
│   │       └── db/migration/
│   └── test/
├── pom.xml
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

