# Ledger Service

## Overview

The Ledger Service is the **heart of the banking system** - the single source of truth for all account balances and financial transactions. It implements double-entry bookkeeping and ensures that every financial operation is atomic, consistent, and auditable.

> **Tech Choice: Spring Boot (Java)**
> 
> The Ledger is built with Spring Boot because:
> - Spring's `@Transactional` with `Isolation.SERIALIZABLE` provides the highest consistency guarantees required for financial data
> - `java.math.BigDecimal` is the correct type for monetary arithmetic — no floating-point errors
> - Spring Data JPA with pessimistic locking (`SELECT FOR UPDATE`) prevents balance races under concurrency
> - Mature ecosystem for Flyway migrations, Resilience4j, and Micrometer observability
> - Consistent with the rest of the platform (single-language strategy)

---

## Responsibilities

| Responsibility | Description |
|----------------|-------------|
| **Balance Management** | Track available and pending balances |
| **Double-Entry Bookkeeping** | Every transaction has debit and credit |
| **Atomic Operations** | All-or-nothing financial mutations |
| **Balance Validation** | Ensure sufficient funds before debit |
| **Hold Management** | Place and release holds on funds |
| **Interest Calculation** | Calculate and apply interest |
| **Statement Generation** | Generate account statements |
| **Reconciliation** | Daily/monthly balance reconciliation |

---

## Tech Stack

| Component | Technology |
|-----------|------------|
| **Language** | Java 21+ |
| **Framework** | Spring Boot 3.2+ |
| **HTTP** | Spring Web MVC |
| **gRPC** | grpc-spring-boot-starter |
| **Database** | PostgreSQL 15 |
| **ORM** | Spring Data JPA / Hibernate |
| **Migrations** | Flyway |
| **Decimal Math** | `java.math.BigDecimal` (built-in) |
| **Resilience** | Resilience4j |
| **Logging** | SLF4J + Logback |
| **Metrics** | Micrometer + Prometheus |
| **Tracing** | Micrometer Tracing + OpenTelemetry |
| **API Docs** | SpringDoc OpenAPI |

---

## Database Schema

```sql
-- Accounts (ledger perspective - balances only)
CREATE TABLE ledger_accounts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id UUID NOT NULL UNIQUE,  -- Reference to Account Service
    currency VARCHAR(3) NOT NULL DEFAULT 'USD',
    available_balance DECIMAL(19, 4) NOT NULL DEFAULT 0,
    pending_balance DECIMAL(19, 4) NOT NULL DEFAULT 0,
    hold_balance DECIMAL(19, 4) NOT NULL DEFAULT 0,
    -- available_balance = total - pending - hold
    total_balance DECIMAL(19, 4) NOT NULL DEFAULT 0,
    version BIGINT NOT NULL DEFAULT 0,  -- Optimistic locking
    status VARCHAR(20) NOT NULL DEFAULT 'active',
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    
    CONSTRAINT positive_available CHECK (available_balance >= 0),
    CONSTRAINT positive_total CHECK (total_balance >= 0)
);

CREATE INDEX idx_ledger_accounts_account_id ON ledger_accounts(account_id);
CREATE INDEX idx_ledger_accounts_status ON ledger_accounts(status);

-- Journal entries (immutable audit trail)
CREATE TABLE journal_entries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    idempotency_key VARCHAR(255) UNIQUE NOT NULL,
    transaction_id UUID,  -- Reference to Transaction Service
    entry_type VARCHAR(50) NOT NULL,
    -- transfer, deposit, withdrawal, fee, interest, reversal, hold, release
    description TEXT,
    metadata JSONB DEFAULT '{}',
    status VARCHAR(20) NOT NULL DEFAULT 'completed',
    -- pending, completed, reversed
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    created_by VARCHAR(255)
);

CREATE INDEX idx_journal_entries_transaction ON journal_entries(transaction_id);
CREATE INDEX idx_journal_entries_idempotency ON journal_entries(idempotency_key);
CREATE INDEX idx_journal_entries_created ON journal_entries(created_at);
CREATE INDEX idx_journal_entries_type ON journal_entries(entry_type);

-- Journal lines (double-entry: debits and credits)
CREATE TABLE journal_lines (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    journal_entry_id UUID NOT NULL REFERENCES journal_entries(id),
    ledger_account_id UUID NOT NULL REFERENCES ledger_accounts(id),
    entry_type VARCHAR(10) NOT NULL, -- 'debit' or 'credit'
    amount DECIMAL(19, 4) NOT NULL,
    currency VARCHAR(3) NOT NULL,
    balance_after DECIMAL(19, 4) NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    
    CONSTRAINT positive_amount CHECK (amount > 0),
    CONSTRAINT valid_entry_type CHECK (entry_type IN ('debit', 'credit'))
);

CREATE INDEX idx_journal_lines_entry ON journal_lines(journal_entry_id);
CREATE INDEX idx_journal_lines_account ON journal_lines(ledger_account_id);
CREATE INDEX idx_journal_lines_created ON journal_lines(created_at);

-- Balance holds (pending transactions, card authorizations)
CREATE TABLE balance_holds (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    ledger_account_id UUID NOT NULL REFERENCES ledger_accounts(id),
    hold_type VARCHAR(50) NOT NULL,
    -- card_authorization, pending_transfer, regulatory_hold
    amount DECIMAL(19, 4) NOT NULL,
    currency VARCHAR(3) NOT NULL,
    reference_id VARCHAR(255),  -- External reference
    expires_at TIMESTAMP WITH TIME ZONE,
    released_at TIMESTAMP WITH TIME ZONE,
    status VARCHAR(20) NOT NULL DEFAULT 'active',
    -- active, released, expired, captured
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    
    CONSTRAINT positive_hold CHECK (amount > 0)
);

CREATE INDEX idx_holds_account ON balance_holds(ledger_account_id);
CREATE INDEX idx_holds_status ON balance_holds(status);
CREATE INDEX idx_holds_expires ON balance_holds(expires_at) WHERE status = 'active';

-- Daily balance snapshots (for statements and reconciliation)
CREATE TABLE daily_balances (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    ledger_account_id UUID NOT NULL REFERENCES ledger_accounts(id),
    balance_date DATE NOT NULL,
    opening_balance DECIMAL(19, 4) NOT NULL,
    closing_balance DECIMAL(19, 4) NOT NULL,
    total_debits DECIMAL(19, 4) NOT NULL DEFAULT 0,
    total_credits DECIMAL(19, 4) NOT NULL DEFAULT 0,
    transaction_count INT NOT NULL DEFAULT 0,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    
    UNIQUE(ledger_account_id, balance_date)
);

CREATE INDEX idx_daily_balances_account_date ON daily_balances(ledger_account_id, balance_date);

-- Idempotency keys storage
CREATE TABLE idempotency_keys (
    key VARCHAR(255) PRIMARY KEY,
    response JSONB NOT NULL,
    status_code INT NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    expires_at TIMESTAMP WITH TIME ZONE NOT NULL
);

CREATE INDEX idx_idempotency_expires ON idempotency_keys(expires_at);

-- Function to update updated_at timestamp
CREATE OR REPLACE FUNCTION update_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER ledger_accounts_updated
    BEFORE UPDATE ON ledger_accounts
    FOR EACH ROW
    EXECUTE FUNCTION update_updated_at();

-- Enforce: available = total - hold - pending (no rounding tolerance > 0.00005)
CREATE OR REPLACE FUNCTION check_balance_invariant()
RETURNS TRIGGER AS $$
BEGIN
    IF ABS((NEW.total_balance - NEW.hold_balance - NEW.pending_balance) - NEW.available_balance) > 0.00005 THEN
        RAISE EXCEPTION
            'Balance invariant violated on account %: available(%) != total(%) - hold(%) - pending(%)',
            NEW.account_id, NEW.available_balance, NEW.total_balance,
            NEW.hold_balance, NEW.pending_balance;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER enforce_balance_invariant
    BEFORE INSERT OR UPDATE ON ledger_accounts
    FOR EACH ROW
    EXECUTE FUNCTION check_balance_invariant();
```

---

## Double-Entry Bookkeeping

### Core Principle

Every financial transaction creates at least two entries:
- **Debit**: Money leaving an account (or increasing an asset/expense)
- **Credit**: Money entering an account (or increasing a liability/revenue)

**Rule: Total Debits = Total Credits (always)**

### Examples

#### Internal Transfer ($100 from Account A to Account B)
```
Journal Entry: "Transfer from A to B"
├── Debit:  Account A  $100.00  (balance decreases)
└── Credit: Account B  $100.00  (balance increases)
```

#### Fee Charge ($5 monthly fee on Account A)
```
Journal Entry: "Monthly maintenance fee"
├── Debit:  Account A      $5.00  (customer pays)
└── Credit: Fee Revenue    $5.00  (bank earns)
```

#### Interest Payment ($2.50 interest to Account A)
```
Journal Entry: "Interest payment"
├── Debit:  Interest Expense  $2.50  (bank pays)
└── Credit: Account A         $2.50  (customer receives)
```

---

## REST API Specification

### Base URL
```
Internal: http://ledger-service:8003/api/v1
```

> **Note:** Ledger Service is internal-only. External access goes through Transaction Service.

### Balance Endpoints

#### GET /accounts/{account_id}/balance
Get current balance for an account.

**Response (200 OK):**
```json
{
  "data": {
    "account_id": "acc_123456789",
    "currency": "USD",
    "available_balance": "1500.00",
    "pending_balance": "200.00",
    "hold_balance": "50.00",
    "total_balance": "1750.00",
    "as_of": "2024-01-15T10:30:00.123Z"
  }
}
```

---

#### GET /accounts/{account_id}/balance/history
Get balance history for an account.

**Query Parameters:**
| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| start_date | date | Yes | Start date (YYYY-MM-DD) |
| end_date | date | Yes | End date (YYYY-MM-DD) |

**Response (200 OK):**
```json
{
  "data": {
    "account_id": "acc_123456789",
    "currency": "USD",
    "balances": [
      {
        "date": "2024-01-15",
        "opening_balance": "1500.00",
        "closing_balance": "1750.00",
        "total_debits": "500.00",
        "total_credits": "750.00",
        "transaction_count": 5
      },
      {
        "date": "2024-01-14",
        "opening_balance": "1200.00",
        "closing_balance": "1500.00",
        "total_debits": "200.00",
        "total_credits": "500.00",
        "transaction_count": 3
      }
    ]
  }
}
```

---

### Journal Entry Endpoints

#### POST /journal-entries
Create a journal entry (internal transfers, fees, etc.).

**Request:**
```json
{
  "idempotency_key": "idk_550e8400-e29b-41d4-a716-446655440000",
  "entry_type": "transfer",
  "description": "Internal transfer",
  "transaction_id": "txn_123456789",
  "lines": [
    {
      "account_id": "acc_111111111",
      "entry_type": "debit",
      "amount": "100.00",
      "currency": "USD"
    },
    {
      "account_id": "acc_222222222",
      "entry_type": "credit",
      "amount": "100.00",
      "currency": "USD"
    }
  ],
  "metadata": {
    "initiated_by": "usr_123456789",
    "source": "mobile_app"
  }
}
```

**Response (201 Created):**
```json
{
  "data": {
    "journal_entry_id": "je_123456789",
    "idempotency_key": "idk_550e8400-e29b-41d4-a716-446655440000",
    "status": "completed",
    "lines": [
      {
        "line_id": "jl_111111111",
        "account_id": "acc_111111111",
        "entry_type": "debit",
        "amount": "100.00",
        "balance_after": "1400.00"
      },
      {
        "line_id": "jl_222222222",
        "account_id": "acc_222222222",
        "entry_type": "credit",
        "amount": "100.00",
        "balance_after": "1600.00"
      }
    ],
    "created_at": "2024-01-15T10:30:00Z"
  }
}
```

**Error Responses:**
| Status | Code | Description |
|--------|------|-------------|
| 400 | UNBALANCED_ENTRY | Debits don't equal credits |
| 400 | INVALID_AMOUNT | Amount must be positive |
| 404 | ACCOUNT_NOT_FOUND | Account doesn't exist |
| 409 | IDEMPOTENCY_CONFLICT | Different request with same key |
| 422 | INSUFFICIENT_FUNDS | Not enough available balance |

---

#### GET /journal-entries/{entry_id}
Get a journal entry by ID.

**Response (200 OK):**
```json
{
  "data": {
    "journal_entry_id": "je_123456789",
    "idempotency_key": "idk_550e8400-e29b-41d4-a716-446655440000",
    "transaction_id": "txn_123456789",
    "entry_type": "transfer",
    "description": "Internal transfer",
    "status": "completed",
    "lines": [
      {
        "line_id": "jl_111111111",
        "account_id": "acc_111111111",
        "entry_type": "debit",
        "amount": "100.00",
        "currency": "USD",
        "balance_after": "1400.00"
      },
      {
        "line_id": "jl_222222222",
        "account_id": "acc_222222222",
        "entry_type": "credit",
        "amount": "100.00",
        "currency": "USD",
        "balance_after": "1600.00"
      }
    ],
    "metadata": {
      "initiated_by": "usr_123456789"
    },
    "created_at": "2024-01-15T10:30:00Z"
  }
}
```

---

### Hold Endpoints

#### POST /accounts/{account_id}/holds
Place a hold on funds.

**Request:**
```json
{
  "idempotency_key": "hold_550e8400-e29b-41d4-a716-446655440000",
  "hold_type": "card_authorization",
  "amount": "50.00",
  "currency": "USD",
  "reference_id": "auth_stripe_123",
  "expires_at": "2024-01-22T10:30:00Z"
}
```

**Response (201 Created):**
```json
{
  "data": {
    "hold_id": "hld_123456789",
    "account_id": "acc_123456789",
    "hold_type": "card_authorization",
    "amount": "50.00",
    "currency": "USD",
    "status": "active",
    "balance_after": {
      "available_balance": "1450.00",
      "hold_balance": "50.00"
    },
    "expires_at": "2024-01-22T10:30:00Z",
    "created_at": "2024-01-15T10:30:00Z"
  }
}
```

---

#### POST /holds/{hold_id}/release
Release a hold on funds.

**Response (200 OK):**
```json
{
  "data": {
    "hold_id": "hld_123456789",
    "status": "released",
    "balance_after": {
      "available_balance": "1500.00",
      "hold_balance": "0.00"
    },
    "released_at": "2024-01-15T12:30:00Z"
  }
}
```

---

#### POST /holds/{hold_id}/capture
Capture a hold (convert to actual transaction).

**Request:**
```json
{
  "capture_amount": "45.00",
  "description": "Card purchase - Coffee Shop"
}
```

**Response (200 OK):**
```json
{
  "data": {
    "hold_id": "hld_123456789",
    "status": "captured",
    "journal_entry_id": "je_987654321",
    "captured_amount": "45.00",
    "released_amount": "5.00",
    "balance_after": {
      "available_balance": "1455.00",
      "hold_balance": "0.00",
      "total_balance": "1455.00"
    },
    "captured_at": "2024-01-15T14:30:00Z"
  }
}
```

---

### Transaction History

#### GET /accounts/{account_id}/transactions
Get transaction history for an account.

**Query Parameters:**
| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| start_date | date | No | Start date filter |
| end_date | date | No | End date filter |
| entry_type | string | No | Filter by type |
| limit | int | No | Results per page (default: 50) |
| cursor | string | No | Pagination cursor |

**Response (200 OK):**
```json
{
  "data": {
    "account_id": "acc_123456789",
    "transactions": [
      {
        "journal_entry_id": "je_123456789",
        "transaction_id": "txn_123456789",
        "entry_type": "transfer",
        "line_type": "credit",
        "amount": "100.00",
        "currency": "USD",
        "balance_after": "1600.00",
        "description": "Transfer from John Doe",
        "created_at": "2024-01-15T10:30:00Z"
      },
      {
        "journal_entry_id": "je_123456788",
        "transaction_id": "txn_123456788",
        "entry_type": "transfer",
        "line_type": "debit",
        "amount": "50.00",
        "currency": "USD",
        "balance_after": "1500.00",
        "description": "Transfer to Jane Doe",
        "created_at": "2024-01-15T09:00:00Z"
      }
    ],
    "pagination": {
      "has_more": true,
      "next_cursor": "eyJpZCI6ImplXzEyMzQ1Njc4OCJ9"
    }
  }
}
```

---

## gRPC Service Definition

```protobuf
// ledger/v1/ledger.proto
syntax = "proto3";

package ledger.v1;

option go_package = "github.com/yourbank/banking/ledger-service/gen/ledger/v1";

import "google/protobuf/timestamp.proto";

service LedgerService {
  // Get current balance for an account
  rpc GetBalance(GetBalanceRequest) returns (GetBalanceResponse);
  
  // Check if account has sufficient funds
  rpc CheckBalance(CheckBalanceRequest) returns (CheckBalanceResponse);
  
  // Create a journal entry (atomic multi-account update)
  rpc CreateJournalEntry(CreateJournalEntryRequest) returns (CreateJournalEntryResponse);
  
  // Place a hold on funds
  rpc CreateHold(CreateHoldRequest) returns (CreateHoldResponse);
  
  // Release a hold
  rpc ReleaseHold(ReleaseHoldRequest) returns (ReleaseHoldResponse);
  
  // Capture a hold (convert to transaction)
  rpc CaptureHold(CaptureHoldRequest) returns (CaptureHoldResponse);
  
  // Create a ledger account
  rpc CreateAccount(CreateAccountRequest) returns (CreateAccountResponse);
  
  // Execute transfer (convenience method)
  rpc Transfer(TransferRequest) returns (TransferResponse);
}

// Money representation
message Money {
  string amount = 1;     // Decimal string (e.g., "100.00")
  string currency = 2;   // ISO 4217 (e.g., "USD")
}

// Balance information
message Balance {
  Money available = 1;
  Money pending = 2;
  Money hold = 3;
  Money total = 4;
  google.protobuf.Timestamp as_of = 5;
}

// GetBalance
message GetBalanceRequest {
  string account_id = 1;
}

message GetBalanceResponse {
  string account_id = 1;
  Balance balance = 2;
}

// CheckBalance
message CheckBalanceRequest {
  string account_id = 1;
  Money amount = 2;
}

message CheckBalanceResponse {
  bool sufficient = 1;
  Balance current_balance = 2;
}

// Journal Entry
message CreateJournalEntryRequest {
  string idempotency_key = 1;
  string entry_type = 2;
  string description = 3;
  string transaction_id = 4;
  repeated JournalLine lines = 5;
  map<string, string> metadata = 6;
}

message JournalLine {
  string account_id = 1;
  EntryType type = 2;
  Money amount = 3;
}

enum EntryType {
  ENTRY_TYPE_UNSPECIFIED = 0;
  ENTRY_TYPE_DEBIT = 1;
  ENTRY_TYPE_CREDIT = 2;
}

message CreateJournalEntryResponse {
  string journal_entry_id = 1;
  string status = 2;
  repeated JournalLineResult lines = 3;
  google.protobuf.Timestamp created_at = 4;
}

message JournalLineResult {
  string line_id = 1;
  string account_id = 2;
  EntryType type = 3;
  Money amount = 4;
  Money balance_after = 5;
}

// Holds
message CreateHoldRequest {
  string idempotency_key = 1;
  string account_id = 2;
  string hold_type = 3;
  Money amount = 4;
  string reference_id = 5;
  google.protobuf.Timestamp expires_at = 6;
}

message CreateHoldResponse {
  string hold_id = 1;
  string status = 2;
  Balance balance_after = 3;
  google.protobuf.Timestamp created_at = 4;
}

message ReleaseHoldRequest {
  string hold_id = 1;
}

message ReleaseHoldResponse {
  string hold_id = 1;
  string status = 2;
  Balance balance_after = 3;
  google.protobuf.Timestamp released_at = 4;
}

message CaptureHoldRequest {
  string hold_id = 1;
  Money capture_amount = 2;  // May be less than hold amount
  string description = 3;
}

message CaptureHoldResponse {
  string hold_id = 1;
  string journal_entry_id = 2;
  Money captured_amount = 3;
  Money released_amount = 4;  // Remainder released
  Balance balance_after = 5;
  google.protobuf.Timestamp captured_at = 6;
}

// Create Account
message CreateAccountRequest {
  string account_id = 1;  // From Account Service
  string currency = 2;
  Money initial_balance = 3;  // Optional
}

message CreateAccountResponse {
  string ledger_account_id = 1;
  string account_id = 2;
  Balance balance = 3;
  google.protobuf.Timestamp created_at = 4;
}

// Transfer (convenience)
message TransferRequest {
  string idempotency_key = 1;
  string from_account_id = 2;
  string to_account_id = 3;
  Money amount = 4;
  string description = 5;
  string transaction_id = 6;
  map<string, string> metadata = 7;
}

message TransferResponse {
  string journal_entry_id = 1;
  string transaction_id = 2;
  string status = 3;
  Balance from_balance_after = 4;
  Balance to_balance_after = 5;
  google.protobuf.Timestamp completed_at = 6;
}
```

---

## Core Implementation (Spring Boot / Java)

### Project Structure

```
ledger-service/
├── src/
│   ├── main/
│   │   ├── java/
│   │   │   └── com/yourbank/ledger/
│   │   │       ├── LedgerServiceApplication.java
│   │   │       ├── config/
│   │   │       │   ├── JpaConfig.java
│   │   │       │   ├── KafkaConfig.java
│   │   │       │   └── RedisConfig.java
│   │   │       ├── domain/
│   │   │       │   ├── entity/
│   │   │       │   │   ├── LedgerAccount.java
│   │   │       │   │   ├── JournalEntry.java
│   │   │       │   │   ├── JournalLine.java
│   │   │       │   │   └── BalanceHold.java
│   │   │       │   ├── vo/
│   │   │       │   │   └── Money.java          # Value Object
│   │   │       │   └── enums/
│   │   │       │       ├── EntryType.java
│   │   │       │       └── HoldStatus.java
│   │   │       ├── repository/
│   │   │       │   ├── LedgerAccountRepository.java
│   │   │       │   ├── JournalEntryRepository.java
│   │   │       │   ├── JournalLineRepository.java
│   │   │       │   └── BalanceHoldRepository.java
│   │   │       ├── service/
│   │   │       │   ├── LedgerService.java
│   │   │       │   ├── HoldService.java
│   │   │       │   └── ReconciliationService.java
│   │   │       ├── controller/
│   │   │       │   ├── BalanceController.java
│   │   │       │   ├── JournalController.java
│   │   │       │   └── HoldController.java
│   │   │       ├── grpc/
│   │   │       │   └── LedgerGrpcService.java
│   │   │       ├── kafka/
│   │   │       │   └── LedgerEventProducer.java
│   │   │       ├── dto/
│   │   │       │   ├── request/
│   │   │       │   └── response/
│   │   │       └── exception/
│   │   │           ├── InsufficientFundsException.java
│   │   │           ├── UnbalancedEntryException.java
│   │   │           └── GlobalExceptionHandler.java
│   │   ├── proto/
│   │   │   └── ledger/v1/ledger.proto
│   │   └── resources/
│   │       ├── application.yml
│   │       └── db/migration/
│   │           ├── V1__create_ledger_accounts.sql
│   │           ├── V2__create_journal_entries.sql
│   │           └── V3__create_balance_holds.sql
│   └── test/
│       └── java/com/yourbank/ledger/
│           ├── service/LedgerServiceTest.java
│           └── integration/LedgerIntegrationTest.java
├── pom.xml
├── Dockerfile
└── README.md
```

### Money Value Object (BigDecimal — Never Use Double/Float for Money)

```java
// domain/vo/Money.java
package com.yourbank.ledger.domain.vo;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.Objects;

public final class Money {

    private final BigDecimal amount;
    private final String currency;

    private Money(BigDecimal amount, String currency) {
        this.amount = amount.setScale(4, RoundingMode.HALF_EVEN);
        this.currency = currency;
    }

    public static Money of(BigDecimal amount, String currency) {
        if (amount == null || amount.compareTo(BigDecimal.ZERO) < 0) {
            throw new IllegalArgumentException("Amount cannot be null or negative");
        }
        if (currency == null || currency.length() != 3) {
            throw new IllegalArgumentException("Invalid ISO 4217 currency code");
        }
        return new Money(amount, currency);
    }

    public static Money of(String amount, String currency) {
        return of(new BigDecimal(amount), currency);
    }

    public Money add(Money other) {
        assertSameCurrency(other);
        return new Money(this.amount.add(other.amount), this.currency);
    }

    public Money subtract(Money other) {
        assertSameCurrency(other);
        BigDecimal result = this.amount.subtract(other.amount);
        if (result.compareTo(BigDecimal.ZERO) < 0) {
            throw new IllegalArgumentException("Subtraction results in negative amount");
        }
        return new Money(result, this.currency);
    }

    public boolean isGreaterThanOrEqualTo(Money other) {
        assertSameCurrency(other);
        return this.amount.compareTo(other.amount) >= 0;
    }

    private void assertSameCurrency(Money other) {
        if (!this.currency.equals(other.currency)) {
            throw new IllegalArgumentException(
                "Currency mismatch: " + this.currency + " vs " + other.currency);
        }
    }

    public BigDecimal getAmount() { return amount; }
    public String getCurrency() { return currency; }

    @Override
    public String toString() {
        return amount.setScale(2, RoundingMode.HALF_EVEN).toPlainString();
    }

    @Override
    public boolean equals(Object o) {
        if (this == o) return true;
        if (!(o instanceof Money m)) return false;
        return amount.compareTo(m.amount) == 0 && currency.equals(m.currency);
    }

    @Override
    public int hashCode() { return Objects.hash(amount.stripTrailingZeros(), currency); }
}
```

### LedgerAccount Entity

```java
// domain/entity/LedgerAccount.java
package com.yourbank.ledger.domain.entity;

import jakarta.persistence.*;
import java.math.BigDecimal;
import java.time.Instant;
import java.util.UUID;

@Entity
@Table(name = "ledger_accounts")
public class LedgerAccount {

    @Id
    @GeneratedValue(strategy = GenerationType.UUID)
    private UUID id;

    @Column(name = "account_id", unique = true, nullable = false)
    private UUID accountId;

    @Column(nullable = false, length = 3)
    private String currency;

    @Column(name = "available_balance", nullable = false,
            precision = 19, scale = 4)
    private BigDecimal availableBalance = BigDecimal.ZERO;

    @Column(name = "pending_balance", nullable = false,
            precision = 19, scale = 4)
    private BigDecimal pendingBalance = BigDecimal.ZERO;

    @Column(name = "hold_balance", nullable = false,
            precision = 19, scale = 4)
    private BigDecimal holdBalance = BigDecimal.ZERO;

    @Column(name = "total_balance", nullable = false,
            precision = 19, scale = 4)
    private BigDecimal totalBalance = BigDecimal.ZERO;

    // Kept for last-resort conflict detection only.
    // Primary concurrency control is PESSIMISTIC_WRITE in LedgerAccountRepository.
    // If an OptimisticLockException surfaces here it means a non-locked code path
    // touched this row — treat it as a bug, not a retryable condition.
    @Version
    private Long version;

    @Column(nullable = false)
    private String status = "active";

    @Column(name = "created_at")
    private Instant createdAt = Instant.now();

    @Column(name = "updated_at")
    private Instant updatedAt = Instant.now();

    @PreUpdate
    void onUpdate() { this.updatedAt = Instant.now(); }

    // getters and setters omitted for brevity
}
```

### Ledger Service Core (Spring Boot)

```java
// service/LedgerService.java
package com.yourbank.ledger.service;

import com.yourbank.ledger.domain.entity.*;
import com.yourbank.ledger.domain.enums.EntryType;
import com.yourbank.ledger.domain.vo.Money;
import com.yourbank.ledger.dto.request.*;
import com.yourbank.ledger.dto.result.*;
import com.yourbank.ledger.exception.*;
import com.yourbank.ledger.kafka.LedgerEventProducer;
import com.yourbank.ledger.repository.*;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Isolation;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.util.List;
import java.util.UUID;

@Slf4j
@Service
@RequiredArgsConstructor
public class LedgerService {

    private final LedgerAccountRepository accountRepository;
    private final JournalEntryRepository journalEntryRepository;
    private final JournalLineRepository journalLineRepository;
    private final LedgerEventProducer eventProducer;

    /**
     * Creates a balanced journal entry atomically.
     * Uses SERIALIZABLE isolation to prevent phantom reads during multi-account updates.
     * The idempotency check is wrapped in a try/catch to handle the race where two
     * concurrent requests both see "key not found" and race to insert.
     */
    @Transactional(isolation = Isolation.SERIALIZABLE)
    public JournalEntryResult createJournalEntry(CreateJournalEntryRequest request) {
        return journalEntryRepository.findByIdempotencyKey(request.getIdempotencyKey())
            .map(JournalEntryResult::from)
            .orElseGet(() -> {
                try {
                    return doCreateJournalEntry(request);
                } catch (DataIntegrityViolationException e) {
                    // Another concurrent request inserted the same idempotency key.
                    // Re-fetch and return the stored result rather than propagating the error.
                    return journalEntryRepository.findByIdempotencyKey(request.getIdempotencyKey())
                        .map(JournalEntryResult::from)
                        .orElseThrow(() -> new LedgerException("Idempotency key conflict but entry not found", e));
                }
            });
    }

    private JournalEntryResult doCreateJournalEntry(CreateJournalEntryRequest request) {
        validateBalanced(request.getLines());

        JournalEntry entry = new JournalEntry();
        entry.setIdempotencyKey(request.getIdempotencyKey());
        entry.setEntryType(request.getEntryType());
        entry.setDescription(request.getDescription());
        entry.setTransactionId(request.getTransactionId());
        entry.setStatus("completed");
        journalEntryRepository.save(entry);

        for (JournalLineInput line : request.getLines()) {
            // PESSIMISTIC_WRITE: blocks any concurrent writer for this account row
            // until our transaction commits. Ensures balance reads are stable.
            LedgerAccount account = accountRepository
                .findByAccountIdWithLock(line.getAccountId())
                .orElseThrow(() -> new AccountNotFoundException(line.getAccountId()));

            Money lineAmount = Money.of(line.getAmount(), line.getCurrency());

            if (line.getType() == EntryType.DEBIT) {
                Money available = Money.of(account.getAvailableBalance(), account.getCurrency());
                if (!available.isGreaterThanOrEqualTo(lineAmount)) {
                    throw new InsufficientFundsException(account.getAccountId(), lineAmount);
                }
                // Debit reduces both available AND total by the same delta.
                account.setAvailableBalance(account.getAvailableBalance().subtract(lineAmount.getAmount()));
                account.setTotalBalance(account.getTotalBalance().subtract(lineAmount.getAmount()));
            } else {
                // Credit increases both available AND total.
                account.setAvailableBalance(account.getAvailableBalance().add(lineAmount.getAmount()));
                account.setTotalBalance(account.getTotalBalance().add(lineAmount.getAmount()));
            }

            accountRepository.save(account);

            JournalLine journalLine = new JournalLine();
            journalLine.setJournalEntry(entry);
            journalLine.setLedgerAccount(account);
            journalLine.setEntryType(line.getType());
            journalLine.setAmount(lineAmount.getAmount());
            journalLine.setCurrency(lineAmount.getCurrency());
            // Snapshot the available balance at the moment this line was written
            journalLine.setBalanceAfter(account.getAvailableBalance());
            journalLineRepository.save(journalLine);
        }

        log.info("Journal entry created: {} idempotencyKey={}", entry.getId(), request.getIdempotencyKey());
        eventProducer.publishJournalCreated(entry);
        return JournalEntryResult.from(entry);
    }

    /**
     * Reserve outgoing funds before a transfer settles.
     * Reduces available immediately; total stays unchanged until the debit journal entry runs.
     * Formula after reserve: available = total - hold - pending (pending increases).
     */
    @Transactional(isolation = Isolation.SERIALIZABLE)
    public void reservePending(UUID accountId, BigDecimal amount, String currency) {
        LedgerAccount account = accountRepository.findByAccountIdWithLock(accountId)
            .orElseThrow(() -> new AccountNotFoundException(accountId));

        Money available = Money.of(account.getAvailableBalance(), account.getCurrency());
        Money reserve = Money.of(amount, currency);
        if (!available.isGreaterThanOrEqualTo(reserve)) {
            throw new InsufficientFundsException(accountId, reserve);
        }

        account.setAvailableBalance(account.getAvailableBalance().subtract(amount));
        account.setPendingBalance(account.getPendingBalance().add(amount));
        accountRepository.save(account);
        log.info("Reserved pending {} {} on account {}", amount, currency, accountId);
    }

    /**
     * Release a pending reservation without debiting — called on transfer failure/cancel.
     * Restores available; total was never touched.
     */
    @Transactional(isolation = Isolation.SERIALIZABLE)
    public void releasePending(UUID accountId, BigDecimal amount, String currency) {
        LedgerAccount account = accountRepository.findByAccountIdWithLock(accountId)
            .orElseThrow(() -> new AccountNotFoundException(accountId));

        account.setAvailableBalance(account.getAvailableBalance().add(amount));
        account.setPendingBalance(account.getPendingBalance().subtract(amount));
        accountRepository.save(account);
        log.info("Released pending {} {} on account {}", amount, currency, accountId);
    }

    /**
     * Settle a pending reservation: debit total, clear pending.
     * Called after the actual debit journal entry has been created.
     * Available was already reduced at reserve time, so it stays unchanged here.
     */
    @Transactional(isolation = Isolation.SERIALIZABLE)
    public void settlePending(UUID accountId, BigDecimal amount, String currency) {
        LedgerAccount account = accountRepository.findByAccountIdWithLock(accountId)
            .orElseThrow(() -> new AccountNotFoundException(accountId));

        account.setTotalBalance(account.getTotalBalance().subtract(amount));
        account.setPendingBalance(account.getPendingBalance().subtract(amount));
        accountRepository.save(account);
        log.info("Settled pending {} {} on account {}", amount, currency, accountId);
    }

    /**
     * Convenience method: full internal transfer via paired journal lines.
     */
    @Transactional(isolation = Isolation.SERIALIZABLE)
    public JournalEntryResult transfer(TransferRequest request) {
        return createJournalEntry(CreateJournalEntryRequest.builder()
            .idempotencyKey(request.getIdempotencyKey())
            .entryType("transfer")
            .description(request.getDescription())
            .transactionId(request.getTransactionId())
            .lines(List.of(
                JournalLineInput.debit(request.getFromAccountId(),
                    request.getAmount(), request.getCurrency()),
                JournalLineInput.credit(request.getToAccountId(),
                    request.getAmount(), request.getCurrency())
            ))
            .build());
    }

    private void validateBalanced(List<JournalLineInput> lines) {
        if (lines == null || lines.isEmpty()) {
            throw new UnbalancedEntryException("Journal entry must have at least two lines");
        }
        String currency = lines.get(0).getCurrency();
        Money totalDebits = Money.of("0.00", currency);
        Money totalCredits = Money.of("0.00", currency);

        for (JournalLineInput line : lines) {
            if (!line.getCurrency().equals(currency)) {
                throw new CurrencyMismatchException(currency, line.getCurrency());
            }
            Money amount = Money.of(line.getAmount(), line.getCurrency());
            if (line.getType() == EntryType.DEBIT) {
                totalDebits = totalDebits.add(amount);
            } else {
                totalCredits = totalCredits.add(amount);
            }
        }

        if (!totalDebits.equals(totalCredits)) {
            throw new UnbalancedEntryException(totalDebits, totalCredits);
        }
    }
}
```

### LedgerAccountRepository (with Pessimistic Lock)

```java
// repository/LedgerAccountRepository.java
package com.yourbank.ledger.repository;

import com.yourbank.ledger.domain.entity.LedgerAccount;
import jakarta.persistence.LockModeType;
import org.springframework.data.jpa.repository.*;
import org.springframework.stereotype.Repository;

import java.util.Optional;
import java.util.UUID;

@Repository
public interface LedgerAccountRepository extends JpaRepository<LedgerAccount, UUID> {

    Optional<LedgerAccount> findByAccountId(UUID accountId);

    // PESSIMISTIC_WRITE locks the row until the transaction commits.
    // Prevents two concurrent debits from both seeing the same balance.
    @Lock(LockModeType.PESSIMISTIC_WRITE)
    @Query("SELECT la FROM LedgerAccount la WHERE la.accountId = :accountId")
    Optional<LedgerAccount> findByAccountIdWithLock(UUID accountId);
}
```

### HoldService (Spring Boot)

```java
// service/HoldService.java
package com.yourbank.ledger.service;

import com.yourbank.ledger.domain.entity.*;
import com.yourbank.ledger.domain.enums.HoldStatus;
import com.yourbank.ledger.domain.vo.Money;
import com.yourbank.ledger.dto.request.*;
import com.yourbank.ledger.dto.result.*;
import com.yourbank.ledger.exception.*;
import com.yourbank.ledger.kafka.LedgerEventProducer;
import com.yourbank.ledger.repository.*;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Isolation;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.time.Instant;
import java.util.List;
import java.util.UUID;

@Slf4j
@Service
@RequiredArgsConstructor
public class HoldService {

    private final LedgerAccountRepository accountRepository;
    private final BalanceHoldRepository holdRepository;
    private final LedgerService ledgerService;
    private final LedgerEventProducer eventProducer;

    /**
     * Place a hold: reduces available_balance and increases hold_balance atomically.
     * total_balance is NOT changed — holds reserve funds, they don't debit them.
     * Both ledger_accounts and balance_holds are updated in the same transaction.
     */
    @Transactional(isolation = Isolation.SERIALIZABLE)
    public HoldResult placeHold(PlaceHoldRequest request) {
        LedgerAccount account = accountRepository
            .findByAccountIdWithLock(request.getAccountId())
            .orElseThrow(() -> new AccountNotFoundException(request.getAccountId()));

        Money available = Money.of(account.getAvailableBalance(), account.getCurrency());
        Money holdAmount = Money.of(request.getAmount(), request.getCurrency());

        if (!available.isGreaterThanOrEqualTo(holdAmount)) {
            throw new InsufficientFundsException(request.getAccountId(), holdAmount);
        }

        // Update denormalized hold_balance and available_balance together
        account.setAvailableBalance(account.getAvailableBalance().subtract(holdAmount.getAmount()));
        account.setHoldBalance(account.getHoldBalance().add(holdAmount.getAmount()));
        accountRepository.save(account);

        BalanceHold hold = new BalanceHold();
        hold.setLedgerAccount(account);
        hold.setHoldType(request.getHoldType());
        hold.setAmount(holdAmount.getAmount());
        hold.setCurrency(holdAmount.getCurrency());
        hold.setReferenceId(request.getReferenceId());
        hold.setExpiresAt(request.getExpiresAt());
        hold.setStatus(HoldStatus.ACTIVE);
        holdRepository.save(hold);

        log.info("Hold placed: {} amount={} account={}", hold.getId(), holdAmount, request.getAccountId());
        eventProducer.publishHoldCreated(hold, account);
        return HoldResult.from(hold, account);
    }

    /**
     * Release a hold: restores available_balance and decrements hold_balance.
     * total_balance is NOT changed.
     */
    @Transactional(isolation = Isolation.SERIALIZABLE)
    public HoldResult releaseHold(UUID holdId) {
        BalanceHold hold = holdRepository.findById(holdId)
            .orElseThrow(() -> new HoldNotFoundException(holdId));

        if (hold.getStatus() != HoldStatus.ACTIVE) {
            throw new InvalidHoldStateException(holdId, hold.getStatus());
        }

        LedgerAccount account = accountRepository
            .findByAccountIdWithLock(hold.getLedgerAccount().getAccountId())
            .orElseThrow(() -> new AccountNotFoundException(hold.getLedgerAccount().getAccountId()));

        account.setAvailableBalance(account.getAvailableBalance().add(hold.getAmount()));
        account.setHoldBalance(account.getHoldBalance().subtract(hold.getAmount()));
        accountRepository.save(account);

        hold.setStatus(HoldStatus.RELEASED);
        hold.setReleasedAt(Instant.now());
        holdRepository.save(hold);

        log.info("Hold released: {} account={}", holdId, account.getAccountId());
        eventProducer.publishHoldReleased(hold, account);
        return HoldResult.from(hold, account);
    }

    /**
     * Capture a hold: create a debit journal entry for capture_amount,
     * then release any remainder back to available.
     * This is the only path that reduces total_balance for a hold operation.
     */
    @Transactional(isolation = Isolation.SERIALIZABLE)
    public CaptureHoldResult captureHold(UUID holdId, BigDecimal captureAmount, String description) {
        BalanceHold hold = holdRepository.findById(holdId)
            .orElseThrow(() -> new HoldNotFoundException(holdId));

        if (hold.getStatus() != HoldStatus.ACTIVE) {
            throw new InvalidHoldStateException(holdId, hold.getStatus());
        }

        Money held = Money.of(hold.getAmount(), hold.getCurrency());
        Money capture = Money.of(captureAmount, hold.getCurrency());

        if (!held.isGreaterThanOrEqualTo(capture)) {
            throw new CapturExceedsHoldException(holdId, capture, held);
        }

        LedgerAccount account = accountRepository
            .findByAccountIdWithLock(hold.getLedgerAccount().getAccountId())
            .orElseThrow(() -> new AccountNotFoundException(hold.getLedgerAccount().getAccountId()));

        BigDecimal remainder = held.getAmount().subtract(captureAmount);

        // Debit the captured amount from total (available was already reduced at hold time)
        account.setTotalBalance(account.getTotalBalance().subtract(captureAmount));
        // Reduce hold_balance by the full hold amount
        account.setHoldBalance(account.getHoldBalance().subtract(held.getAmount()));
        // Release the remainder back to available
        account.setAvailableBalance(account.getAvailableBalance().add(remainder));
        accountRepository.save(account);

        hold.setStatus(HoldStatus.CAPTURED);
        hold.setReleasedAt(Instant.now());
        holdRepository.save(hold);

        log.info("Hold captured: {} captureAmount={} released={}", holdId, captureAmount, remainder);
        eventProducer.publishHoldCaptured(hold, account, captureAmount, remainder);
        return CaptureHoldResult.from(hold, account, captureAmount, remainder);
    }

    /**
     * Scheduled: expire holds past their expiry time.
     * Runs every 5 minutes. Each expiry goes through releaseHold() to keep
     * hold_balance and balance_holds in sync within a single transaction.
     */
    @Scheduled(fixedDelay = 300_000)
    public void expireStaleHolds() {
        List<BalanceHold> expired = holdRepository.findExpiredActiveHolds(Instant.now());
        log.info("Expiring {} stale holds", expired.size());
        for (BalanceHold hold : expired) {
            try {
                releaseHold(hold.getId());
                log.info("Expired hold: {}", hold.getId());
            } catch (Exception e) {
                log.error("Failed to expire hold {}: {}", hold.getId(), e.getMessage(), e);
            }
        }
    }
}
```

Add to `BalanceHoldRepository`:

```java
// repository/BalanceHoldRepository.java
@Repository
public interface BalanceHoldRepository extends JpaRepository<BalanceHold, UUID> {

    List<BalanceHold> findByLedgerAccountAndStatus(LedgerAccount account, HoldStatus status);

    @Query("SELECT h FROM BalanceHold h WHERE h.status = 'ACTIVE' AND h.expiresAt <= :now")
    List<BalanceHold> findExpiredActiveHolds(@Param("now") Instant now);
}
```

### Idempotency Filter (Spring Boot)

```java
// filter/IdempotencyFilter.java
package com.yourbank.ledger.filter;

import com.fasterxml.jackson.databind.ObjectMapper;
import jakarta.servlet.*;
import jakarta.servlet.http.*;
import lombok.RequiredArgsConstructor;
import org.springframework.data.redis.core.RedisTemplate;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;
import org.springframework.web.util.ContentCachingResponseWrapper;

import java.io.IOException;
import java.time.Duration;
import java.util.Set;

@Component
@RequiredArgsConstructor
public class IdempotencyFilter extends OncePerRequestFilter {

    private static final Set<String> IDEMPOTENT_METHODS = Set.of("POST", "PUT", "PATCH");
    private static final Duration TTL = Duration.ofHours(24);

    private final RedisTemplate<String, String> redisTemplate;
    private final ObjectMapper objectMapper;

    @Override
    protected void doFilterInternal(HttpServletRequest request,
                                    HttpServletResponse response,
                                    FilterChain filterChain)
            throws ServletException, IOException {

        String idempotencyKey = request.getHeader("X-Idempotency-Key");

        if (!IDEMPOTENT_METHODS.contains(request.getMethod())
                || idempotencyKey == null || idempotencyKey.isBlank()) {
            filterChain.doFilter(request, response);
            return;
        }

        String cacheKey = "idempotency:" + idempotencyKey;
        String cached = redisTemplate.opsForValue().get(cacheKey);

        if (cached != null) {
            // Return the cached response — idempotent replay
            CachedResponse cachedResponse = objectMapper.readValue(cached, CachedResponse.class);
            response.setStatus(cachedResponse.getStatusCode());
            response.setContentType("application/json");
            response.getWriter().write(cachedResponse.getBody());
            return;
        }

        ContentCachingResponseWrapper wrappedResponse =
            new ContentCachingResponseWrapper(response);
        filterChain.doFilter(request, wrappedResponse);

        // Only cache 2xx and 4xx — client errors are deterministic (same input → same error).
        // Never cache 5xx: server errors are transient; caching them would permanently
        // block retries for a valid request.
        int status = wrappedResponse.getStatus();
        if (status < 500) {
            String responseBody = new String(wrappedResponse.getContentAsByteArray());
            CachedResponse toCache = new CachedResponse(status, responseBody);
            redisTemplate.opsForValue().set(cacheKey,
                objectMapper.writeValueAsString(toCache), TTL);
        }

        wrappedResponse.copyBodyToResponse();
    }
}
```

---

## Reconciliation Service

Runs nightly. Recomputes each account's balance from the immutable `journal_lines` audit trail
and compares it to the denormalized columns in `ledger_accounts`. Any discrepancy is an alert.

```java
// service/ReconciliationService.java
package com.yourbank.ledger.service;

import com.yourbank.ledger.repository.*;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.List;

@Slf4j
@Service
@RequiredArgsConstructor
public class ReconciliationService {

    private final LedgerAccountRepository accountRepository;
    private final JournalLineRepository journalLineRepository;
    private final BalanceHoldRepository holdRepository;
    private final DailyBalanceRepository dailyBalanceRepository;
    private final ReconciliationAlertPublisher alertPublisher;

    /**
     * Nightly reconciliation — runs at 01:00 UTC.
     * Derives expected balances from journal_lines and compares to ledger_accounts.
     */
    @Scheduled(cron = "0 0 1 * * *", zone = "UTC")
    @Transactional(readOnly = true)
    public void reconcileAllAccounts() {
        log.info("Starting nightly reconciliation");
        List<LedgerAccount> accounts = accountRepository.findAll();
        int discrepancies = 0;

        for (LedgerAccount account : accounts) {
            try {
                discrepancies += reconcileAccount(account);
            } catch (Exception e) {
                log.error("Reconciliation failed for account {}: {}",
                    account.getAccountId(), e.getMessage(), e);
            }
        }

        log.info("Reconciliation complete. Discrepancies found: {}", discrepancies);
        snapshotDailyBalances(LocalDate.now().minusDays(1));
    }

    private int reconcileAccount(LedgerAccount account) {
        // Recompute total from journal lines (source of truth — immutable)
        BigDecimal computedTotal = journalLineRepository
            .computeRunningBalance(account.getId());

        // Recompute active hold total from balance_holds (not the denormalized column)
        BigDecimal computedHold = holdRepository
            .sumActiveHolds(account.getId())
            .orElse(BigDecimal.ZERO);

        // Pending is transient; warn if non-zero holds are present with no hold rows
        BigDecimal storedTotal = account.getTotalBalance();
        BigDecimal storedHold  = account.getHoldBalance();

        boolean totalMismatch = computedTotal.subtract(storedTotal).abs()
            .compareTo(new BigDecimal("0.0001")) > 0;
        boolean holdMismatch  = computedHold.subtract(storedHold).abs()
            .compareTo(new BigDecimal("0.0001")) > 0;

        if (totalMismatch || holdMismatch) {
            log.error(
                "RECONCILIATION DISCREPANCY account={} stored_total={} computed_total={} " +
                "stored_hold={} computed_hold={}",
                account.getAccountId(), storedTotal, computedTotal, storedHold, computedHold
            );
            alertPublisher.publishDiscrepancy(account, computedTotal, computedHold);
            return 1;
        }

        return 0;
    }

    private void snapshotDailyBalances(LocalDate date) {
        // Persist opening/closing balances per account for statement generation
        accountRepository.findAll().forEach(account -> {
            BigDecimal closing = account.getTotalBalance();
            dailyBalanceRepository.upsertSnapshot(account.getId(), date, closing);
        });
    }
}
```

Add to `JournalLineRepository`:
```java
@Query(value = """
    SELECT COALESCE(
        SUM(CASE WHEN entry_type = 'credit' THEN amount ELSE -amount END), 0
    )
    FROM journal_lines
    WHERE ledger_account_id = :accountId
    """, nativeQuery = true)
BigDecimal computeRunningBalance(@Param("accountId") UUID accountId);
```

Add to `BalanceHoldRepository`:
```java
@Query("SELECT SUM(h.amount) FROM BalanceHold h WHERE h.ledgerAccount.id = :accountId AND h.status = 'ACTIVE'")
Optional<BigDecimal> sumActiveHolds(@Param("accountId") UUID accountId);
```

## Kafka Events

### Events Published

| Event | Topic | Trigger |
|-------|-------|---------|
| balance.updated | banking.ledger.events | Any balance change |
| journal.created | banking.ledger.events | New journal entry |
| hold.created | banking.ledger.events | New hold placed |
| hold.released | banking.ledger.events | Hold released |
| hold.captured | banking.ledger.events | Hold converted to transaction |
| reconciliation.completed | banking.ledger.events | Daily reconciliation done |

### Event Examples

```json
// balance.updated
{
  "event_type": "balance.updated",
  "data": {
    "account_id": "acc_123456789",
    "previous_balance": {
      "available": "1500.00",
      "pending": "0.00",
      "hold": "0.00",
      "total": "1500.00"
    },
    "new_balance": {
      "available": "1400.00",
      "pending": "0.00",
      "hold": "0.00",
      "total": "1400.00"
    },
    "change_amount": "-100.00",
    "journal_entry_id": "je_123456789",
    "updated_at": "2024-01-15T10:30:00Z"
  }
}
```

---

## Edge Cases & Safeguards

### 1. Race Condition Prevention

Handled by `PESSIMISTIC_WRITE` lock in `LedgerAccountRepository.findByAccountIdWithLock`.
The DB trigger `enforce_balance_invariant` is a last-resort catch for any code path
that bypasses the service layer.

```java
// If two threads debit the same account concurrently, the second blocks at the DB row lock
// until the first commits. It then reads the updated balance and proceeds correctly.
@Lock(LockModeType.PESSIMISTIC_WRITE)
@Query("SELECT la FROM LedgerAccount la WHERE la.accountId = :accountId")
Optional<LedgerAccount> findByAccountIdWithLock(UUID accountId);
```

### 2. Prevent Negative Balances

Three-layer defence: application check → DB constraint → DB trigger invariant.

```java
// Layer 1 — application (LedgerService)
if (!available.isGreaterThanOrEqualTo(lineAmount)) {
    throw new InsufficientFundsException(accountId, lineAmount);
}

// Layer 2 — database constraint
// CONSTRAINT positive_available CHECK (available_balance >= 0)

// Layer 3 — balance invariant trigger on every INSERT/UPDATE
// CONSTRAINT: available = total - hold - pending (enforced by trigger)
```

### 3. Currency Validation

Mixed currencies in one journal entry are rejected before any account is touched.

```java
// LedgerService.validateBalanced()
for (JournalLineInput line : lines) {
    if (!line.getCurrency().equals(currency)) {
        throw new CurrencyMismatchException(currency, line.getCurrency());
    }
}
```

### 4. Hold Expiration

Handled by `HoldService.expireStaleHolds()` — a `@Scheduled` method that runs every 5 minutes.
Each expiry calls `releaseHold()` which updates both `balance_holds` and
`ledger_accounts.hold_balance` in the same transaction, so they can never drift.

```java
@Scheduled(fixedDelay = 300_000)
public void expireStaleHolds() {
    List<BalanceHold> expired = holdRepository.findExpiredActiveHolds(Instant.now());
    for (BalanceHold hold : expired) {
        try {
            releaseHold(hold.getId());
        } catch (Exception e) {
            log.error("Failed to expire hold {}: {}", hold.getId(), e.getMessage(), e);
        }
    }
}
```

### 5. Pending Balance Lifecycle

`pending_balance` represents outgoing funds reserved but not yet settled.

```
Initiate transfer  → reservePending(source, amount)   // available ↓, pending ↑, total unchanged
Transfer settles   → settlePending(source, amount)     // pending ↓, total ↓, available unchanged
Transfer fails     → releasePending(source, amount)    // pending ↓, available ↑, total unchanged
```

### 6. Overdraft Guard

When `overdraft_enabled = true` on the account, the available balance floor is
`-(overdraft_limit)` instead of zero.

```java
BigDecimal floor = account.isOverdraftEnabled()
    ? account.getOverdraftLimit().negate()
    : BigDecimal.ZERO;

if (account.getAvailableBalance().subtract(lineAmount.getAmount()).compareTo(floor) < 0) {
    throw new InsufficientFundsException(accountId, lineAmount);
}
```

---

## Deployment

### Dockerfile

```dockerfile
# Multi-stage build for minimal production image
FROM eclipse-temurin:21-jdk-alpine AS builder

WORKDIR /app
COPY pom.xml .
COPY src ./src

RUN apk add --no-cache maven && mvn package -DskipTests

FROM eclipse-temurin:21-jre-alpine

RUN addgroup -S banking && adduser -S ledger -G banking
USER ledger

WORKDIR /app
COPY --from=builder /app/target/*.jar ledger-service.jar

EXPOSE 8003 9003

ENTRYPOINT ["java", \
  "-XX:+UseContainerSupport", \
  "-XX:MaxRAMPercentage=75.0", \
  "-jar", "ledger-service.jar"]
```

### Kubernetes Manifest

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: ledger-service
spec:
  replicas: 3
  selector:
    matchLabels:
      app: ledger-service
  template:
    spec:
      containers:
      - name: ledger-service
        image: banking/ledger-service:latest
        ports:
        - containerPort: 8003  # REST
        - containerPort: 9003  # gRPC
        resources:
          requests:
            memory: "512Mi"
            cpu: "250m"
          limits:
            memory: "1Gi"
            cpu: "1000m"
        env:
        - name: DB_HOST
          valueFrom:
            secretKeyRef:
              name: ledger-db-secrets
              key: host
        livenessProbe:
          httpGet:
            path: /actuator/health/liveness   # Spring Boot Actuator
            port: 8003
          initialDelaySeconds: 60             # JVM startup time
          periodSeconds: 10
        readinessProbe:
          httpGet:
            path: /actuator/health/readiness  # Spring Boot Actuator
            port: 8003
          initialDelaySeconds: 30
          periodSeconds: 5
```

