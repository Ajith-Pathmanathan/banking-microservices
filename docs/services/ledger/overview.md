# Ledger Service

## Overview

The Ledger Service is the **heart of the banking system** - the single source of truth for all account balances and financial transactions. It implements double-entry bookkeeping and ensures that every financial operation is atomic, consistent, and auditable.

> **Tech Choice: Go (Golang)**
> 
> The Ledger is built with Go because:
> - Maximum performance is critical for financial calculations
> - Low latency for balance checks (sub-millisecond)
> - Predictable memory usage under high load
> - Excellent for handling concurrent transactions
> - No garbage collection pauses during critical operations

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
| **Language** | Go 1.22+ |
| **HTTP Framework** | Gin |
| **gRPC** | google.golang.org/grpc |
| **Database** | PostgreSQL 15 |
| **ORM/Query** | sqlc (type-safe SQL) |
| **Migrations** | golang-migrate |
| **Decimal Math** | shopspring/decimal |
| **Config** | Viper |
| **Logging** | Zap |
| **Metrics** | Prometheus |
| **Tracing** | OpenTelemetry |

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

## Core Implementation (Go)

### Project Structure

```
ledger-service/
├── cmd/
│   └── server/
│       └── main.go                 # Entry point
├── internal/
│   ├── config/
│   │   └── config.go               # Configuration
│   ├── domain/
│   │   ├── account.go              # Ledger account entity
│   │   ├── journal.go              # Journal entry entity
│   │   ├── hold.go                 # Balance hold entity
│   │   └── money.go                # Money value object
│   ├── repository/
│   │   ├── account.go              # Account repository
│   │   ├── journal.go              # Journal repository
│   │   └── hold.go                 # Hold repository
│   ├── service/
│   │   ├── ledger.go               # Core ledger service
│   │   ├── transfer.go             # Transfer orchestration
│   │   ├── hold.go                 # Hold management
│   │   └── reconciliation.go       # Reconciliation
│   ├── handler/
│   │   ├── rest/
│   │   │   ├── balance.go          # Balance endpoints
│   │   │   ├── journal.go          # Journal endpoints
│   │   │   └── hold.go             # Hold endpoints
│   │   └── grpc/
│   │       └── ledger.go           # gRPC service impl
│   ├── idempotency/
│   │   └── idempotency.go          # Idempotency handling
│   └── kafka/
│       └── producer.go             # Event producer
├── pkg/
│   ├── decimal/
│   │   └── decimal.go              # Safe decimal operations
│   └── errors/
│       └── errors.go               # Custom errors
├── db/
│   ├── migrations/
│   │   ├── 001_create_ledger_accounts.up.sql
│   │   ├── 001_create_ledger_accounts.down.sql
│   │   └── ...
│   └── queries/
│       ├── accounts.sql            # sqlc queries
│       ├── journals.sql
│       └── holds.sql
├── proto/
│   └── ledger/v1/
│       └── ledger.proto
├── gen/                            # Generated code (proto, sqlc)
├── Dockerfile
├── docker-compose.yml
├── Makefile
└── README.md
```

### Money Type (Safe Decimal Handling)

```go
// internal/domain/money.go
package domain

import (
    "errors"
    "github.com/shopspring/decimal"
)

var (
    ErrNegativeAmount   = errors.New("amount cannot be negative")
    ErrCurrencyMismatch = errors.New("currency mismatch")
    ErrInvalidCurrency  = errors.New("invalid currency code")
)

// Money represents a monetary amount with currency
type Money struct {
    Amount   decimal.Decimal
    Currency string
}

// NewMoney creates a new Money instance
func NewMoney(amount string, currency string) (Money, error) {
    d, err := decimal.NewFromString(amount)
    if err != nil {
        return Money{}, err
    }
    
    if d.IsNegative() {
        return Money{}, ErrNegativeAmount
    }
    
    if len(currency) != 3 {
        return Money{}, ErrInvalidCurrency
    }
    
    return Money{
        Amount:   d.Round(4), // 4 decimal places for precision
        Currency: currency,
    }, nil
}

// Add adds two Money values
func (m Money) Add(other Money) (Money, error) {
    if m.Currency != other.Currency {
        return Money{}, ErrCurrencyMismatch
    }
    
    return Money{
        Amount:   m.Amount.Add(other.Amount),
        Currency: m.Currency,
    }, nil
}

// Subtract subtracts other from m
func (m Money) Subtract(other Money) (Money, error) {
    if m.Currency != other.Currency {
        return Money{}, ErrCurrencyMismatch
    }
    
    result := m.Amount.Sub(other.Amount)
    if result.IsNegative() {
        return Money{}, ErrNegativeAmount
    }
    
    return Money{
        Amount:   result,
        Currency: m.Currency,
    }, nil
}

// IsGreaterThanOrEqual checks if m >= other
func (m Money) IsGreaterThanOrEqual(other Money) bool {
    return m.Amount.GreaterThanOrEqual(other.Amount)
}

// String returns the string representation
func (m Money) String() string {
    return m.Amount.StringFixed(2)
}
```

### Ledger Service Core

```go
// internal/service/ledger.go
package service

import (
    "context"
    "fmt"
    "time"
    
    "github.com/google/uuid"
    "github.com/jackc/pgx/v5"
    "github.com/jackc/pgx/v5/pgxpool"
    "go.uber.org/zap"
    
    "ledger-service/internal/domain"
    "ledger-service/internal/repository"
)

type LedgerService struct {
    db          *pgxpool.Pool
    accountRepo *repository.AccountRepository
    journalRepo *repository.JournalRepository
    logger      *zap.Logger
}

func NewLedgerService(
    db *pgxpool.Pool,
    accountRepo *repository.AccountRepository,
    journalRepo *repository.JournalRepository,
    logger *zap.Logger,
) *LedgerService {
    return &LedgerService{
        db:          db,
        accountRepo: accountRepo,
        journalRepo: journalRepo,
        logger:      logger,
    }
}

// CreateJournalEntry creates a balanced journal entry atomically
func (s *LedgerService) CreateJournalEntry(
    ctx context.Context,
    idempotencyKey string,
    entryType string,
    description string,
    transactionID string,
    lines []domain.JournalLineInput,
    metadata map[string]string,
) (*domain.JournalEntryResult, error) {
    // Validate entry is balanced
    if err := s.validateBalanced(lines); err != nil {
        return nil, err
    }
    
    var result *domain.JournalEntryResult
    
    // Execute in transaction
    err := pgx.BeginTxFunc(ctx, s.db, pgx.TxOptions{
        IsoLevel: pgx.Serializable, // Highest isolation for financial data
    }, func(tx pgx.Tx) error {
        // Check idempotency
        existing, err := s.journalRepo.GetByIdempotencyKey(ctx, tx, idempotencyKey)
        if err == nil {
            result = existing
            return nil // Return cached result
        }
        
        // Create journal entry
        entryID := uuid.New().String()
        entry := &domain.JournalEntry{
            ID:             entryID,
            IdempotencyKey: idempotencyKey,
            TransactionID:  transactionID,
            EntryType:      entryType,
            Description:    description,
            Status:         "completed",
            Metadata:       metadata,
            CreatedAt:      time.Now(),
        }
        
        if err := s.journalRepo.Create(ctx, tx, entry); err != nil {
            return fmt.Errorf("create journal entry: %w", err)
        }
        
        // Process each line
        lineResults := make([]domain.JournalLineResult, 0, len(lines))
        for _, line := range lines {
            // Get account with lock
            account, err := s.accountRepo.GetByAccountIDForUpdate(ctx, tx, line.AccountID)
            if err != nil {
                return fmt.Errorf("get account %s: %w", line.AccountID, err)
            }
            
            // Calculate new balance
            var newBalance domain.Money
            if line.Type == domain.Debit {
                // Debit decreases balance (for asset accounts)
                if !account.AvailableBalance.IsGreaterThanOrEqual(line.Amount) {
                    return fmt.Errorf("insufficient funds in account %s", line.AccountID)
                }
                newBalance, _ = account.AvailableBalance.Subtract(line.Amount)
            } else {
                // Credit increases balance
                newBalance, _ = account.AvailableBalance.Add(line.Amount)
            }
            
            // Update account balance
            if err := s.accountRepo.UpdateBalance(ctx, tx, account.ID, newBalance, account.Version); err != nil {
                return fmt.Errorf("update balance: %w", err)
            }
            
            // Create journal line
            journalLine := &domain.JournalLine{
                ID:              uuid.New().String(),
                JournalEntryID:  entryID,
                LedgerAccountID: account.ID,
                EntryType:       line.Type,
                Amount:          line.Amount,
                BalanceAfter:    newBalance,
                CreatedAt:       time.Now(),
            }
            
            if err := s.journalRepo.CreateLine(ctx, tx, journalLine); err != nil {
                return fmt.Errorf("create journal line: %w", err)
            }
            
            lineResults = append(lineResults, domain.JournalLineResult{
                LineID:       journalLine.ID,
                AccountID:    line.AccountID,
                Type:         line.Type,
                Amount:       line.Amount,
                BalanceAfter: newBalance,
            })
        }
        
        result = &domain.JournalEntryResult{
            JournalEntryID: entryID,
            Status:         "completed",
            Lines:          lineResults,
            CreatedAt:      entry.CreatedAt,
        }
        
        return nil
    })
    
    if err != nil {
        s.logger.Error("create journal entry failed",
            zap.String("idempotency_key", idempotencyKey),
            zap.Error(err))
        return nil, err
    }
    
    s.logger.Info("journal entry created",
        zap.String("entry_id", result.JournalEntryID),
        zap.String("idempotency_key", idempotencyKey))
    
    return result, nil
}

// validateBalanced ensures total debits equal total credits
func (s *LedgerService) validateBalanced(lines []domain.JournalLineInput) error {
    var totalDebits, totalCredits domain.Money
    
    for _, line := range lines {
        if line.Type == domain.Debit {
            totalDebits, _ = totalDebits.Add(line.Amount)
        } else {
            totalCredits, _ = totalCredits.Add(line.Amount)
        }
    }
    
    if !totalDebits.Amount.Equal(totalCredits.Amount) {
        return fmt.Errorf("unbalanced entry: debits=%s credits=%s",
            totalDebits.String(), totalCredits.String())
    }
    
    return nil
}

// Transfer is a convenience method for simple transfers
func (s *LedgerService) Transfer(
    ctx context.Context,
    idempotencyKey string,
    fromAccountID string,
    toAccountID string,
    amount domain.Money,
    description string,
    transactionID string,
) (*domain.JournalEntryResult, error) {
    lines := []domain.JournalLineInput{
        {AccountID: fromAccountID, Type: domain.Debit, Amount: amount},
        {AccountID: toAccountID, Type: domain.Credit, Amount: amount},
    }
    
    return s.CreateJournalEntry(
        ctx,
        idempotencyKey,
        "transfer",
        description,
        transactionID,
        lines,
        nil,
    )
}
```

### Idempotency Middleware

```go
// internal/idempotency/idempotency.go
package idempotency

import (
    "context"
    "crypto/sha256"
    "encoding/hex"
    "encoding/json"
    "time"
    
    "github.com/redis/go-redis/v9"
)

type IdempotencyStore struct {
    redis *redis.Client
    ttl   time.Duration
}

type CachedResponse struct {
    StatusCode int             `json:"status_code"`
    Body       json.RawMessage `json:"body"`
    CreatedAt  time.Time       `json:"created_at"`
}

func NewIdempotencyStore(redis *redis.Client) *IdempotencyStore {
    return &IdempotencyStore{
        redis: redis,
        ttl:   24 * time.Hour, // Keep for 24 hours
    }
}

func (s *IdempotencyStore) Get(ctx context.Context, key string) (*CachedResponse, error) {
    data, err := s.redis.Get(ctx, s.hashKey(key)).Bytes()
    if err == redis.Nil {
        return nil, nil // Not found
    }
    if err != nil {
        return nil, err
    }
    
    var response CachedResponse
    if err := json.Unmarshal(data, &response); err != nil {
        return nil, err
    }
    
    return &response, nil
}

func (s *IdempotencyStore) Set(ctx context.Context, key string, statusCode int, body interface{}) error {
    bodyBytes, err := json.Marshal(body)
    if err != nil {
        return err
    }
    
    response := CachedResponse{
        StatusCode: statusCode,
        Body:       bodyBytes,
        CreatedAt:  time.Now(),
    }
    
    data, err := json.Marshal(response)
    if err != nil {
        return err
    }
    
    return s.redis.Set(ctx, s.hashKey(key), data, s.ttl).Err()
}

func (s *IdempotencyStore) hashKey(key string) string {
    hash := sha256.Sum256([]byte(key))
    return "idempotency:" + hex.EncodeToString(hash[:])
}
```

---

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

```go
// Use SELECT FOR UPDATE with version check
UPDATE ledger_accounts 
SET 
    available_balance = $1,
    version = version + 1,
    updated_at = NOW()
WHERE id = $2 AND version = $3
RETURNING version;

// If no rows affected, another transaction modified the account
```

### 2. Prevent Negative Balances

```go
// Database constraint
CONSTRAINT positive_available CHECK (available_balance >= 0)

// Application-level check before any debit
if !account.AvailableBalance.IsGreaterThanOrEqual(amount) {
    return ErrInsufficientFunds
}
```

### 3. Currency Validation

```go
// Never mix currencies in a single entry
for _, line := range lines {
    if line.Currency != baseCurrency {
        return ErrCurrencyMismatch
    }
}
```

### 4. Hold Expiration

```go
// Background job to expire holds
func (s *HoldService) ExpireHolds(ctx context.Context) error {
    holds, err := s.holdRepo.GetExpiredHolds(ctx)
    if err != nil {
        return err
    }
    
    for _, hold := range holds {
        if err := s.ReleaseHold(ctx, hold.ID); err != nil {
            s.logger.Error("failed to expire hold", 
                zap.String("hold_id", hold.ID),
                zap.Error(err))
        }
    }
    
    return nil
}
```

---

## Deployment

### Dockerfile

```dockerfile
FROM golang:1.22-alpine AS builder

WORKDIR /app

COPY go.mod go.sum ./
RUN go mod download

COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -o /ledger-service ./cmd/server

FROM alpine:3.19

RUN apk --no-cache add ca-certificates tzdata

WORKDIR /app

COPY --from=builder /ledger-service .
COPY --from=builder /app/db/migrations ./db/migrations

EXPOSE 8003 9003

CMD ["./ledger-service"]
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
            memory: "256Mi"
            cpu: "250m"
          limits:
            memory: "512Mi"
            cpu: "1000m"
        env:
        - name: DB_HOST
          valueFrom:
            secretKeyRef:
              name: ledger-db-secrets
              key: host
        livenessProbe:
          httpGet:
            path: /health
            port: 8003
          initialDelaySeconds: 10
        readinessProbe:
          grpc:
            port: 9003
          initialDelaySeconds: 5
```

