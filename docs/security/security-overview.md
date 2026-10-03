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

```java
// security/jwt/BankingTokenClaims.java
@Data
@Builder
public class BankingTokenClaims {

    // Standard claims (from JWT)
    private String sub;         // userID
    private String jti;         // unique token ID
    private Instant iat;
    private Instant exp;

    // User identity
    private String email;
    private String firstName;
    private String lastName;

    // Authorization
    private List<String> roles;
    private List<String> permissions;

    // Security context
    private String kycLevel;
    private boolean twoFactorVerified;

    // Audit
    private String sessionId;
    private String deviceId;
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

```java
// security/jwt/JwtTokenService.java
@Service
@RequiredArgsConstructor
public class JwtTokenService {

    // Use RS256 (asymmetric): only IAM service holds the private key,
    // all other services verify using the public key
    private final RSAPrivateKey privateKey;
    private final RSAPublicKey publicKey;

    @Value("${app.jwt.issuer:banking-iam}")
    private String issuer;

    @Value("${app.jwt.access-ttl:PT15M}")
    private Duration accessTtl;

    public String generateAccessToken(User user) {
        Instant now = Instant.now();
        return JWT.create()
                .withIssuer(issuer)
                .withAudience("banking-api")
                .withSubject(user.getId().toString())
                .withJWTId(UUID.randomUUID().toString())
                .withIssuedAt(now)
                .withExpiresAt(now.plus(accessTtl))
                .withClaim("email", user.getEmail())
                .withClaim("roles", user.getRoleNames())
                .withClaim("permissions", user.getPermissionNames())
                .withClaim("kyc_level", user.getKycLevel().name())
                .withClaim("2fa_verified", user.isTwoFactorVerified())
                .sign(Algorithm.RSA256(publicKey, privateKey));
    }

    public DecodedJWT verifyToken(String token) {
        return JWT.require(Algorithm.RSA256(publicKey, null))
                .withIssuer(issuer)
                .build()
                .verify(token);
    }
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

For fine-grained control, use Spring Security's `@PreAuthorize` with SpEL:

```java
// controller/TransactionController.java
@RestController
@RequestMapping("/v1/transfers")
public class TransferController {

    @PostMapping
    @PreAuthorize("hasPermission(#request, 'create')")
    public ResponseEntity<TransferResponse> createTransfer(
            @Valid @RequestBody TransferRequest request,
            @AuthenticationPrincipal BankingUserDetails user) {
        // Spring Security calls TransferPermissionEvaluator.hasPermission(...)
        return ResponseEntity.status(HttpStatus.CREATED)
                .body(transferService.createTransfer(user.getUserId(), request));
    }

    @GetMapping("/{id}")
    @PreAuthorize("@ownershipGuard.isOwner(#id, authentication)")
    public ResponseEntity<TransferResponse> getTransfer(@PathVariable UUID id) {
        return ResponseEntity.ok(transferService.getTransfer(id));
    }
}

// security/OwnershipGuard.java
@Component("ownershipGuard")
@RequiredArgsConstructor
public class OwnershipGuard {

    private final TransactionRepository transactionRepository;

    public boolean isOwner(UUID transactionId, Authentication auth) {
        BankingUserDetails user = (BankingUserDetails) auth.getPrincipal();
        return transactionRepository.findById(transactionId)
                .map(t -> t.getUserId().equals(user.getUserId())
                        || user.hasPermission("transactions:read:any"))
                .orElse(false);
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

```java
// encryption/FieldEncryptor.java
@Component
public class FieldEncryptor {

    private final SecretKey secretKey; // AES-256 (32 bytes) loaded from Vault

    public FieldEncryptor(@Value("${app.encryption.key}") String base64Key) {
        byte[] keyBytes = Base64.getDecoder().decode(base64Key);
        this.secretKey = new SecretKeySpec(keyBytes, "AES");
    }

    public String encrypt(String plaintext) {
        try {
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            byte[] nonce = new byte[12]; // 96-bit nonce for GCM
            new SecureRandom().nextBytes(nonce);
            cipher.init(Cipher.ENCRYPT_MODE, secretKey,
                    new GCMParameterSpec(128, nonce)); // 128-bit auth tag

            byte[] ciphertext = cipher.doFinal(plaintext.getBytes(StandardCharsets.UTF_8));

            // Prepend nonce to ciphertext for storage: [nonce | ciphertext]
            byte[] combined = new byte[nonce.length + ciphertext.length];
            System.arraycopy(nonce, 0, combined, 0, nonce.length);
            System.arraycopy(ciphertext, 0, combined, nonce.length, ciphertext.length);

            return Base64.getEncoder().encodeToString(combined);
        } catch (GeneralSecurityException e) {
            throw new EncryptionException("Encryption failed", e);
        }
    }

    public String decrypt(String encrypted) {
        try {
            byte[] combined = Base64.getDecoder().decode(encrypted);
            byte[] nonce = Arrays.copyOfRange(combined, 0, 12);
            byte[] ciphertext = Arrays.copyOfRange(combined, 12, combined.length);

            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.DECRYPT_MODE, secretKey, new GCMParameterSpec(128, nonce));

            return new String(cipher.doFinal(ciphertext), StandardCharsets.UTF_8);
        } catch (GeneralSecurityException e) {
            throw new EncryptionException("Decryption failed", e);
        }
    }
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

```yaml
# application.yml — mTLS for gRPC (grpc-spring-boot-starter)
grpc:
  server:
    port: 9001
    security:
      enabled: true
      certificate-chain: classpath:certs/server.crt
      private-key: classpath:certs/server.key
      trust-cert-collection: classpath:certs/ca.crt
      client-auth: REQUIRE   # RequireAndVerifyClientCert
  client:
    ledger-service:
      address: static://ledger-service:9003
      negotiation-type: TLS
      security:
        certificate-chain: classpath:certs/client.crt
        private-key: classpath:certs/client.key
        trust-cert-collection: classpath:certs/ca.crt
```

---

## Secrets Management

### Using HashiCorp Vault

Spring Cloud Vault integrates with Vault natively — no manual HTTP calls needed:

```xml
<!-- pom.xml -->
<dependency>
    <groupId>org.springframework.cloud</groupId>
    <artifactId>spring-cloud-starter-vault-config</artifactId>
</dependency>
```

```yaml
# application.yml
spring:
  cloud:
    vault:
      host: vault.internal
      port: 8200
      scheme: https
      authentication: KUBERNETES   # Uses K8s service account token
      kubernetes:
        role: iam-service
      kv:
        enabled: true
        backend: secret
        default-context: iam-service
  # Vault secrets are injected as Spring properties automatically:
  # secret/iam-service → app.jwt.private-key, app.encryption.key, etc.
  datasource:
    # spring-cloud-vault also handles DB credential rotation:
    url: jdbc:postgresql://postgres:5432/iam_db
    username: ${spring.datasource.username}  # Rotated by Vault dynamic secrets
    password: ${spring.datasource.password}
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

Jakarta Validation (Bean Validation) with custom constraint validators:

```java
// validation/AbaRoutingNumber.java
@Target({ElementType.FIELD})
@Retention(RetentionPolicy.RUNTIME)
@Constraint(validatedBy = AbaRoutingNumberValidator.class)
public @interface AbaRoutingNumber {
    String message() default "Invalid ABA routing number";
    Class<?>[] groups() default {};
    Class<? extends Payload>[] payload() default {};
}

// validation/AbaRoutingNumberValidator.java
public class AbaRoutingNumberValidator
        implements ConstraintValidator<AbaRoutingNumber, String> {

    @Override
    public boolean isValid(String value, ConstraintValidatorContext context) {
        if (value == null || value.length() != 9 || !value.matches("\\d{9}")) {
            return false;
        }
        // ABA checksum: 3*d1 + 7*d2 + d3 + 3*d4 + 7*d5 + d6 + 3*d7 + 7*d8 + d9 must be multiple of 10
        int[] weights = {3, 7, 1, 3, 7, 1, 3, 7, 1};
        int sum = 0;
        for (int i = 0; i < 9; i++) {
            sum += weights[i] * (value.charAt(i) - '0');
        }
        return sum % 10 == 0;
    }
}

// dto/request/TransferRequest.java
@Data
public class TransferRequest {
    @NotBlank @Pattern(regexp = "[0-9a-fA-F-]{36}")
    private String fromAccountId;

    @NotBlank @Pattern(regexp = "[0-9a-fA-F-]{36}")
    private String toAccountId;

    @NotNull @DecimalMin("0.01") @Digits(integer = 15, fraction = 2)
    private BigDecimal amount;

    @Size(max = 200)
    @Pattern(regexp = "^[^<>\"';&]*$", message = "Description contains invalid characters")
    private String description;
}
```

### SQL Injection Prevention

Every data-access style used in this project (ADR-010) is safe **only when values are bound as parameters**. None of them prevents you from concatenating strings into SQL yourself:

```java
// SAFE — Spring Data JPA uses parameterized queries automatically
Optional<User> findByEmail(String email);

// SAFE — explicit JPQL with named parameters
@Query("SELECT u FROM User u WHERE u.email = :email AND u.status = :status")
Optional<User> findActiveByEmail(@Param("email") String email,
                                 @Param("status") UserStatus status);

// NEVER bypass the ORM with raw string concatenation:
// entityManager.createNativeQuery("SELECT * FROM users WHERE email = '" + email + "'") ← VULNERABLE
```

```java
// Account Service — native Hibernate: SAFE with named parameters
session.createSelectionQuery("from Account a where a.accountNumber = :n", Account.class)
       .setParameter("n", accountNumber);
// VULNERABLE: "from Account a where a.accountNumber = '" + accountNumber + "'"  (HQL injection)

// Ledger Service — Spring JDBC: SAFE, values are bound to a PreparedStatement
jdbc.query("SELECT ... FROM ledger_accounts WHERE account_id = :id",
           new MapSqlParameterSource("id", toBytes(accountId)), ROW_MAPPER);
// VULNERABLE: jdbcTemplate.query("... WHERE account_id = '" + id + "'", ...)

// Identifiers (table/column names, ORDER BY) cannot be bound as parameters.
// Map user input to a fixed allow-list instead of concatenating it:
String orderBy = switch (sort) { case "date" -> "created_at"; case "amount" -> "amount";
                                 default -> throw new BadRequestException("sort"); };
```

---

## Rate Limiting

### Implementation

Sliding window rate limiter using Redis sorted sets:

```java
// filter/RateLimitFilter.java
@Component
@Order(2)
@RequiredArgsConstructor
@Slf4j
public class RateLimitFilter extends OncePerRequestFilter {

    private final StringRedisTemplate redisTemplate;
    private final RateLimitConfig config;

    @Override
    protected void doFilterInternal(HttpServletRequest request,
                                    HttpServletResponse response,
                                    FilterChain chain) throws ServletException, IOException {

        Authentication auth = SecurityContextHolder.getContext().getAuthentication();
        String key;
        int limit;

        if (auth != null && auth.isAuthenticated() &&
                auth.getPrincipal() instanceof BankingUserDetails user) {
            key = "ratelimit:user:" + user.getUserId();
            limit = config.getUserRequestsPerMinute();
        } else {
            key = "ratelimit:ip:" + request.getRemoteAddr();
            limit = config.getIpRequestsPerMinute();
        }

        if (!allow(key, limit, Duration.ofMinutes(1))) {
            response.setHeader("Retry-After", "60");
            response.sendError(HttpStatus.TOO_MANY_REQUESTS.value(),
                    "Too many requests — rate limit exceeded");
            return;
        }

        chain.doFilter(request, response);
    }

    private boolean allow(String key, int limit, Duration window) {
        long now = Instant.now().toEpochMilli();
        long windowStart = now - window.toMillis();

        // Sliding window using sorted set: score = timestamp, member = unique request ID
        redisTemplate.execute(new SessionCallback<>() {
            @Override
            public Object execute(RedisOperations ops) {
                ops.multi();
                ops.opsForZSet().removeRangeByScore(key, 0, windowStart);
                ops.opsForZSet().add(key, UUID.randomUUID().toString(), now);
                ops.expire(key, window);
                return ops.exec();
            }
        });

        Long count = redisTemplate.opsForZSet().count(key, windowStart, now);
        return count == null || count <= limit;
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

Configure security headers in Spring Security's `HttpSecurity`:

```java
// config/SecurityConfig.java
@Configuration
@EnableWebSecurity
public class SecurityConfig {

    @Bean
    public SecurityFilterChain securityFilterChain(HttpSecurity http) throws Exception {
        http
            .headers(headers -> headers
                .frameOptions(HeadersConfigurer.FrameOptionsConfig::deny)
                .xssProtection(xss -> xss
                    .headerValue(XXssProtectionHeaderWriter.HeaderValue.ENABLED_MODE_BLOCK))
                .contentTypeOptions(Customizer.withDefaults())
                .httpStrictTransportSecurity(hsts -> hsts
                    .maxAgeInSeconds(31_536_000)
                    .includeSubDomains(true))
                .contentSecurityPolicy(csp -> csp
                    .policyDirectives("default-src 'self'; script-src 'self'"))
                .referrerPolicy(referrer -> referrer
                    .policy(ReferrerPolicyHeaderWriter.ReferrerPolicy.STRICT_ORIGIN_WHEN_CROSS_ORIGIN))
                .permissionsPolicy(permissions -> permissions
                    .policy("geolocation=(), camera=(), microphone=()"))
            );
        return http.build();
    }
}
```

---

## PCI-DSS Compliance

For card data handling:

### 1. Never Store Full Card Numbers

```java
// domain/entity/StoredCard.java — store only the token, never raw PAN
@Entity
@Table(name = "stored_cards")
@Getter
@Setter
@NoArgsConstructor
public class StoredCard {

    @Id @GeneratedValue(strategy = GenerationType.UUID)
    private UUID id;

    @Column(nullable = false)
    private String providerToken;   // Stripe/Adyen token — never the actual PAN

    @Column(length = 4, nullable = false)
    private String lastFour;        // "4242"

    @Column(length = 20)
    private String brand;           // "visa", "mastercard"

    @Column(name = "exp_month")
    private Integer expiryMonth;

    @Column(name = "exp_year")
    private Integer expiryYear;
}
```

### 2. Use Payment Tokenization

```java
// service/CardPaymentService.java
// Card data is collected client-side via Stripe.js / Adyen SDK.
// Server receives only a short-lived token — the raw PAN never reaches our backend.

@Service
@RequiredArgsConstructor
public class CardPaymentService {

    private final Stripe stripe;

    public PaymentResult processCardPayment(CardPaymentRequest request) {
        // request.getCardToken() is from Stripe.js — we never see the actual card number
        ChargeCreateParams params = ChargeCreateParams.builder()
                .setAmount(request.getAmountInCents())
                .setCurrency("usd")
                .setSource(request.getCardToken())
                .build();

        Charge charge = Charge.create(params);
        return PaymentResult.fromStripeCharge(charge);
    }
}
```

### 3. Log Access to Card Data

```java
// service/CardManagementService.java
@Service
@RequiredArgsConstructor
@Slf4j
public class CardManagementService {

    private final StoredCardRepository cardRepository;
    private final AuditEventProducer auditProducer;

    public StoredCard getCardDetails(UUID cardId, UUID accessorId, String accessReason) {
        // Log every access to card data — required by PCI-DSS
        auditProducer.publish(AuditEvent.builder()
                .eventType("card_data_access")
                .resourceId(cardId.toString())
                .actorId(accessorId.toString())
                .metadata(Map.of("reason", accessReason))
                .build());

        return cardRepository.findById(cardId)
                .orElseThrow(() -> new CardNotFoundException(cardId));
    }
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

