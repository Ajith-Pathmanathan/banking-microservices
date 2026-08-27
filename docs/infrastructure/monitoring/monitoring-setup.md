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

### Service Metrics (Micrometer)

Every service is Spring Boot, so metrics come from **Micrometer** with the Prometheus
registry. Add the starter and Actuator exposes `/actuator/prometheus` for free:

```xml
<dependency>
    <groupId>org.springframework.boot</groupId>
    <artifactId>spring-boot-starter-actuator</artifactId>
</dependency>
<dependency>
    <groupId>io.micrometer</groupId>
    <artifactId>micrometer-registry-prometheus</artifactId>
    <scope>runtime</scope>
</dependency>
```

```yaml
# application.yml
management:
  endpoints:
    web:
      exposure:
        include: health,info,prometheus
  metrics:
    tags:
      application: ${spring.application.name}
      environment: ${ENVIRONMENT:local}
    distribution:
      percentiles-histogram:
        http.server.requests: true     # required for accurate P99 across instances
      slo:
        http.server.requests: 50ms,100ms,200ms,500ms
  tracing:
    sampling:
      probability: 1.0                 # 1.0 in dev; sample down in production
```

### Domain Metrics

Technical metrics tell you the service is up. These tell you the *bank* is working.

```java
// config/BankingMetrics.java
package com.yourbank.ledger.metrics;

@Component
public class BankingMetrics {

    private final Counter transfersCompleted;
    private final Counter transfersFailed;
    private final Counter idempotencyConflicts;
    private final Timer  transferDuration;
    private final MeterRegistry registry;

    public BankingMetrics(MeterRegistry registry) {
        this.registry = registry;

        this.transfersCompleted = Counter.builder("transfers_completed_total")
                .description("Transfers that reached a completed state")
                .register(registry);

        this.transfersFailed = Counter.builder("transfers_failed_total")
                .description("Transfers that failed and were compensated")
                .register(registry);

        this.idempotencyConflicts = Counter.builder("idempotency_conflicts_total")
                .description("Duplicate requests caught by the idempotency key")
                .register(registry);

        this.transferDuration = Timer.builder("transfer_duration_seconds")
                .description("End-to-end transfer latency")
                .publishPercentileHistogram()
                .register(registry);

        // THE metric. Anything other than zero means money is wrong right now.
        Gauge.builder("ledger_imbalance_amount", this::currentImbalance)
                .description("SUM(debits) - SUM(credits). MUST always be 0.")
                .register(registry);
    }

    public Transaction recordTransfer(Supplier<Transaction> work, String rail) {
        return transferDuration.record(() -> {
            try {
                Transaction tx = work.get();
                transfersCompleted.increment();
                return tx;
            } catch (RuntimeException e) {
                registry.counter("transfers_failed_total",
                        "reason", e.getClass().getSimpleName()).increment();
                throw e;
            }
        });
    }
}
```

> **Cardinality warning**: never tag a metric with `user_id`, `account_id`, or a
> transaction id. Each distinct tag value creates a new time series; a million users means
> a million series and a dead Prometheus. Tag with bounded values only — status, currency,
> rail, error class.

```java
// service/AuthService.java  - counting logins the same way
@Service
public class AuthService {

    private final Counter loginSucceeded;
    private final Counter loginFailed;
    private final Timer   loginDuration;

    public AuthService(MeterRegistry registry) {
        this.loginSucceeded = registry.counter("auth_login_total", "result", "success");
        this.loginFailed    = registry.counter("auth_login_total", "result", "failure");
        this.loginDuration  = registry.timer("auth_login_duration_seconds");
    }

    public AuthResponse login(LoginRequest request) {
        return loginDuration.record(() -> {
            try {
                AuthResponse response = doLogin(request);
                loginSucceeded.increment();
                return response;
            } catch (InvalidCredentialsException e) {
                loginFailed.increment();
                throw e;
            }
        });
    }
}
```

Alternatively use the declarative annotations — `@Timed` and `@Counted` — when you only
need the default behaviour and do not need to branch on the outcome.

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

### OpenTelemetry Setup

Spring Boot 3 ships tracing through Micrometer Tracing, so most of this is configuration
rather than code:

```xml
<dependency>
    <groupId>io.micrometer</groupId>
    <artifactId>micrometer-tracing-bridge-otel</artifactId>
</dependency>
<dependency>
    <groupId>io.opentelemetry</groupId>
    <artifactId>opentelemetry-exporter-otlp</artifactId>
</dependency>
```

```yaml
# application.yml
spring:
  application:
    name: ledger-service
management:
  otlp:
    tracing:
      endpoint: http://jaeger:4318/v1/traces
  tracing:
    propagation:
      type: w3c          # traceparent header - the standard, use it
    sampling:
      probability: 1.0
```

That is the whole setup. Incoming HTTP requests, outgoing `RestClient` calls, JDBC
statements, and Kafka sends are instrumented automatically.

### Custom Spans

Add spans only where the automatic instrumentation cannot see — around a business
operation you want to time as a unit:

```java
// service/LedgerService.java
@Service
public class LedgerService {

    private final Tracer tracer;

    @Transactional
    public JournalEntry transfer(TransferRequest req) {
        Span span = tracer.nextSpan().name("ledger.transfer").start();

        try (Tracer.SpanInScope scope = tracer.withSpan(span)) {
            // Bounded values only - never put an account id in a tag
            span.tag("currency", req.currency());
            span.tag("entry.type", "transfer");

            return post(req);

        } catch (InsufficientFundsException e) {
            span.tag("error", "insufficient_funds");
            span.error(e);
            throw e;
        } finally {
            span.end();
        }
    }
}
```

### Cross-Service Tracing

HTTP propagates the `traceparent` header automatically. **Kafka does not** — the trace
dies at the producer unless you carry the context through the record headers. This is the
single most common reason a trace looks truncated:

```java
// messaging/TracedEventPublisher.java
@Component
public class TracedEventPublisher {

    private final KafkaTemplate<String, Object> kafka;
    private final Propagator propagator;

    public void publish(String topic, String key, Object event) {
        ProducerRecord<String, Object> record = new ProducerRecord<>(topic, key, event);

        // Inject the current trace context into the Kafka headers
        propagator.inject(tracer.currentTraceContext().context(), record.headers(),
                (headers, name, value) ->
                        headers.add(name, value.getBytes(StandardCharsets.UTF_8)));

        kafka.send(record);
    }
}

// On the consumer side, restore it before doing any work:
@KafkaListener(topics = "banking.transaction.events")
public void onEvent(ConsumerRecord<String, TransactionEvent> record) {
    Span span = propagator.extract(record.headers(), (headers, name) -> {
        Header header = headers.lastHeader(name);
        return header == null ? null : new String(header.value(), StandardCharsets.UTF_8);
    }).name("consume.transaction.event").start();

    try (Tracer.SpanInScope scope = tracer.withSpan(span)) {
        handle(record.value());
    } finally {
        span.end();
    }
}
```

## Logging

### Structured Logging

JSON logs, with the trace id on every line so ELK, Jaeger, and the audit log join up.

```xml
<dependency>
    <groupId>net.logstash.logback</groupId>
    <artifactId>logstash-logback-encoder</artifactId>
    <version>7.4</version>
</dependency>
```

```xml
<!-- src/main/resources/logback-spring.xml -->
<configuration>

    <springProfile name="local">
        <appender name="CONSOLE" class="ch.qos.logback.core.ConsoleAppender">
            <encoder>
                <pattern>%d{HH:mm:ss} %-5level [%X{traceId:-}] %logger{20} - %msg%n</pattern>
            </encoder>
        </appender>
        <root level="INFO"><appender-ref ref="CONSOLE"/></root>
    </springProfile>

    <springProfile name="production">
        <appender name="JSON" class="ch.qos.logback.core.ConsoleAppender">
            <encoder class="net.logstash.logback.encoder.LogstashEncoder">
                <timeZone>UTC</timeZone>
                <customFields>{"application":"${spring.application.name}"}</customFields>
                <!-- traceId and spanId come from MDC automatically -->
                <includeMdcKeyName>traceId</includeMdcKeyName>
                <includeMdcKeyName>spanId</includeMdcKeyName>
                <includeMdcKeyName>userId</includeMdcKeyName>
            </encoder>
        </appender>
        <root level="INFO"><appender-ref ref="JSON"/></root>
    </springProfile>

</configuration>
```

Usage — always parameterised, never string concatenation:

```java
private static final Logger log = LoggerFactory.getLogger(LedgerService.class);

log.info("Processing transfer fromAccount={} toAccount={} amount={} currency={}",
        req.fromAccountId(), req.toAccountId(), req.amount(), req.currency());
```

### Redacting PII at the appender

Never rely on every developer remembering not to log a card number. Enforce it centrally,
so a mistake in a service cannot leak into the log store:

```java
// logging/PiiMaskingConverter.java
public class PiiMaskingConverter extends MessageConverter {

    private static final Pattern PAN   = Pattern.compile("\\b\\d{13,19}\\b");
    private static final Pattern EMAIL = Pattern.compile("[\\w.-]+@[\\w.-]+\\.\\w+");
    private static final Pattern BEARER = Pattern.compile("Bearer\\s+[\\w-.]+");

    @Override
    public String convert(ILoggingEvent event) {
        String message = super.convert(event);
        message = PAN.matcher(message).replaceAll(m -> "****" + m.group().substring(
                Math.max(0, m.group().length() - 4)));
        message = EMAIL.matcher(message).replaceAll(m ->
                m.group().charAt(0) + "***@" + m.group().split("@")[1]);
        message = BEARER.matcher(message).replaceAll("Bearer ***");
        return message;
    }
}
```

Register it in `logback-spring.xml` with
`<conversionRule conversionWord="msg" converterClass="com.yourbank.logging.PiiMaskingConverter"/>`.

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

