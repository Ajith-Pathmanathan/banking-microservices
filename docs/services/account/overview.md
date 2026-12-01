# Account Service

## Overview

The Account Service manages the lifecycle of bank accounts. It handles account creation, status management, KYC verification, and account settings. This service owns the business logic around accounts but delegates balance management to the Ledger Service.

> **Tech Choice: Spring Boot + native Hibernate (no Spring Data)** — see ADR-010 in `DECISION.md`
> 
> Account Service is built with Spring Boot because:
> - Complex business rules for account types and KYC levels
> - Rich validation requirements benefit from Jakarta Validation
> - Integration with external KYC providers
> - Flexible account type configurations
>
> It uses **Hibernate directly** (`SessionFactory` / `Session`) instead of Spring Data JPA because this is the service where ORM behaviour matters most and is worth seeing: entity states, dirty checking, flush timing, `@Version` optimistic locking on concurrent PATCHes, lazy loading and N+1 on joint-account holders, and the first-level cache. With no generated repositories, every query and every session interaction is code you write.

---

## Responsibilities

| Responsibility | Description |
|----------------|-------------|
| **Account Creation** | Open new accounts with proper validation |
| **Account Types** | Manage different account types (checking, savings, etc.) |
| **Account Status** | Handle active, frozen, closed states |
| **KYC Management** | Track verification levels and requirements |
| **Account Settings** | Preferences, limits, notifications |
| **Account Closure** | Handle account closure workflow |
| **Account Linking** | Link multiple accounts for a user |
| **Beneficiaries** | Manage saved beneficiaries/payees |

---

## Tech Stack

| Component | Technology |
|-----------|------------|
| **Language** | Java 21+ |
| **Framework** | Spring Boot 3.2+ |
| **Database** | PostgreSQL 15 (`accounts_db`) |
| **ORM** | Hibernate ORM 6 — native `Session` API, **no Spring Data JPA** |
| **Session / Tx wiring** | Spring `LocalSessionFactoryBean` + `HibernateTransactionManager` (configured by hand) |
| **Connection pool** | HikariCP (via `spring-boot-starter-jdbc`) |
| **Cache** | Redis (Spring Data Redis) |
| **Validation** | Jakarta Validation |
| **API Docs** | SpringDoc OpenAPI |
| **gRPC** | grpc-spring-boot-starter |
| **Migrations** | Flyway |
| **Lombok** | For boilerplate reduction |

---

## Database Schema

```sql
-- Account types configuration
CREATE TABLE account_types (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    code VARCHAR(50) UNIQUE NOT NULL,
    name VARCHAR(100) NOT NULL,
    description TEXT,
    currency VARCHAR(3) NOT NULL DEFAULT 'USD',
    
    -- Features
    interest_bearing BOOLEAN DEFAULT FALSE,
    interest_rate DECIMAL(5, 4) DEFAULT 0,
    minimum_balance DECIMAL(19, 4) DEFAULT 0,
    monthly_fee DECIMAL(19, 4) DEFAULT 0,
    
    -- Limits
    daily_transfer_limit DECIMAL(19, 4),
    monthly_transfer_limit DECIMAL(19, 4),
    single_transfer_limit DECIMAL(19, 4),
    
    -- Requirements
    min_kyc_level VARCHAR(20) DEFAULT 'basic',
    min_age INT DEFAULT 18,
    
    is_active BOOLEAN DEFAULT TRUE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

INSERT INTO account_types (code, name, currency, daily_transfer_limit, monthly_transfer_limit) VALUES
    ('checking', 'Checking Account', 'USD', 10000, 50000),
    ('savings', 'Savings Account', 'USD', 5000, 25000),
    ('premium_checking', 'Premium Checking', 'USD', 50000, 200000),
    ('business', 'Business Account', 'USD', 100000, 500000);

-- Accounts
CREATE TABLE accounts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    account_number VARCHAR(20) UNIQUE NOT NULL,
    user_id UUID NOT NULL,  -- Reference to IAM Service
    account_type_id UUID NOT NULL REFERENCES account_types(id),
    
    -- Display info
    nickname VARCHAR(100),
    
    -- Status
    status VARCHAR(20) NOT NULL DEFAULT 'pending_activation',
    -- pending_activation, active, frozen, dormant, closing, closed
    status_reason TEXT,
    status_changed_at TIMESTAMP WITH TIME ZONE,
    status_changed_by UUID,
    
    -- Dates
    opened_at TIMESTAMP WITH TIME ZONE,
    closed_at TIMESTAMP WITH TIME ZONE,
    last_activity_at TIMESTAMP WITH TIME ZONE,
    
    -- Settings
    settings JSONB DEFAULT '{}',
    
    -- Flags
    is_primary BOOLEAN DEFAULT FALSE,
    overdraft_enabled BOOLEAN DEFAULT FALSE,
    overdraft_limit DECIMAL(19, 4) DEFAULT 0,
    
    -- Optimistic locking (mapped with @Version) and soft delete (never hard-delete accounts)
    version BIGINT NOT NULL DEFAULT 0,
    deleted_at TIMESTAMP WITH TIME ZONE,
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    
    CONSTRAINT valid_status CHECK (status IN
        ('pending_activation', 'active', 'frozen', 'dormant', 'closing', 'closed'))
);

CREATE INDEX idx_accounts_user ON accounts(user_id);
CREATE INDEX idx_accounts_number ON accounts(account_number);
CREATE INDEX idx_accounts_status ON accounts(status);
CREATE INDEX idx_accounts_type ON accounts(account_type_id);

-- Account number sequence
CREATE SEQUENCE account_number_seq START 1000000000;

-- Beneficiaries (saved payees)
CREATE TABLE beneficiaries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL,
    
    -- Beneficiary info
    name VARCHAR(200) NOT NULL,
    nickname VARCHAR(100),
    
    -- Internal beneficiary
    account_id UUID REFERENCES accounts(id),
    
    -- External beneficiary
    bank_name VARCHAR(200),
    routing_number VARCHAR(20),
    account_number_encrypted VARCHAR(255),
    account_type VARCHAR(20), -- checking, savings
    
    beneficiary_type VARCHAR(20) NOT NULL,
    -- internal, domestic_ach, wire, international
    
    -- Verification
    is_verified BOOLEAN DEFAULT FALSE,
    verified_at TIMESTAMP WITH TIME ZONE,
    
    -- Usage tracking
    last_used_at TIMESTAMP WITH TIME ZONE,
    use_count INT DEFAULT 0,
    
    status VARCHAR(20) DEFAULT 'active',
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_beneficiaries_user ON beneficiaries(user_id);

-- Account documents (for KYC)
CREATE TABLE account_documents (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id UUID NOT NULL REFERENCES accounts(id),
    user_id UUID NOT NULL,
    
    document_type VARCHAR(50) NOT NULL,
    -- identity_proof, address_proof, tax_document
    document_name VARCHAR(255),
    file_path VARCHAR(500),
    file_size INT,
    mime_type VARCHAR(100),
    
    verification_status VARCHAR(20) DEFAULT 'pending',
    -- pending, verified, rejected
    verified_at TIMESTAMP WITH TIME ZONE,
    verified_by UUID,
    rejection_reason TEXT,
    
    expires_at DATE,
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_documents_account ON account_documents(account_id);

-- Account activity log
CREATE TABLE account_activity_log (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id UUID NOT NULL REFERENCES accounts(id),
    activity_type VARCHAR(50) NOT NULL,
    -- status_change, settings_update, document_upload, etc.
    description TEXT,
    old_value JSONB,
    new_value JSONB,
    performed_by UUID,
    ip_address INET,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_activity_account ON account_activity_log(account_id);
CREATE INDEX idx_activity_created ON account_activity_log(created_at);

-- Joint account holders
CREATE TABLE account_holders (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id UUID NOT NULL REFERENCES accounts(id),
    user_id UUID NOT NULL,
    role VARCHAR(20) NOT NULL DEFAULT 'holder',
    -- primary, holder, authorized_user
    permissions JSONB DEFAULT '{"view": true, "transact": true, "manage": false}',
    added_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    added_by UUID,
    
    UNIQUE(account_id, user_id)
);

CREATE INDEX idx_holders_account ON account_holders(account_id);
CREATE INDEX idx_holders_user ON account_holders(user_id);

-- Outbox table for reliable event delivery (Transactional Outbox Pattern)
-- Rows are written in the same DB transaction as the business change,
-- then delivered by a background worker. Ensures no event is lost even if
-- the service crashes between the DB commit and the Kafka publish.
CREATE TABLE account_outbox (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    aggregate_id UUID NOT NULL,       -- account_id or beneficiary_id
    aggregate_type VARCHAR(50) NOT NULL,  -- 'account', 'beneficiary'
    event_type VARCHAR(100) NOT NULL,
    payload JSONB NOT NULL,
    status VARCHAR(20) NOT NULL DEFAULT 'pending',
    -- pending, published, failed
    retry_count INT NOT NULL DEFAULT 0,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    published_at TIMESTAMP WITH TIME ZONE
);

CREATE INDEX idx_outbox_status_created ON account_outbox(status, created_at)
    WHERE status = 'pending';
```

---

## REST API Specification

### Base URL
```
https://api.yourbank.com/v1
```

### Account Endpoints

#### POST /accounts
Create a new account.

**Request:**
```json
{
  "account_type": "checking",
  "nickname": "My Main Account",
  "currency": "USD",
  "is_primary": true
}
```

**Response (201 Created):**
```json
{
  "data": {
    "account_id": "acc_123456789",
    "account_number": "1234567890",
    "account_type": {
      "code": "checking",
      "name": "Checking Account"
    },
    "nickname": "My Main Account",
    "currency": "USD",
    "status": "pending_activation",
    "is_primary": true,
    "balance": {
      "available": "0.00",
      "pending": "0.00",
      "hold": "0.00",
      "total": "0.00"
    },
    "created_at": "2024-01-15T10:30:00Z"
  },
  "meta": {
    "message": "Account created. Please complete verification to activate."
  }
}
```

**Error Responses:**
| Status | Code | Description |
|--------|------|-------------|
| 400 | INVALID_ACCOUNT_TYPE | Account type doesn't exist |
| 403 | KYC_REQUIRED | User needs higher KYC level |
| 409 | MAX_ACCOUNTS_REACHED | Maximum accounts limit reached |
| 422 | AGE_REQUIREMENT | User doesn't meet age requirement |

---

#### GET /accounts
List user's accounts.

**Response (200 OK):**
```json
{
  "data": {
    "accounts": [
      {
        "account_id": "acc_123456789",
        "account_number": "****7890",
        "account_type": {
          "code": "checking",
          "name": "Checking Account"
        },
        "nickname": "My Main Account",
        "currency": "USD",
        "status": "active",
        "is_primary": true,
        "balance": {
          "available": "1500.00",
          "pending": "100.00",
          "hold": "0.00",
          "total": "1600.00"
        },
        "opened_at": "2024-01-15T10:30:00Z"
      },
      {
        "account_id": "acc_987654321",
        "account_number": "****4321",
        "account_type": {
          "code": "savings",
          "name": "Savings Account"
        },
        "nickname": "Emergency Fund",
        "currency": "USD",
        "status": "active",
        "is_primary": false,
        "balance": {
          "available": "5000.00",
          "pending": "0.00",
          "hold": "0.00",
          "total": "5000.00"
        },
        "opened_at": "2024-01-20T14:00:00Z"
      }
    ]
  }
}
```

---

#### GET /accounts/{account_id}
Get account details.

**Response (200 OK):**
```json
{
  "data": {
    "account_id": "acc_123456789",
    "account_number": "1234567890",
    "account_type": {
      "code": "checking",
      "name": "Checking Account",
      "features": {
        "interest_bearing": false,
        "minimum_balance": "0.00",
        "monthly_fee": "0.00"
      }
    },
    "nickname": "My Main Account",
    "currency": "USD",
    "status": "active",
    "is_primary": true,
    "balance": {
      "available": "1500.00",
      "pending": "100.00",
      "hold": "50.00",
      "total": "1650.00"
    },
    "limits": {
      "daily_transfer": {
        "limit": "10000.00",
        "used": "500.00",
        "remaining": "9500.00"
      },
      "monthly_transfer": {
        "limit": "50000.00",
        "used": "2000.00",
        "remaining": "48000.00"
      }
    },
    "settings": {
      "notifications": {
        "low_balance_alert": true,
        "low_balance_threshold": "100.00",
        "transaction_alerts": true
      }
    },
    "overdraft": {
      "enabled": false,
      "limit": "0.00"
    },
    "opened_at": "2024-01-15T10:30:00Z",
    "last_activity_at": "2024-01-20T15:30:00Z"
  }
}
```

---

#### PATCH /accounts/{account_id}
Update account settings.

**Request:**
```json
{
  "nickname": "Primary Checking",
  "settings": {
    "notifications": {
      "low_balance_alert": true,
      "low_balance_threshold": "200.00"
    }
  }
}
```

**Response (200 OK):**
```json
{
  "data": {
    "account_id": "acc_123456789",
    "nickname": "Primary Checking",
    "settings": {
      "notifications": {
        "low_balance_alert": true,
        "low_balance_threshold": "200.00",
        "transaction_alerts": true
      }
    },
    "updated_at": "2024-01-20T16:00:00Z"
  }
}
```

---

#### POST /accounts/{account_id}/activate
Activate a pending account.

**Response (200 OK):**
```json
{
  "data": {
    "account_id": "acc_123456789",
    "status": "active",
    "activated_at": "2024-01-15T10:35:00Z"
  }
}
```

---

#### POST /accounts/{account_id}/freeze
Freeze an account (admin or compliance).

**Request:**
```json
{
  "reason": "Suspicious activity detected"
}
```

**Response (200 OK):**
```json
{
  "data": {
    "account_id": "acc_123456789",
    "status": "frozen",
    "status_reason": "Suspicious activity detected",
    "frozen_at": "2024-01-20T10:00:00Z"
  }
}
```

---

#### POST /accounts/{account_id}/close
Request account closure.

**Request:**
```json
{
  "reason": "No longer needed",
  "transfer_remaining_to": "acc_987654321"
}
```

**Response (202 Accepted):**
```json
{
  "data": {
    "account_id": "acc_123456789",
    "status": "closing",
    "remaining_balance": "150.00",
    "transfer_to": "acc_987654321",
    "estimated_closure": "2024-01-22T00:00:00Z",
    "message": "Account will be closed after pending transactions settle"
  }
}
```

---

### Beneficiary Endpoints

#### POST /beneficiaries
Add a new beneficiary.

**Request:**
```json
{
  "name": "Jane Doe",
  "nickname": "Jane",
  "beneficiary_type": "internal",
  "account_id": "acc_987654321"
}
```

**Response (201 Created):**
```json
{
  "data": {
    "beneficiary_id": "ben_123456789",
    "name": "Jane Doe",
    "nickname": "Jane",
    "beneficiary_type": "internal",
    "account": {
      "account_id": "acc_987654321",
      "account_number": "****4321"
    },
    "is_verified": true,
    "created_at": "2024-01-15T10:30:00Z"
  }
}
```

**External Beneficiary Request:**
```json
{
  "name": "External Vendor",
  "nickname": "Vendor",
  "beneficiary_type": "domestic_ach",
  "bank_name": "Chase Bank",
  "routing_number": "021000021",
  "account_number": "123456789",
  "account_type": "checking"
}
```

---

#### GET /beneficiaries
List beneficiaries.

**Response (200 OK):**
```json
{
  "data": {
    "beneficiaries": [
      {
        "beneficiary_id": "ben_123456789",
        "name": "Jane Doe",
        "nickname": "Jane",
        "beneficiary_type": "internal",
        "account": {
          "account_id": "acc_987654321",
          "account_number": "****4321"
        },
        "is_verified": true,
        "last_used_at": "2024-01-18T14:00:00Z",
        "use_count": 5
      },
      {
        "beneficiary_id": "ben_987654321",
        "name": "External Vendor",
        "nickname": "Vendor",
        "beneficiary_type": "domestic_ach",
        "bank_name": "Chase Bank",
        "account_number": "****6789",
        "is_verified": true,
        "last_used_at": "2024-01-10T09:00:00Z",
        "use_count": 2
      }
    ]
  }
}
```

---

#### DELETE /beneficiaries/{beneficiary_id}
Remove a beneficiary.

**Response (204 No Content)**

---

### Account Types Endpoint

#### GET /account-types
List available account types.

**Response (200 OK):**
```json
{
  "data": {
    "account_types": [
      {
        "code": "checking",
        "name": "Checking Account",
        "description": "Everyday banking with no minimum balance",
        "currency": "USD",
        "features": {
          "interest_bearing": false,
          "minimum_balance": "0.00",
          "monthly_fee": "0.00"
        },
        "limits": {
          "daily_transfer": "10000.00",
          "monthly_transfer": "50000.00"
        },
        "requirements": {
          "min_kyc_level": "basic",
          "min_age": 18
        }
      },
      {
        "code": "savings",
        "name": "Savings Account",
        "description": "Earn interest on your savings",
        "currency": "USD",
        "features": {
          "interest_bearing": true,
          "interest_rate": "0.0250",
          "minimum_balance": "100.00",
          "monthly_fee": "0.00"
        },
        "limits": {
          "daily_transfer": "5000.00",
          "monthly_transfer": "25000.00"
        },
        "requirements": {
          "min_kyc_level": "basic",
          "min_age": 18
        }
      }
    ]
  }
}
```

---

## gRPC Service Definition

```protobuf
// account/v1/account.proto
syntax = "proto3";

package account.v1;

option java_package = "com.yourbank.account.grpc";
option java_outer_classname = "AccountProto";
option java_multiple_files = true;

import "google/protobuf/timestamp.proto";

service AccountService {
  // Get account by ID
  rpc GetAccount(GetAccountRequest) returns (GetAccountResponse);
  
  // Get accounts by user ID
  rpc GetUserAccounts(GetUserAccountsRequest) returns (GetUserAccountsResponse);
  
  // Validate account ownership
  rpc ValidateOwnership(ValidateOwnershipRequest) returns (ValidateOwnershipResponse);
  
  // Create account (internal)
  rpc CreateAccount(CreateAccountRequest) returns (CreateAccountResponse);
  
  // Update account status
  rpc UpdateAccountStatus(UpdateAccountStatusRequest) returns (UpdateAccountStatusResponse);
}

message Account {
  string id = 1;
  string account_number = 2;
  string user_id = 3;
  string account_type = 4;
  string nickname = 5;
  string currency = 6;
  string status = 7;
  bool is_primary = 8;
  google.protobuf.Timestamp opened_at = 9;
}

message GetAccountRequest {
  string account_id = 1;
}

message GetAccountResponse {
  Account account = 1;
}

message GetUserAccountsRequest {
  string user_id = 1;
  string status = 2;  // Optional filter
}

message GetUserAccountsResponse {
  repeated Account accounts = 1;
}

message ValidateOwnershipRequest {
  string account_id = 1;
  string user_id = 2;
}

message ValidateOwnershipResponse {
  bool is_owner = 1;
  string role = 2;  // primary, holder, authorized_user
  repeated string permissions = 3;
}

message CreateAccountRequest {
  string user_id = 1;
  string account_type = 2;
  string currency = 3;
  string nickname = 4;
}

message CreateAccountResponse {
  Account account = 1;
}

message UpdateAccountStatusRequest {
  string account_id = 1;
  string new_status = 2;
  string reason = 3;
  string updated_by = 4;
}

message UpdateAccountStatusResponse {
  Account account = 1;
}
```

---

## Java Implementation Examples

### Account Entity

```java
// domain/entity/Account.java
package com.yourbank.account.domain.entity;

import com.yourbank.account.domain.enums.AccountStatus;
import jakarta.persistence.*;
import lombok.*;
import org.hibernate.annotations.JdbcTypeCode;
import org.hibernate.annotations.SQLRestriction;
import org.hibernate.type.SqlTypes;

import java.math.BigDecimal;
import java.time.Instant;
import java.util.UUID;

// jakarta.persistence annotations are Hibernate's native mapping too — "no Spring Data"
// does not mean "no annotations". What changes is who opens sessions and runs queries: you.
@Entity
@Table(name = "accounts")
@SQLRestriction("deleted_at IS NULL")   // soft-deleted rows are invisible to every query
@Getter
@Setter
@NoArgsConstructor
@AllArgsConstructor
@Builder
public class Account {

    @Id
    @GeneratedValue(strategy = GenerationType.UUID)
    private UUID id;

    @Column(name = "account_number", unique = true, nullable = false)
    private String accountNumber;

    @Column(name = "user_id", nullable = false)
    private UUID userId;

    @ManyToOne(fetch = FetchType.LAZY)
    @JoinColumn(name = "account_type_id", nullable = false)
    private AccountType accountType;

    @Column
    private String nickname;

    @Enumerated(EnumType.STRING)
    @Column(nullable = false)
    @Builder.Default
    private AccountStatus status = AccountStatus.PENDING_ACTIVATION;

    @Column(name = "status_reason")
    private String statusReason;

    @Column(name = "status_changed_at")
    private Instant statusChangedAt;

    @Column(name = "is_primary")
    @Builder.Default
    private Boolean isPrimary = false;

    @Column(name = "overdraft_enabled")
    @Builder.Default
    private Boolean overdraftEnabled = false;

    @Column(name = "overdraft_limit")
    @Builder.Default
    private BigDecimal overdraftLimit = BigDecimal.ZERO;

    @JdbcTypeCode(SqlTypes.JSON)
    @Column(columnDefinition = "jsonb")
    @Builder.Default
    private AccountSettings settings = new AccountSettings();

    @Column(name = "opened_at")
    private Instant openedAt;

    @Column(name = "closed_at")
    private Instant closedAt;

    @Column(name = "last_activity_at")
    private Instant lastActivityAt;

    // Hibernate adds "AND version = ?" to every UPDATE and increments it.
    // 0 rows updated => StaleObjectStateException / OptimisticLockException => map to 409.
    @Version
    private Long version;

    @Column(name = "deleted_at")
    private Instant deletedAt;

    @Column(name = "created_at")
    @Builder.Default
    private Instant createdAt = Instant.now();

    @Column(name = "updated_at")
    @Builder.Default
    private Instant updatedAt = Instant.now();

    @PreUpdate
    public void preUpdate() {
        this.updatedAt = Instant.now();
    }
}
```

### Account Status Enum

```java
// domain/enums/AccountStatus.java
package com.yourbank.account.domain.enums;

public enum AccountStatus {
    PENDING_ACTIVATION,
    ACTIVE,
    FROZEN,
    DORMANT,
    CLOSING,
    CLOSED
}
```

### Account Settings (JSONB)

```java
// domain/entity/AccountSettings.java
package com.yourbank.account.domain.entity;

import lombok.*;
import java.math.BigDecimal;

@Getter
@Setter
@NoArgsConstructor
@AllArgsConstructor
@Builder
public class AccountSettings {
    
    @Builder.Default
    private NotificationSettings notifications = new NotificationSettings();
}

@Getter
@Setter
@NoArgsConstructor
@AllArgsConstructor
@Builder
class NotificationSettings {
    
    @Builder.Default
    private Boolean lowBalanceAlert = true;
    
    @Builder.Default
    private BigDecimal lowBalanceThreshold = new BigDecimal("100.00");
    
    @Builder.Default
    private Boolean transactionAlerts = true;
}
```

### Account Repository

### HibernateConfig (hand-wired — this replaces Spring Data's auto-configuration)

```java
// config/HibernateConfig.java
package com.yourbank.account.config;

import org.hibernate.SessionFactory;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.orm.hibernate5.HibernateTransactionManager;   // see note below
import org.springframework.orm.hibernate5.LocalSessionFactoryBean;
import org.springframework.transaction.annotation.EnableTransactionManagement;

import javax.sql.DataSource;
import java.util.Properties;

@Configuration
@EnableTransactionManagement
public class HibernateConfig {

    @Bean
    public LocalSessionFactoryBean sessionFactory(DataSource dataSource) {   // DataSource = HikariCP from spring-boot-starter-jdbc
        LocalSessionFactoryBean factory = new LocalSessionFactoryBean();
        factory.setDataSource(dataSource);
        factory.setPackagesToScan("com.yourbank.account.domain.entity");

        Properties props = new Properties();
        props.put("hibernate.hbm2ddl.auto", "validate");          // Flyway owns the schema
        props.put("hibernate.show_sql", "true");                  // learning: see every statement
        props.put("hibernate.format_sql", "true");
        props.put("hibernate.generate_statistics", "true");       // count queries in tests (N+1)
        props.put("hibernate.jdbc.batch_size", "50");
        props.put("hibernate.order_inserts", "true");
        props.put("hibernate.order_updates", "true");
        factory.setHibernateProperties(props);
        return factory;
    }

    @Bean
    public HibernateTransactionManager transactionManager(SessionFactory sessionFactory) {
        // Binds a Session to the thread for each @Transactional method; flushes + commits at the end
        return new HibernateTransactionManager(sessionFactory);
    }
}
```

> **Version note**: in Spring Framework 6.x (Spring Boot 3.x) the native-Hibernate support classes live in `org.springframework.orm.hibernate5` even though they work with Hibernate 6 — the package name is historical. Newer Spring generations move/deprecate this package, so check the Javadoc for your exact version before copying imports.
>
> **Startup order**: `hbm2ddl.auto=validate` needs the tables to exist, so Flyway must migrate before the `SessionFactory` is built. If startup fails with "missing table", make the `sessionFactory` bean `@DependsOn("flywayInitializer")` — and understand why Spring Data's auto-configuration normally did this for you.

### Account Repository (native Hibernate Session)

```java
// repository/AccountRepository.java
package com.yourbank.account.repository;

import com.yourbank.account.domain.entity.Account;
import com.yourbank.account.domain.enums.AccountStatus;
import org.hibernate.Session;
import org.hibernate.SessionFactory;
import org.springframework.stereotype.Repository;

import java.util.List;
import java.util.Optional;
import java.util.UUID;

@Repository
public class AccountRepository {

    private final SessionFactory sessionFactory;

    public AccountRepository(SessionFactory sessionFactory) {
        this.sessionFactory = sessionFactory;
    }

    // Only works inside @Transactional: HibernateTransactionManager bound this Session to the thread.
    private Session session() {
        return sessionFactory.getCurrentSession();
    }

    /** transient -> managed. The INSERT is issued at flush time, not here. */
    public void persist(Account account) {
        session().persist(account);
    }

    /** First-level cache: a second find() for the same id in one transaction issues no SQL. */
    public Optional<Account> findById(UUID id) {
        return Optional.ofNullable(session().find(Account.class, id));
    }

    public Optional<Account> findByAccountNumber(String accountNumber) {
        return session().createSelectionQuery(
                "from Account a where a.accountNumber = :number", Account.class)
            .setParameter("number", accountNumber)
            .uniqueResultOptional();
    }

    /** JOIN FETCH loads the LAZY accountType in the same query — no N+1 when mapping to DTOs. */
    public List<Account> findByUserId(UUID userId) {
        return session().createSelectionQuery("""
                from Account a
                join fetch a.accountType
                where a.userId = :userId
                order by a.openedAt
                """, Account.class)
            .setParameter("userId", userId)
            .getResultList();
    }

    public List<Account> findByUserIdAndStatus(UUID userId, AccountStatus status) {
        return session().createSelectionQuery(
                "from Account a where a.userId = :userId and a.status = :status", Account.class)
            .setParameter("userId", userId)
            .setParameter("status", status)
            .getResultList();
    }

    public long countByUserId(UUID userId) {
        return session().createSelectionQuery(
                "select count(a) from Account a where a.userId = :userId", Long.class)
            .setParameter("userId", userId)
            .getSingleResult();
    }

    public Optional<Account> findPrimaryAccountByUserId(UUID userId) {
        return session().createSelectionQuery(
                "from Account a where a.userId = :userId and a.isPrimary = true", Account.class)
            .setParameter("userId", userId)
            .uniqueResultOptional();
    }

    public boolean existsByAccountNumber(String accountNumber) {
        return findByAccountNumber(accountNumber).isPresent();
    }
}
```

> There is no `update()` or `save()` for existing accounts. Load the entity, change it, and let the transaction commit — Hibernate's **dirty checking** compares it with the snapshot taken at load time and issues the `UPDATE ... WHERE id = ? AND version = ?` at flush.

### AccountHolderRepository

```java
// repository/AccountHolderRepository.java
package com.yourbank.account.repository;

import org.hibernate.SessionFactory;
import org.springframework.stereotype.Repository;

import java.util.UUID;

@Repository
public class AccountHolderRepository {

    private final SessionFactory sessionFactory;

    public AccountHolderRepository(SessionFactory sessionFactory) {
        this.sessionFactory = sessionFactory;
    }

    public boolean existsByAccountIdAndUserId(UUID accountId, UUID userId) {
        return sessionFactory.getCurrentSession().createSelectionQuery("""
                select count(h) from AccountHolder h
                where h.accountId = :accountId and h.userId = :userId
                """, Long.class)
            .setParameter("accountId", accountId)
            .setParameter("userId", userId)
            .getSingleResult() > 0;
    }

    /** Native SQL through Hibernate — needed for the PostgreSQL jsonb operator. */
    public boolean hasPermission(UUID accountId, UUID userId, String permission) {
        Boolean result = sessionFactory.getCurrentSession().createNativeQuery("""
                SELECT (permissions->>:permission)::boolean
                FROM account_holders
                WHERE account_id = :accountId AND user_id = :userId
                """, Boolean.class)
            .setParameter("permission", permission)
            .setParameter("accountId", accountId)
            .setParameter("userId", userId)
            .uniqueResult();
        return Boolean.TRUE.equals(result);
    }
}
```

### Account Service

```java
// service/AccountService.java
package com.yourbank.account.service;

import com.yourbank.account.domain.entity.Account;
import com.yourbank.account.domain.entity.AccountOutboxEvent;
import com.yourbank.account.domain.entity.AccountType;
import com.yourbank.account.domain.enums.AccountStatus;
import com.yourbank.account.dto.request.CloseAccountRequest;
import com.yourbank.account.dto.request.CreateAccountRequest;
import com.yourbank.account.dto.response.AccountClosureResponse;
import com.yourbank.account.dto.response.AccountDetailResponse;
import com.yourbank.account.dto.response.AccountResponse;
import com.yourbank.account.exception.*;
import com.yourbank.account.grpc.client.IamGrpcClient;
import com.yourbank.account.grpc.client.LedgerGrpcClient;
import com.yourbank.account.repository.AccountHolderRepository;
import com.yourbank.account.repository.AccountOutboxRepository;
import com.yourbank.account.repository.AccountRepository;
import com.yourbank.account.repository.AccountTypeRepository;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Instant;
import java.util.List;
import java.util.UUID;

@Service
@Transactional
@RequiredArgsConstructor
@Slf4j
public class AccountService {

    private static final int MAX_ACCOUNTS_PER_USER = 10;

    private final AccountRepository accountRepository;
    private final AccountTypeRepository accountTypeRepository;
    private final AccountHolderRepository accountHolderRepository;
    private final AccountOutboxRepository outboxRepository;
    private final LedgerGrpcClient ledgerClient;
    private final IamGrpcClient iamClient;
    private final AccountNumberGenerator accountNumberGenerator;

    /**
     * Creates an account and immediately enqueues ledger provisioning and event publishing
     * via the Transactional Outbox. Both the account row and the outbox row are written
     * in the same DB transaction, so no event is lost even if the service crashes before
     * the outbox worker runs.
     */
    public AccountResponse createAccount(UUID userId, CreateAccountRequest request) {
        var user = iamClient.getUser(userId);

        AccountType accountType = accountTypeRepository.findByCode(request.getAccountType())
            .orElseThrow(() -> new AccountTypeNotFoundException(request.getAccountType()));

        if (!isKycSufficient(user.getKycLevel(), accountType.getMinKycLevel())) {
            throw new InsufficientKycException(accountType.getMinKycLevel(), user.getKycLevel());
        }

        long existingCount = accountRepository.countByUserId(userId);
        if (existingCount >= MAX_ACCOUNTS_PER_USER) {
            throw new MaxAccountsReachedException();
        }

        Account account = Account.builder()
            .accountNumber(accountNumberGenerator.generate())
            .userId(userId)
            .accountType(accountType)
            .nickname(request.getNickname())
            .isPrimary(request.getIsPrimary() != null ? request.getIsPrimary() : (existingCount == 0))
            .build();

        accountRepository.persist(account);   // transient -> managed; INSERT happens at flush
        Account savedAccount = account;

        // Write ledger-provision and event-publish commands to the outbox in the same
        // transaction as the account save. A background OutboxWorker delivers them reliably.
        outboxRepository.persist(AccountOutboxEvent.provisionLedger(savedAccount));
        outboxRepository.persist(AccountOutboxEvent.accountCreated(savedAccount));

        log.info("Account created: {} for user: {}", savedAccount.getId(), userId);
        return AccountResponse.from(savedAccount);
    }

    public AccountResponse activateAccount(UUID accountId) {
        Account account = getAccountOrThrow(accountId);

        if (account.getStatus() != AccountStatus.PENDING_ACTIVATION) {
            throw new InvalidAccountStateException(
                account.getStatus(), AccountStatus.PENDING_ACTIVATION);
        }

        account.setStatus(AccountStatus.ACTIVE);
        account.setStatusChangedAt(Instant.now());
        account.setOpenedAt(Instant.now());

        // No save(): the account is managed — dirty checking issues the UPDATE (with version check) at flush
        Account savedAccount = account;
        outboxRepository.persist(AccountOutboxEvent.accountActivated(savedAccount));
        return AccountResponse.from(savedAccount);
    }

    /**
     * Freezes an account. Caller MUST hold COMPLIANCE, ADMIN, or SUPPORT role —
     * enforced by @PreAuthorize on the controller. This service method trusts that
     * the authorization check has already passed and records the operator.
     */
    public AccountResponse freezeAccount(UUID accountId, String reason, UUID frozenBy) {
        Account account = getAccountOrThrow(accountId);

        if (account.getStatus() == AccountStatus.CLOSED) {
            throw new InvalidAccountStateException("Cannot freeze a closed account");
        }

        account.setStatus(AccountStatus.FROZEN);
        account.setStatusReason(reason);
        account.setStatusChangedAt(Instant.now());

        Account savedAccount = account;   // managed entity — UPDATE issued at flush
        logActivity(accountId, "status_change", frozenBy, reason);
        outboxRepository.persist(AccountOutboxEvent.accountFrozen(savedAccount, reason));
        return AccountResponse.from(savedAccount);
    }

    @Transactional(readOnly = true)
    public AccountDetailResponse getAccountWithBalance(UUID accountId) {
        Account account = getAccountOrThrow(accountId);
        var balance = ledgerClient.getBalance(accountId);
        var limitsUsage = getLimitsUsage(account);
        return AccountDetailResponse.from(account, balance, limitsUsage);
    }

    @Transactional(readOnly = true)
    public List<AccountResponse> getUserAccounts(UUID userId) {
        return accountRepository.findByUserId(userId)
            .stream()
            .map(AccountResponse::from)
            .toList();
    }

    /**
     * Validates that userId is the primary owner OR a holder in account_holders.
     * Supports joint accounts with authorized secondary holders.
     */
    public void validateOwnership(UUID accountId, UUID userId) {
        Account account = getAccountOrThrow(accountId);
        boolean isPrimary = account.getUserId().equals(userId);
        boolean isHolder  = accountHolderRepository.existsByAccountIdAndUserId(accountId, userId);
        if (!isPrimary && !isHolder) {
            throw new AccountNotOwnedException(accountId, userId);
        }
    }

    /**
     * Validates that the user has transact permission on the account.
     * Used by transfer/payment flows where view-only holders must be rejected.
     */
    public void validateTransactPermission(UUID accountId, UUID userId) {
        Account account = getAccountOrThrow(accountId);
        boolean isPrimary = account.getUserId().equals(userId);
        if (isPrimary) return;

        boolean canTransact = accountHolderRepository
            .hasPermission(accountId, userId, "transact");
        if (!canTransact) {
            throw new AccountNotOwnedException(accountId, userId);
        }
    }

    public AccountClosureResponse initiateAccountClosure(UUID accountId, CloseAccountRequest request) {
        Account account = getAccountOrThrow(accountId);

        if (account.getStatus() == AccountStatus.CLOSED
                || account.getStatus() == AccountStatus.CLOSING) {
            throw new InvalidAccountStateException("Account is already closing or closed");
        }

        account.setStatus(AccountStatus.CLOSING);
        account.setStatusReason(request.getReason());
        account.setStatusChangedAt(Instant.now());

        Account savedAccount = account;   // managed entity — UPDATE issued at flush
        outboxRepository.persist(AccountOutboxEvent.accountClosing(savedAccount, request.getTransferRemainingTo()));
        return AccountClosureResponse.from(savedAccount, request.getTransferRemainingTo());
    }

    private Account getAccountOrThrow(UUID accountId) {
        return accountRepository.findById(accountId)
            .orElseThrow(() -> new AccountNotFoundException(accountId));
    }

    private boolean isKycSufficient(String userKycLevel, String requiredKycLevel) {
        // KYC levels: none < basic < enhanced < full
        List<String> levels = List.of("none", "basic", "enhanced", "full");
        return levels.indexOf(userKycLevel) >= levels.indexOf(requiredKycLevel);
    }

    private void logActivity(UUID accountId, String activityType, UUID performedBy, String description) {
        // Persisted to account_activity_log via ActivityLogService
    }

    private LimitsUsage getLimitsUsage(Account account) {
        return new LimitsUsage();
    }
}
```

### AccountOutboxEvent Entity

```java
// domain/entity/AccountOutboxEvent.java
package com.yourbank.account.domain.entity;

import jakarta.persistence.*;
import lombok.*;
import org.hibernate.annotations.JdbcTypeCode;
import org.hibernate.type.SqlTypes;
import java.time.Instant;
import java.util.Map;
import java.util.UUID;

@Entity
@Table(name = "account_outbox")
@Getter @Setter @NoArgsConstructor @AllArgsConstructor @Builder
public class AccountOutboxEvent {

    @Id
    @GeneratedValue(strategy = GenerationType.UUID)
    private UUID id;

    @Column(name = "aggregate_id", nullable = false)
    private UUID aggregateId;

    @Column(name = "aggregate_type", nullable = false)
    private String aggregateType;

    @Column(name = "event_type", nullable = false)
    private String eventType;

    // Without @JdbcTypeCode, Hibernate binds a varchar and PostgreSQL rejects it for a jsonb column
    @JdbcTypeCode(SqlTypes.JSON)
    @Column(columnDefinition = "jsonb", nullable = false)
    private String payload;

    @Column(nullable = false)
    @Builder.Default
    private String status = "pending";

    @Column(name = "retry_count")
    @Builder.Default
    private int retryCount = 0;

    @Column(name = "created_at")
    @Builder.Default
    private Instant createdAt = Instant.now();

    @Column(name = "published_at")
    private Instant publishedAt;

    public static AccountOutboxEvent provisionLedger(Account account) {
        return AccountOutboxEvent.builder()
            .aggregateId(account.getId())
            .aggregateType("account")
            .eventType("ledger.provision")
            .payload("""
                {"account_id":"%s","currency":"%s"}
                """.formatted(account.getId(), account.getAccountType().getCurrency()).strip())
            .build();
    }

    public static AccountOutboxEvent accountCreated(Account account) {
        return AccountOutboxEvent.builder()
            .aggregateId(account.getId())
            .aggregateType("account")
            .eventType("account.created")
            .payload("""
                {"account_id":"%s","user_id":"%s","account_type":"%s"}
                """.formatted(account.getId(), account.getUserId(),
                              account.getAccountType().getCode()).strip())
            .build();
    }

    public static AccountOutboxEvent accountActivated(Account account) {
        return AccountOutboxEvent.builder()
            .aggregateId(account.getId()).aggregateType("account")
            .eventType("account.activated")
            .payload("{\"account_id\":\"%s\"}".formatted(account.getId()))   // a text block cannot be single-line
            .build();
    }

    public static AccountOutboxEvent accountFrozen(Account account, String reason) {
        return AccountOutboxEvent.builder()
            .aggregateId(account.getId()).aggregateType("account")
            .eventType("account.frozen")
            .payload("""
                {"account_id":"%s","reason":"%s"}
                """.formatted(account.getId(), reason).strip())
            .build();
    }

    public static AccountOutboxEvent accountClosing(Account account, UUID transferTo) {
        return AccountOutboxEvent.builder()
            .aggregateId(account.getId()).aggregateType("account")
            .eventType("account.closing")
            .payload("""
                {"account_id":"%s","transfer_to":"%s"}
                """.formatted(account.getId(), transferTo).strip())
            .build();
    }
}
```

### OutboxWorker

```java
// service/OutboxWorker.java
package com.yourbank.account.service;

import com.yourbank.account.domain.entity.AccountOutboxEvent;
import com.yourbank.account.grpc.client.LedgerGrpcClient;
import com.yourbank.account.kafka.AccountEventProducer;
import com.yourbank.account.repository.AccountOutboxRepository;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Transactional;

import java.time.Instant;
import java.util.List;

@Slf4j
@Component
@RequiredArgsConstructor
public class OutboxWorker {

    private static final int MAX_RETRIES = 5;

    private final AccountOutboxRepository outboxRepository;
    private final LedgerGrpcClient ledgerClient;
    private final AccountEventProducer eventProducer;

    @Scheduled(fixedDelay = 5_000)
    @Transactional
    public void processPendingEvents() {
        List<AccountOutboxEvent> pending = outboxRepository.findPendingBatch(50);
        for (AccountOutboxEvent event : pending) {
            try {
                dispatch(event);
                event.setStatus("published");
                event.setPublishedAt(Instant.now());
            } catch (Exception e) {
                log.error("Outbox dispatch failed for event {}: {}", event.getId(), e.getMessage());
                event.setRetryCount(event.getRetryCount() + 1);
                if (event.getRetryCount() >= MAX_RETRIES) {
                    event.setStatus("failed");
                    log.error("Outbox event {} permanently failed after {} retries",
                        event.getId(), MAX_RETRIES);
                }
            }
            // No save(): rows returned by the native query are managed entities — changes flush at commit
        }
    }

    private void dispatch(AccountOutboxEvent event) {
        switch (event.getEventType()) {
            case "ledger.provision" -> ledgerClient.createAccount(
                event.getAggregateId(), extractCurrency(event.getPayload()));
            case "account.created",
                 "account.activated",
                 "account.frozen",
                 "account.closing" -> eventProducer.publish(event.getEventType(),
                    event.getAggregateId().toString(), event.getPayload());
            default -> log.warn("Unknown outbox event type: {}", event.getEventType());
        }
    }

    private String extractCurrency(String payload) {
        // Simple extraction — replace with Jackson in production
        return payload.contains("USD") ? "USD" : "USD";
    }
}
```

`AccountOutboxRepository`:
```java
@Repository
public class AccountOutboxRepository {

    private final SessionFactory sessionFactory;

    public AccountOutboxRepository(SessionFactory sessionFactory) {
        this.sessionFactory = sessionFactory;
    }

    public void persist(AccountOutboxEvent event) {
        sessionFactory.getCurrentSession().persist(event);
    }

    /** Native query mapped to the entity: the returned rows are managed and row-locked. */
    public List<AccountOutboxEvent> findPendingBatch(int limit) {
        return sessionFactory.getCurrentSession().createNativeQuery("""
                SELECT * FROM account_outbox
                WHERE status = 'pending'
                ORDER BY created_at ASC
                LIMIT :limit
                FOR UPDATE SKIP LOCKED
                """, AccountOutboxEvent.class)
            .setParameter("limit", limit)
            .getResultList();
    }
}
```

> **Note on `FOR UPDATE SKIP LOCKED`**: This prevents multiple OutboxWorker instances
> (in a horizontally scaled deployment) from processing the same event row simultaneously.
> Each pod picks a non-overlapping batch.

### Account Controller

```java
// controller/AccountController.java
package com.yourbank.account.controller;

import com.yourbank.account.dto.request.CloseAccountRequest;
import com.yourbank.account.dto.request.CreateAccountRequest;
import com.yourbank.account.dto.request.UpdateAccountRequest;
import com.yourbank.account.dto.response.*;
import com.yourbank.account.security.AuthContext;
import com.yourbank.account.service.AccountService;
import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.*;

import java.util.UUID;

@RestController
@RequestMapping("/v1/accounts")
@RequiredArgsConstructor
@Tag(name = "Accounts", description = "Account management endpoints")
public class AccountController {

    private final AccountService accountService;
    private final AuthContext authContext;

    @PostMapping
    @ResponseStatus(HttpStatus.CREATED)
    @Operation(summary = "Create a new account")
    public ApiResponse<AccountResponse> createAccount(
            @Valid @RequestBody CreateAccountRequest request
    ) {
        UUID userId = authContext.currentUserId();
        AccountResponse account = accountService.createAccount(userId, request);
        return ApiResponse.success(account, "Account created successfully");
    }

    @GetMapping
    @Operation(summary = "List user's accounts")
    public ApiResponse<AccountListResponse> listAccounts() {
        UUID userId = authContext.currentUserId();
        var accounts = accountService.getUserAccounts(userId);
        return ApiResponse.success(new AccountListResponse(accounts));
    }

    @GetMapping("/{accountId}")
    @Operation(summary = "Get account details")
    public ApiResponse<AccountDetailResponse> getAccount(
            @PathVariable UUID accountId
    ) {
        UUID userId = authContext.currentUserId();
        accountService.validateOwnership(accountId, userId);
        AccountDetailResponse account = accountService.getAccountWithBalance(accountId);
        return ApiResponse.success(account);
    }

    @PatchMapping("/{accountId}")
    @Operation(summary = "Update account settings")
    public ApiResponse<AccountResponse> updateAccount(
            @PathVariable UUID accountId,
            @Valid @RequestBody UpdateAccountRequest request
    ) {
        UUID userId = authContext.currentUserId();
        accountService.validateOwnership(accountId, userId);
        AccountResponse account = accountService.updateAccount(accountId, request);
        return ApiResponse.success(account);
    }

    @PostMapping("/{accountId}/activate")
    @Operation(summary = "Activate a pending account")
    public ApiResponse<AccountResponse> activateAccount(
            @PathVariable UUID accountId
    ) {
        UUID userId = authContext.currentUserId();
        accountService.validateOwnership(accountId, userId);
        AccountResponse account = accountService.activateAccount(accountId);
        return ApiResponse.success(account);
    }

    @PostMapping("/{accountId}/freeze")
    @PreAuthorize("hasAnyRole('COMPLIANCE', 'ADMIN', 'SUPPORT')")
    @Operation(summary = "Freeze an account (compliance/admin only)")
    public ApiResponse<AccountResponse> freezeAccount(
            @PathVariable UUID accountId,
            @Valid @RequestBody FreezeAccountRequest request
    ) {
        UUID operatorId = authContext.currentUserId();
        AccountResponse account = accountService.freezeAccount(accountId, request.getReason(), operatorId);
        return ApiResponse.success(account);
    }

    @PostMapping("/{accountId}/close")
    @ResponseStatus(HttpStatus.ACCEPTED)
    @Operation(summary = "Request account closure")
    public ApiResponse<AccountClosureResponse> closeAccount(
            @PathVariable UUID accountId,
            @Valid @RequestBody CloseAccountRequest request
    ) {
        UUID userId = authContext.currentUserId();
        accountService.validateOwnership(accountId, userId);
        AccountClosureResponse response = accountService.initiateAccountClosure(accountId, request);
        return ApiResponse.success(response);
    }
}
```

### DTOs

```java
// dto/request/CreateAccountRequest.java
package com.yourbank.account.dto.request;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;
import lombok.Data;

@Data
public class CreateAccountRequest {

    @NotBlank(message = "Account type is required")
    private String accountType;

    @Size(max = 100, message = "Nickname must be at most 100 characters")
    private String nickname;

    private String currency;

    private Boolean isPrimary;
}

// dto/response/AccountResponse.java
package com.yourbank.account.dto.response;

import com.yourbank.account.domain.entity.Account;
import com.yourbank.account.domain.enums.AccountStatus;
import lombok.Builder;
import lombok.Data;

import java.time.Instant;
import java.util.UUID;

@Data
@Builder
public class AccountResponse {

    private UUID accountId;
    private String accountNumber;
    private AccountTypeDto accountType;
    private String nickname;
    private String currency;
    private AccountStatus status;
    private Boolean isPrimary;
    private Instant createdAt;
    private Instant openedAt;

    public static AccountResponse from(Account account) {
        return AccountResponse.builder()
                .accountId(account.getId())
                .accountNumber(maskAccountNumber(account.getAccountNumber()))
                .accountType(AccountTypeDto.from(account.getAccountType()))
                .nickname(account.getNickname())
                .currency(account.getAccountType().getCurrency())
                .status(account.getStatus())
                .isPrimary(account.getIsPrimary())
                .createdAt(account.getCreatedAt())
                .openedAt(account.getOpenedAt())
                .build();
    }

    private static String maskAccountNumber(String accountNumber) {
        if (accountNumber == null || accountNumber.length() < 4) {
            return "****";
        }
        return "****" + accountNumber.substring(accountNumber.length() - 4);
    }
}

// dto/response/ApiResponse.java
package com.yourbank.account.dto.response;

import com.fasterxml.jackson.annotation.JsonInclude;
import lombok.Builder;
import lombok.Data;

import java.time.Instant;

@Data
@Builder
@JsonInclude(JsonInclude.Include.NON_NULL)
public class ApiResponse<T> {

    private T data;
    private Meta meta;

    @Data
    @Builder
    public static class Meta {
        private String requestId;
        private String message;
        private Instant timestamp;
    }

    public static <T> ApiResponse<T> success(T data) {
        return ApiResponse.<T>builder()
                .data(data)
                .meta(Meta.builder()
                        .timestamp(Instant.now())
                        .build())
                .build();
    }

    public static <T> ApiResponse<T> success(T data, String message) {
        return ApiResponse.<T>builder()
                .data(data)
                .meta(Meta.builder()
                        .message(message)
                        .timestamp(Instant.now())
                        .build())
                .build();
    }
}
```

### Exception Handling

```java
// exception/AccountNotFoundException.java
package com.yourbank.account.exception;

import java.util.UUID;

public class AccountNotFoundException extends RuntimeException {
    public AccountNotFoundException(UUID accountId) {
        super("Account not found: " + accountId);
    }
}

// exception/GlobalExceptionHandler.java
package com.yourbank.account.exception;

import com.yourbank.account.dto.response.ErrorResponse;
import lombok.extern.slf4j.Slf4j;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;

@RestControllerAdvice
@Slf4j
public class GlobalExceptionHandler {

    @ExceptionHandler(AccountNotFoundException.class)
    public ResponseEntity<ErrorResponse> handleAccountNotFound(AccountNotFoundException ex) {
        log.warn("Account not found: {}", ex.getMessage());
        return ResponseEntity
                .status(HttpStatus.NOT_FOUND)
                .body(ErrorResponse.of("ACCOUNT_NOT_FOUND", ex.getMessage()));
    }

    @ExceptionHandler(InsufficientKycException.class)
    public ResponseEntity<ErrorResponse> handleInsufficientKyc(InsufficientKycException ex) {
        return ResponseEntity
                .status(HttpStatus.FORBIDDEN)
                .body(ErrorResponse.of("KYC_REQUIRED", ex.getMessage()));
    }

    @ExceptionHandler(MaxAccountsReachedException.class)
    public ResponseEntity<ErrorResponse> handleMaxAccountsReached(MaxAccountsReachedException ex) {
        return ResponseEntity
                .status(HttpStatus.CONFLICT)
                .body(ErrorResponse.of("MAX_ACCOUNTS_REACHED", "Maximum number of accounts reached"));
    }

    @ExceptionHandler(InvalidAccountStateException.class)
    public ResponseEntity<ErrorResponse> handleInvalidState(InvalidAccountStateException ex) {
        return ResponseEntity
                .status(HttpStatus.UNPROCESSABLE_ENTITY)
                .body(ErrorResponse.of("INVALID_ACCOUNT_STATE", ex.getMessage()));
    }

    @ExceptionHandler(MethodArgumentNotValidException.class)
    public ResponseEntity<ErrorResponse> handleValidation(MethodArgumentNotValidException ex) {
        String message = ex.getBindingResult().getFieldErrors().stream()
                .map(error -> error.getField() + ": " + error.getDefaultMessage())
                .findFirst()
                .orElse("Validation failed");
        return ResponseEntity
                .status(HttpStatus.BAD_REQUEST)
                .body(ErrorResponse.of("VALIDATION_ERROR", message));
    }

    @ExceptionHandler(Exception.class)
    public ResponseEntity<ErrorResponse> handleGeneral(Exception ex) {
        log.error("Unexpected error", ex);
        return ResponseEntity
                .status(HttpStatus.INTERNAL_SERVER_ERROR)
                .body(ErrorResponse.of("INTERNAL_ERROR", "An unexpected error occurred"));
    }
}
```

### Kafka Event Producer

```java
// kafka/AccountEventProducer.java
package com.yourbank.account.kafka;

import com.yourbank.account.domain.entity.Account;
import com.yourbank.account.kafka.event.AccountCreatedEvent;
import com.yourbank.account.kafka.event.AccountFrozenEvent;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.stereotype.Component;

import java.time.Instant;
import java.util.UUID;

@Component
@RequiredArgsConstructor
@Slf4j
public class AccountEventProducer {

    private static final String TOPIC = "banking.account.events";

    private final KafkaTemplate<String, Object> kafkaTemplate;

    public void publishAccountCreated(Account account) {
        var event = AccountCreatedEvent.builder()
                .eventId(UUID.randomUUID().toString())
                .eventType("account.created")
                .timestamp(Instant.now())
                .accountId(account.getId().toString())
                .userId(account.getUserId().toString())
                .accountType(account.getAccountType().getCode())
                .currency(account.getAccountType().getCurrency())
                .build();

        kafkaTemplate.send(TOPIC, account.getId().toString(), event)
                .whenComplete((result, ex) -> {
                    if (ex != null) {
                        log.error("Failed to publish account.created event", ex);
                    } else {
                        log.info("Published account.created event for account: {}", account.getId());
                    }
                });
    }

    public void publishAccountActivated(Account account) {
        // Similar implementation
    }

    public void publishAccountFrozen(Account account, String reason) {
        var event = AccountFrozenEvent.builder()
                .eventId(UUID.randomUUID().toString())
                .eventType("account.frozen")
                .timestamp(Instant.now())
                .accountId(account.getId().toString())
                .reason(reason)
                .build();

        kafkaTemplate.send(TOPIC, account.getId().toString(), event);
    }
}
```

### Application Configuration

```yaml
# application.yml
spring:
  application:
    name: account-service

  datasource:
    url: jdbc:postgresql://localhost:5432/accounts_db
    username: ${DB_USERNAME:postgres}
    password: ${DB_PASSWORD:postgres}
    driver-class-name: org.postgresql.Driver

  # No spring.jpa.* block: Spring Data JPA is not on the classpath.
  # Hibernate is configured in HibernateConfig (hbm2ddl.auto=validate, show_sql, statistics).
  # The dialect is detected from the JDBC connection metadata.

  flyway:
    enabled: true
    locations: classpath:db/migration

  data:
    redis:
      host: ${REDIS_HOST:localhost}
      port: ${REDIS_PORT:6379}

  kafka:
    bootstrap-servers: ${KAFKA_SERVERS:localhost:9092}
    producer:
      key-serializer: org.apache.kafka.common.serialization.StringSerializer
      value-serializer: org.springframework.kafka.support.serializer.JsonSerializer

logging:
  level:
    org.hibernate.SQL: DEBUG                         # every statement Hibernate sends
    org.hibernate.orm.jdbc.bind: TRACE               # bound parameter values
    org.hibernate.stat: DEBUG                        # per-session statistics (query counts)
    org.springframework.orm.hibernate5.HibernateTransactionManager: DEBUG   # begin / flush / commit

server:
  port: 8002

grpc:
  server:
    port: 9002
  client:
    ledger-service:
      address: static://localhost:9003
      negotiationType: plaintext
    iam-service:
      address: static://localhost:9001
      negotiationType: plaintext

management:
  endpoints:
    web:
      exposure:
        include: health,info,prometheus
  metrics:
    tags:
      application: ${spring.application.name}
```

### build.gradle (Gradle Groovy)

```groovy
// build.gradle
plugins {
    id 'java'
    id 'org.springframework.boot' version '3.2.0'
    id 'io.spring.dependency-management' version '1.1.4'
    id 'com.google.protobuf' version '0.9.4'
}

group = 'com.yourbank'
version = '1.0.0'

java {
    sourceCompatibility = JavaVersion.VERSION_21
}

configurations {
    compileOnly {
        extendsFrom annotationProcessor
    }
}

repositories {
    mavenCentral()
}

dependencies {
    // Spring Boot
    implementation 'org.springframework.boot:spring-boot-starter-web'
    // Persistence — native Hibernate, deliberately NOT spring-boot-starter-data-jpa (ADR-010)
    implementation 'org.springframework.boot:spring-boot-starter-jdbc'   // DataSource + HikariCP
    implementation 'org.hibernate.orm:hibernate-core'                     // version managed by Spring Boot
    implementation 'org.springframework:spring-orm'                       // LocalSessionFactoryBean, HibernateTransactionManager
    implementation 'org.springframework.boot:spring-boot-starter-data-redis'
    implementation 'org.springframework.boot:spring-boot-starter-validation'
    implementation 'org.springframework.boot:spring-boot-starter-actuator'

    // Database
    runtimeOnly 'org.postgresql:postgresql'
    implementation 'org.flywaydb:flyway-core'

    // Kafka
    implementation 'org.springframework.kafka:spring-kafka'

    // gRPC
    implementation 'net.devh:grpc-spring-boot-starter:2.15.0.RELEASE'
    implementation 'io.grpc:grpc-protobuf:1.59.0'
    implementation 'io.grpc:grpc-stub:1.59.0'

    // OpenAPI
    implementation 'org.springdoc:springdoc-openapi-starter-webmvc-ui:2.3.0'

    // Observability
    implementation 'io.micrometer:micrometer-registry-prometheus'

    // Lombok
    compileOnly 'org.projectlombok:lombok'
    annotationProcessor 'org.projectlombok:lombok'

    // Testing
    testImplementation 'org.springframework.boot:spring-boot-starter-test'
    testImplementation 'org.testcontainers:postgresql'
    testImplementation 'org.testcontainers:kafka'
}

protobuf {
    protoc {
        artifact = 'com.google.protobuf:protoc:3.24.0'
    }
    plugins {
        grpc {
            artifact = 'io.grpc:protoc-gen-grpc-java:1.59.0'
        }
    }
    generateProtoTasks {
        all()*.plugins {
            grpc {}
        }
    }
}

test {
    useJUnitPlatform()
}
```

---

## Folder Structure

```
account-service/
├── src/
│   ├── main/
│   │   ├── java/
│   │   │   └── com/yourbank/account/
│   │   │       ├── AccountServiceApplication.java
│   │   │       ├── config/
│   │   │       │   ├── HibernateConfig.java     # SessionFactory + HibernateTransactionManager
│   │   │       │   ├── SecurityConfig.java
│   │   │       │   ├── GrpcConfig.java
│   │   │       │   ├── RedisConfig.java
│   │   │       │   └── KafkaConfig.java
│   │   │       ├── domain/
│   │   │       │   ├── entity/
│   │   │       │   │   ├── Account.java
│   │   │       │   │   ├── AccountType.java
│   │   │       │   │   ├── AccountSettings.java
│   │   │       │   │   ├── Beneficiary.java
│   │   │       │   │   └── AccountHolder.java
│   │   │       │   └── enums/
│   │   │       │       └── AccountStatus.java
│   │   │       ├── repository/
│   │   │       │   ├── AccountRepository.java          # classes using Session, not interfaces
│   │   │       │   ├── AccountTypeRepository.java
│   │   │       │   ├── AccountHolderRepository.java
│   │   │       │   ├── AccountOutboxRepository.java
│   │   │       │   └── BeneficiaryRepository.java
│   │   │       ├── service/
│   │   │       │   ├── AccountService.java
│   │   │       │   ├── BeneficiaryService.java
│   │   │       │   └── AccountNumberGenerator.java
│   │   │       ├── controller/
│   │   │       │   ├── AccountController.java
│   │   │       │   ├── BeneficiaryController.java
│   │   │       │   └── AccountTypeController.java
│   │   │       ├── grpc/
│   │   │       │   ├── AccountGrpcService.java
│   │   │       │   └── client/
│   │   │       │       ├── LedgerGrpcClient.java
│   │   │       │       └── IamGrpcClient.java
│   │   │       ├── dto/
│   │   │       │   ├── request/
│   │   │       │   │   ├── CreateAccountRequest.java
│   │   │       │   │   ├── UpdateAccountRequest.java
│   │   │       │   │   └── CloseAccountRequest.java
│   │   │       │   └── response/
│   │   │       │       ├── AccountResponse.java
│   │   │       │       ├── AccountDetailResponse.java
│   │   │       │       ├── ApiResponse.java
│   │   │       │       └── ErrorResponse.java
│   │   │       ├── exception/
│   │   │       │   ├── AccountNotFoundException.java
│   │   │       │   ├── AccountTypeNotFoundException.java
│   │   │       │   ├── InsufficientKycException.java
│   │   │       │   ├── MaxAccountsReachedException.java
│   │   │       │   ├── InvalidAccountStateException.java
│   │   │       │   └── GlobalExceptionHandler.java
│   │   │       ├── kafka/
│   │   │       │   ├── AccountEventProducer.java
│   │   │       │   └── event/
│   │   │       │       ├── AccountCreatedEvent.java
│   │   │       │       └── AccountFrozenEvent.java
│   │   │       └── security/
│   │   │           └── AuthContext.java
│   │   ├── proto/
│   │   │   └── account/v1/
│   │   │       └── account.proto
│   │   └── resources/
│   │       ├── application.yml
│   │       ├── application-dev.yml
│   │       ├── application-prod.yml
│   │       └── db/
│   │           └── migration/
│   │               ├── V1__create_account_types.sql
│   │               ├── V2__create_accounts.sql
│   │               ├── V3__create_beneficiaries.sql
│   │               └── V4__create_account_holders.sql
│   └── test/
│       └── java/
│           └── com/yourbank/account/
│               ├── service/
│               │   └── AccountServiceTest.java
│               ├── controller/
│               │   └── AccountControllerTest.java
│               └── integration/
│                   └── AccountIntegrationTest.java
├── build.gradle
├── settings.gradle
├── Dockerfile
├── docker-compose.yml
└── README.md
```

---

## Kafka Events

| Event | Topic | Trigger |
|-------|-------|---------|
| account.created | banking.account.events | New account created |
| account.activated | banking.account.events | Account activated |
| account.frozen | banking.account.events | Account frozen |
| account.unfrozen | banking.account.events | Account unfrozen |
| account.closing | banking.account.events | Closure initiated |
| account.closed | banking.account.events | Account closed |
| beneficiary.added | banking.account.events | New beneficiary added |

## Account status lifecycle

An account is always in exactly one of six statuses. Only the transitions listed below are allowed; any other status change must be rejected (enforced in the database by the T4 trigger).

| Status | Meaning |
|---|---|
| `pending_activation` | Account opened, waiting for KYC / approval. No transactions allowed. |
| `active` | Normal use: deposits, withdrawals, transfers. |
| `frozen` | Blocked by the bank (fraud, legal hold, court order). No money movement. |
| `dormant` | No customer activity for the inactivity period. Restricted until reactivated. |
| `closing` | Closure requested; settling balance and pending transactions. |
| `closed` | Final. Terminal state — no transitions out. Reopening means a new account. |

```mermaid
stateDiagram-v2
    [*] --> pending_activation : opened

    pending_activation --> active : kyc_approved
    pending_activation --> closed : rejected

    active --> frozen  : legal_hold
    active --> dormant : inactivity
    active --> closing : close_requested

    dormant --> active  : reactivated
    dormant --> frozen  : legal_hold
    dormant --> closing : close_requested

    frozen --> active : hold_released

    closing --> active : close_cancelled
    closing --> frozen : legal_hold
    closing --> closed : settled

    closed --> [*]
```

### Allowed transitions

| From | To | Trigger | Who / why |
|---|---|---|---|
| `pending_activation` | `active` | `kyc_approved` | Compliance approves the customer's KYC. |
| `pending_activation` | `closed` | `rejected` | Application rejected; no money ever moved, so nothing to settle. |
| `active` | `frozen` | `legal_hold` | Fraud / compliance team or a court order blocks the account. |
| `active` | `dormant` | `inactivity` | Scheduled job: no customer activity for the inactivity period. |
| `active` | `closing` | `close_requested` | Customer asks to close the account. |
| `dormant` | `active` | `reactivated` | Customer returns and re-verifies identity. |
| `dormant` | `frozen` | `legal_hold` | A legal hold can apply to a dormant account too. |
| `dormant` | `closing` | `close_requested` | Customer closes it, or bank policy closes long-dormant accounts. |
| `frozen` | `active` | `hold_released` | The hold is lifted. |
| `closing` | `active` | `close_cancelled` | Customer cancels before settlement completes. |
| `closing` | `frozen` | `legal_hold` | A hold arriving mid-closure stops the payout. |
| `closing` | `closed` | `settled` | Balance paid out and all pending transactions finished. |

### Design decisions

- **`closed` is terminal.** No row in the table starts with `closed`. A customer who comes back gets a new account.
- **`pending_activation → closed` is allowed** for rejected applications. Going through `closing` makes no sense when there is no balance to settle.
- **No `frozen → closing`.** During a legal hold the funds must not move, and closing would pay them out. The hold must be released first (`frozen → active`), then closure can be requested.
- **No `frozen → dormant`.** After a hold is released the account returns to `active`; if it stays inactive, the normal `inactivity` job moves it to `dormant` later. This keeps one path into `dormant`.
- **`closing → frozen` is allowed** so a legal hold can stop a payout that is still in progress.

## Hibernate mapping (ADR-010)

<!-- KAN-165 (T6). Sketch only — no Java classes yet (code comes on Day 21+). -->

### Entities at a glance

| Entity | Table | Id strategy | `@Version` field | Soft-delete filter |
|---|---|---|---|---|
| `Account` | `accounts` | `@Id @UuidGenerator` | `Long version` | `@SQLRestriction("deleted_at is null")` on the class |
| `AccountHolder` | `account_holders` | `@Id @UuidGenerator` | `Long version` | `@SQLRestriction("removed_at is null")` on `Account.holders` |

### `Account` ↔ `accounts` (V001)

| Column | DB type | Java field / type | Mapping notes |
|---|---|---|---|
| `id` | `UUID` | `UUID id` | `@Id @UuidGenerator` — generated in Java; DB default `gen_random_uuid()` is the fallback for manual SQL |
| `account_number` | `VARCHAR(20)` | `String accountNumber` | `@Column(updatable = false)` |
| `user_id` | `UUID` | `UUID userId` | plain column, not a relation (see below) |
| `account_type` | `VARCHAR(20)` | `AccountType accountType` | `AccountTypeConverter` (lowercase code) |
| `status` | `VARCHAR(20)` | `AccountStatus status` | `AccountStatusConverter` (lowercase code) |
| `currency` | `CHAR(3)` | `java.util.Currency currency` | no annotation — Hibernate maps it to the ISO code |
| `status_reason` | `VARCHAR(200)` | `String statusReason` | |
| `status_changed_at` | `TIMESTAMPTZ` | `Instant statusChangedAt` | |
| `opened_at` | `TIMESTAMPTZ` | `Instant openedAt` | |
| `closed_at` | `TIMESTAMPTZ` | `Instant closedAt` | |
| `closed_reason` | `VARCHAR(200)` | `String closedReason` | |
| `version` | `BIGINT` | `Long version` | `@Version` — optimistic locking |
| `deleted_at` | `TIMESTAMPTZ` | `Instant deletedAt` | filtered by the class-level `@SQLRestriction` |
| `created_at` | `TIMESTAMPTZ` | `Instant createdAt` | `@CreationTimestamp` + `@Column(updatable = false)` (Hibernate native) |
| `updated_at` | `TIMESTAMPTZ` | `Instant updatedAt` | `@UpdateTimestamp` (Hibernate native) |
| `created_by` | `UUID` | `UUID createdBy` | `@Column(updatable = false)`; set by the service from the authenticated user (JWT `sub`) |
| `updated_by` | `UUID` | `UUID updatedBy` | set by the service on every change |

### `AccountHolder` ↔ `account_holders` (V002)

| Column | DB type | Java field / type | Mapping notes |
|---|---|---|---|
| `id` | `UUID` | `UUID id` | `@Id @UuidGenerator` — same as `Account` |
| `account_id` | `UUID` | `Account account` | `@ManyToOne(fetch = LAZY, optional = false)` + `@JoinColumn(name = "account_id")` |
| `user_id` | `UUID` | `UUID userId` | plain column, not a relation |
| `role` | `VARCHAR(15)` | `HolderRole role` | `HolderRoleConverter` (lowercase code) |
| `added_at` | `TIMESTAMPTZ` | `Instant addedAt` | `@CreationTimestamp` + `@Column(updatable = false)` |
| `added_by` | `UUID` | `UUID addedBy` | `@Column(updatable = false)`; set by the service |
| `removed_by` | `UUID` | `UUID removedBy` | set by the service when the holder is removed |
| `removed_at` | `TIMESTAMPTZ` | `Instant removedAt` | soft delete; filtered on `Account.holders` |
| `version` | `BIGINT` | `Long version` | `@Version` — optimistic locking |

### Relationships

- **`AccountHolder` → `Account`:** `@ManyToOne(fetch = FetchType.LAZY, optional = false)` + `@JoinColumn(name = "account_id")`.
  Owning side: writes `account_holders.account_id`. LAZY must be explicit — `@ManyToOne` is EAGER by default.
- **`Account` → holders collection:** `@OneToMany(mappedBy = "account")` (LAZY by default) on `Set<AccountHolder> holders`.
  Inverse side, writes nothing. `mappedBy` names the Java field `AccountHolder.account`, not a table.

### Soft delete

- **`Account`:** `@SQLRestriction("deleted_at is null")` on the class — every query on `Account` skips soft-deleted rows.
- **Holders collection:** `@SQLRestriction("removed_at is null")` on the `holders` field of `Account` — only live holders are loaded.

### Status enum and converter

- `AccountStatus` enum (`PENDING_ACTIVATION` … `CLOSED`); each constant holds its DB code (`"pending_activation"`).
- `AccountStatusConverter implements AttributeConverter<AccountStatus, String>`, `@Converter(autoApply = true)`:
  `toDatabaseColumn` → `status.code()`; `toEntityAttribute` → `AccountStatus.fromCode(db)` (unknown code → exception).
- Same pattern for `AccountType` (`account_type`) and `HolderRole` (`role`).
- Not `@Enumerated(EnumType.STRING)`: it writes the constant name (`ACTIVE`), which the lowercase CHECK constraints reject.
  On Jakarta Persistence 3.2 (Hibernate 7), `@EnumeratedValue` on the `code` field can replace the converters.

### `user_id` is not a relation

- `UUID userId` is a plain column with no `@ManyToOne` and no FK: users live in IAM's database (`iam_db`, ADR-002),
  so there is no `User` entity in this service to join to. Holders reference users the same way.

### Schema validation

- **`hibernate.hbm2ddl.auto`:** `validate` — Flyway (ADR-009) owns the schema; Hibernate only checks at startup that
  the entities match the tables and fails fast if they don't. It never creates or alters anything.

### Not mapped

None — every column of V001 and V002 is mapped above.
