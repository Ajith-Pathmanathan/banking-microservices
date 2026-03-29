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
| 403 | ACCOUNT_LOCKED | Too many failed attempts |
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
| user.deleted | banking.user.events | Account deleted |
| user.password_changed | banking.user.events | Password updated |
| user.2fa_enabled | banking.user.events | 2FA turned on |
| user.login_success | banking.user.events | Successful login |
| user.login_failed | banking.user.events | Failed login attempt |

---

## JWT Token Structure

### Access Token Claims

```json
{
  "iss": "banking-iam",
  "sub": "usr_123456789",
  "aud": ["banking-api"],
  "exp": 1705312200,
  "iat": 1705311300,
  "jti": "tok_unique_id",
  "email": "user@example.com",
  "first_name": "John",
  "last_name": "Doe",
  "roles": ["user", "premium"],
  "permissions": [
    "accounts:read",
    "accounts:create",
    "transactions:read",
    "transactions:create"
  ],
  "kyc_level": "full",
  "two_factor_verified": true
}
```

### Token Lifetimes

| Token Type | Lifetime | Storage |
|------------|----------|---------|
| Access Token | 15 minutes | Client memory only |
| Refresh Token | 7 days | Secure HTTP-only cookie + DB |
| 2FA Temp Token | 5 minutes | Redis |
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

## Folder Structure (Spring Boot - Kotlin)

```
iam-service/
├── src/
│   ├── main/
│   │   ├── kotlin/
│   │   │   └── com/yourbank/iam/
│   │   │       ├── IamServiceApplication.kt    # Main entry point
│   │   │       ├── config/
│   │   │       │   ├── SecurityConfig.kt       # Spring Security config
│   │   │       │   ├── JwtConfig.kt            # JWT configuration
│   │   │       │   ├── RedisConfig.kt          # Redis configuration
│   │   │       │   └── KafkaConfig.kt          # Kafka producer config
│   │   │       ├── domain/
│   │   │       │   ├── entity/
│   │   │       │   │   ├── User.kt
│   │   │       │   │   ├── Role.kt
│   │   │       │   │   ├── Permission.kt
│   │   │       │   │   ├── RefreshToken.kt
│   │   │       │   │   ├── TwoFactorAuth.kt
│   │   │       │   │   └── UserSession.kt
│   │   │       │   ├── enum/
│   │   │       │   │   ├── UserStatus.kt
│   │   │       │   │   └── KycStatus.kt
│   │   │       │   └── event/
│   │   │       │       ├── UserCreatedEvent.kt
│   │   │       │       └── UserLoginEvent.kt
│   │   │       ├── repository/
│   │   │       │   ├── UserRepository.kt
│   │   │       │   ├── RoleRepository.kt
│   │   │       │   ├── RefreshTokenRepository.kt
│   │   │       │   └── SessionRepository.kt
│   │   │       ├── service/
│   │   │       │   ├── AuthService.kt
│   │   │       │   ├── UserService.kt
│   │   │       │   ├── TokenService.kt
│   │   │       │   ├── TwoFactorService.kt
│   │   │       │   └── SessionService.kt
│   │   │       ├── controller/
│   │   │       │   ├── AuthController.kt
│   │   │       │   ├── UserController.kt
│   │   │       │   └── SessionController.kt
│   │   │       ├── grpc/
│   │   │       │   └── IamGrpcService.kt       # gRPC service impl
│   │   │       ├── dto/
│   │   │       │   ├── request/
│   │   │       │   │   ├── LoginRequest.kt
│   │   │       │   │   ├── RegisterRequest.kt
│   │   │       │   │   └── ChangePasswordRequest.kt
│   │   │       │   └── response/
│   │   │       │       ├── AuthResponse.kt
│   │   │       │       └── UserResponse.kt
│   │   │       ├── exception/
│   │   │       │   ├── AuthException.kt
│   │   │       │   ├── UserNotFoundException.kt
│   │   │       │   └── GlobalExceptionHandler.kt
│   │   │       ├── security/
│   │   │       │   ├── JwtTokenProvider.kt
│   │   │       │   ├── JwtAuthenticationFilter.kt
│   │   │       │   └── CustomUserDetailsService.kt
│   │   │       ├── kafka/
│   │   │       │   └── UserEventProducer.kt
│   │   │       └── util/
│   │   │           ├── PasswordValidator.kt
│   │   │           └── TotpUtil.kt
│   │   ├── proto/
│   │   │   └── iam/v1/iam.proto
│   │   └── resources/
│   │       ├── application.yml
│   │       ├── application-dev.yml
│   │       ├── application-prod.yml
│   │       └── db/
│   │           └── migration/
│   │               ├── V1__create_users_table.sql
│   │               ├── V2__create_roles_table.sql
│   │               └── V3__create_tokens_table.sql
│   └── test/
│       └── kotlin/
│           └── com/yourbank/iam/
│               ├── service/
│               │   ├── AuthServiceTest.kt
│               │   └── UserServiceTest.kt
│               ├── controller/
│               │   └── AuthControllerTest.kt
│               └── integration/
│                   └── AuthIntegrationTest.kt
├── build.gradle.kts
├── settings.gradle.kts
├── Dockerfile
├── docker-compose.yml
└── README.md
```

### Example: Main Application

```kotlin
// IamServiceApplication.kt
@SpringBootApplication
@EnableCaching
@EnableScheduling
class IamServiceApplication

fun main(args: Array<String>) {
    runApplication<IamServiceApplication>(*args)
}
```

### Example: User Entity

```kotlin
// domain/entity/User.kt
@Entity
@Table(name = "users")
data class User(
    @Id
    @GeneratedValue(strategy = GenerationType.UUID)
    val id: UUID? = null,
    
    @Column(unique = true, nullable = false)
    val email: String,
    
    @Column(name = "email_verified")
    var emailVerified: Boolean = false,
    
    @Column(name = "phone_number")
    var phoneNumber: String? = null,
    
    @Column(name = "password_hash", nullable = false)
    var passwordHash: String,
    
    @Column(name = "first_name", nullable = false)
    var firstName: String,
    
    @Column(name = "last_name", nullable = false)
    var lastName: String,
    
    @Enumerated(EnumType.STRING)
    var status: UserStatus = UserStatus.PENDING_VERIFICATION,
    
    @Enumerated(EnumType.STRING)
    @Column(name = "kyc_status")
    var kycStatus: KycStatus = KycStatus.NONE,
    
    @Column(name = "failed_login_attempts")
    var failedLoginAttempts: Int = 0,
    
    @Column(name = "locked_until")
    var lockedUntil: Instant? = null,
    
    @Column(name = "last_login_at")
    var lastLoginAt: Instant? = null,
    
    @ManyToMany(fetch = FetchType.EAGER)
    @JoinTable(
        name = "user_roles",
        joinColumns = [JoinColumn(name = "user_id")],
        inverseJoinColumns = [JoinColumn(name = "role_id")]
    )
    var roles: MutableSet<Role> = mutableSetOf(),
    
    @Column(name = "created_at")
    val createdAt: Instant = Instant.now(),
    
    @Column(name = "updated_at")
    var updatedAt: Instant = Instant.now()
)

enum class UserStatus {
    PENDING_VERIFICATION, ACTIVE, SUSPENDED, CLOSED
}

enum class KycStatus {
    NONE, PENDING, VERIFIED, REJECTED
}
```

### Example: Auth Service

```kotlin
// service/AuthService.kt
@Service
@Transactional
class AuthService(
    private val userRepository: UserRepository,
    private val passwordEncoder: PasswordEncoder,
    private val tokenService: TokenService,
    private val twoFactorService: TwoFactorService,
    private val eventProducer: UserEventProducer,
    private val redisTemplate: RedisTemplate<String, String>
) {
    private val logger = LoggerFactory.getLogger(AuthService::class.java)
    
    fun register(request: RegisterRequest): UserResponse {
        // Check if email exists
        if (userRepository.existsByEmail(request.email)) {
            throw EmailAlreadyExistsException(request.email)
        }
        
        // Validate password
        PasswordValidator.validate(request.password)
        
        // Create user
        val user = User(
            email = request.email.lowercase(),
            passwordHash = passwordEncoder.encode(request.password),
            firstName = request.firstName,
            lastName = request.lastName,
            phoneNumber = request.phoneNumber
        )
        
        val savedUser = userRepository.save(user)
        
        // Publish event
        eventProducer.publishUserCreated(savedUser)
        
        // Send verification email (async)
        sendVerificationEmail(savedUser)
        
        logger.info("User registered: ${savedUser.id}")
        
        return UserResponse.from(savedUser)
    }
    
    fun login(request: LoginRequest): AuthResponse {
        val user = userRepository.findByEmail(request.email.lowercase())
            ?: throw InvalidCredentialsException()
        
        // Check if account is locked
        if (user.isLocked()) {
            throw AccountLockedException(user.lockedUntil!!)
        }
        
        // Verify password
        if (!passwordEncoder.matches(request.password, user.passwordHash)) {
            handleFailedLogin(user)
            throw InvalidCredentialsException()
        }
        
        // Check if 2FA is enabled
        if (twoFactorService.isEnabled(user.id!!)) {
            val tempToken = tokenService.generateTempToken(user.id)
            redisTemplate.opsForValue().set(
                "2fa:$tempToken", 
                user.id.toString(),
                Duration.ofMinutes(5)
            )
            return AuthResponse.requires2FA(tempToken)
        }
        
        // Generate tokens
        return generateAuthResponse(user)
    }
    
    private fun generateAuthResponse(user: User): AuthResponse {
        val accessToken = tokenService.generateAccessToken(user)
        val refreshToken = tokenService.generateRefreshToken(user)
        
        // Update last login
        user.lastLoginAt = Instant.now()
        user.failedLoginAttempts = 0
        userRepository.save(user)
        
        // Publish event
        eventProducer.publishLoginSuccess(user)
        
        return AuthResponse(
            accessToken = accessToken,
            refreshToken = refreshToken,
            expiresIn = 900,
            user = UserResponse.from(user)
        )
    }
    
    private fun handleFailedLogin(user: User) {
        user.failedLoginAttempts++
        
        if (user.failedLoginAttempts >= 5) {
            user.lockedUntil = Instant.now().plus(Duration.ofMinutes(30))
            logger.warn("Account locked due to failed attempts: ${user.id}")
        }
        
        userRepository.save(user)
        eventProducer.publishLoginFailed(user)
    }
}
```

### Example: build.gradle.kts

```kotlin
// build.gradle.kts
plugins {
    id("org.springframework.boot") version "3.2.0"
    id("io.spring.dependency-management") version "1.1.4"
    kotlin("jvm") version "1.9.21"
    kotlin("plugin.spring") version "1.9.21"
    kotlin("plugin.jpa") version "1.9.21"
    id("com.google.protobuf") version "0.9.4"
}

group = "com.yourbank"
version = "1.0.0"

java {
    sourceCompatibility = JavaVersion.VERSION_21
}

dependencies {
    // Spring Boot
    implementation("org.springframework.boot:spring-boot-starter-web")
    implementation("org.springframework.boot:spring-boot-starter-data-jpa")
    implementation("org.springframework.boot:spring-boot-starter-data-redis")
    implementation("org.springframework.boot:spring-boot-starter-security")
    implementation("org.springframework.boot:spring-boot-starter-validation")
    implementation("org.springframework.boot:spring-boot-starter-actuator")
    
    // Kotlin
    implementation("com.fasterxml.jackson.module:jackson-module-kotlin")
    implementation("org.jetbrains.kotlin:kotlin-reflect")
    
    // Database
    runtimeOnly("org.postgresql:postgresql")
    implementation("org.flywaydb:flyway-core")
    
    // JWT
    implementation("io.jsonwebtoken:jjwt-api:0.12.3")
    runtimeOnly("io.jsonwebtoken:jjwt-impl:0.12.3")
    runtimeOnly("io.jsonwebtoken:jjwt-jackson:0.12.3")
    
    // Kafka
    implementation("org.springframework.kafka:spring-kafka")
    
    // gRPC
    implementation("net.devh:grpc-spring-boot-starter:2.15.0.RELEASE")
    implementation("io.grpc:grpc-kotlin-stub:1.4.1")
    
    // 2FA
    implementation("com.warrenstrange:googleauth:1.5.0")
    
    // Observability
    implementation("io.micrometer:micrometer-registry-prometheus")
    implementation("io.opentelemetry:opentelemetry-api")
    
    // Testing
    testImplementation("org.springframework.boot:spring-boot-starter-test")
    testImplementation("org.springframework.security:spring-security-test")
    testImplementation("io.mockk:mockk:1.13.8")
    testImplementation("org.testcontainers:postgresql")
    testImplementation("org.testcontainers:kafka")
}
```

