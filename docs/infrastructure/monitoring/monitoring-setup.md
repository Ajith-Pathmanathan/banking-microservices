# Monitoring & Observability

## Overview

This document covers the complete observability stack for the banking microservices system, including metrics, logging, tracing, and alerting.

---

## Three Pillars of Observability

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                         OBSERVABILITY STACK                                  │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                              │
│   ┌─────────────────┐   ┌─────────────────┐   ┌─────────────────┐          │
│   │     METRICS     │   │     LOGGING     │   │     TRACING     │          │
│   │                 │   │                 │   │                 │          │
│   │   Prometheus    │   │  ELK Stack /    │   │     Jaeger      │          │
│   │   + Grafana     │   │     Loki        │   │                 │          │
│   │                 │   │                 │   │                 │          │
│   │   • Latency     │   │   • Errors      │   │   • Request     │          │
│   │   • Throughput  │   │   • Events      │   │     Flow        │          │
│   │   • Errors      │   │   • Debug       │   │   • Latency     │          │
│   │   • Saturation  │   │                 │   │     Breakdown   │          │
│   └─────────────────┘   └─────────────────┘   └─────────────────┘          │
│           │                     │                     │                     │
│           └─────────────────────┼─────────────────────┘                     │
│                                 │                                            │
│                                 ▼                                            │
│                    ┌─────────────────────┐                                  │
│                    │      GRAFANA        │                                  │
│                    │   Unified View      │                                  │
│                    └─────────────────────┘                                  │
│                                                                              │
└─────────────────────────────────────────────────────────────────────────────┘
```

---

## Metrics with Prometheus

### Prometheus Configuration

```yaml
# infrastructure/monitoring/prometheus/prometheus.yml
global:
  scrape_interval: 15s
  evaluation_interval: 15s
  external_labels:
    cluster: banking-prod
    environment: production

alerting:
  alertmanagers:
    - static_configs:
        - targets:
            - alertmanager:9093

rule_files:
  - "/etc/prometheus/rules/*.yml"

scrape_configs:
  # Kubernetes service discovery
  - job_name: 'kubernetes-pods'
    kubernetes_sd_configs:
      - role: pod
        namespaces:
          names:
            - banking
    relabel_configs:
      - source_labels: [__meta_kubernetes_pod_annotation_prometheus_io_scrape]
        action: keep
        regex: true
      - source_labels: [__meta_kubernetes_pod_annotation_prometheus_io_path]
        action: replace
        target_label: __metrics_path__
        regex: (.+)
      - source_labels: [__address__, __meta_kubernetes_pod_annotation_prometheus_io_port]
        action: replace
        regex: ([^:]+)(?::\d+)?;(\d+)
        replacement: $1:$2
        target_label: __address__
      - action: labelmap
        regex: __meta_kubernetes_pod_label_(.+)
      - source_labels: [__meta_kubernetes_namespace]
        action: replace
        target_label: kubernetes_namespace
      - source_labels: [__meta_kubernetes_pod_name]
        action: replace
        target_label: kubernetes_pod_name
```

### Service Metrics (Go)

```go
// internal/metrics/metrics.go
package metrics

import (
    "github.com/prometheus/client_golang/prometheus"
    "github.com/prometheus/client_golang/prometheus/promauto"
)

var (
    // Request metrics
    HTTPRequestsTotal = promauto.NewCounterVec(
        prometheus.CounterOpts{
            Name: "http_requests_total",
            Help: "Total number of HTTP requests",
        },
        []string{"method", "endpoint", "status"},
    )
    
    HTTPRequestDuration = promauto.NewHistogramVec(
        prometheus.HistogramOpts{
            Name:    "http_request_duration_seconds",
            Help:    "HTTP request duration in seconds",
            Buckets: []float64{.005, .01, .025, .05, .1, .25, .5, 1, 2.5, 5, 10},
        },
        []string{"method", "endpoint"},
    )
    
    // Business metrics
    TransfersTotal = promauto.NewCounterVec(
        prometheus.CounterOpts{
            Name: "transfers_total",
            Help: "Total number of transfers",
        },
        []string{"status", "type"},
    )
    
    TransferAmount = promauto.NewHistogramVec(
        prometheus.HistogramOpts{
            Name:    "transfer_amount_usd",
            Help:    "Transfer amount in USD",
            Buckets: []float64{10, 50, 100, 500, 1000, 5000, 10000, 50000},
        },
        []string{"type"},
    )
    
    // Database metrics
    DBQueryDuration = promauto.NewHistogramVec(
        prometheus.HistogramOpts{
            Name:    "db_query_duration_seconds",
            Help:    "Database query duration",
            Buckets: []float64{.001, .005, .01, .025, .05, .1, .25, .5, 1},
        },
        []string{"query"},
    )
    
    DBConnectionsActive = promauto.NewGauge(
        prometheus.GaugeOpts{
            Name: "db_connections_active",
            Help: "Number of active database connections",
        },
    )
    
    // Circuit breaker metrics
    CircuitBreakerState = promauto.NewGaugeVec(
        prometheus.GaugeOpts{
            Name: "circuit_breaker_state",
            Help: "Circuit breaker state (0=closed, 1=open, 2=half-open)",
        },
        []string{"circuit"},
    )
    
    // Kafka metrics
    KafkaMessagesProduced = promauto.NewCounterVec(
        prometheus.CounterOpts{
            Name: "kafka_messages_produced_total",
            Help: "Total Kafka messages produced",
        },
        []string{"topic"},
    )
    
    KafkaMessagesConsumed = promauto.NewCounterVec(
        prometheus.CounterOpts{
            Name: "kafka_messages_consumed_total",
            Help: "Total Kafka messages consumed",
        },
        []string{"topic", "consumer_group"},
    )
    
    KafkaConsumerLag = promauto.NewGaugeVec(
        prometheus.GaugeOpts{
            Name: "kafka_consumer_lag",
            Help: "Kafka consumer lag",
        },
        []string{"topic", "partition", "consumer_group"},
    )
)
```

### Service Metrics (Spring Boot)

```kotlin
// config/MetricsConfig.kt
@Configuration
class MetricsConfig {
    
    @Bean
    fun customMeterRegistry(registry: MeterRegistry): MeterRegistry {
        // Add custom tags to all metrics
        registry.config()
            .commonTags("application", "iam-service")
            .commonTags("environment", System.getenv("ENVIRONMENT") ?: "local")
        
        return registry
    }
}

// service/AuthService.kt
@Service
class AuthService(
    private val meterRegistry: MeterRegistry
) {
    private val loginCounter = meterRegistry.counter("auth.login.total")
    private val loginFailedCounter = meterRegistry.counter("auth.login.failed")
    private val loginTimer = meterRegistry.timer("auth.login.duration")
    
    fun login(request: LoginRequest): AuthResponse {
        return loginTimer.recordCallable {
            try {
                val result = doLogin(request)
                loginCounter.increment()
                result
            } catch (e: InvalidCredentialsException) {
                loginFailedCounter.increment()
                throw e
            }
        }!!
    }
}
```

---

## Alerting Rules

```yaml
# infrastructure/monitoring/prometheus/rules/banking-alerts.yml
groups:
  - name: banking-sla
    rules:
      - alert: HighErrorRate
        expr: |
          sum(rate(http_requests_total{status=~"5.."}[5m])) by (service)
          /
          sum(rate(http_requests_total[5m])) by (service)
          > 0.01
        for: 5m
        labels:
          severity: critical
        annotations:
          summary: "High error rate on {{ $labels.service }}"
          description: "Error rate is {{ $value | humanizePercentage }} (>1%)"

      - alert: HighLatency
        expr: |
          histogram_quantile(0.95, 
            sum(rate(http_request_duration_seconds_bucket[5m])) by (le, service)
          ) > 0.5
        for: 5m
        labels:
          severity: warning
        annotations:
          summary: "High latency on {{ $labels.service }}"
          description: "P95 latency is {{ $value | humanizeDuration }}"

      - alert: TransferFailureRate
        expr: |
          sum(rate(transfers_total{status="failed"}[5m]))
          /
          sum(rate(transfers_total[5m]))
          > 0.005
        for: 2m
        labels:
          severity: critical
        annotations:
          summary: "High transfer failure rate"
          description: "Transfer failure rate is {{ $value | humanizePercentage }}"

  - name: banking-infrastructure
    rules:
      - alert: DatabaseConnectionPoolExhausted
        expr: db_connections_active / db_connections_max > 0.9
        for: 5m
        labels:
          severity: warning
        annotations:
          summary: "Database connection pool nearly exhausted"
          description: "Using {{ $value | humanizePercentage }} of connections"

      - alert: CircuitBreakerOpen
        expr: circuit_breaker_state == 1
        for: 1m
        labels:
          severity: warning
        annotations:
          summary: "Circuit breaker {{ $labels.circuit }} is OPEN"

      - alert: KafkaConsumerLagHigh
        expr: kafka_consumer_lag > 10000
        for: 5m
        labels:
          severity: warning
        annotations:
          summary: "High Kafka consumer lag"
          description: "Consumer {{ $labels.consumer_group }} has {{ $value }} lag on {{ $labels.topic }}"

      - alert: PodNotReady
        expr: |
          kube_pod_status_ready{namespace="banking", condition="true"} == 0
        for: 5m
        labels:
          severity: critical
        annotations:
          summary: "Pod {{ $labels.pod }} not ready"

  - name: banking-business
    rules:
      - alert: UnusualTransactionVolume
        expr: |
          sum(rate(transfers_total[1h])) > 
          2 * avg_over_time(sum(rate(transfers_total[1h]))[7d:1h])
        for: 15m
        labels:
          severity: info
        annotations:
          summary: "Unusual transaction volume detected"

      - alert: LargeTransfer
        expr: transfer_amount_usd > 50000
        labels:
          severity: info
        annotations:
          summary: "Large transfer detected: ${{ $value }}"
```

---

## Distributed Tracing

### OpenTelemetry Setup (Go)

```go
// internal/tracing/tracing.go
package tracing

import (
    "context"
    
    "go.opentelemetry.io/otel"
    "go.opentelemetry.io/otel/exporters/otlp/otlptrace/otlptracegrpc"
    "go.opentelemetry.io/otel/propagation"
    "go.opentelemetry.io/otel/sdk/resource"
    sdktrace "go.opentelemetry.io/otel/sdk/trace"
    semconv "go.opentelemetry.io/otel/semconv/v1.21.0"
)

func InitTracer(serviceName, endpoint string) (*sdktrace.TracerProvider, error) {
    ctx := context.Background()
    
    exporter, err := otlptracegrpc.New(ctx,
        otlptracegrpc.WithEndpoint(endpoint),
        otlptracegrpc.WithInsecure(),
    )
    if err != nil {
        return nil, err
    }
    
    res, err := resource.New(ctx,
        resource.WithAttributes(
            semconv.ServiceName(serviceName),
            semconv.ServiceVersion("1.0.0"),
        ),
    )
    if err != nil {
        return nil, err
    }
    
    tp := sdktrace.NewTracerProvider(
        sdktrace.WithBatcher(exporter),
        sdktrace.WithResource(res),
        sdktrace.WithSampler(sdktrace.TraceIDRatioBased(0.1)), // 10% sampling
    )
    
    otel.SetTracerProvider(tp)
    otel.SetTextMapPropagator(propagation.NewCompositeTextMapPropagator(
        propagation.TraceContext{},
        propagation.Baggage{},
    ))
    
    return tp, nil
}
```

### Tracing Middleware

```go
// middleware/tracing.go
package middleware

import (
    "github.com/gin-gonic/gin"
    "go.opentelemetry.io/otel"
    "go.opentelemetry.io/otel/attribute"
    "go.opentelemetry.io/otel/trace"
)

func TracingMiddleware(serviceName string) gin.HandlerFunc {
    tracer := otel.Tracer(serviceName)
    
    return func(c *gin.Context) {
        ctx := c.Request.Context()
        
        spanName := c.Request.Method + " " + c.FullPath()
        ctx, span := tracer.Start(ctx, spanName,
            trace.WithSpanKind(trace.SpanKindServer),
        )
        defer span.End()
        
        // Add request attributes
        span.SetAttributes(
            attribute.String("http.method", c.Request.Method),
            attribute.String("http.url", c.Request.URL.String()),
            attribute.String("http.user_agent", c.Request.UserAgent()),
            attribute.String("http.client_ip", c.ClientIP()),
        )
        
        // Add user context if authenticated
        if userID, exists := c.Get("user_id"); exists {
            span.SetAttributes(attribute.String("user.id", userID.(string)))
        }
        
        // Propagate context
        c.Request = c.Request.WithContext(ctx)
        
        c.Next()
        
        // Record response status
        span.SetAttributes(attribute.Int("http.status_code", c.Writer.Status()))
        
        if c.Writer.Status() >= 500 {
            span.RecordError(fmt.Errorf("HTTP %d", c.Writer.Status()))
        }
    }
}
```

### Cross-Service Tracing

```go
// client/grpc_client.go
package client

import (
    "context"
    
    "go.opentelemetry.io/contrib/instrumentation/google.golang.org/grpc/otelgrpc"
    "google.golang.org/grpc"
)

func NewGRPCClient(address string) (*grpc.ClientConn, error) {
    return grpc.Dial(address,
        grpc.WithTransportCredentials(insecure.NewCredentials()),
        grpc.WithUnaryInterceptor(otelgrpc.UnaryClientInterceptor()),
        grpc.WithStreamInterceptor(otelgrpc.StreamClientInterceptor()),
    )
}
```

---

## Logging

### Structured Logging (Go)

```go
// internal/logging/logger.go
package logging

import (
    "context"
    "os"
    
    "go.uber.org/zap"
    "go.uber.org/zap/zapcore"
)

var Logger *zap.Logger

func Init(environment string) {
    var config zap.Config
    
    if environment == "production" {
        config = zap.NewProductionConfig()
        config.EncoderConfig.TimeKey = "timestamp"
        config.EncoderConfig.EncodeTime = zapcore.ISO8601TimeEncoder
    } else {
        config = zap.NewDevelopmentConfig()
        config.EncoderConfig.EncodeLevel = zapcore.CapitalColorLevelEncoder
    }
    
    var err error
    Logger, err = config.Build(
        zap.AddCaller(),
        zap.AddStacktrace(zapcore.ErrorLevel),
    )
    if err != nil {
        panic(err)
    }
}

// WithContext extracts trace context and adds to logger
func WithContext(ctx context.Context) *zap.Logger {
    span := trace.SpanFromContext(ctx)
    if span.SpanContext().IsValid() {
        return Logger.With(
            zap.String("trace_id", span.SpanContext().TraceID().String()),
            zap.String("span_id", span.SpanContext().SpanID().String()),
        )
    }
    return Logger
}

// Example usage:
// logging.WithContext(ctx).Info("Processing transfer",
//     zap.String("from_account", req.FromAccountID),
//     zap.String("to_account", req.ToAccountID),
//     zap.String("amount", req.Amount),
// )
```

### Log Aggregation with Loki

```yaml
# infrastructure/monitoring/loki/loki-config.yaml
auth_enabled: false

server:
  http_listen_port: 3100

ingester:
  lifecycler:
    ring:
      kvstore:
        store: inmemory
      replication_factor: 1
  chunk_idle_period: 5m
  chunk_retain_period: 30s

schema_config:
  configs:
    - from: 2023-01-01
      store: boltdb-shipper
      object_store: filesystem
      schema: v11
      index:
        prefix: index_
        period: 24h

storage_config:
  boltdb_shipper:
    active_index_directory: /loki/index
    cache_location: /loki/cache
    shared_store: filesystem
  filesystem:
    directory: /loki/chunks

limits_config:
  enforce_metric_name: false
  reject_old_samples: true
  reject_old_samples_max_age: 168h

chunk_store_config:
  max_look_back_period: 0s
```

### Promtail Configuration

```yaml
# infrastructure/monitoring/promtail/promtail-config.yaml
server:
  http_listen_port: 9080
  grpc_listen_port: 0

positions:
  filename: /tmp/positions.yaml

clients:
  - url: http://loki:3100/loki/api/v1/push

scrape_configs:
  - job_name: kubernetes-pods
    kubernetes_sd_configs:
      - role: pod
        namespaces:
          names:
            - banking
    pipeline_stages:
      - json:
          expressions:
            level: level
            msg: msg
            trace_id: trace_id
            service: service
      - labels:
          level:
          service:
          trace_id:
      - timestamp:
          source: timestamp
          format: RFC3339
    relabel_configs:
      - source_labels: [__meta_kubernetes_pod_name]
        target_label: pod
      - source_labels: [__meta_kubernetes_pod_container_name]
        target_label: container
      - source_labels: [__meta_kubernetes_namespace]
        target_label: namespace
```

---

## Grafana Dashboards

### Banking Overview Dashboard

```json
{
  "dashboard": {
    "title": "Banking Services Overview",
    "panels": [
      {
        "title": "Request Rate",
        "type": "graph",
        "targets": [
          {
            "expr": "sum(rate(http_requests_total{namespace=\"banking\"}[5m])) by (service)",
            "legendFormat": "{{ service }}"
          }
        ]
      },
      {
        "title": "P95 Latency",
        "type": "graph",
        "targets": [
          {
            "expr": "histogram_quantile(0.95, sum(rate(http_request_duration_seconds_bucket{namespace=\"banking\"}[5m])) by (le, service))",
            "legendFormat": "{{ service }}"
          }
        ]
      },
      {
        "title": "Error Rate",
        "type": "graph",
        "targets": [
          {
            "expr": "sum(rate(http_requests_total{namespace=\"banking\", status=~\"5..\"}[5m])) by (service) / sum(rate(http_requests_total{namespace=\"banking\"}[5m])) by (service)",
            "legendFormat": "{{ service }}"
          }
        ]
      },
      {
        "title": "Transfer Volume",
        "type": "stat",
        "targets": [
          {
            "expr": "sum(rate(transfers_total{status=\"completed\"}[1h])) * 3600"
          }
        ]
      },
      {
        "title": "Transfer Amount (USD)",
        "type": "stat",
        "targets": [
          {
            "expr": "sum(rate(transfer_amount_usd_sum[1h])) * 3600"
          }
        ]
      },
      {
        "title": "Active Users",
        "type": "stat",
        "targets": [
          {
            "expr": "count(sum by (user_id) (http_requests_total{namespace=\"banking\"}[1h]))"
          }
        ]
      }
    ]
  }
}
```

---

## SLA Monitoring

### SLI/SLO Definitions

```yaml
# SLO Configuration
slos:
  - name: api-availability
    description: "API should be available 99.9% of the time"
    target: 99.9
    indicator:
      query: |
        sum(rate(http_requests_total{status!~"5.."}[5m])) 
        / sum(rate(http_requests_total[5m]))
    window: 30d

  - name: api-latency
    description: "95% of requests should complete within 500ms"
    target: 95
    indicator:
      query: |
        histogram_quantile(0.95, 
          sum(rate(http_request_duration_seconds_bucket[5m])) by (le)
        ) < 0.5
    window: 30d

  - name: transfer-success-rate
    description: "99.5% of transfers should succeed"
    target: 99.5
    indicator:
      query: |
        sum(rate(transfers_total{status="completed"}[5m])) 
        / sum(rate(transfers_total[5m]))
    window: 30d
```

---

## On-Call Runbook

### High Error Rate

```markdown
## Alert: HighErrorRate

### Symptoms
- Error rate > 1% for 5+ minutes
- Users may see error messages

### Investigation Steps
1. Check Grafana dashboard: Banking Services Overview
2. Identify affected service from alert labels
3. Check recent deployments: `kubectl rollout history deployment/<service> -n banking`
4. Check logs: 
   ```
   kubectl logs -l app=<service> -n banking --tail=1000 | grep -i error
   ```
5. Check database connectivity
6. Check downstream dependencies (circuit breaker state)

### Resolution
- If recent deployment: `kubectl rollout undo deployment/<service> -n banking`
- If database issue: Check connection pool, query performance
- If downstream failure: Check circuit breaker, fallback behavior

### Escalation
- After 15 minutes: Page secondary on-call
- After 30 minutes: Page engineering manager
```

---

## Metrics Retention Policy

| Metric Type | Resolution | Retention |
|-------------|------------|-----------|
| Raw metrics | 15s | 7 days |
| 1-minute aggregates | 1m | 30 days |
| 5-minute aggregates | 5m | 90 days |
| 1-hour aggregates | 1h | 1 year |
| Daily aggregates | 1d | 5 years |

