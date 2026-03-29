# API Gateway Service

## Overview

The API Gateway is the single entry point for all client requests. It handles authentication, rate limiting, request routing, and protocol translation. Think of it as the "front door" to your banking system.

---

## Responsibilities

| Responsibility | Description |
|----------------|-------------|
| **Authentication** | Validate JWT tokens on every request |
| **Authorization** | Check permissions before routing |
| **Rate Limiting** | Prevent abuse and DDoS |
| **Request Routing** | Route to correct microservice |
| **Protocol Translation** | REST to gRPC conversion |
| **Request/Response Transformation** | Modify headers, body as needed |
| **SSL Termination** | Handle HTTPS at edge |
| **Circuit Breaking** | Prevent cascade failures |
| **Logging & Tracing** | Add request IDs, trace headers |
| **CORS Handling** | Cross-origin resource sharing |

---

## Tech Stack

| Component | Technology |
|-----------|------------|
| **Language** | Go 1.21+ |
| **Framework** | Gin or custom |
| **Alternative** | Kong, AWS API Gateway |
| **Cache** | Redis (rate limiting, sessions) |
| **Config** | Environment variables, Consul |
| **Metrics** | Prometheus |
| **Tracing** | Jaeger/Zipkin |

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
│  │  1. Response    2. Error      3. Metrics     4. Logging             │   │
│  │  Transform      Handling      Recording      & Tracing              │   │
│  │  ◄───────────  ◄───────────  ◄───────────  ◄───────────             │   │
│  └─────────────────────────────────────────────────────────────────────┘   │
└─────────────────────────────────────────────────────────────────────────────┘
```

---

## API Routes

### Route Configuration

```yaml
# routes.yaml
routes:
  # Authentication (Public)
  - path: /v1/auth/**
    service: iam-service
    auth_required: false
    rate_limit: 20/min
    
  # User Management
  - path: /v1/users/**
    service: iam-service
    auth_required: true
    rate_limit: 100/min
    
  # Account Management
  - path: /v1/accounts/**
    service: account-service
    auth_required: true
    rate_limit: 100/min
    
  # Balance & Ledger
  - path: /v1/balances/**
    service: ledger-service
    auth_required: true
    rate_limit: 200/min
    
  # Transactions
  - path: /v1/transactions/**
    service: transaction-service
    auth_required: true
    rate_limit: 50/min
    
  # Transfers
  - path: /v1/transfers/**
    service: transaction-service
    auth_required: true
    rate_limit: 30/min
    requires_2fa: true
    
  # Payments
  - path: /v1/payments/**
    service: payment-service
    auth_required: true
    rate_limit: 30/min
    requires_2fa: true
    
  # Notifications
  - path: /v1/notifications/**
    service: notification-service
    auth_required: true
    rate_limit: 50/min
```

---

## Rate Limiting

### Configuration

```go
// Rate limit tiers
type RateLimitConfig struct {
    // Per user limits
    UserLimits map[string]RateLimit
    // Per IP limits (unauthenticated)
    IPLimits RateLimit
    // Per API key limits (partners)
    APIKeyLimits map[string]RateLimit
}

var DefaultConfig = RateLimitConfig{
    UserLimits: map[string]RateLimit{
        "default":   {Requests: 100, Window: time.Minute},
        "premium":   {Requests: 500, Window: time.Minute},
        "enterprise": {Requests: 5000, Window: time.Minute},
    },
    IPLimits: RateLimit{
        Requests: 20,
        Window:   time.Minute,
    },
}
```

### Redis Rate Limiter Implementation

```go
// Using sliding window algorithm
func (r *RateLimiter) Allow(ctx context.Context, key string, limit RateLimit) (bool, error) {
    now := time.Now().UnixMilli()
    windowStart := now - limit.Window.Milliseconds()
    
    pipe := r.redis.Pipeline()
    
    // Remove old entries
    pipe.ZRemRangeByScore(ctx, key, "0", strconv.FormatInt(windowStart, 10))
    
    // Count current entries
    countCmd := pipe.ZCard(ctx, key)
    
    // Add current request
    pipe.ZAdd(ctx, key, redis.Z{Score: float64(now), Member: now})
    
    // Set expiry
    pipe.Expire(ctx, key, limit.Window)
    
    _, err := pipe.Exec(ctx)
    if err != nil {
        return false, err
    }
    
    return countCmd.Val() < int64(limit.Requests), nil
}
```

---

## Authentication Middleware

```go
// middleware/auth.go
func AuthMiddleware(jwtSecret string) gin.HandlerFunc {
    return func(c *gin.Context) {
        // 1. Extract token
        authHeader := c.GetHeader("Authorization")
        if authHeader == "" {
            c.AbortWithStatusJSON(401, gin.H{
                "error": gin.H{
                    "code":    "MISSING_TOKEN",
                    "message": "Authorization header is required",
                },
            })
            return
        }
        
        // 2. Parse Bearer token
        parts := strings.Split(authHeader, " ")
        if len(parts) != 2 || parts[0] != "Bearer" {
            c.AbortWithStatusJSON(401, gin.H{
                "error": gin.H{
                    "code":    "INVALID_TOKEN_FORMAT",
                    "message": "Authorization header must be Bearer {token}",
                },
            })
            return
        }
        
        // 3. Validate JWT
        token, err := jwt.Parse(parts[1], func(token *jwt.Token) (interface{}, error) {
            if _, ok := token.Method.(*jwt.SigningMethodHMAC); !ok {
                return nil, fmt.Errorf("unexpected signing method: %v", token.Header["alg"])
            }
            return []byte(jwtSecret), nil
        })
        
        if err != nil || !token.Valid {
            c.AbortWithStatusJSON(401, gin.H{
                "error": gin.H{
                    "code":    "INVALID_TOKEN",
                    "message": "Token is invalid or expired",
                },
            })
            return
        }
        
        // 4. Extract claims
        claims, ok := token.Claims.(jwt.MapClaims)
        if !ok {
            c.AbortWithStatusJSON(401, gin.H{
                "error": gin.H{
                    "code":    "INVALID_CLAIMS",
                    "message": "Token claims are invalid",
                },
            })
            return
        }
        
        // 5. Check expiration
        if exp, ok := claims["exp"].(float64); ok {
            if time.Now().Unix() > int64(exp) {
                c.AbortWithStatusJSON(401, gin.H{
                    "error": gin.H{
                        "code":    "TOKEN_EXPIRED",
                        "message": "Token has expired",
                    },
                })
                return
            }
        }
        
        // 6. Set user context
        c.Set("user_id", claims["sub"])
        c.Set("user_email", claims["email"])
        c.Set("user_roles", claims["roles"])
        
        c.Next()
    }
}
```

---

## Circuit Breaker

```go
// circuitbreaker/breaker.go
type CircuitBreaker struct {
    name          string
    state         State
    failureCount  int
    successCount  int
    lastFailure   time.Time
    mutex         sync.RWMutex
    
    // Configuration
    failureThreshold int
    successThreshold int
    timeout          time.Duration
}

type State int

const (
    StateClosed State = iota
    StateOpen
    StateHalfOpen
)

func (cb *CircuitBreaker) Execute(fn func() error) error {
    cb.mutex.Lock()
    defer cb.mutex.Unlock()
    
    // Check if circuit is open
    if cb.state == StateOpen {
        if time.Since(cb.lastFailure) > cb.timeout {
            cb.state = StateHalfOpen
        } else {
            return ErrCircuitOpen
        }
    }
    
    // Execute function
    err := fn()
    
    if err != nil {
        cb.failureCount++
        cb.successCount = 0
        cb.lastFailure = time.Now()
        
        if cb.failureCount >= cb.failureThreshold {
            cb.state = StateOpen
        }
        
        return err
    }
    
    // Success
    cb.successCount++
    cb.failureCount = 0
    
    if cb.state == StateHalfOpen && cb.successCount >= cb.successThreshold {
        cb.state = StateClosed
    }
    
    return nil
}
```

---

## Request/Response Transformation

### Add Request ID

```go
func RequestIDMiddleware() gin.HandlerFunc {
    return func(c *gin.Context) {
        requestID := c.GetHeader("X-Request-ID")
        if requestID == "" {
            requestID = uuid.New().String()
        }
        
        c.Set("request_id", requestID)
        c.Header("X-Request-ID", requestID)
        
        c.Next()
    }
}
```

### Standard Response Wrapper

```go
func ResponseWrapper() gin.HandlerFunc {
    return func(c *gin.Context) {
        c.Next()
        
        // Get response data
        data, exists := c.Get("response_data")
        if !exists {
            return
        }
        
        // Wrap response
        c.JSON(c.Writer.Status(), gin.H{
            "data": data,
            "meta": gin.H{
                "request_id": c.GetString("request_id"),
                "timestamp":  time.Now().UTC().Format(time.RFC3339),
            },
        })
    }
}
```

---

## Health Checks

### Endpoints

```go
// GET /health - Liveness probe
func (h *Handler) Health(c *gin.Context) {
    c.JSON(200, gin.H{
        "status": "healthy",
        "timestamp": time.Now().UTC(),
    })
}

// GET /ready - Readiness probe
func (h *Handler) Ready(c *gin.Context) {
    checks := map[string]bool{
        "redis": h.checkRedis(),
        "iam_service": h.checkService("iam"),
        "account_service": h.checkService("account"),
        "ledger_service": h.checkService("ledger"),
    }
    
    allHealthy := true
    for _, healthy := range checks {
        if !healthy {
            allHealthy = false
            break
        }
    }
    
    status := 200
    if !allHealthy {
        status = 503
    }
    
    c.JSON(status, gin.H{
        "status": allHealthy,
        "checks": checks,
        "timestamp": time.Now().UTC(),
    })
}
```

---

## Metrics

### Prometheus Metrics

```go
var (
    requestsTotal = prometheus.NewCounterVec(
        prometheus.CounterOpts{
            Name: "api_gateway_requests_total",
            Help: "Total number of requests",
        },
        []string{"method", "path", "status"},
    )
    
    requestDuration = prometheus.NewHistogramVec(
        prometheus.HistogramOpts{
            Name:    "api_gateway_request_duration_seconds",
            Help:    "Request duration in seconds",
            Buckets: []float64{.001, .005, .01, .025, .05, .1, .25, .5, 1, 2.5, 5, 10},
        },
        []string{"method", "path"},
    )
    
    activeConnections = prometheus.NewGauge(
        prometheus.GaugeOpts{
            Name: "api_gateway_active_connections",
            Help: "Number of active connections",
        },
    )
)

func MetricsMiddleware() gin.HandlerFunc {
    return func(c *gin.Context) {
        start := time.Now()
        activeConnections.Inc()
        
        c.Next()
        
        activeConnections.Dec()
        duration := time.Since(start).Seconds()
        
        requestsTotal.WithLabelValues(
            c.Request.Method,
            c.FullPath(),
            strconv.Itoa(c.Writer.Status()),
        ).Inc()
        
        requestDuration.WithLabelValues(
            c.Request.Method,
            c.FullPath(),
        ).Observe(duration)
    }
}
```

---

## Configuration

### Environment Variables

```bash
# Server
PORT=8000
ENV=production

# JWT
JWT_SECRET=your-secret-key
JWT_ISSUER=banking-api

# Redis
REDIS_URL=redis://localhost:6379

# Services (gRPC endpoints)
IAM_SERVICE_URL=iam-service:8001
ACCOUNT_SERVICE_URL=account-service:8002
LEDGER_SERVICE_URL=ledger-service:8003
TRANSACTION_SERVICE_URL=transaction-service:8004
PAYMENT_SERVICE_URL=payment-service:8005

# Rate Limiting
RATE_LIMIT_ENABLED=true
RATE_LIMIT_DEFAULT=100

# Tracing
JAEGER_ENDPOINT=http://jaeger:14268/api/traces

# Metrics
METRICS_PORT=9090
```

---

## Folder Structure

```
api-gateway/
├── cmd/
│   └── server/
│       └── main.go           # Entry point
├── internal/
│   ├── config/
│   │   └── config.go         # Configuration loading
│   ├── handler/
│   │   ├── health.go         # Health endpoints
│   │   └── proxy.go          # Request proxying
│   ├── middleware/
│   │   ├── auth.go           # Authentication
│   │   ├── ratelimit.go      # Rate limiting
│   │   ├── logging.go        # Logging
│   │   ├── metrics.go        # Prometheus metrics
│   │   ├── tracing.go        # Distributed tracing
│   │   └── requestid.go      # Request ID generation
│   ├── router/
│   │   └── router.go         # Route definitions
│   └── circuitbreaker/
│       └── breaker.go        # Circuit breaker
├── pkg/
│   └── client/
│       ├── iam.go            # IAM service client
│       ├── account.go        # Account service client
│       └── ledger.go         # Ledger service client
├── Dockerfile
├── docker-compose.yml
└── README.md
```

---

## Deployment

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
    metadata:
      labels:
        app: api-gateway
    spec:
      containers:
      - name: api-gateway
        image: banking/api-gateway:latest
        ports:
        - containerPort: 8000
        env:
        - name: PORT
          value: "8000"
        - name: JWT_SECRET
          valueFrom:
            secretKeyRef:
              name: api-secrets
              key: jwt-secret
        resources:
          requests:
            memory: "128Mi"
            cpu: "100m"
          limits:
            memory: "256Mi"
            cpu: "500m"
        livenessProbe:
          httpGet:
            path: /health
            port: 8000
          initialDelaySeconds: 10
          periodSeconds: 10
        readinessProbe:
          httpGet:
            path: /ready
            port: 8000
          initialDelaySeconds: 5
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

