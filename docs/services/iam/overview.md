# IAM (Identity & Access Management) Service

## Overview

The IAM Service is the central authority for user identity, authentication, and authorization. It manages user registration, login, password management, and issues JWT tokens for API access.

> **Tech Choice: Spring Boot (Java)**
> 
> IAM is built with Spring Boot because:
> - Complex security requirements benefit from Spring Security's mature ecosystem
> - Rich integration with OAuth2/OIDC providers
> - Extensive validation and business rule frameworks
> - Strong ORM support for complex user/role relationships

---

## Responsibilities

| Responsibility | Description |
|----------------|-------------|
| **User Registration** | Create new user accounts |
| **Authentication** | Validate credentials, issue tokens |
| **Authorization** | Manage roles and permissions |
| **Password Management** | Reset, change, hash passwords |
| **Token Management** | Issue, refresh, revoke JWTs |
| **2FA/MFA** | Two-factor authentication |
| **Session Management** | Track active sessions |
| **KYC Integration** | Know Your Customer verification |
| **Audit Logging** | Track all auth events |

---

## Tech Stack

| Component | Technology |
|-----------|------------|
| **Language** | Java 21+ |
| **Framework** | Spring Boot 3.2+ |
| **Security** | Spring Security 6 |
| **Database** | PostgreSQL 15 |
| **ORM** | Spring Data JPA / Hibernate |
| **Cache** | Redis 7 (Spring Data Redis) |
| **Password Hashing** | BCrypt / Argon2 |
| **JWT** | jjwt / nimbus-jose-jwt |
| **2FA** | GoogleAuth (TOTP) |
| **Validation** | Jakarta Validation |
| **API Docs** | SpringDoc OpenAPI |
| **gRPC** | grpc-spring-boot-starter |
| **Lombok** | For boilerplate reduction |

---

## Database Schema

```sql
-- Users table
CREATE TABLE users (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email VARCHAR(255) UNIQUE NOT NULL,
    email_verified BOOLEAN DEFAULT FALSE,
    phone_number VARCHAR(20),
    phone_verified BOOLEAN DEFAULT FALSE,
    password_hash VARCHAR(255) NOT NULL,
    first_name VARCHAR(100) NOT NULL,
    last_name VARCHAR(100) NOT NULL,
    date_of_birth DATE,
    status VARCHAR(20) DEFAULT 'pending_verification',
    -- pending_verification, active, suspended, closed
    kyc_status VARCHAR(20) DEFAULT 'none',
    -- none, pending, verified, rejected
    kyc_level VARCHAR(20) DEFAULT 'none',
    -- none, basic, standard, full
    failed_login_attempts INT DEFAULT 0,
    locked_until TIMESTAMP,
    last_login_at TIMESTAMP,
    last_login_ip INET,
    created_at TIMESTAMP DEFAULT NOW(),
    updated_at TIMESTAMP DEFAULT NOW()
);

CREATE INDEX idx_users_email ON users(email);
CREATE INDEX idx_users_phone ON users(phone_number);
CREATE INDEX idx_users_status ON users(status);

-- Password history (prevent reuse)
CREATE TABLE password_history (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    password_hash VARCHAR(255) NOT NULL,
    created_at TIMESTAMP DEFAULT NOW()
);

CREATE INDEX idx_password_history_user ON password_history(user_id);

-- Refresh tokens
CREATE TABLE refresh_tokens (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    token_hash VARCHAR(255) NOT NULL,
    device_info JSONB,
    ip_address INET,
    expires_at TIMESTAMP NOT NULL,
    revoked_at TIMESTAMP,
    created_at TIMESTAMP DEFAULT NOW()
);

CREATE INDEX idx_refresh_tokens_user ON refresh_tokens(user_id);
CREATE INDEX idx_refresh_tokens_hash ON refresh_tokens(token_hash);
CREATE INDEX idx_refresh_tokens_expires ON refresh_tokens(expires_at);

-- Two-factor authentication
CREATE TABLE two_factor_auth (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID UNIQUE NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    secret_encrypted VARCHAR(255) NOT NULL,
    backup_codes_encrypted TEXT, -- JSON array, encrypted
    enabled BOOLEAN DEFAULT FALSE,
    verified_at TIMESTAMP,
    created_at TIMESTAMP DEFAULT NOW()
);

-- User sessions (active sessions tracking)
CREATE TABLE user_sessions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    refresh_token_id UUID REFERENCES refresh_tokens(id),
    device_type VARCHAR(50),
    device_name VARCHAR(100),
    os VARCHAR(50),
    browser VARCHAR(50),
    ip_address INET,
    location JSONB,
    last_active_at TIMESTAMP DEFAULT NOW(),
    created_at TIMESTAMP DEFAULT NOW()
);

CREATE INDEX idx_sessions_user ON user_sessions(user_id);

-- ROLE AND PERMISSION NAMES BELOW ARE OUTDATED. docs/security/authorization-design.md (ADR-013) wins:
-- roles are customer, support, compliance and admin, with one role per user. These tables and their
-- seed data are fixed on the IAM days (that doc, "Docs still to align").

-- Roles
CREATE TABLE roles (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(50) UNIQUE NOT NULL,
    description TEXT,
    created_at TIMESTAMP DEFAULT NOW()
);

INSERT INTO roles (name, description) VALUES
    ('user', 'Standard user'),
    ('premium', 'Premium user with higher limits'),
    ('admin', 'System administrator'),
    ('support', 'Customer support agent'),
    ('compliance', 'Compliance officer');

-- User roles
CREATE TABLE user_roles (
    user_id UUID REFERENCES users(id) ON DELETE CASCADE,
    role_id UUID REFERENCES roles(id) ON DELETE CASCADE,
    granted_at TIMESTAMP DEFAULT NOW(),
    granted_by UUID REFERENCES users(id),
    PRIMARY KEY (user_id, role_id)
);

-- Permissions
CREATE TABLE permissions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(100) UNIQUE NOT NULL,
    description TEXT,
    resource VARCHAR(50) NOT NULL,
    action VARCHAR(50) NOT NULL
);

INSERT INTO permissions (name, resource, action) VALUES
    ('accounts:read', 'accounts', 'read'),
    ('accounts:create', 'accounts', 'create'),
    ('transactions:read', 'transactions', 'read'),
    ('transactions:create', 'transactions', 'create'),
    ('payments:read', 'payments', 'read'),
    ('payments:create', 'payments', 'create'),
    ('users:read', 'users', 'read'),
    ('users:manage', 'users', 'manage');

-- Role permissions
CREATE TABLE role_permissions (
    role_id UUID REFERENCES roles(id) ON DELETE CASCADE,
    permission_id UUID REFERENCES permissions(id) ON DELETE CASCADE,
    PRIMARY KEY (role_id, permission_id)
);

-- Email verification tokens
CREATE TABLE verification_tokens (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    token_hash VARCHAR(255) NOT NULL,
    type VARCHAR(20) NOT NULL, -- email, phone, password_reset
    expires_at TIMESTAMP NOT NULL,
    used_at TIMESTAMP,
    created_at TIMESTAMP DEFAULT NOW()
);

CREATE INDEX idx_verification_tokens_hash ON verification_tokens(token_hash);

-- Login audit
CREATE TABLE login_audit (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID REFERENCES users(id),
    email VARCHAR(255),
    success BOOLEAN NOT NULL,
    failure_reason VARCHAR(100),
    ip_address INET,
    user_agent TEXT,
    location JSONB,
    created_at TIMESTAMP DEFAULT NOW()
);

CREATE INDEX idx_login_audit_user ON login_audit(user_id);
CREATE INDEX idx_login_audit_created ON login_audit(created_at);
```

---

## REST API Specification

### Base URL
```
https://api.yourbank.com/v1
```

### Authentication Endpoints

#### POST /auth/register
Create a new user account.

**Request:**
```json
{
  "email": "user@example.com",
  "password": "SecureP@ssw0rd!",
  "first_name": "John",
  "last_name": "Doe",
  "phone_number": "+1234567890",
  "date_of_birth": "1990-01-15",
  "accept_terms": true
}
```

**Response (201 Created):**
```json
{
  "data": {
    "user_id": "usr_123456789",
    "email": "user@example.com",
    "status": "pending_verification",
    "created_at": "2024-01-15T10:30:00Z"
  },
  "meta": {
    "request_id": "req_abc123",
    "message": "Verification email sent"
  }
}
```

**Error Responses:**
| Status | Code | Description |
|--------|------|-------------|
| 400 | INVALID_EMAIL | Email format is invalid |
| 400 | WEAK_PASSWORD | Password doesn't meet requirements |
| 409 | EMAIL_EXISTS | Email already registered |
| 422 | TERMS_NOT_ACCEPTED | Must accept terms |

---

#### POST /auth/login
Authenticate user and issue tokens.

**Request:**
```json
{
  "email": "user@example.com",
  "password": "SecureP@ssw0rd!",
  "device_info": {
    "device_type": "mobile",
    "device_name": "iPhone 15",
    "os": "iOS 17"
  }
}
```

**Response (200 OK):**
```json
{
  "data": {
    "access_token": "eyJhbGciOiJSUzI1NiIs...",
    "refresh_token": "dGhpcyBpcyBhIHJlZnJlc2g...",
    "token_type": "Bearer",
    "expires_in": 900,
    "user": {
      "id": "usr_123456789",
      "email": "user@example.com",
      "first_name": "John",
      "last_name": "Doe",
      "roles": ["user"]
    }
  }
}
```

**Response (202 Accepted) - 2FA Required:**
```json
{
  "data": {
    "requires_2fa": true,
    "2fa_token": "2fa_temp_token_123",
    "expires_in": 300
  }
}
```

**Error Responses:**
| Status | Code | Description |
|--------|------|-------------|
| 401 | INVALID_CREDENTIALS | Wrong email or password |
| 401 | EMAIL_NOT_VERIFIED | Must verify email first |
| 401 | INVALID_CREDENTIALS | Locked after too many failed attempts: same answer as a wrong password (`docs/security/rate-limiting.md`) |
| 403 | ACCOUNT_SUSPENDED | Account is suspended |

---

#### POST /auth/verify-2fa
Complete login with 2FA code.

**Request:**
```json
{
  "2fa_token": "2fa_temp_token_123",
  "code": "123456"
}
```

**Response (200 OK):**
```json
{
  "data": {
    "access_token": "eyJhbGciOiJSUzI1NiIs...",
    "refresh_token": "dGhpcyBpcyBhIHJlZnJlc2g...",
    "token_type": "Bearer",
    "expires_in": 900
  }
}
```

---

#### POST /auth/refresh
Refresh access token using refresh token.

**Request:**
```json
{
  "refresh_token": "dGhpcyBpcyBhIHJlZnJlc2g..."
}
```

**Response (200 OK):**
```json
{
  "data": {
    "access_token": "eyJhbGciOiJSUzI1NiIs...",
    "token_type": "Bearer",
    "expires_in": 900
  }
}
```

---

#### POST /auth/logout
Revoke refresh token and end session.

**Headers:**
```
Authorization: Bearer <access_token>
```

**Request:**
```json
{
  "refresh_token": "dGhpcyBpcyBhIHJlZnJlc2g..."
}
```

**Response (204 No Content)**

---

#### POST /auth/logout-all
Revoke all user sessions.

**Headers:**
```
Authorization: Bearer <access_token>
```

**Response (204 No Content)**

---

### Password Management

#### POST /auth/forgot-password
Request password reset.

**Request:**
```json
{
  "email": "user@example.com"
}
```

**Response (200 OK):**
```json
{
  "data": {
    "message": "If the email exists, a reset link has been sent"
  }
}
```

---

#### POST /auth/reset-password
Reset password with token.

**Request:**
```json
{
  "token": "reset_token_from_email",
  "new_password": "NewSecureP@ssw0rd!"
}
```

**Response (200 OK):**
```json
{
  "data": {
    "message": "Password has been reset successfully"
  }
}
```

---

#### PUT /auth/change-password
Change password (authenticated).

**Headers:**
```
Authorization: Bearer <access_token>
```

**Request:**
```json
{
  "current_password": "OldP@ssw0rd!",
  "new_password": "NewSecureP@ssw0rd!"
}
```

**Response (200 OK):**
```json
{
  "data": {
    "message": "Password changed successfully"
  }
}
```

---

### User Management

#### GET /users/me
Get current user profile.

**Headers:**
```
Authorization: Bearer <access_token>
```

**Response (200 OK):**
```json
{
  "data": {
    "id": "usr_123456789",
    "email": "user@example.com",
    "email_verified": true,
    "phone_number": "+1234567890",
    "phone_verified": true,
    "first_name": "John",
    "last_name": "Doe",
    "date_of_birth": "1990-01-15",
    "status": "active",
    "kyc_status": "verified",
    "kyc_level": "full",
    "two_factor_enabled": true,
    "roles": ["user", "premium"],
    "created_at": "2024-01-15T10:30:00Z",
    "last_login_at": "2024-01-20T08:00:00Z"
  }
}
```

---

#### PATCH /users/me
Update user profile.

**Request:**
```json
{
  "first_name": "Jonathan",
  "phone_number": "+1987654321"
}
```

**Response (200 OK):**
```json
{
  "data": {
    "id": "usr_123456789",
    "first_name": "Jonathan",
    "phone_number": "+1987654321",
    "updated_at": "2024-01-20T10:00:00Z"
  }
}
```

---

### 2FA Management

#### POST /users/me/2fa/enable
Enable two-factor authentication.

**Response (200 OK):**
```json
{
  "data": {
    "secret": "JBSWY3DPEHPK3PXP",
    "qr_code": "data:image/png;base64,...",
    "backup_codes": [
      "ABC123DEF456",
      "GHI789JKL012",
      "MNO345PQR678",
      "STU901VWX234",
      "YZA567BCD890"
    ]
  }
}
```

---

#### POST /users/me/2fa/verify
Verify and activate 2FA.

**Request:**
```json
{
  "code": "123456"
}
```

**Response (200 OK):**
```json
{
  "data": {
    "two_factor_enabled": true,
    "message": "Two-factor authentication enabled"
  }
}
```

---

#### DELETE /users/me/2fa
Disable two-factor authentication.

**Request:**
```json
{
  "password": "YourP@ssw0rd!",
  "code": "123456"
}
```

**Response (200 OK):**
```json
{
  "data": {
    "two_factor_enabled": false,
    "message": "Two-factor authentication disabled"
  }
}
```

---

### Sessions Management

#### GET /users/me/sessions
List all active sessions.

**Response (200 OK):**
```json
{
  "data": {
    "sessions": [
      {
        "id": "ses_123456789",
        "device_type": "mobile",
        "device_name": "iPhone 15",
        "os": "iOS 17",
        "ip_address": "192.168.1.1",
        "location": {
          "city": "San Francisco",
          "country": "US"
        },
        "current": true,
        "last_active_at": "2024-01-20T10:00:00Z",
        "created_at": "2024-01-20T08:00:00Z"
      },
      {
        "id": "ses_987654321",
        "device_type": "web",
        "browser": "Chrome",
        "os": "Windows 11",
        "ip_address": "10.0.0.1",
        "location": {
          "city": "New York",
          "country": "US"
        },
        "current": false,
        "last_active_at": "2024-01-19T15:00:00Z",
        "created_at": "2024-01-19T09:00:00Z"
      }
    ]
  }
}
```

---

#### DELETE /users/me/sessions/{session_id}
Revoke a specific session.

**Response (204 No Content)**

---

### Email/Phone Verification

#### POST /auth/verify-email
Verify email with token.

**Request:**
```json
{
  "token": "verification_token_from_email"
}
```

**Response (200 OK):**
```json
{
  "data": {
    "email_verified": true,
    "message": "Email verified successfully"
  }
}
```

---

#### POST /auth/resend-verification
Resend verification email.

**Request:**
```json
{
  "email": "user@example.com"
}
```

**Response (200 OK):**
```json
{
  "data": {
    "message": "Verification email sent"
  }
}
```

---

## gRPC Service Definition

```protobuf
// iam/v1/iam.proto
syntax = "proto3";

package iam.v1;

option go_package = "github.com/yourbank/banking/gen/iam/v1";

import "google/protobuf/timestamp.proto";

service IAMService {
  // Validate JWT token (used by API Gateway)
  rpc ValidateToken(ValidateTokenRequest) returns (ValidateTokenResponse);
  
  // Get user by ID (used by other services)
  rpc GetUser(GetUserRequest) returns (GetUserResponse);
  
  // Check permissions
  rpc CheckPermission(CheckPermissionRequest) returns (CheckPermissionResponse);
  
  // Get user's accounts (for transaction validation)
  rpc GetUserAccounts(GetUserAccountsRequest) returns (GetUserAccountsResponse);
}

message ValidateTokenRequest {
  string token = 1;
}

message ValidateTokenResponse {
  bool valid = 1;
  string user_id = 2;
  string email = 3;
  repeated string roles = 4;
  repeated string permissions = 5;
  google.protobuf.Timestamp expires_at = 6;
}

message GetUserRequest {
  string user_id = 1;
}

message GetUserResponse {
  User user = 1;
}

message User {
  string id = 1;
  string email = 2;
  string first_name = 3;
  string last_name = 4;
  string status = 5;
  string kyc_status = 6;
  string kyc_level = 7;
  repeated string roles = 8;
  google.protobuf.Timestamp created_at = 9;
}

message CheckPermissionRequest {
  string user_id = 1;
  string resource = 2;
  string action = 3;
  string resource_id = 4; // Optional: specific resource instance
}

message CheckPermissionResponse {
  bool allowed = 1;
  string reason = 2;
}

message GetUserAccountsRequest {
  string user_id = 1;
}

message GetUserAccountsResponse {
  repeated string account_ids = 1;
}
```

---

## Kafka Events

### Events Published

| Event | Topic | Trigger |
|-------|-------|---------|
| user.created | banking.user.events | New registration |
| user.verified | banking.user.events | Email/phone verified |
| user.kyc_completed | banking.user.events | KYC verification done |
| user.suspended | banking.user.events | Account suspended |
| user.reactivated | banking.user.events | Account reactivated |
| user.closed | banking.user.events | User closed (soft delete; `docs/security/authorization-design.md`) |
| user.password_changed | banking.user.events | Password updated |
| user.2fa_enabled | banking.user.events | 2FA turned on |
| user.login_success | banking.user.events | Successful login |
| user.login_failed | banking.user.events | Failed login attempt |
| user.locked | banking.user.events | Locked for 15 min after 5 failed attempts in a row (`docs/security/rate-limiting.md`) |

---

## JWT Token Structure

### Access Token Claims

Defined in **`docs/security/jwt-design.md`** (ADR-012), the one source for the token model: header (`RS256`, `typ: at+jwt`, `kid`), the claim set (`iss`, `sub` = `users.id`, `aud`, `client_id`, `iat`, `exp`, `jti`, `sid`, `acr`, `scope`), a full decoded example and the gateway's verifier rules. The token carries no PII and no roles.

### Token Lifetimes

Access and refresh token lifetimes, and why, are in `jwt-design.md` ("Lifetimes"): access 15 min, refresh 7 days idle / 30 days absolute, `mfa_token` 5 min. Tokens that are not part of the JWT design:

| Token Type | Lifetime | Storage |
|------------|----------|---------|
| Email Verification | 24 hours | Database |
| Password Reset | 1 hour | Database |

---

## Password Policy

```java
// PasswordPolicy.java
package com.yourbank.iam.config;

import lombok.Data;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.stereotype.Component;

@Data
@Component
@ConfigurationProperties(prefix = "password.policy")
public class PasswordPolicy {
    private int minLength = 12;
    private int maxLength = 128;
    private boolean requireUppercase = true;
    private boolean requireLowercase = true;
    private boolean requireNumber = true;
    private boolean requireSpecial = true;
    private int preventReuseCount = 5;  // Last 5 passwords
    private int maxAgeDays = 90;
}
```

```java
// PasswordValidator.java
package com.yourbank.iam.util;

import com.yourbank.iam.config.PasswordPolicy;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;

import java.util.ArrayList;
import java.util.List;

@Service
@RequiredArgsConstructor
public class PasswordValidator {

    private final PasswordPolicy policy;
    private final CommonPasswordChecker commonPasswordChecker;

    public ValidationResult validate(String password) {
        List<String> errors = new ArrayList<>();

        if (password.length() < policy.getMinLength()) {
            errors.add("Password must be at least " + policy.getMinLength() + " characters");
        }
        if (password.length() > policy.getMaxLength()) {
            errors.add("Password must be at most " + policy.getMaxLength() + " characters");
        }

        if (policy.isRequireUppercase() && !password.chars().anyMatch(Character::isUpperCase)) {
            errors.add("Password must contain at least one uppercase letter");
        }
        if (policy.isRequireLowercase() && !password.chars().anyMatch(Character::isLowerCase)) {
            errors.add("Password must contain at least one lowercase letter");
        }
        if (policy.isRequireNumber() && !password.chars().anyMatch(Character::isDigit)) {
            errors.add("Password must contain at least one number");
        }
        if (policy.isRequireSpecial() && password.chars().allMatch(Character::isLetterOrDigit)) {
            errors.add("Password must contain at least one special character");
        }

        if (commonPasswordChecker.isCommon(password)) {
            errors.add("Password is too common");
        }

        if (errors.isEmpty()) {
            return ValidationResult.success();
        } else {
            return ValidationResult.failure(errors);
        }
    }
}
```

```java
// ValidationResult.java
package com.yourbank.iam.util;

import lombok.Getter;
import java.util.Collections;
import java.util.List;

@Getter
public class ValidationResult {
    private final boolean success;
    private final List<String> errors;

    private ValidationResult(boolean success, List<String> errors) {
        this.success = success;
        this.errors = errors;
    }

    public static ValidationResult success() {
        return new ValidationResult(true, Collections.emptyList());
    }

    public static ValidationResult failure(List<String> errors) {
        return new ValidationResult(false, errors);
    }
}
```

### Spring Security Password Encoder Configuration

```java
// SecurityConfig.java
package com.yourbank.iam.config;

import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.config.annotation.web.configuration.EnableWebSecurity;
import org.springframework.security.crypto.argon2.Argon2PasswordEncoder;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.security.web.SecurityFilterChain;

@Configuration
@EnableWebSecurity
public class SecurityConfig {

    @Bean
    public PasswordEncoder passwordEncoder() {
        // Argon2 is recommended for new systems
        return Argon2PasswordEncoder.defaultsForSpringSecurity_v5_8();
    }

    // Alternative: BCrypt (still very secure)
    // @Bean
    // public PasswordEncoder passwordEncoder() {
    //     return new BCryptPasswordEncoder(12);
    // }

    @Bean
    public SecurityFilterChain securityFilterChain(HttpSecurity http) throws Exception {
        http
            .csrf(csrf -> csrf.disable())
            .authorizeHttpRequests(auth -> auth
                .requestMatchers("/v1/auth/**").permitAll()
                .requestMatchers("/actuator/health").permitAll()
                .anyRequest().authenticated()
            );
        return http.build();
    }
}
```

---

## Folder Structure (Spring Boot - Java)

```
iam-service/
├── src/
│   ├── main/
│   │   ├── java/
│   │   │   └── com/yourbank/iam/
│   │   │       ├── IamServiceApplication.java   # Main entry point
│   │   │       ├── config/
│   │   │       │   ├── SecurityConfig.java      # Spring Security config
│   │   │       │   ├── JwtConfig.java           # JWT configuration
│   │   │       │   ├── RedisConfig.java         # Redis configuration
│   │   │       │   └── KafkaConfig.java         # Kafka producer config
│   │   │       ├── domain/
│   │   │       │   ├── entity/
│   │   │       │   │   ├── User.java
│   │   │       │   │   ├── Role.java
│   │   │       │   │   ├── Permission.java
│   │   │       │   │   ├── RefreshToken.java
│   │   │       │   │   ├── TwoFactorAuth.java
│   │   │       │   │   └── UserSession.java
│   │   │       │   └── enums/
│   │   │       │       ├── UserStatus.java
│   │   │       │       └── KycStatus.java
│   │   │       ├── repository/
│   │   │       │   ├── UserRepository.java
│   │   │       │   ├── RoleRepository.java
│   │   │       │   ├── RefreshTokenRepository.java
│   │   │       │   └── SessionRepository.java
│   │   │       ├── service/
│   │   │       │   ├── AuthService.java
│   │   │       │   ├── UserService.java
│   │   │       │   ├── TokenService.java
│   │   │       │   ├── TwoFactorService.java
│   │   │       │   └── SessionService.java
│   │   │       ├── controller/
│   │   │       │   ├── AuthController.java
│   │   │       │   ├── UserController.java
│   │   │       │   └── SessionController.java
│   │   │       ├── grpc/
│   │   │       │   └── IamGrpcService.java      # gRPC service impl
│   │   │       ├── dto/
│   │   │       │   ├── request/
│   │   │       │   │   ├── LoginRequest.java
│   │   │       │   │   ├── RegisterRequest.java
│   │   │       │   │   └── ChangePasswordRequest.java
│   │   │       │   └── response/
│   │   │       │       ├── AuthResponse.java
│   │   │       │       └── UserResponse.java
│   │   │       ├── exception/
│   │   │       │   ├── AuthException.java
│   │   │       │   ├── UserNotFoundException.java
│   │   │       │   └── GlobalExceptionHandler.java
│   │   │       ├── security/
│   │   │       │   ├── JwtTokenProvider.java
│   │   │       │   ├── JwtAuthenticationFilter.java
│   │   │       │   └── CustomUserDetailsService.java
│   │   │       ├── kafka/
│   │   │       │   └── UserEventProducer.java
│   │   │       └── util/
│   │   │           ├── PasswordValidator.java
│   │   │           └── TotpUtil.java
│   │   ├── proto/
│   │   │   └── iam/v1/iam.proto
│   │   └── resources/
│   │       ├── application.yml
│   │       ├── application-dev.yml
│   │       ├── application-prod.yml
│   │       └── db/migration/
│   │           ├── V1__create_users_table.sql
│   │           ├── V2__create_roles_table.sql
│   │           └── V3__create_tokens_table.sql
│   └── test/
│       └── java/
│           └── com/yourbank/iam/
│               ├── service/
│               │   ├── AuthServiceTest.java
│               │   └── UserServiceTest.java
│               ├── controller/
│               │   └── AuthControllerTest.java
│               └── integration/
│                   └── AuthIntegrationTest.java
├── pom.xml
├── Dockerfile
└── README.md
```

### Example: Main Application

```java
// IamServiceApplication.java
package com.yourbank.iam;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.cache.annotation.EnableCaching;
import org.springframework.scheduling.annotation.EnableScheduling;

@SpringBootApplication
@EnableCaching
@EnableScheduling
public class IamServiceApplication {
    public static void main(String[] args) {
        SpringApplication.run(IamServiceApplication.class, args);
    }
}
```

### Example: User Entity

```java
// domain/entity/User.java
package com.yourbank.iam.domain.entity;

import jakarta.persistence.*;
import lombok.*;
import java.time.Instant;
import java.util.*;

@Entity
@Table(name = "users")
@Getter @Setter
@NoArgsConstructor
public class User {

    @Id
    @GeneratedValue(strategy = GenerationType.UUID)
    private UUID id;

    @Column(unique = true, nullable = false)
    private String email;

    @Column(name = "email_verified")
    private boolean emailVerified = false;

    @Column(name = "phone_number")
    private String phoneNumber;

    @Column(name = "password_hash", nullable = false)
    private String passwordHash;

    @Column(name = "first_name", nullable = false)
    private String firstName;

    @Column(name = "last_name", nullable = false)
    private String lastName;

    @Enumerated(EnumType.STRING)
    private UserStatus status = UserStatus.PENDING_VERIFICATION;

    @Enumerated(EnumType.STRING)
    @Column(name = "kyc_status")
    private KycStatus kycStatus = KycStatus.NONE;

    @Column(name = "failed_login_attempts")
    private int failedLoginAttempts = 0;

    @Column(name = "locked_until")
    private Instant lockedUntil;

    @Column(name = "last_login_at")
    private Instant lastLoginAt;

    @ManyToMany(fetch = FetchType.EAGER)
    @JoinTable(
        name = "user_roles",
        joinColumns = @JoinColumn(name = "user_id"),
        inverseJoinColumns = @JoinColumn(name = "role_id")
    )
    private Set<Role> roles = new HashSet<>();

    @Column(name = "created_at")
    private Instant createdAt = Instant.now();

    @Column(name = "updated_at")
    private Instant updatedAt = Instant.now();

    @PreUpdate
    void onUpdate() { this.updatedAt = Instant.now(); }

    public boolean isLocked() {
        return lockedUntil != null && lockedUntil.isAfter(Instant.now());
    }
}
```

### Example: Auth Service

```java
// service/AuthService.java
package com.yourbank.iam.service;

import com.yourbank.iam.domain.entity.User;
import com.yourbank.iam.dto.request.*;
import com.yourbank.iam.dto.response.*;
import com.yourbank.iam.exception.*;
import com.yourbank.iam.kafka.UserEventProducer;
import com.yourbank.iam.repository.UserRepository;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.data.redis.core.RedisTemplate;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.*;

@Slf4j
@Service
@Transactional
@RequiredArgsConstructor
public class AuthService {

    private final UserRepository userRepository;
    private final PasswordEncoder passwordEncoder;
    private final TokenService tokenService;
    private final TwoFactorService twoFactorService;
    private final UserEventProducer eventProducer;
    private final RedisTemplate<String, String> redisTemplate;

    public UserResponse register(RegisterRequest request) {
        if (userRepository.existsByEmail(request.getEmail())) {
            throw new EmailAlreadyExistsException(request.getEmail());
        }

        User user = new User();
        user.setEmail(request.getEmail().toLowerCase());
        user.setPasswordHash(passwordEncoder.encode(request.getPassword()));
        user.setFirstName(request.getFirstName());
        user.setLastName(request.getLastName());
        user.setPhoneNumber(request.getPhoneNumber());

        User savedUser = userRepository.save(user);

        // Outbox pattern: event is published within same transaction
        eventProducer.publishUserCreated(savedUser);

        log.info("User registered: {}", savedUser.getId());
        return UserResponse.from(savedUser);
    }

    // Without noRollbackFor the exception would undo the failed-login count, and nobody would ever be locked.
    @Transactional(noRollbackFor = InvalidCredentialsException.class)
    public AuthResponse login(LoginRequest request) {
        User user = userRepository.findByEmail(request.getEmail().toLowerCase())
            .orElse(null);

        if (user == null || user.isLocked()) {
            // Same answer and about the same duration as a wrong password; the result is ignored on purpose.
            // dummyHash: a random password encoded once at startup with the same PasswordEncoder.
            passwordEncoder.matches(request.getPassword(), dummyHash);
            throw new InvalidCredentialsException();
        }

        if (!passwordEncoder.matches(request.getPassword(), user.getPasswordHash())) {
            handleFailedLogin(user);
            throw new InvalidCredentialsException();
        }

        if (twoFactorService.isEnabled(user.getId())) {
            String tempToken = tokenService.generateTempToken(user.getId());
            redisTemplate.opsForValue().set(
                "2fa:" + tempToken,
                user.getId().toString(),
                Duration.ofMinutes(5)
            );
            return AuthResponse.requires2FA(tempToken);
        }

        return buildAuthResponse(user);
    }

    private AuthResponse buildAuthResponse(User user) {
        String accessToken = tokenService.generateAccessToken(user);
        String refreshToken = tokenService.generateRefreshToken(user);

        user.setLastLoginAt(Instant.now());
        user.setFailedLoginAttempts(0);
        userRepository.save(user);

        eventProducer.publishLoginSuccess(user);

        return AuthResponse.builder()
            .accessToken(accessToken)
            .refreshToken(refreshToken)
            .expiresIn(900)
            .user(UserResponse.from(user))
            .build();
    }

    private void handleFailedLogin(User user) {
        // One UPDATE: failed_login_attempts = failed_login_attempts + 1, and from 5 on
        // locked_until = now() + 15 min. Read-add-save would lose parallel attempts.
        boolean nowLocked = userRepository.recordFailedLogin(user.getId());
        eventProducer.publishLoginFailed(user);
        if (nowLocked) {
            eventProducer.publishUserLocked(user);   // Notification emails the owner, at most once a day
        }
    }
}
```

### Example: pom.xml (Maven)

```xml
<?xml version="1.0" encoding="UTF-8"?>
<project xmlns="http://maven.apache.org/POM/4.0.0">
  <modelVersion>4.0.0</modelVersion>
  <parent>
    <groupId>org.springframework.boot</groupId>
    <artifactId>spring-boot-starter-parent</artifactId>
    <version>3.2.0</version>
  </parent>

  <groupId>com.yourbank</groupId>
  <artifactId>iam-service</artifactId>
  <version>1.0.0</version>

  <properties>
    <java.version>21</java.version>
    <grpc.version>1.60.0</grpc.version>
  </properties>

  <dependencies>
    <!-- Spring Boot -->
    <dependency><groupId>org.springframework.boot</groupId>
      <artifactId>spring-boot-starter-web</artifactId></dependency>
    <dependency><groupId>org.springframework.boot</groupId>
      <artifactId>spring-boot-starter-data-jpa</artifactId></dependency>
    <dependency><groupId>org.springframework.boot</groupId>
      <artifactId>spring-boot-starter-data-redis</artifactId></dependency>
    <dependency><groupId>org.springframework.boot</groupId>
      <artifactId>spring-boot-starter-security</artifactId></dependency>
    <dependency><groupId>org.springframework.boot</groupId>
      <artifactId>spring-boot-starter-validation</artifactId></dependency>
    <dependency><groupId>org.springframework.boot</groupId>
      <artifactId>spring-boot-starter-actuator</artifactId></dependency>

    <!-- Database -->
    <dependency><groupId>org.postgresql</groupId>
      <artifactId>postgresql</artifactId><scope>runtime</scope></dependency>
    <dependency><groupId>org.flywaydb</groupId>
      <artifactId>flyway-core</artifactId></dependency>

    <!-- JWT -->
    <dependency><groupId>io.jsonwebtoken</groupId>
      <artifactId>jjwt-api</artifactId><version>0.12.3</version></dependency>
    <dependency><groupId>io.jsonwebtoken</groupId>
      <artifactId>jjwt-impl</artifactId><version>0.12.3</version><scope>runtime</scope></dependency>
    <dependency><groupId>io.jsonwebtoken</groupId>
      <artifactId>jjwt-jackson</artifactId><version>0.12.3</version><scope>runtime</scope></dependency>

    <!-- Kafka -->
    <dependency><groupId>org.springframework.kafka</groupId>
      <artifactId>spring-kafka</artifactId></dependency>

    <!-- gRPC -->
    <dependency><groupId>net.devh</groupId>
      <artifactId>grpc-spring-boot-starter</artifactId><version>2.15.0.RELEASE</version></dependency>

    <!-- 2FA (TOTP) -->
    <dependency><groupId>com.warrenstrange</groupId>
      <artifactId>googleauth</artifactId><version>1.5.0</version></dependency>

    <!-- Observability -->
    <dependency><groupId>io.micrometer</groupId>
      <artifactId>micrometer-registry-prometheus</artifactId></dependency>
    <dependency><groupId>io.micrometer</groupId>
      <artifactId>micrometer-tracing-bridge-otel</artifactId></dependency>

    <!-- Lombok -->
    <dependency><groupId>org.projectlombok</groupId>
      <artifactId>lombok</artifactId><optional>true</optional></dependency>

    <!-- OpenAPI docs -->
    <dependency><groupId>org.springdoc</groupId>
      <artifactId>springdoc-openapi-starter-webmvc-ui</artifactId>
      <version>2.3.0</version></dependency>

    <!-- Testing -->
    <dependency><groupId>org.springframework.boot</groupId>
      <artifactId>spring-boot-starter-test</artifactId><scope>test</scope></dependency>
    <dependency><groupId>org.springframework.security</groupId>
      <artifactId>spring-security-test</artifactId><scope>test</scope></dependency>
    <dependency><groupId>org.testcontainers</groupId>
      <artifactId>postgresql</artifactId><scope>test</scope></dependency>
    <dependency><groupId>org.testcontainers</groupId>
      <artifactId>kafka</artifactId><scope>test</scope></dependency>
  </dependencies>
</project>
```

