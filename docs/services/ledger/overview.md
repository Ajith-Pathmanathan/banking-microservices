# Ledger Service

## Overview

The Ledger Service is the **heart of the banking system** - the single source of truth for all account balances and financial transactions. It implements double-entry bookkeeping and ensures that every financial operation is atomic, consistent, and auditable.

> **Tech Choice: Spring Boot + plain Spring JDBC on Oracle (no ORM)** — see ADR-010 in `DECISION.md`
> 
> The Ledger is built this way because:
> - A ledger is append-only and SQL-shaped. An ORM adds little here; real core-banking ledgers are usually written close to the SQL
> - You write every statement, every row lock (`SELECT ... FOR UPDATE`) and every transaction boundary yourself — nothing is hidden
> - You learn JDBC from the bottom: raw `Connection`/`PreparedStatement` first, then `JdbcTemplate`
> - Oracle is the dominant database in real banks; running the Ledger on it teaches its transaction, locking and MVCC model next to PostgreSQL in the other services
> - `java.math.BigDecimal` ↔ `NUMBER(19,4)` is the correct type pairing for money — no floating-point errors
> - Still Spring Boot (Web, Actuator, Kafka, gRPC, Flyway) — consistent with the rest of the platform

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
| **Database** | Oracle Database 23ai Free (`gvenzl/oracle-free:23-slim`), schema `LEDGER` in PDB `FREEPDB1` |
| **Data access** | Raw JDBC (learning step) → Spring JDBC (`JdbcTemplate`, `NamedParameterJdbcTemplate`). **No JPA / Hibernate** |
| **JDBC driver** | `com.oracle.database.jdbc:ojdbc11` |
| **Connection pool** | HikariCP (Spring Boot default); Oracle UCP as a comparison exercise |
| **Transactions** | `@Transactional` → `DataSourceTransactionManager` |
| **Migrations** | Flyway + `flyway-database-oracle` |
| **Decimal Math** | `java.math.BigDecimal` (built-in) |
| **Resilience** | Resilience4j |
| **Logging** | SLF4J + Logback |
| **Metrics** | Micrometer + Prometheus |
| **Tracing** | Micrometer Tracing + OpenTelemetry |
| **API Docs** | SpringDoc OpenAPI |
| **Testing** | Testcontainers `oracle-free` module |

### Oracle notes for this service

- **Isolation**: Oracle offers only READ COMMITTED (default) and SERIALIZABLE. The Ledger uses **READ COMMITTED + explicit `SELECT ... FOR UPDATE`** on the account rows it changes. SERIALIZABLE on Oracle fails with `ORA-08177: can't serialize access` under contention and needs retry loops — row locks give the same safety for this workload with predictable behaviour.
- **Statement-level atomicity**: when one statement fails (e.g. `ORA-00001` unique violation), Oracle rolls back *only that statement*; the transaction stays usable. PostgreSQL aborts the whole transaction. The idempotency "insert, catch duplicate, re-read" pattern relies on this.
- **Lock ordering**: a transfer locks two accounts. Always lock them in ascending id order or concurrent opposite-direction transfers deadlock (`ORA-00060`).
- **DDL auto-commits**: a Flyway migration that fails halfway on Oracle leaves the earlier statements applied. Keep one DDL change per migration file.
- **UUIDs**: stored as `RAW(16)`. Convert `UUID` ↔ `byte[16]` in one helper (`UuidBytes`) used by every repository.

---

## Database Schema

Oracle SQL. Applied by Flyway as user `LEDGER` (the schema owner). The application connects as `LEDGER_APP`, which is granted only what it needs — notably **no UPDATE or DELETE on `journal_lines` / `journal_entries`**.

```sql
-- Accounts (ledger perspective - balances only)
CREATE TABLE ledger_accounts (
    id                RAW(16)       DEFAULT SYS_GUID() PRIMARY KEY,
    account_id        RAW(16)       NOT NULL CONSTRAINT uq_ledger_accounts_account UNIQUE, -- Account Service id
    account_type      VARCHAR2(20)  DEFAULT 'liability' NOT NULL,
    -- asset, liability, equity, income, expense (customer deposits are liabilities of the bank)
    currency          VARCHAR2(3)   DEFAULT 'USD' NOT NULL,
    available_balance NUMBER(19,4)  DEFAULT 0 NOT NULL,
    pending_balance   NUMBER(19,4)  DEFAULT 0 NOT NULL,
    hold_balance      NUMBER(19,4)  DEFAULT 0 NOT NULL,
    total_balance     NUMBER(19,4)  DEFAULT 0 NOT NULL,
    overdraft_enabled NUMBER(1)     DEFAULT 0 NOT NULL,
    overdraft_limit   NUMBER(19,4)  DEFAULT 0 NOT NULL,
    version           NUMBER(19)    DEFAULT 0 NOT NULL,   -- Optimistic locking (checked by hand in SQL)
    status            VARCHAR2(20)  DEFAULT 'active' NOT NULL,
    created_at        TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    updated_at        TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    deleted_at        TIMESTAMP WITH TIME ZONE,           -- Soft delete only

    CONSTRAINT chk_la_type      CHECK (account_type IN ('asset','liability','equity','income','expense')),
    CONSTRAINT chk_la_status    CHECK (status IN ('active','frozen','closed')),
    CONSTRAINT chk_la_overdraft CHECK (overdraft_enabled IN (0, 1)),
    CONSTRAINT chk_la_available CHECK (available_balance >= -overdraft_limit),
    -- Balance invariant: a plain row-level CHECK — no trigger needed
    CONSTRAINT ck_ledger_accounts_invariant CHECK (available_balance = total_balance - hold_balance - pending_balance)
);

CREATE INDEX idx_ledger_accounts_status ON ledger_accounts(status);

-- Journal entries (immutable audit trail)
CREATE TABLE journal_entries (
    id              RAW(16)        DEFAULT SYS_GUID() PRIMARY KEY,
    idempotency_key VARCHAR2(255)  NOT NULL CONSTRAINT uq_je_idempotency UNIQUE,
    transaction_id  RAW(16),       -- Reference to Transaction Service
    entry_type      VARCHAR2(50)   NOT NULL,
    -- transfer, deposit, withdrawal, fee, interest, reversal, hold, release
    description     VARCHAR2(4000),
    metadata        JSON,          -- native JSON type (23ai); use CLOB + IS JSON on older versions
    status          VARCHAR2(20)   DEFAULT 'completed' NOT NULL,
    -- pending, completed, reversed
    reversal_of     RAW(16)        REFERENCES journal_entries(id),
    created_at      TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    created_by      VARCHAR2(255),

    CONSTRAINT chk_je_status CHECK (status IN ('pending','completed','reversed'))
);

-- No separate index on idempotency_key: the UNIQUE constraint already created one.
CREATE INDEX idx_journal_entries_transaction ON journal_entries(transaction_id);
CREATE INDEX idx_journal_entries_created     ON journal_entries(created_at);
CREATE INDEX idx_journal_entries_type        ON journal_entries(entry_type);

-- Journal lines (double-entry: debits and credits)
CREATE TABLE journal_lines (
    id                RAW(16)       DEFAULT SYS_GUID() PRIMARY KEY,
    journal_entry_id  RAW(16)       NOT NULL REFERENCES journal_entries(id),
    ledger_account_id RAW(16)       NOT NULL REFERENCES ledger_accounts(id),
    entry_type        VARCHAR2(10)  NOT NULL, -- 'debit' or 'credit'
    amount            NUMBER(19,4)  NOT NULL,
    currency          VARCHAR2(3)   NOT NULL,
    balance_after     NUMBER(19,4)  NOT NULL,
    created_at        TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,

    CONSTRAINT chk_jl_amount CHECK (amount > 0),
    CONSTRAINT chk_jl_type   CHECK (entry_type IN ('debit', 'credit'))
);

-- Oracle does NOT index foreign keys automatically. Unindexed FKs cause
-- table-level locks on the child when the parent is updated/deleted.
CREATE INDEX idx_journal_lines_entry   ON journal_lines(journal_entry_id);
CREATE INDEX idx_journal_lines_account ON journal_lines(ledger_account_id, created_at);

-- Balance holds (pending transactions, card authorizations)
CREATE TABLE balance_holds (
    id                RAW(16)       DEFAULT SYS_GUID() PRIMARY KEY,
    ledger_account_id RAW(16)       NOT NULL REFERENCES ledger_accounts(id),
    hold_type         VARCHAR2(50)  NOT NULL,
    -- card_authorization, pending_transfer, regulatory_hold
    amount            NUMBER(19,4)  NOT NULL,
    currency          VARCHAR2(3)   NOT NULL,
    reference_id      VARCHAR2(255),  -- External reference
    expires_at        TIMESTAMP WITH TIME ZONE,
    released_at       TIMESTAMP WITH TIME ZONE,
    status            VARCHAR2(20)  DEFAULT 'active' NOT NULL,
    -- active, released, expired, captured
    version           NUMBER(19)    DEFAULT 0 NOT NULL,
    created_at        TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,

    CONSTRAINT chk_bh_amount CHECK (amount > 0),
    CONSTRAINT chk_bh_status CHECK (status IN ('active','released','expired','captured'))
);

CREATE INDEX idx_holds_account ON balance_holds(ledger_account_id);
-- Oracle has no partial indexes. A function-based index that is NULL for
-- non-active rows gives the same effect: only active holds are indexed.
CREATE INDEX idx_holds_active_expiry ON balance_holds(
    CASE WHEN status = 'active' THEN expires_at END
);

-- Daily balance snapshots (for statements and reconciliation)
CREATE TABLE daily_balances (
    id                RAW(16)      DEFAULT SYS_GUID() PRIMARY KEY,
    ledger_account_id RAW(16)      NOT NULL REFERENCES ledger_accounts(id),
    balance_date      DATE         NOT NULL,
    opening_balance   NUMBER(19,4) NOT NULL,
    closing_balance   NUMBER(19,4) NOT NULL,
    total_debits      NUMBER(19,4) DEFAULT 0 NOT NULL,
    total_credits     NUMBER(19,4) DEFAULT 0 NOT NULL,
    transaction_count NUMBER(10)   DEFAULT 0 NOT NULL,
    created_at        TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,

    CONSTRAINT uq_daily_balance UNIQUE (ledger_account_id, balance_date)
);

-- Idempotency keys storage
CREATE TABLE idempotency_keys (
    idem_key    VARCHAR2(255) PRIMARY KEY,   -- "key" is a reserved word in some contexts; avoid it
    response    JSON          NOT NULL,
    status_code NUMBER(3)     NOT NULL,
    created_at  TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    expires_at  TIMESTAMP WITH TIME ZONE NOT NULL
);

CREATE INDEX idx_idempotency_expires ON idempotency_keys(expires_at);

-- Outbox (events are written in the same transaction as the ledger change)
CREATE TABLE ledger_outbox (
    id           RAW(16)       DEFAULT SYS_GUID() PRIMARY KEY,
    aggregate_id RAW(16)       NOT NULL,
    event_type   VARCHAR2(100) NOT NULL,
    payload      JSON          NOT NULL,
    status       VARCHAR2(20)  DEFAULT 'pending' NOT NULL,
    created_at   TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    published_at TIMESTAMP WITH TIME ZONE
);

CREATE INDEX idx_ledger_outbox_pending ON ledger_outbox(CASE WHEN status = 'pending' THEN created_at END);

-- Keep updated_at current (PL/SQL trigger — compare with the PL/pgSQL version in other services)
CREATE OR REPLACE TRIGGER trg_ledger_accounts_updated
    BEFORE UPDATE ON ledger_accounts
    FOR EACH ROW
BEGIN
    :NEW.updated_at := SYSTIMESTAMP;
END;
/

-- Journal rows are immutable, even for the schema owner
CREATE OR REPLACE TRIGGER trg_journal_lines_immutable
    BEFORE UPDATE OR DELETE ON journal_lines
BEGIN
    RAISE_APPLICATION_ERROR(-20001, 'journal_lines is append-only');
END;
/
```

> **Flyway + PL/SQL**: a trigger body contains `;`, so Flyway needs the `/` terminator on its own line (as above) to know where the block ends.

### Grants (run once, as `LEDGER`)

```sql
GRANT SELECT, INSERT, UPDATE ON ledger_accounts  TO ledger_app;
GRANT SELECT, INSERT         ON journal_entries  TO ledger_app;  -- status changes go through a reversal entry
GRANT SELECT, INSERT         ON journal_lines    TO ledger_app;  -- never UPDATE/DELETE
GRANT SELECT, INSERT, UPDATE ON balance_holds    TO ledger_app;
GRANT SELECT, INSERT, UPDATE ON daily_balances   TO ledger_app;
GRANT SELECT, INSERT, DELETE ON idempotency_keys TO ledger_app;  -- DELETE only for expired keys
GRANT SELECT, INSERT, UPDATE ON ledger_outbox    TO ledger_app;
```

> `journal_entries.status` must change to `reversed` when an entry is reversed. Either grant `UPDATE (status)` as a **column-level** grant, or derive "reversed" from the existence of a row with `reversal_of = id`. Decide and record it.

### Enforcing "every journal entry balances" in Oracle

A row-level trigger on `journal_lines` that sums `journal_lines` fails with `ORA-04091: table is mutating`. Options, from simplest to strongest:

1. **Insert all lines of an entry in a single `INSERT ALL` statement** and validate with a **compound trigger** (collect entry ids in `AFTER EACH ROW`, sum them in `AFTER STATEMENT`). Works because the entry is complete within one statement.
2. **`ON COMMIT` fast-refresh materialized view** of `SUM(debit) - SUM(credit)` per entry with `CHECK (imbalance = 0)`. The check runs at commit time — the true deferred constraint. Heavier; a good research exercise.
3. **Application check + nightly reconciliation** (always do this as well — see Reconciliation Service).

Pick one of 1 or 2, implement it on Day 8, and keep 3 regardless.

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
│   │   │       │   ├── JdbcConfig.java           # NamedParameterJdbcTemplate, tx manager tuning
│   │   │       │   ├── KafkaConfig.java
│   │   │       │   └── RedisConfig.java
│   │   │       ├── domain/                       # plain Java — no persistence annotations
│   │   │       │   ├── model/
│   │   │       │   │   ├── LedgerAccount.java
│   │   │       │   │   ├── JournalEntry.java
│   │   │       │   │   ├── JournalLine.java
│   │   │       │   │   └── BalanceHold.java
│   │   │       │   ├── vo/
│   │   │       │   │   └── Money.java          # Value Object
│   │   │       │   └── enums/
│   │   │       │       ├── EntryType.java
│   │   │       │       └── HoldStatus.java
│   │   │       ├── repository/                   # hand-written SQL, one class per table
│   │   │       │   ├── UuidBytes.java            # UUID <-> RAW(16)
│   │   │       │   ├── LedgerAccountRepository.java
│   │   │       │   ├── JournalEntryRepository.java
│   │   │       │   ├── JournalLineRepository.java
│   │   │       │   ├── BalanceHoldRepository.java
│   │   │       │   └── rawjdbc/
│   │   │       │       └── RawJdbcLedgerAccountDao.java   # Day 26 learning step, kept for reference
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
│   │   │           ├── ConcurrentModificationException.java
│   │   │           └── GlobalExceptionHandler.java
│   │   ├── proto/
│   │   │   └── ledger/v1/ledger.proto
│   │   └── resources/
│   │       ├── application.yml
│   │       └── db/
│   │           ├── migration/                    # Oracle SQL — schema
│   │           │   ├── V001__create_ledger_accounts.sql
│   │           │   ├── V002__create_journal_entries.sql
│   │           │   ├── V003__create_journal_lines.sql
│   │           │   └── V004__create_balance_holds.sql
│   │           └── grants/                       # skipped in tests (LEDGER_APP doesn't exist there)
│   │               └── V100__grants_to_ledger_app.sql
│   └── test/
│       └── java/com/yourbank/ledger/
│           ├── service/LedgerServiceTest.java
│           └── integration/LedgerRepositoryIT.java   # Testcontainers oracle-free
├── pom.xml
├── Dockerfile
└── README.md
```

### Dependencies (pom.xml excerpt)

```xml
<dependencies>
    <dependency>
        <groupId>org.springframework.boot</groupId>
        <artifactId>spring-boot-starter-web</artifactId>
    </dependency>
    <!-- DataSource + HikariCP + JdbcTemplate + DataSourceTransactionManager. NOT data-jpa. -->
    <dependency>
        <groupId>org.springframework.boot</groupId>
        <artifactId>spring-boot-starter-jdbc</artifactId>
    </dependency>
    <dependency>
        <groupId>com.oracle.database.jdbc</groupId>
        <artifactId>ojdbc11</artifactId>
        <scope>runtime</scope>
    </dependency>
    <dependency>
        <groupId>org.flywaydb</groupId>
        <artifactId>flyway-core</artifactId>
    </dependency>
    <dependency>
        <groupId>org.flywaydb</groupId>
        <artifactId>flyway-database-oracle</artifactId>
    </dependency>
    <dependency>
        <groupId>org.springframework.boot</groupId>
        <artifactId>spring-boot-starter-actuator</artifactId>
    </dependency>
    <dependency>
        <groupId>org.springframework.kafka</groupId>
        <artifactId>spring-kafka</artifactId>
    </dependency>

    <dependency>
        <groupId>org.testcontainers</groupId>
        <artifactId>oracle-free</artifactId>
        <scope>test</scope>
    </dependency>
    <dependency>
        <groupId>org.testcontainers</groupId>
        <artifactId>junit-jupiter</artifactId>
        <scope>test</scope>
    </dependency>
</dependencies>
```

### application.yml

```yaml
spring:
  application:
    name: ledger-service
  datasource:
    url: jdbc:oracle:thin:@//${DB_HOST:localhost}:${DB_PORT:1521}/FREEPDB1
    username: ${DB_USERNAME:ledger_app}      # runtime user: limited grants
    password: ${DB_PASSWORD}                  # from Vault / env — never committed
    hikari:
      maximum-pool-size: 10
      auto-commit: false                      # Spring manages commits; know why this matters
      data-source-properties:
        oracle.jdbc.implicitStatementCacheSize: 50
        defaultRowPrefetch: 100
  flyway:
    enabled: true
    user: ${FLYWAY_USER:ledger}               # schema owner runs DDL
    password: ${FLYWAY_PASSWORD}
    schemas: LEDGER
    locations: classpath:db/migration,classpath:db/grants

logging:
  level:
    org.springframework.jdbc.core.JdbcTemplate: DEBUG                 # logs every SQL statement
    org.springframework.jdbc.core.StatementCreatorUtils: TRACE        # logs bound parameters
    org.springframework.jdbc.datasource.DataSourceTransactionManager: DEBUG  # logs begin/commit/rollback

server:
  port: 8003
```

> The app connects as `LEDGER_APP` but the tables live in schema `LEDGER`. Either qualify table names (`ledger.journal_lines`), create synonyms, or run `ALTER SESSION SET CURRENT_SCHEMA = LEDGER` via Hikari's `connection-init-sql`. Pick one and know why.

### Step 0 — Raw JDBC (Day 26 learning step)

Write this once before touching `JdbcTemplate`. Everything Spring does later is a refactoring of this.

```java
// repository/rawjdbc/RawJdbcLedgerAccountDao.java
public class RawJdbcLedgerAccountDao {

    private final DataSource dataSource;

    public RawJdbcLedgerAccountDao(DataSource dataSource) {
        this.dataSource = dataSource;
    }

    public UUID createLedgerAccount(UUID accountId, String currency) throws SQLException {
        UUID id = UUID.randomUUID();
        String sql = """
            INSERT INTO ledger_accounts (id, account_id, currency)
            VALUES (?, ?, ?)
            """;

        try (Connection con = dataSource.getConnection()) {         // borrowed from the pool
            con.setAutoCommit(false);                                // begin transaction
            try (PreparedStatement ps = con.prepareStatement(sql)) { // precompiled, injection-safe
                ps.setBytes(1, UuidBytes.toBytes(id));
                ps.setBytes(2, UuidBytes.toBytes(accountId));
                ps.setString(3, currency);
                ps.executeUpdate();
                con.commit();
                return id;
            } catch (SQLException e) {
                con.rollback();                                      // undo everything since setAutoCommit(false)
                if (e.getErrorCode() == 1) {                         // ORA-00001: unique constraint violated
                    throw new DuplicateLedgerAccountException(accountId, e);
                }
                throw e;
            }
        }                                                            // close() returns the connection to the pool
    }
}
```

What `JdbcTemplate` + `@Transactional` will take over: getting/closing the connection, `setAutoCommit`, commit/rollback, closing statements, and translating `SQLException` + vendor codes into `DataAccessException` subclasses (`DuplicateKeyException` for `ORA-00001`).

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

### LedgerAccount (plain domain object)

No `@Entity`, no `@Column`, no `@Version` — persistence is the repository's job, done in SQL.

```java
// domain/model/LedgerAccount.java
package com.yourbank.ledger.domain.model;

import java.math.BigDecimal;
import java.time.Instant;
import java.util.UUID;

public class LedgerAccount {

    private UUID id;
    private UUID accountId;
    private String accountType;          // asset, liability, ...
    private String currency;
    private BigDecimal availableBalance = BigDecimal.ZERO;
    private BigDecimal pendingBalance = BigDecimal.ZERO;
    private BigDecimal holdBalance = BigDecimal.ZERO;
    private BigDecimal totalBalance = BigDecimal.ZERO;
    private boolean overdraftEnabled;
    private BigDecimal overdraftLimit = BigDecimal.ZERO;

    // Read from the row; the repository's UPDATE uses it in "WHERE version = ?".
    // Primary concurrency control is SELECT ... FOR UPDATE in LedgerAccountRepository.
    // If the version check ever fails, a non-locked code path touched this row — treat it as a bug.
    private long version;

    private String status = "active";
    private Instant createdAt;
    private Instant updatedAt;

    // getters and setters omitted for brevity
}
```

### UUID ↔ RAW(16)

```java
// repository/UuidBytes.java
public final class UuidBytes {

    private UuidBytes() {}

    public static byte[] toBytes(UUID uuid) {
        return ByteBuffer.allocate(16)
            .putLong(uuid.getMostSignificantBits())
            .putLong(uuid.getLeastSignificantBits())
            .array();
    }

    public static UUID fromBytes(byte[] bytes) {
        ByteBuffer bb = ByteBuffer.wrap(bytes);
        return new UUID(bb.getLong(), bb.getLong());
    }
}
```

### Ledger Service Core (Spring Boot)

```java
// service/LedgerService.java
package com.yourbank.ledger.service;

import com.yourbank.ledger.domain.model.*;
import com.yourbank.ledger.domain.enums.EntryType;
import com.yourbank.ledger.domain.vo.Money;
import com.yourbank.ledger.dto.request.*;
import com.yourbank.ledger.dto.result.*;
import com.yourbank.ledger.exception.*;
import com.yourbank.ledger.kafka.LedgerEventProducer;
import com.yourbank.ledger.repository.*;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;
import java.util.stream.Collectors;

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
     * Concurrency: READ COMMITTED + SELECT ... FOR UPDATE on every touched account, locked in
     * account_id order (no deadlocks). SERIALIZABLE is deliberately not used — on Oracle it
     * fails with ORA-08177 under contention.
     * The idempotency check is wrapped in a try/catch to handle the race where two
     * concurrent requests both see "key not found" and race to insert. The re-read after
     * the duplicate works on Oracle because only the failed INSERT is rolled back
     * (statement-level atomicity); on PostgreSQL the whole transaction would be aborted.
     */
    @Transactional   // READ COMMITTED (Oracle default) + explicit FOR UPDATE row locks
    public JournalEntryResult createJournalEntry(CreateJournalEntryRequest request) {
        return journalEntryRepository.findByIdempotencyKey(request.getIdempotencyKey())
            .map(JournalEntryResult::from)
            .orElseGet(() -> {
                try {
                    return doCreateJournalEntry(request);
                } catch (DuplicateKeyException e) {   // ORA-00001 on uq_je_idempotency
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
        entry.setId(UUID.randomUUID());
        entry.setIdempotencyKey(request.getIdempotencyKey());
        entry.setEntryType(request.getEntryType());
        entry.setDescription(request.getDescription());
        entry.setTransactionId(request.getTransactionId());
        entry.setStatus("completed");
        journalEntryRepository.insert(entry);   // first statement: a duplicate key fails here, before any lock

        // Lock every touched account up front, in account_id order (deadlock-free).
        List<UUID> accountIds = request.getLines().stream()
            .map(JournalLineInput::getAccountId).distinct().toList();
        Map<UUID, LedgerAccount> locked = accountRepository.findAllByAccountIdForUpdate(accountIds)
            .stream().collect(Collectors.toMap(LedgerAccount::getAccountId, a -> a));

        List<JournalLine> lines = new ArrayList<>();
        for (JournalLineInput line : request.getLines()) {
            LedgerAccount account = Optional.ofNullable(locked.get(line.getAccountId()))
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

            accountRepository.updateBalances(account);   // UPDATE ... WHERE version = ?

            JournalLine journalLine = new JournalLine();
            journalLine.setId(UUID.randomUUID());
            journalLine.setJournalEntryId(entry.getId());
            journalLine.setLedgerAccountId(account.getId());
            journalLine.setEntryType(line.getType());
            journalLine.setAmount(lineAmount.getAmount());
            journalLine.setCurrency(lineAmount.getCurrency());
            // Snapshot the available balance at the moment this line was written
            journalLine.setBalanceAfter(account.getAvailableBalance());
            lines.add(journalLine);
        }
        journalLineRepository.insertAll(lines);   // one JDBC batch

        log.info("Journal entry created: {} idempotencyKey={}", entry.getId(), request.getIdempotencyKey());
        eventProducer.publishJournalCreated(entry);
        return JournalEntryResult.from(entry);
    }

    /**
     * Reserve outgoing funds before a transfer settles.
     * Reduces available immediately; total stays unchanged until the debit journal entry runs.
     * Formula after reserve: available = total - hold - pending (pending increases).
     */
    @Transactional   // READ COMMITTED (Oracle default) + explicit FOR UPDATE row locks
    public void reservePending(UUID accountId, BigDecimal amount, String currency) {
        LedgerAccount account = accountRepository.findByAccountIdForUpdate(accountId)
            .orElseThrow(() -> new AccountNotFoundException(accountId));

        Money available = Money.of(account.getAvailableBalance(), account.getCurrency());
        Money reserve = Money.of(amount, currency);
        if (!available.isGreaterThanOrEqualTo(reserve)) {
            throw new InsufficientFundsException(accountId, reserve);
        }

        account.setAvailableBalance(account.getAvailableBalance().subtract(amount));
        account.setPendingBalance(account.getPendingBalance().add(amount));
        accountRepository.updateBalances(account);
        log.info("Reserved pending {} {} on account {}", amount, currency, accountId);
    }

    /**
     * Release a pending reservation without debiting — called on transfer failure/cancel.
     * Restores available; total was never touched.
     */
    @Transactional   // READ COMMITTED (Oracle default) + explicit FOR UPDATE row locks
    public void releasePending(UUID accountId, BigDecimal amount, String currency) {
        LedgerAccount account = accountRepository.findByAccountIdForUpdate(accountId)
            .orElseThrow(() -> new AccountNotFoundException(accountId));

        account.setAvailableBalance(account.getAvailableBalance().add(amount));
        account.setPendingBalance(account.getPendingBalance().subtract(amount));
        accountRepository.updateBalances(account);
        log.info("Released pending {} {} on account {}", amount, currency, accountId);
    }

    /**
     * Settle a pending reservation: debit total, clear pending.
     * Called after the actual debit journal entry has been created.
     * Available was already reduced at reserve time, so it stays unchanged here.
     */
    @Transactional   // READ COMMITTED (Oracle default) + explicit FOR UPDATE row locks
    public void settlePending(UUID accountId, BigDecimal amount, String currency) {
        LedgerAccount account = accountRepository.findByAccountIdForUpdate(accountId)
            .orElseThrow(() -> new AccountNotFoundException(accountId));

        account.setTotalBalance(account.getTotalBalance().subtract(amount));
        account.setPendingBalance(account.getPendingBalance().subtract(amount));
        accountRepository.updateBalances(account);
        log.info("Settled pending {} {} on account {}", amount, currency, accountId);
    }

    /**
     * Convenience method: full internal transfer via paired journal lines.
     */
    @Transactional   // READ COMMITTED (Oracle default) + explicit FOR UPDATE row locks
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

### LedgerAccountRepository (Spring JDBC, with explicit row lock)

```java
// repository/LedgerAccountRepository.java
package com.yourbank.ledger.repository;

import com.yourbank.ledger.domain.model.LedgerAccount;
import com.yourbank.ledger.exception.ConcurrentModificationException;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.jdbc.core.namedparam.MapSqlParameterSource;
import org.springframework.jdbc.core.namedparam.NamedParameterJdbcTemplate;
import org.springframework.stereotype.Repository;

import java.math.BigDecimal;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

import static com.yourbank.ledger.repository.UuidBytes.fromBytes;
import static com.yourbank.ledger.repository.UuidBytes.toBytes;

@Repository
public class LedgerAccountRepository {

    private static final String COLUMNS = """
        id, account_id, account_type, currency, available_balance, pending_balance,
        hold_balance, total_balance, overdraft_enabled, overdraft_limit, version,
        status, created_at, updated_at
        """;

    private static final RowMapper<LedgerAccount> ROW_MAPPER = (rs, rowNum) -> {
        LedgerAccount a = new LedgerAccount();
        a.setId(fromBytes(rs.getBytes("id")));
        a.setAccountId(fromBytes(rs.getBytes("account_id")));
        a.setAccountType(rs.getString("account_type"));
        a.setCurrency(rs.getString("currency"));
        a.setAvailableBalance(rs.getBigDecimal("available_balance"));
        a.setPendingBalance(rs.getBigDecimal("pending_balance"));
        a.setHoldBalance(rs.getBigDecimal("hold_balance"));
        a.setTotalBalance(rs.getBigDecimal("total_balance"));
        a.setOverdraftEnabled(rs.getInt("overdraft_enabled") == 1);
        a.setOverdraftLimit(rs.getBigDecimal("overdraft_limit"));
        a.setVersion(rs.getLong("version"));
        a.setStatus(rs.getString("status"));
        a.setCreatedAt(rs.getTimestamp("created_at").toInstant());
        a.setUpdatedAt(rs.getTimestamp("updated_at").toInstant());
        return a;
    };

    private final NamedParameterJdbcTemplate jdbc;

    public LedgerAccountRepository(NamedParameterJdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    public void insert(LedgerAccount a) {
        jdbc.update("""
            INSERT INTO ledger_accounts (id, account_id, account_type, currency)
            VALUES (:id, :accountId, :accountType, :currency)
            """, new MapSqlParameterSource()
                .addValue("id", toBytes(a.getId()))
                .addValue("accountId", toBytes(a.getAccountId()))
                .addValue("accountType", a.getAccountType())
                .addValue("currency", a.getCurrency()));
        // ORA-00001 on account_id surfaces as DuplicateKeyException — the caller treats it as idempotent success.
    }

    public Optional<LedgerAccount> findByAccountId(UUID accountId) {
        return jdbc.query(
                "SELECT " + COLUMNS + " FROM ledger_accounts WHERE account_id = :accountId",
                new MapSqlParameterSource("accountId", toBytes(accountId)), ROW_MAPPER)
            .stream().findFirst();
    }

    /**
     * Row lock held until the surrounding transaction commits or rolls back.
     * A second transaction calling this for the same account blocks here.
     * Must be called inside @Transactional — outside it, the lock is released immediately (auto-commit).
     */
    public Optional<LedgerAccount> findByAccountIdForUpdate(UUID accountId) {
        return jdbc.query(
                "SELECT " + COLUMNS + " FROM ledger_accounts WHERE account_id = :accountId FOR UPDATE WAIT 5",
                new MapSqlParameterSource("accountId", toBytes(accountId)), ROW_MAPPER)
            .stream().findFirst();
    }

    /**
     * Locks several accounts in a deterministic order (by account_id) so two transfers
     * in opposite directions cannot deadlock (ORA-00060).
     */
    public List<LedgerAccount> findAllByAccountIdForUpdate(List<UUID> accountIds) {
        List<byte[]> ids = accountIds.stream().sorted().map(UuidBytes::toBytes).toList();
        return jdbc.query(
                "SELECT " + COLUMNS + " FROM ledger_accounts WHERE account_id IN (:ids) ORDER BY account_id FOR UPDATE WAIT 5",
                new MapSqlParameterSource("ids", ids), ROW_MAPPER);
    }

    /** Optimistic check by hand: 0 rows updated means the row changed since we read it. */
    public void updateBalances(LedgerAccount a) {
        int rows = jdbc.update("""
            UPDATE ledger_accounts
               SET available_balance = :available,
                   pending_balance   = :pending,
                   hold_balance      = :hold,
                   total_balance     = :total,
                   version           = version + 1
             WHERE id = :id
               AND version = :version
            """, new MapSqlParameterSource()
                .addValue("available", a.getAvailableBalance())
                .addValue("pending", a.getPendingBalance())
                .addValue("hold", a.getHoldBalance())
                .addValue("total", a.getTotalBalance())
                .addValue("id", toBytes(a.getId()))
                .addValue("version", a.getVersion()));
        if (rows == 0) {
            throw new ConcurrentModificationException("ledger_accounts", a.getId());
        }
        a.setVersion(a.getVersion() + 1);
    }

    public List<LedgerAccount> findAll() {
        return jdbc.query("SELECT " + COLUMNS + " FROM ledger_accounts WHERE deleted_at IS NULL", ROW_MAPPER);
    }
}
```

> `FOR UPDATE WAIT 5` raises `ORA-30006` after 5 seconds instead of blocking forever. Spring translates it to `CannotAcquireLockException`; map it to a retryable 503.

### JournalEntryRepository / JournalLineRepository (excerpt)

```java
// repository/JournalLineRepository.java
@Repository
public class JournalLineRepository {

    private final NamedParameterJdbcTemplate jdbc;

    public JournalLineRepository(NamedParameterJdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    /** All lines of one entry in one round trip — JDBC batching. */
    public void insertAll(List<JournalLine> lines) {
        SqlParameterSource[] batch = lines.stream()
            .map(l -> new MapSqlParameterSource()
                .addValue("id", toBytes(l.getId()))
                .addValue("entryId", toBytes(l.getJournalEntryId()))
                .addValue("accountId", toBytes(l.getLedgerAccountId()))
                .addValue("type", l.getEntryType().dbValue())
                .addValue("amount", l.getAmount())
                .addValue("currency", l.getCurrency())
                .addValue("balanceAfter", l.getBalanceAfter()))
            .toArray(SqlParameterSource[]::new);

        jdbc.batchUpdate("""
            INSERT INTO journal_lines
                (id, journal_entry_id, ledger_account_id, entry_type, amount, currency, balance_after)
            VALUES (:id, :entryId, :accountId, :type, :amount, :currency, :balanceAfter)
            """, batch);
    }

    public BigDecimal computeRunningBalance(UUID ledgerAccountId) {
        return jdbc.queryForObject("""
            SELECT NVL(SUM(CASE WHEN entry_type = 'credit' THEN amount ELSE -amount END), 0)
              FROM journal_lines
             WHERE ledger_account_id = :id
            """, new MapSqlParameterSource("id", toBytes(ledgerAccountId)), BigDecimal.class);
    }
}
```

`JournalEntryRepository` follows the same shape: `insert(JournalEntry)` and `findByIdempotencyKey(String)`.

### HoldService (Spring Boot)

```java
// service/HoldService.java
package com.yourbank.ledger.service;

import com.yourbank.ledger.domain.model.*;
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
    @Transactional   // READ COMMITTED (Oracle default) + explicit FOR UPDATE row locks
    public HoldResult placeHold(PlaceHoldRequest request) {
        LedgerAccount account = accountRepository
            .findByAccountIdForUpdate(request.getAccountId())
            .orElseThrow(() -> new AccountNotFoundException(request.getAccountId()));

        Money available = Money.of(account.getAvailableBalance(), account.getCurrency());
        Money holdAmount = Money.of(request.getAmount(), request.getCurrency());

        if (!available.isGreaterThanOrEqualTo(holdAmount)) {
            throw new InsufficientFundsException(request.getAccountId(), holdAmount);
        }

        // Update denormalized hold_balance and available_balance together
        account.setAvailableBalance(account.getAvailableBalance().subtract(holdAmount.getAmount()));
        account.setHoldBalance(account.getHoldBalance().add(holdAmount.getAmount()));
        accountRepository.updateBalances(account);

        BalanceHold hold = new BalanceHold();
        hold.setId(UUID.randomUUID());
        hold.setLedgerAccountId(account.getId());
        hold.setHoldType(request.getHoldType());
        hold.setAmount(holdAmount.getAmount());
        hold.setCurrency(holdAmount.getCurrency());
        hold.setReferenceId(request.getReferenceId());
        hold.setExpiresAt(request.getExpiresAt());
        hold.setStatus(HoldStatus.ACTIVE);
        holdRepository.insert(hold);

        log.info("Hold placed: {} amount={} account={}", hold.getId(), holdAmount, request.getAccountId());
        eventProducer.publishHoldCreated(hold, account);
        return HoldResult.from(hold, account);
    }

    /**
     * Release a hold: restores available_balance and decrements hold_balance.
     * total_balance is NOT changed.
     */
    @Transactional   // READ COMMITTED (Oracle default) + explicit FOR UPDATE row locks
    public HoldResult releaseHold(UUID holdId) {
        // Lock the hold row too: two concurrent capture/release calls must not both see ACTIVE
        BalanceHold hold = holdRepository.findByIdForUpdate(holdId)
            .orElseThrow(() -> new HoldNotFoundException(holdId));

        if (hold.getStatus() != HoldStatus.ACTIVE) {
            throw new InvalidHoldStateException(holdId, hold.getStatus());
        }

        LedgerAccount account = accountRepository
            .findByIdForUpdate(hold.getLedgerAccountId())
            .orElseThrow(() -> new AccountNotFoundException(hold.getLedgerAccountId()));

        account.setAvailableBalance(account.getAvailableBalance().add(hold.getAmount()));
        account.setHoldBalance(account.getHoldBalance().subtract(hold.getAmount()));
        accountRepository.updateBalances(account);

        hold.setStatus(HoldStatus.RELEASED);
        hold.setReleasedAt(Instant.now());
        holdRepository.updateStatus(hold);

        log.info("Hold released: {} account={}", holdId, account.getAccountId());
        eventProducer.publishHoldReleased(hold, account);
        return HoldResult.from(hold, account);
    }

    /**
     * Capture a hold: create a debit journal entry for capture_amount,
     * then release any remainder back to available.
     * This is the only path that reduces total_balance for a hold operation.
     */
    @Transactional   // READ COMMITTED (Oracle default) + explicit FOR UPDATE row locks
    public CaptureHoldResult captureHold(UUID holdId, BigDecimal captureAmount, String description) {
        // Lock the hold row too: two concurrent capture/release calls must not both see ACTIVE
        BalanceHold hold = holdRepository.findByIdForUpdate(holdId)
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
            .findByIdForUpdate(hold.getLedgerAccountId())
            .orElseThrow(() -> new AccountNotFoundException(hold.getLedgerAccountId()));

        BigDecimal remainder = held.getAmount().subtract(captureAmount);

        // Debit the captured amount from total (available was already reduced at hold time)
        account.setTotalBalance(account.getTotalBalance().subtract(captureAmount));
        // Reduce hold_balance by the full hold amount
        account.setHoldBalance(account.getHoldBalance().subtract(held.getAmount()));
        // Release the remainder back to available
        account.setAvailableBalance(account.getAvailableBalance().add(remainder));
        accountRepository.updateBalances(account);

        hold.setStatus(HoldStatus.CAPTURED);
        hold.setReleasedAt(Instant.now());
        holdRepository.updateStatus(hold);

        log.info("Hold captured: {} captureAmount={} released={}", holdId, captureAmount, remainder);
        eventProducer.publishHoldCaptured(hold, account, captureAmount, remainder);
        return CaptureHoldResult.from(hold, account, captureAmount, remainder);
    }

}
```

### HoldExpiryJob (separate bean — on purpose)

```java
// service/HoldExpiryJob.java
@Slf4j
@Component
@RequiredArgsConstructor
public class HoldExpiryJob {

    private final BalanceHoldRepository holdRepository;
    private final HoldService holdService;   // a different bean => calls go through the @Transactional proxy

    /**
     * Runs every 5 minutes. Each expiry is its own transaction via HoldService.releaseHold(),
     * so one bad hold cannot roll back the others.
     *
     * Why not a method inside HoldService? `this.releaseHold()` bypasses Spring's proxy,
     * so @Transactional is silently ignored. With `auto-commit: false` on the pool, the
     * UPDATEs would never be committed and Hikari would roll them back on connection return.
     */
    @Scheduled(fixedDelay = 300_000)
    public void expireStaleHolds() {
        List<UUID> expired = holdRepository.findExpiredActiveHoldIds(Instant.now());
        log.info("Expiring {} stale holds", expired.size());
        for (UUID holdId : expired) {
            try {
                holdService.releaseHold(holdId);
                log.info("Expired hold: {}", holdId);
            } catch (Exception e) {
                log.error("Failed to expire hold {}: {}", holdId, e.getMessage(), e);
            }
        }
    }
}
```

### BalanceHoldRepository (Spring JDBC, excerpt)

```java
// repository/BalanceHoldRepository.java
@Repository
public class BalanceHoldRepository {

    private final NamedParameterJdbcTemplate jdbc;

    public BalanceHoldRepository(NamedParameterJdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    public Optional<BalanceHold> findByIdForUpdate(UUID holdId) {
        return jdbc.query("SELECT * FROM balance_holds WHERE id = :id FOR UPDATE WAIT 5",
                new MapSqlParameterSource("id", toBytes(holdId)), ROW_MAPPER)
            .stream().findFirst();
    }

    /** The CASE expression matches the function-based index idx_holds_active_expiry exactly. */
    public List<UUID> findExpiredActiveHoldIds(Instant now) {
        return jdbc.query("""
            SELECT id FROM balance_holds
             WHERE CASE WHEN status = 'active' THEN expires_at END <= :now
             FETCH FIRST 500 ROWS ONLY
            """, new MapSqlParameterSource("now", Timestamp.from(now)),
            (rs, i) -> fromBytes(rs.getBytes("id")));
    }

    public BigDecimal sumActiveHolds(UUID ledgerAccountId) {
        return jdbc.queryForObject("""
            SELECT NVL(SUM(amount), 0) FROM balance_holds
             WHERE ledger_account_id = :id AND status = 'active'
            """, new MapSqlParameterSource("id", toBytes(ledgerAccountId)), BigDecimal.class);
    }

    // insert(BalanceHold) and updateStatus(BalanceHold) — UPDATE ... SET status, released_at,
    // version = version + 1 WHERE id = :id AND version = :version — follow the LedgerAccountRepository pattern.
}
```

Add to `LedgerAccountRepository`: `findByIdForUpdate(UUID id)` — same as `findByAccountIdForUpdate` but `WHERE id = :id`.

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
        List<LedgerAccount> accounts = accountRepository.findAll();   // fine for a learning dataset; see Day 33 exercise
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
        BigDecimal computedHold = holdRepository.sumActiveHolds(account.getId());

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

Uses `JournalLineRepository.computeRunningBalance(...)` and `BalanceHoldRepository.sumActiveHolds(...)` shown above.

> **Day 33 exercise**: this per-account loop issues 2 queries per account. Rewrite reconciliation as **one** set-based query (`GROUP BY ledger_account_id` over `journal_lines`, joined to `ledger_accounts`, `WHERE` stored ≠ computed) and compare the timing on 1M lines.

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

Handled by `SELECT ... FOR UPDATE WAIT 5` in `LedgerAccountRepository.findByAccountIdForUpdate`
(and `findAllByAccountIdForUpdate`, which locks in `account_id` order to avoid `ORA-00060` deadlocks).
The `version` check in `updateBalances` and the `ck_ledger_accounts_invariant` CHECK constraint are last-resort
catches for any code path that bypasses the service layer.

```sql
-- If two transactions debit the same account concurrently, the second blocks on this row lock
-- until the first commits. It then reads the committed balance and proceeds correctly.
-- Plain SELECTs from other sessions are NOT blocked — they read the last committed version (undo).
SELECT ... FROM ledger_accounts WHERE account_id = :accountId FOR UPDATE WAIT 5
```

### 2. Prevent Negative Balances

Three-layer defence: application check → DB constraint → DB invariant constraint.

```java
// Layer 1 — application (LedgerService)
if (!available.isGreaterThanOrEqualTo(lineAmount)) {
    throw new InsufficientFundsException(accountId, lineAmount);
}

// Layer 2 — database constraint
// CONSTRAINT positive_available CHECK (available_balance >= 0)

// Layer 3 — balance invariant, row-level CHECK on every INSERT/UPDATE
// CONSTRAINT ck_ledger_accounts_invariant CHECK (available_balance = total_balance - hold_balance - pending_balance)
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

Handled by `HoldExpiryJob.expireStaleHolds()` — a `@Scheduled` method in a **separate bean** that runs every 5 minutes.
Each expiry calls `HoldService.releaseHold()` through the Spring proxy, which updates both `balance_holds` and
`ledger_accounts.hold_balance` in the same transaction, so they can never drift. (Calling it via `this` would
skip `@Transactional` — see the comment in `HoldExpiryJob`.)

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
        - name: DB_HOST            # Oracle runs outside the cluster (roadmap Day 94)
          valueFrom:
            secretKeyRef:
              name: ledger-db-secrets
              key: host
        - name: DB_USERNAME        # LEDGER_APP — runtime user with limited grants
          valueFrom:
            secretKeyRef:
              name: ledger-db-secrets
              key: username
        - name: DB_PASSWORD
          valueFrom:
            secretKeyRef:
              name: ledger-db-secrets
              key: password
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

