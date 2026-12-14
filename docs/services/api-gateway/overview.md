# API Gateway Service

## Overview

The API Gateway is the single entry point for all client requests. Built with **Spring Cloud Gateway** (reactive, Project Reactor), it handles JWT authentication, rate limiting, routing, circuit breaking, and distributed tracing — consistent with the rest of the platform's Java stack.

> **Note on reactive programming:** Spring Cloud Gateway runs on Project Reactor (WebFlux), not the servlet stack. Custom filters use `ServerWebExchange` and return `Mono<Void>`. This is still Java 21, but the programming model is reactive rather than imperative. Keep filter code non-blocking — never use `Thread.sleep`, blocking I/O, or `CompletableFuture.get()` inside a filter.

---

## Responsibilities

| Responsibility | Description |
|----------------|-------------|
| **Authentication** | Validate RS256 JWT tokens on every request |
| **Authorization** | Enforce path-level access rules |
| **Rate Limiting** | Token bucket per user/IP via Redis |
| **Request Routing** | Route to correct microservice by path |
| **Circuit Breaking** | Resilience4j per downstream service |
| **Request/Response Transformation** | Inject request IDs, security headers |
| **SSL Termination** | Handle HTTPS at edge |
| **Logging & Tracing** | Propagate X-Request-ID, OpenTelemetry trace headers |
| **CORS Handling** | Cross-origin resource sharing |
| **Fallback Responses** | Meaningful error messages when a service is down |

---

## Tech Stack

| Component | Technology |
|-----------|------------|
| **Language** | Java 21+ |
| **Framework** | Spring Boot 3.2+ + Spring Cloud Gateway |
| **Reactive Engine** | Project Reactor (WebFlux) |
| **Auth** | Spring Security + OAuth2 Resource Server (RS256) |
| **Rate Limiting** | Spring Cloud Gateway + Redis (token bucket) |
| **Circuit Breaker** | Resilience4j via Spring Cloud CircuitBreaker |
| **Cache** | Redis 7 (Spring Data Redis Reactive) |
| **Metrics** | Micrometer + Prometheus |
| **Tracing** | Micrometer Tracing + OpenTelemetry |
| **Builds** | Gradle 8.5+ |

---

## Architecture

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                              API GATEWAY                                     │
│                                                                              │
│  ┌─────────────────────────────────────────────────────────────────────┐   │
│  │                        Request Pipeline                              │   │
│  │                                                                      │   │
│  │  1. SSL       2. Rate      3. Auth      4. Route     5. Circuit     │   │
│  │  Termination  Limiting     Validation   Matching     Breaker        │   │
│  │  ─────────►  ─────────►  ─────────►   ─────────►   ─────────►      │   │
│  │                                                                      │   │
│  └──────────────────────────────────────────────────────────┬──────────┘   │
│                                                              │              │
│        ┌────────────┬────────────┬────────────┬────────────┬┘              │
│        │            │            │            │            │               │
│        ▼            ▼            ▼            ▼            ▼               │
│  ┌──────────┐ ┌──────────┐ ┌──────────┐ ┌──────────┐ ┌──────────┐        │
│  │   IAM    │ │ Account  │ │  Ledger  │ │  Trans   │ │ Payment  │        │
│  │ Service  │ │ Service  │ │ Service  │ │ Service  │ │ Service  │        │
│  └──────────┘ └──────────┘ └──────────┘ └──────────┘ └──────────┘        │
│                                                                              │
│  ┌─────────────────────────────────────────────────────────────────────┐   │
│  │                        Response Pipeline                             │   │
│  │                                                                      │   │
│  │  1. Security    2. Error      3. Metrics     4. Logging             │   │
│  │  Headers        Handling      Recording      & Tracing              │   │
│  │  ◄───────────  ◄───────────  ◄───────────  ◄───────────             │   │
│  └─────────────────────────────────────────────────────────────────────┘   │
└─────────────────────────────────────────────────────────────────────────────┘
```

---

## Route Configuration

Routes are defined in `application.yml`. Spring Cloud Gateway matches by path predicate, applies per-route filters, then proxies to the upstream service URI.

```yaml
# application.yml — routes section
spring:
  cloud:
    gateway:
      # Global filters applied to every route
      default-filters:
        - AddResponseHeader=X-Gateway-Version, 1.0
        - DedupeResponseHeader=Access-Control-Allow-Credentials Access-Control-Allow-Origin

      routes:
        # Public auth endpoints — no JWT, strict rate limit
        - id: iam-auth
          uri: http://iam-service:8001
          predicates:
            - Path=/v1/auth/**
          filters:
            - name: RequestRateLimiter
              args:
                redis-rate-limiter.replenishRate: 20
                redis-rate-limiter.burstCapacity: 40
            - name: CircuitBreaker
              args:
                name: iam-cb
                fallbackUri: forward:/fallback/iam

        # User management
        - id: iam-users
          uri: http://iam-service:8001
          predicates:
            - Path=/v1/users/**
          filters:
            - name: RequestRateLimiter
              args:
                redis-rate-limiter.replenishRate: 100
                redis-rate-limiter.burstCapacity: 200
            - name: CircuitBreaker
              args:
                name: iam-cb
                fallbackUri: forward:/fallback/iam

        # Account management
        - id: account-service
          uri: http://account-service:8002
          predicates:
            - Path=/v1/accounts/**, /v1/beneficiaries/**, /v1/account-types/**
          filters:
            - name: RequestRateLimiter
              args:
                redis-rate-limiter.replenishRate: 100
                redis-rate-limiter.burstCapacity: 200
            - name: CircuitBreaker
              args:
                name: account-cb
                fallbackUri: forward:/fallback/account

        # Ledger / balances — higher read rate (frequent polling)
        - id: ledger-service
          uri: http://ledger-service:8003
          predicates:
            - Path=/v1/balances/**
          filters:
            - name: RequestRateLimiter
              args:
                redis-rate-limiter.replenishRate: 200
                redis-rate-limiter.burstCapacity: 400
            - name: CircuitBreaker
              args:
                name: ledger-cb
                fallbackUri: forward:/fallback/ledger

        # Transactions & transfers — tighter rate limit (financial mutations)
        - id: transaction-service
          uri: http://transaction-service:8004
          predicates:
            - Path=/v1/transactions/**, /v1/transfers/**
          filters:
            - name: RequestRateLimiter
              args:
                redis-rate-limiter.replenishRate: 30
                redis-rate-limiter.burstCapacity: 60
            - name: CircuitBreaker
              args:
                name: transaction-cb
                fallbackUri: forward:/fallback/transaction

        # External payments — same tight limit
        - id: payment-service
          uri: http://payment-service:8005
          predicates:
            - Path=/v1/payments/**
          filters:
            - name: RequestRateLimiter
              args:
                redis-rate-limiter.replenishRate: 30
                redis-rate-limiter.burstCapacity: 60
            - name: CircuitBreaker
              args:
                name: payment-cb
                fallbackUri: forward:/fallback/payment

        # Notifications
        - id: notification-service
          uri: http://notification-service:8006
          predicates:
            - Path=/v1/notifications/**
          filters:
            - name: RequestRateLimiter
              args:
                redis-rate-limiter.replenishRate: 50
                redis-rate-limiter.burstCapacity: 100
            - name: CircuitBreaker
              args:
                name: notification-cb
                fallbackUri: forward:/fallback/notification

      globalcors:
        corsConfigurations:
          '[/**]':
            allowedOriginPatterns:
              - "https://*.yourbank.com"
            allowedMethods: [GET, POST, PUT, PATCH, DELETE, OPTIONS]
            allowedHeaders:
              - Authorization
              - Content-Type
              - X-Idempotency-Key
              - X-Request-ID
            allowCredentials: true
            maxAge: 3600
```

---

## JWT Authentication (RS256)

Spring Security OAuth2 Resource Server validates RS256 JWTs automatically using the IAM public key. No manual JWT parsing is needed — Spring rejects any token not signed with RS256.

> The gateway holds **only the public key** — never the IAM private key. Tokens are signed by the IAM service and verified here.

```yaml
# application.yml — security
spring:
  security:
    oauth2:
      resourceserver:
        jwt:
          # Public key PEM mounted from a Kubernetes secret or Vault
          public-key-location: file:${JWT_PUBLIC_KEY_PATH:/run/secrets/iam_public_key.pem}
          # Alternative: auto-fetch from IAM's JWKS endpoint (rotates keys automatically)
          # jwk-set-uri: http://iam-service:8001/.well-known/jwks.json
```

```java
// config/SecurityConfig.java
package com.yourbank.gateway.config;

import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.security.config.annotation.web.reactive.EnableWebFluxSecurity;
import org.springframework.security.config.web.server.ServerHttpSecurity;
import org.springframework.security.oauth2.server.resource.authentication.JwtGrantedAuthoritiesConverter;
import org.springframework.security.oauth2.server.resource.authentication.ReactiveJwtAuthenticationConverter;
import org.springframework.security.oauth2.server.resource.authentication.ReactiveJwtGrantedAuthoritiesConverterAdapter;
import org.springframework.security.web.server.SecurityWebFilterChain;

@Configuration
@EnableWebFluxSecurity
public class SecurityConfig {

    @Bean
    public SecurityWebFilterChain securityWebFilterChain(ServerHttpSecurity http) {
        return http
            .csrf(ServerHttpSecurity.CsrfSpec::disable)
            .authorizeExchange(exchanges -> exchanges
                // Public: login, register, refresh, forgot-password, reset-password
                .pathMatchers("/v1/auth/**").permitAll()
                // Actuator liveness/readiness only — never expose full actuator publicly
                .pathMatchers("/actuator/health/liveness",
                              "/actuator/health/readiness").permitAll()
                // Everything else requires a valid RS256 JWT
                .anyExchange().authenticated()
            )
            // RS256 validation — Spring reads the public key from application.yml
            // Any token signed with a different algorithm is rejected automatically
            .oauth2ResourceServer(oauth2 -> oauth2
                .jwt(jwt -> jwt.jwtAuthenticationConverter(jwtAuthenticationConverter()))
            )
            .build();
    }

    @Bean
    public ReactiveJwtAuthenticationConverter jwtAuthenticationConverter() {
        var grantedAuthoritiesConverter = new JwtGrantedAuthoritiesConverter();
        // Map the "roles" claim to Spring Security GrantedAuthorities with ROLE_ prefix
        grantedAuthoritiesConverter.setAuthoritiesClaimName("roles");
        grantedAuthoritiesConverter.setAuthorityPrefix("ROLE_");

        var converter = new ReactiveJwtAuthenticationConverter();
        converter.setJwtGrantedAuthoritiesConverter(
            new ReactiveJwtGrantedAuthoritiesConverterAdapter(grantedAuthoritiesConverter));
        return converter;
    }
}
```

---

## Global Filters

```java
// filter/RequestIdFilter.java
package com.yourbank.gateway.filter;

import lombok.extern.slf4j.Slf4j;
import org.springframework.cloud.gateway.filter.GatewayFilterChain;
import org.springframework.cloud.gateway.filter.GlobalFilter;
import org.springframework.core.Ordered;
import org.springframework.http.server.reactive.ServerHttpRequest;
import org.springframework.stereotype.Component;
import org.springframework.web.server.ServerWebExchange;
import reactor.core.publisher.Mono;

import java.util.UUID;

@Slf4j
@Component
public class RequestIdFilter implements GlobalFilter, Ordered {

    @Override
    public Mono<Void> filter(ServerWebExchange exchange, GatewayFilterChain chain) {
        String requestId = exchange.getRequest().getHeaders().getFirst("X-Request-ID");
        if (requestId == null || requestId.isBlank()) {
            requestId = UUID.randomUUID().toString();
        }

        ServerHttpRequest mutatedRequest = exchange.getRequest().mutate()
            .header("X-Request-ID", requestId)
            .build();

        String finalRequestId = requestId;
        return chain.filter(exchange.mutate().request(mutatedRequest).build())
            .doOnSubscribe(s -> log.debug("{} {} requestId={}",
                exchange.getRequest().getMethod(),
                exchange.getRequest().getURI().getPath(),
                finalRequestId));
    }

    @Override
    public int getOrder() { return Ordered.HIGHEST_PRECEDENCE; }
}
```

```java
// filter/SecurityHeadersFilter.java
package com.yourbank.gateway.filter;

import org.springframework.cloud.gateway.filter.GatewayFilterChain;
import org.springframework.cloud.gateway.filter.GlobalFilter;
import org.springframework.core.Ordered;
import org.springframework.http.HttpHeaders;
import org.springframework.stereotype.Component;
import org.springframework.web.server.ServerWebExchange;
import reactor.core.publisher.Mono;

@Component
public class SecurityHeadersFilter implements GlobalFilter, Ordered {

    @Override
    public Mono<Void> filter(ServerWebExchange exchange, GatewayFilterChain chain) {
        return chain.filter(exchange).then(Mono.fromRunnable(() -> {
            HttpHeaders headers = exchange.getResponse().getHeaders();
            headers.set("X-Content-Type-Options",   "nosniff");
            headers.set("X-Frame-Options",           "DENY");
            headers.set("X-XSS-Protection",          "1; mode=block");
            headers.set("Strict-Transport-Security", "max-age=31536000; includeSubDomains");
            headers.set("Cache-Control",             "no-store");
            headers.set("Referrer-Policy",           "no-referrer");
        }));
    }

    @Override
    public int getOrder() { return Ordered.LOWEST_PRECEDENCE; }
}
```

---

## Rate Limiting

> **`docs/security/rate-limiting.md` wins.** The numbers, the code below and the `RequestRateLimiter` blocks in the routes are
> outdated and change on the gateway day (list in that doc, "Docs still to align"). Spring's numbers are per **second**: 20
> on `/v1/auth/**` would allow 1,200 login tries a minute from one IP.

Spring Cloud Gateway's built-in `RequestRateLimiterGatewayFilterFactory` uses a **token bucket** algorithm backed by Redis. Limits are resolved per authenticated user (JWT `sub` claim) or per IP for unauthenticated endpoints.

```java
// config/RateLimiterConfig.java
package com.yourbank.gateway.config;

import org.springframework.cloud.gateway.filter.ratelimit.KeyResolver;
import org.springframework.cloud.gateway.filter.ratelimit.RedisRateLimiter;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import reactor.core.publisher.Mono;

@Configuration
public class RateLimiterConfig {

    /**
     * Rate limit key: authenticated user ID (JWT sub) for protected routes,
     * client IP for public routes. Prevents one user from consuming shared quota.
     */
    @Bean
    public KeyResolver userKeyResolver() {
        return exchange -> exchange.getPrincipal()
            .map(principal -> "rl:user:" + principal.getName())
            .switchIfEmpty(
                Mono.justOrEmpty(exchange.getRequest().getRemoteAddress())
                    .map(addr -> "rl:ip:" + addr.getAddress().getHostAddress())
            )
            .defaultIfEmpty("rl:ip:unknown");
    }

    /**
     * Rate limit tiers (replenishRate tokens/sec / burstCapacity max):
     *   default:     100 / 200  — standard read/write
     *   financial:    30 /  60  — transfer and payment mutations
     *   public:       20 /  40  — unauthenticated auth endpoints
     */
    @Bean
    public RedisRateLimiter defaultRateLimiter() {
        return new RedisRateLimiter(100, 200, 1);
    }

    @Bean
    public RedisRateLimiter financialRateLimiter() {
        return new RedisRateLimiter(30, 60, 1);
    }
}
```

---

## Circuit Breaker (Resilience4j)

Each downstream service has its own circuit breaker instance. Financial services (ledger, transaction, payment) use stricter thresholds and longer open-state windows.

```yaml
# application.yml — circuit breaker config
resilience4j:
  circuitbreaker:
    instances:
      iam-cb:
        slidingWindowSize: 10
        failureRateThreshold: 50
        waitDurationInOpenState: 30s
        permittedNumberOfCallsInHalfOpenState: 3
      account-cb:
        slidingWindowSize: 10
        failureRateThreshold: 50
        waitDurationInOpenState: 30s
        permittedNumberOfCallsInHalfOpenState: 3
      ledger-cb:
        slidingWindowSize: 10
        failureRateThreshold: 30          # stricter — ledger is critical path
        waitDurationInOpenState: 60s
        permittedNumberOfCallsInHalfOpenState: 2
      transaction-cb:
        slidingWindowSize: 10
        failureRateThreshold: 50
        waitDurationInOpenState: 60s      # longer window for financial ops
        permittedNumberOfCallsInHalfOpenState: 2
      payment-cb:
        slidingWindowSize: 10
        failureRateThreshold: 50
        waitDurationInOpenState: 60s
        permittedNumberOfCallsInHalfOpenState: 2
      notification-cb:
        slidingWindowSize: 10
        failureRateThreshold: 60          # lenient — notifications are non-critical
        waitDurationInOpenState: 15s
        permittedNumberOfCallsInHalfOpenState: 5
```

```java
// controller/FallbackController.java
package com.yourbank.gateway.controller;

import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ServerWebExchange;
import reactor.core.publisher.Mono;

import java.time.Instant;
import java.util.Map;

@RestController
public class FallbackController {

    @RequestMapping("/fallback/iam")
    public Mono<Map<String, Object>> iamFallback(ServerWebExchange exchange) {
        exchange.getResponse().setStatusCode(HttpStatus.SERVICE_UNAVAILABLE);
        return fallback("IAM_SERVICE_UNAVAILABLE",
            "Authentication service is temporarily unavailable. Please try again shortly.",
            exchange, true);
    }

    @RequestMapping("/fallback/account")
    public Mono<Map<String, Object>> accountFallback(ServerWebExchange exchange) {
        exchange.getResponse().setStatusCode(HttpStatus.SERVICE_UNAVAILABLE);
        return fallback("ACCOUNT_SERVICE_UNAVAILABLE",
            "Account service is temporarily unavailable. Please try again shortly.",
            exchange, true);
    }

    @RequestMapping("/fallback/transaction")
    public Mono<Map<String, Object>> transactionFallback(ServerWebExchange exchange) {
        exchange.getResponse().setStatusCode(HttpStatus.SERVICE_UNAVAILABLE);
        // Explicitly reassure the user: no funds were moved
        return fallback("TRANSACTION_SERVICE_UNAVAILABLE",
            "Transaction service is temporarily unavailable. Your funds are safe — no transaction was processed.",
            exchange, true);
    }

    @RequestMapping("/fallback/payment")
    public Mono<Map<String, Object>> paymentFallback(ServerWebExchange exchange) {
        exchange.getResponse().setStatusCode(HttpStatus.SERVICE_UNAVAILABLE);
        return fallback("PAYMENT_SERVICE_UNAVAILABLE",
            "Payment service is temporarily unavailable. No payment was submitted.",
            exchange, true);
    }

    @RequestMapping("/fallback/ledger")
    public Mono<Map<String, Object>> ledgerFallback(ServerWebExchange exchange) {
        exchange.getResponse().setStatusCode(HttpStatus.SERVICE_UNAVAILABLE);
        return fallback("LEDGER_SERVICE_UNAVAILABLE",
            "Balance service is temporarily unavailable. Please try again shortly.",
            exchange, true);
    }

    @RequestMapping("/fallback/notification")
    public Mono<Map<String, Object>> notificationFallback(ServerWebExchange exchange) {
        exchange.getResponse().setStatusCode(HttpStatus.SERVICE_UNAVAILABLE);
        return fallback("NOTIFICATION_SERVICE_UNAVAILABLE",
            "Notification service is temporarily unavailable.",
            exchange, false);
    }

    private Mono<Map<String, Object>> fallback(String code, String message,
                                                ServerWebExchange exchange,
                                                boolean retryable) {
        String requestId = exchange.getRequest().getHeaders().getFirst("X-Request-ID");
        return Mono.just(Map.of(
            "error", Map.of("code", code, "message", message),
            "meta", Map.of(
                "request_id", requestId != null ? requestId : "unknown",
                "timestamp", Instant.now().toString(),
                "retryable", retryable
            )
        ));
    }
}
```

---

## Full Application Configuration

```yaml
# application.yml
spring:
  application:
    name: api-gateway

  data:
    redis:
      host: ${REDIS_HOST:localhost}
      port: ${REDIS_PORT:6379}

  security:
    oauth2:
      resourceserver:
        jwt:
          public-key-location: file:${JWT_PUBLIC_KEY_PATH:/run/secrets/iam_public_key.pem}

server:
  port: 8000

management:
  endpoints:
    web:
      exposure:
        include: health,info,prometheus,metrics
  endpoint:
    health:
      probes:
        enabled: true    # /actuator/health/liveness + /actuator/health/readiness
      show-details: always
  metrics:
    tags:
      application: ${spring.application.name}

logging:
  level:
    org.springframework.cloud.gateway: INFO
    com.yourbank.gateway: DEBUG
```

---

## build.gradle

```groovy
plugins {
    id 'java'
    id 'org.springframework.boot' version '3.2.0'
    id 'io.spring.dependency-management' version '1.1.4'
}

group = 'com.yourbank'
version = '1.0.0'

java {
    sourceCompatibility = JavaVersion.VERSION_21
}

ext {
    set('springCloudVersion', "2023.0.0")
}

repositories {
    mavenCentral()
}

dependencies {
    // Spring Cloud Gateway (includes WebFlux — do NOT add spring-boot-starter-web)
    implementation 'org.springframework.cloud:spring-cloud-starter-gateway'

    // Security — RS256 JWT validation (no manual parsing needed)
    implementation 'org.springframework.boot:spring-boot-starter-oauth2-resource-server'
    implementation 'org.springframework.boot:spring-boot-starter-security'

    // Rate limiting — Redis-backed token bucket
    implementation 'org.springframework.boot:spring-boot-starter-data-redis-reactive'

    // Circuit breaker — Resilience4j
    implementation 'org.springframework.cloud:spring-cloud-starter-circuitbreaker-resilience4j'

    // Observability — consistent with all other services
    implementation 'org.springframework.boot:spring-boot-starter-actuator'
    implementation 'io.micrometer:micrometer-registry-prometheus'
    implementation 'io.micrometer:micrometer-tracing-bridge-otel'
    implementation 'io.opentelemetry:opentelemetry-exporter-otlp'

    // Lombok
    compileOnly 'org.projectlombok:lombok'
    annotationProcessor 'org.projectlombok:lombok'

    // Testing
    testImplementation 'org.springframework.boot:spring-boot-starter-test'
    testImplementation 'io.projectreactor:reactor-test'
    testImplementation 'org.springframework.security:spring-security-test'
}

dependencyManagement {
    imports {
        mavenBom "org.springframework.cloud:spring-cloud-dependencies:${springCloudVersion}"
    }
}

test {
    useJUnitPlatform()
}
```

---

## Folder Structure

```
api-gateway/
├── src/
│   ├── main/
│   │   ├── java/
│   │   │   └── com/yourbank/gateway/
│   │   │       ├── ApiGatewayApplication.java
│   │   │       ├── config/
│   │   │       │   ├── SecurityConfig.java        # RS256 JWT + path-level rules
│   │   │       │   └── RateLimiterConfig.java     # KeyResolver + RedisRateLimiter beans
│   │   │       ├── filter/
│   │   │       │   ├── RequestIdFilter.java       # Inject / propagate X-Request-ID
│   │   │       │   └── SecurityHeadersFilter.java # HSTS, X-Frame-Options, etc.
│   │   │       └── controller/
│   │   │           └── FallbackController.java    # Circuit breaker fallback responses
│   │   └── resources/
│   │       ├── application.yml                    # Routes, rate limits, CB config
│   │       ├── application-dev.yml
│   │       └── application-prod.yml
│   └── test/
│       └── java/com/yourbank/gateway/
│           ├── filter/RequestIdFilterTest.java
│           ├── config/SecurityConfigTest.java
│           └── integration/GatewayRoutingTest.java
├── build.gradle
├── settings.gradle
├── Dockerfile
└── README.md
```

---

## Deployment

### Dockerfile

```dockerfile
FROM eclipse-temurin:21-jdk-alpine AS builder
WORKDIR /app
COPY build.gradle settings.gradle ./
COPY src ./src
RUN apk add --no-cache gradle && gradle build -x test

FROM eclipse-temurin:21-jre-alpine
RUN addgroup -S banking && adduser -S gateway -G banking
USER gateway
WORKDIR /app
COPY --from=builder /app/build/libs/*.jar api-gateway.jar

EXPOSE 8000

ENTRYPOINT ["java", \
  "-XX:+UseContainerSupport", \
  "-XX:MaxRAMPercentage=75.0", \
  "-jar", "api-gateway.jar"]
```

### Kubernetes Manifest

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: api-gateway
spec:
  replicas: 3
  selector:
    matchLabels:
      app: api-gateway
  template:
    spec:
      volumes:
        - name: iam-public-key
          secret:
            secretName: iam-jwt-public-key    # Contains iam_public_key.pem
      containers:
      - name: api-gateway
        image: banking/api-gateway:latest
        ports:
        - containerPort: 8000
        volumeMounts:
          - name: iam-public-key
            mountPath: /run/secrets
            readOnly: true
        resources:
          requests:
            memory: "512Mi"
            cpu: "250m"
          limits:
            memory: "1Gi"
            cpu: "1000m"
        env:
        - name: REDIS_HOST
          value: redis
        - name: JWT_PUBLIC_KEY_PATH
          value: /run/secrets/iam_public_key.pem
        livenessProbe:
          httpGet:
            path: /actuator/health/liveness
            port: 8000
          initialDelaySeconds: 60           # JVM + Spring context startup
          periodSeconds: 10
        readinessProbe:
          httpGet:
            path: /actuator/health/readiness
            port: 8000
          initialDelaySeconds: 30
          periodSeconds: 5
---
apiVersion: v1
kind: Service
metadata:
  name: api-gateway
spec:
  type: LoadBalancer
  ports:
  - port: 80
    targetPort: 8000
  selector:
    app: api-gateway
```

---

## Metrics

Spring Cloud Gateway + Micrometer expose these metrics automatically — no custom collectors needed:

| Metric | Type | Description |
|--------|------|-------------|
| `spring.cloud.gateway.requests` | Timer | Request duration by route ID and HTTP status |
| `spring.cloud.gateway.requests.active` | Gauge | In-flight requests |
| `resilience4j.circuitbreaker.state` | Gauge | 0=CLOSED, 1=OPEN, 2=HALF_OPEN per service |
| `resilience4j.circuitbreaker.calls` | Counter | Successful / failed / not-permitted calls |
| `redis.rate.limiter.available.tokens` | Gauge | Remaining tokens per rate-limit key |
| `jvm.memory.used` | Gauge | JVM heap/non-heap usage |
