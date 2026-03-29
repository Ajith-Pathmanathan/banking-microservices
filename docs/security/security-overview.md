# Security Overview

## Introduction

Security is the foundation of any banking system. This document covers the comprehensive security architecture, practices, and implementations required for a production-grade banking microservices system.

---

## Security Principles

### 1. Defense in Depth
Multiple layers of security controls at every level:
- Network (firewalls, VPN, private subnets)
- Application (authentication, authorization, input validation)
- Data (encryption at rest and in transit)
- Infrastructure (container security, secrets management)

### 2. Principle of Least Privilege
Every service, user, and process has only the minimum permissions necessary.

### 3. Zero Trust
Never trust, always verify. Every request is authenticated and authorized, even internal service-to-service calls.

### 4. Security by Design
Security is built into every component from the start, not added as an afterthought.

---

## Authentication Architecture

### Token Flow

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                          Authentication Flow                                 │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                              │
│  1. Login Request                                                            │
│  ┌──────────┐         ┌───────────────┐         ┌───────────────┐          │
│  │  Client  │────────►│  API Gateway  │────────►│  IAM Service  │          │
│  └──────────┘         └───────────────┘         └───────────────┘          │
│       │                                                │                     │
│       │                                                │ Validate            │
│       │                                                │ Credentials         │
│       │                                                ▼                     │
│       │                                         ┌───────────────┐          │
│       │                                         │  Issue JWT    │          │
│       │                                         │  + Refresh    │          │
│       │                                         └───────┬───────┘          │
│       │                                                 │                    │
│       │◄────────────────────────────────────────────────┘                   │
│       │         Access Token + Refresh Token                                │
│       │                                                                      │
│  2. Subsequent Requests                                                      │
│  ┌──────────┐         ┌───────────────┐         ┌───────────────┐          │
│  │  Client  │────────►│  API Gateway  │────────►│   Service    │          │
│  └──────────┘         └───────┬───────┘         └───────────────┘          │
│       │                       │                                             │
│       │              Validate JWT                                           │
│       │              locally (public key)                                   │
│       │                       │                                             │
│       │                       ▼                                             │
│       │              Extract claims:                                        │
│       │              - user_id                                              │
│       │              - roles                                                │
│       │              - permissions                                          │
│                                                                              │
└─────────────────────────────────────────────────────────────────────────────┘
```

### JWT Structure

```go
// Access Token Claims
type AccessTokenClaims struct {
    jwt.RegisteredClaims
    
    // User identity
    UserID    string   `json:"sub"`
    Email     string   `json:"email"`
    FirstName string   `json:"first_name"`
    LastName  string   `json:"last_name"`
    
    // Authorization
    Roles       []string `json:"roles"`
    Permissions []string `json:"permissions"`
    
    // Security context
    KYCLevel        string `json:"kyc_level"`
    TwoFactorVerified bool   `json:"2fa_verified"`
    
    // Audit
    SessionID string `json:"session_id"`
    DeviceID  string `json:"device_id"`
}
```

### Token Configuration

| Token Type | Lifetime | Storage | Rotation |
|------------|----------|---------|----------|
| Access Token | 15 minutes | Memory only | On refresh |
| Refresh Token | 7 days | HTTP-only cookie + DB | On use |
| 2FA Token | 5 minutes | Redis | Single use |
| API Key | 1 year | Hashed in DB | Manual |

### JWT Signing

```go
// Use RS256 (asymmetric) for production
type JWTConfig struct {
    PrivateKeyPath string        // Only IAM service has this
    PublicKeyPath  string        // All services have this
    Issuer         string        // "banking-iam"
    Audience       []string      // ["banking-api"]
    AccessTTL      time.Duration // 15 minutes
    RefreshTTL     time.Duration // 7 days
}

func (s *TokenService) GenerateAccessToken(user *User) (string, error) {
    claims := AccessTokenClaims{
        RegisteredClaims: jwt.RegisteredClaims{
            Issuer:    s.config.Issuer,
            Subject:   user.ID,
            Audience:  s.config.Audience,
            ExpiresAt: jwt.NewNumericDate(time.Now().Add(s.config.AccessTTL)),
            IssuedAt:  jwt.NewNumericDate(time.Now()),
            ID:        uuid.New().String(),
        },
        Email:       user.Email,
        Roles:       user.GetRoles(),
        Permissions: user.GetPermissions(),
        KYCLevel:    user.KYCLevel,
    }
    
    token := jwt.NewWithClaims(jwt.SigningMethodRS256, claims)
    return token.SignedString(s.privateKey)
}
```

---

## Authorization (RBAC/ABAC)

### Role-Based Access Control (RBAC)

```sql
-- Roles hierarchy
INSERT INTO roles (name, description) VALUES
    ('user', 'Standard user'),
    ('premium', 'Premium user with higher limits'),
    ('business', 'Business account user'),
    ('admin', 'System administrator'),
    ('support', 'Customer support'),
    ('compliance', 'Compliance officer');

-- Permissions
INSERT INTO permissions (name, resource, action) VALUES
    -- Account permissions
    ('accounts:read:own', 'accounts', 'read'),
    ('accounts:read:any', 'accounts', 'read'),
    ('accounts:create', 'accounts', 'create'),
    ('accounts:close:own', 'accounts', 'close'),
    ('accounts:close:any', 'accounts', 'close'),
    
    -- Transaction permissions
    ('transactions:read:own', 'transactions', 'read'),
    ('transactions:read:any', 'transactions', 'read'),
    ('transactions:create', 'transactions', 'create'),
    
    -- Admin permissions
    ('users:read', 'users', 'read'),
    ('users:manage', 'users', 'manage'),
    ('users:suspend', 'users', 'suspend');

-- Role-Permission mapping
INSERT INTO role_permissions (role_id, permission_id) 
SELECT r.id, p.id FROM roles r, permissions p
WHERE r.name = 'user' AND p.name IN (
    'accounts:read:own',
    'accounts:create',
    'transactions:read:own',
    'transactions:create'
);
```

### Attribute-Based Access Control (ABAC)

For fine-grained control:

```go
// policy/policy.go
type Policy struct {
    Resource   string
    Action     string
    Conditions []Condition
}

type Condition struct {
    Attribute string
    Operator  string
    Value     interface{}
}

func (e *PolicyEngine) Evaluate(ctx context.Context, req PolicyRequest) bool {
    policies := e.getPolicies(req.Resource, req.Action)
    
    for _, policy := range policies {
        if e.evaluatePolicy(ctx, policy, req) {
            return true
        }
    }
    
    return false
}

// Example: User can only transfer up to their daily limit
var transferPolicy = Policy{
    Resource: "transfers",
    Action:   "create",
    Conditions: []Condition{
        {Attribute: "amount", Operator: "lte", Value: "${user.daily_limit}"},
        {Attribute: "from_account.owner_id", Operator: "eq", Value: "${user.id}"},
        {Attribute: "user.kyc_level", Operator: "in", Value: []string{"standard", "full"}},
    },
}
```

### Authorization Middleware

```go
// middleware/authorization.go
func RequirePermission(permission string) gin.HandlerFunc {
    return func(c *gin.Context) {
        claims := GetClaims(c)
        
        if !hasPermission(claims.Permissions, permission) {
            c.AbortWithStatusJSON(http.StatusForbidden, gin.H{
                "error": "Insufficient permissions",
                "code":  "FORBIDDEN",
            })
            return
        }
        
        c.Next()
    }
}

func RequireOwnership(resourceKey string) gin.HandlerFunc {
    return func(c *gin.Context) {
        claims := GetClaims(c)
        resourceOwnerID := c.GetString(resourceKey + "_owner_id")
        
        // Allow if user owns the resource OR has 'any' permission
        if claims.UserID != resourceOwnerID {
            resource := strings.Split(resourceKey, ":")[0]
            anyPermission := resource + ":read:any"
            
            if !hasPermission(claims.Permissions, anyPermission) {
                c.AbortWithStatusJSON(http.StatusForbidden, gin.H{
                    "error": "Access denied to this resource",
                    "code":  "FORBIDDEN",
                })
                return
            }
        }
        
        c.Next()
    }
}
```

---

## Encryption

### Data at Rest

```yaml
# PostgreSQL encryption
postgresql:
  # Enable TDE (Transparent Data Encryption) for disk
  data_encryption: aes-256
  
  # Column-level encryption for sensitive data
  sensitive_columns:
    - table: users
      column: ssn_encrypted
      encryption: aes-256-gcm
    - table: accounts
      column: account_number_encrypted
      encryption: aes-256-gcm
```

```go
// encryption/encryption.go
package encryption

import (
    "crypto/aes"
    "crypto/cipher"
    "crypto/rand"
    "encoding/base64"
)

type Encryptor struct {
    key []byte // 32 bytes for AES-256
}

func NewEncryptor(key []byte) *Encryptor {
    return &Encryptor{key: key}
}

func (e *Encryptor) Encrypt(plaintext string) (string, error) {
    block, err := aes.NewCipher(e.key)
    if err != nil {
        return "", err
    }
    
    gcm, err := cipher.NewGCM(block)
    if err != nil {
        return "", err
    }
    
    nonce := make([]byte, gcm.NonceSize())
    if _, err := rand.Read(nonce); err != nil {
        return "", err
    }
    
    ciphertext := gcm.Seal(nonce, nonce, []byte(plaintext), nil)
    return base64.StdEncoding.EncodeToString(ciphertext), nil
}

func (e *Encryptor) Decrypt(ciphertext string) (string, error) {
    data, err := base64.StdEncoding.DecodeString(ciphertext)
    if err != nil {
        return "", err
    }
    
    block, err := aes.NewCipher(e.key)
    if err != nil {
        return "", err
    }
    
    gcm, err := cipher.NewGCM(block)
    if err != nil {
        return "", err
    }
    
    nonceSize := gcm.NonceSize()
    nonce, ciphertextBytes := data[:nonceSize], data[nonceSize:]
    
    plaintext, err := gcm.Open(nil, nonce, ciphertextBytes, nil)
    if err != nil {
        return "", err
    }
    
    return string(plaintext), nil
}
```

### Data in Transit

All services communicate over TLS 1.3:

```yaml
# TLS configuration
tls:
  min_version: "1.3"
  cipher_suites:
    - TLS_AES_256_GCM_SHA384
    - TLS_CHACHA20_POLY1305_SHA256
  cert_file: /etc/certs/server.crt
  key_file: /etc/certs/server.key
  ca_file: /etc/certs/ca.crt
```

```go
// Internal gRPC with mTLS
func NewGRPCServer() (*grpc.Server, error) {
    cert, err := tls.LoadX509KeyPair(certFile, keyFile)
    if err != nil {
        return nil, err
    }
    
    certPool := x509.NewCertPool()
    ca, err := ioutil.ReadFile(caFile)
    if err != nil {
        return nil, err
    }
    certPool.AppendCertsFromPEM(ca)
    
    tlsConfig := &tls.Config{
        Certificates: []tls.Certificate{cert},
        ClientCAs:    certPool,
        ClientAuth:   tls.RequireAndVerifyClientCert,
        MinVersion:   tls.VersionTLS13,
    }
    
    return grpc.NewServer(
        grpc.Creds(credentials.NewTLS(tlsConfig)),
    ), nil
}
```

---

## Secrets Management

### Using HashiCorp Vault

```go
// secrets/vault.go
package secrets

import (
    vault "github.com/hashicorp/vault/api"
)

type VaultClient struct {
    client *vault.Client
}

func NewVaultClient(address, token string) (*VaultClient, error) {
    config := vault.DefaultConfig()
    config.Address = address
    
    client, err := vault.NewClient(config)
    if err != nil {
        return nil, err
    }
    
    client.SetToken(token)
    
    return &VaultClient{client: client}, nil
}

func (v *VaultClient) GetDatabaseCredentials(path string) (*DBCredentials, error) {
    secret, err := v.client.Logical().Read(path)
    if err != nil {
        return nil, err
    }
    
    return &DBCredentials{
        Username: secret.Data["username"].(string),
        Password: secret.Data["password"].(string),
    }, nil
}

func (v *VaultClient) GetEncryptionKey(path string) ([]byte, error) {
    secret, err := v.client.Logical().Read(path)
    if err != nil {
        return nil, err
    }
    
    keyBase64 := secret.Data["key"].(string)
    return base64.StdEncoding.DecodeString(keyBase64)
}
```

### Kubernetes Secrets (with External Secrets Operator)

```yaml
# external-secrets.yaml
apiVersion: external-secrets.io/v1beta1
kind: ExternalSecret
metadata:
  name: iam-service-secrets
spec:
  refreshInterval: 1h
  secretStoreRef:
    name: vault-backend
    kind: SecretStore
  target:
    name: iam-service-secrets
  data:
    - secretKey: jwt-private-key
      remoteRef:
        key: secret/data/iam/jwt
        property: private_key
    - secretKey: db-password
      remoteRef:
        key: secret/data/iam/database
        property: password
    - secretKey: encryption-key
      remoteRef:
        key: secret/data/iam/encryption
        property: key
```

---

## Input Validation & Sanitization

### Request Validation

```go
// validation/validators.go
package validation

import (
    "regexp"
    "github.com/go-playground/validator/v10"
)

var validate *validator.Validate

func init() {
    validate = validator.New()
    
    // Custom validators
    validate.RegisterValidation("account_number", validateAccountNumber)
    validate.RegisterValidation("routing_number", validateRoutingNumber)
    validate.RegisterValidation("safe_string", validateSafeString)
    validate.RegisterValidation("no_sql_injection", validateNoSQLInjection)
}

func validateAccountNumber(fl validator.FieldLevel) bool {
    an := fl.Field().String()
    matched, _ := regexp.MatchString(`^[0-9]{8,17}$`, an)
    return matched
}

func validateRoutingNumber(fl validator.FieldLevel) bool {
    rn := fl.Field().String()
    if len(rn) != 9 {
        return false
    }
    // ABA routing number checksum validation
    return validateABAChecksum(rn)
}

func validateSafeString(fl validator.FieldLevel) bool {
    s := fl.Field().String()
    // Block common injection patterns
    dangerous := []string{"<script", "javascript:", "onerror", "onclick"}
    for _, d := range dangerous {
        if strings.Contains(strings.ToLower(s), d) {
            return false
        }
    }
    return true
}

// Example usage
type TransferRequest struct {
    FromAccountID string `json:"from_account_id" validate:"required,uuid"`
    ToAccountID   string `json:"to_account_id" validate:"required,uuid"`
    Amount        string `json:"amount" validate:"required,numeric,gt=0"`
    Description   string `json:"description" validate:"max=200,safe_string"`
}
```

### SQL Injection Prevention

```go
// NEVER do this:
query := fmt.Sprintf("SELECT * FROM users WHERE email = '%s'", email) // VULNERABLE!

// ALWAYS use parameterized queries:
query := "SELECT * FROM users WHERE email = $1"
row := db.QueryRow(query, email)

// Or use an ORM like sqlc:
user, err := queries.GetUserByEmail(ctx, email)
```

---

## Rate Limiting

### Implementation

```go
// ratelimit/ratelimit.go
package ratelimit

import (
    "context"
    "time"
    
    "github.com/redis/go-redis/v9"
)

type RateLimiter struct {
    redis  *redis.Client
    config Config
}

type Config struct {
    // Per-user limits
    UserRequestsPerMinute int
    UserTransfersPerDay   int
    
    // Per-IP limits (for unauthenticated)
    IPRequestsPerMinute int
    
    // Per-endpoint limits
    LoginAttemptsPerMinute int
    PasswordResetPerHour   int
}

func (r *RateLimiter) Allow(ctx context.Context, key string, limit int, window time.Duration) (bool, error) {
    now := time.Now().Unix()
    windowStart := now - int64(window.Seconds())
    
    pipe := r.redis.Pipeline()
    
    // Remove old entries
    pipe.ZRemRangeByScore(ctx, key, "0", fmt.Sprintf("%d", windowStart))
    
    // Count current
    countCmd := pipe.ZCard(ctx, key)
    
    // Add current request
    pipe.ZAdd(ctx, key, redis.Z{Score: float64(now), Member: now})
    
    // Set expiry
    pipe.Expire(ctx, key, window)
    
    _, err := pipe.Exec(ctx)
    if err != nil {
        return false, err
    }
    
    return countCmd.Val() < int64(limit), nil
}

// Middleware
func RateLimitMiddleware(limiter *RateLimiter) gin.HandlerFunc {
    return func(c *gin.Context) {
        var key string
        var limit int
        
        claims, ok := GetClaims(c)
        if ok {
            key = "ratelimit:user:" + claims.UserID
            limit = limiter.config.UserRequestsPerMinute
        } else {
            key = "ratelimit:ip:" + c.ClientIP()
            limit = limiter.config.IPRequestsPerMinute
        }
        
        allowed, err := limiter.Allow(c.Request.Context(), key, limit, time.Minute)
        if err != nil {
            c.AbortWithStatusJSON(500, gin.H{"error": "Rate limit check failed"})
            return
        }
        
        if !allowed {
            c.Header("Retry-After", "60")
            c.AbortWithStatusJSON(429, gin.H{
                "error": "Too many requests",
                "code":  "RATE_LIMIT_EXCEEDED",
            })
            return
        }
        
        c.Next()
    }
}
```

### Rate Limit Tiers

| User Type | Requests/min | Transfers/day | Login Attempts |
|-----------|--------------|---------------|----------------|
| Unauthenticated | 20 | N/A | 5/15min |
| Standard User | 100 | 10 | 5/15min |
| Premium User | 500 | 50 | 5/15min |
| Business User | 1000 | 200 | 10/15min |
| API Partner | 5000 | 1000 | 20/15min |

---

## Security Headers

```go
// middleware/security_headers.go
func SecurityHeaders() gin.HandlerFunc {
    return func(c *gin.Context) {
        // Prevent clickjacking
        c.Header("X-Frame-Options", "DENY")
        
        // XSS Protection
        c.Header("X-Content-Type-Options", "nosniff")
        c.Header("X-XSS-Protection", "1; mode=block")
        
        // Content Security Policy
        c.Header("Content-Security-Policy", "default-src 'self'; script-src 'self'; style-src 'self'")
        
        // HSTS
        c.Header("Strict-Transport-Security", "max-age=31536000; includeSubDomains")
        
        // Prevent MIME sniffing
        c.Header("X-Content-Type-Options", "nosniff")
        
        // Referrer Policy
        c.Header("Referrer-Policy", "strict-origin-when-cross-origin")
        
        // Permissions Policy
        c.Header("Permissions-Policy", "geolocation=(), camera=(), microphone=()")
        
        c.Next()
    }
}
```

---

## PCI-DSS Compliance

For card data handling:

### 1. Never Store Full Card Numbers

```go
// Store only:
// - Token from payment provider (Stripe, etc.)
// - Last 4 digits
// - Card type

type StoredCard struct {
    Token       string `json:"token"`       // Stripe token
    LastFour    string `json:"last_four"`   // "4242"
    Brand       string `json:"brand"`       // "visa"
    ExpiryMonth int    `json:"exp_month"`
    ExpiryYear  int    `json:"exp_year"`
}
```

### 2. Use Payment Tokenization

```go
// Direct card collection goes through Stripe.js (client-side)
// Server only receives tokens

func (s *PaymentService) ProcessCardPayment(req PaymentRequest) (*Payment, error) {
    // req.CardToken is from Stripe.js - we never see the actual card number
    charge, err := s.stripeClient.Charges.New(&stripe.ChargeParams{
        Amount:   stripe.Int64(req.Amount),
        Currency: stripe.String("usd"),
        Source:   &stripe.SourceParams{Token: stripe.String(req.CardToken)},
    })
    // ...
}
```

### 3. Log Access to Card Data

```go
func (s *PaymentService) GetCardDetails(cardID string, accessorID string) (*Card, error) {
    // Log every access
    s.auditLogger.Log(AuditEvent{
        EventType:   "card_data_access",
        AccessorID:  accessorID,
        ResourceID:  cardID,
        AccessTime:  time.Now(),
        AccessReason: "customer_support_request",
    })
    
    return s.cardRepo.Get(cardID)
}
```

---

## Security Monitoring

### Alerts

```yaml
# alertmanager/rules.yml
groups:
  - name: security
    rules:
      - alert: HighFailedLoginRate
        expr: rate(login_attempts_failed_total[5m]) > 10
        for: 2m
        labels:
          severity: warning
        annotations:
          summary: "High rate of failed login attempts"
      
      - alert: SuspiciousActivityDetected
        expr: suspicious_activity_detected_total > 0
        labels:
          severity: critical
        annotations:
          summary: "Suspicious activity detected"
      
      - alert: UnauthorizedAccessAttempt
        expr: unauthorized_access_attempts_total > 0
        labels:
          severity: critical
        annotations:
          summary: "Unauthorized access attempt detected"
```

### Security Metrics

| Metric | Description |
|--------|-------------|
| `login_attempts_total` | Total login attempts |
| `login_attempts_failed_total` | Failed login attempts |
| `2fa_bypass_attempts_total` | 2FA bypass attempts |
| `rate_limit_exceeded_total` | Rate limit violations |
| `unauthorized_access_total` | Unauthorized access attempts |
| `suspicious_ip_blocked_total` | Blocked suspicious IPs |

---

## Security Checklist

### Authentication
- [x] Strong password policy (12+ chars, complexity)
- [x] Password hashing (Argon2id or BCrypt)
- [x] Account lockout after failed attempts
- [x] 2FA/MFA support
- [x] Secure session management
- [x] JWT with short expiry

### Authorization
- [x] RBAC implemented
- [x] Resource ownership validation
- [x] API rate limiting
- [x] Input validation

### Encryption
- [x] TLS 1.3 for all traffic
- [x] Sensitive data encrypted at rest
- [x] Secrets in vault, not code/config

### Monitoring
- [x] Security event logging
- [x] Failed login monitoring
- [x] Anomaly detection
- [x] Real-time alerting

### Compliance
- [x] PCI-DSS requirements
- [x] GDPR data protection
- [x] Audit logging for SOX
- [x] BSA/AML screening

