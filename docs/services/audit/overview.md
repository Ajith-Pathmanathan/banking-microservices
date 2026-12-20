# Audit Service

## Overview

The Audit Service is the compliance backbone of the banking system. It captures every significant action across all services, provides immutable audit trails, generates compliance reports, and enables real-time monitoring of suspicious activities. This service is critical for regulatory compliance (SOX, PCI-DSS, GDPR, BSA/AML).

> **Tech Choice: Spring Boot (Java)**
> 
> Audit Service is built with Spring Boot because:
> - Complex reporting and aggregation queries
> - Integration with compliance tools and regulators
> - Rich data processing capabilities
> - Strong ORM support for complex analytics

---

## Responsibilities

| Responsibility | Description |
|----------------|-------------|
| **Event Logging** | Capture all system events immutably |
| **Audit Trail** | Provide complete action history |
| **Compliance Reports** | Generate regulatory reports |
| **Real-time Monitoring** | Detect suspicious patterns |
| **Data Retention** | Manage log retention policies |
| **Search & Query** | Enable audit log searching |
| **Export** | Export data for regulators |
| **CTR/SAR Filing** | Currency Transaction Reports, Suspicious Activity Reports |
| **Access Logging** | Track all data access |
| **Change Tracking** | Track all data modifications |

---

## Tech Stack

| Component | Technology |
|-----------|------------|
| **Language** | Java 21+ |
| **Framework** | Spring Boot 3.2+ |
| **Database** | PostgreSQL 15, monthly partitions (TimescaleDB: advanced pass) |
| **Search** | Elasticsearch 8 |
| **Queue** | Apache Kafka |
| **Cache** | Redis |
| **Reporting** | JasperReports / Apache POI |
| **Scheduling** | Spring Scheduler + Quartz |
| **Metrics** | Prometheus + Grafana |

---

## Architecture

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                              AUDIT SERVICE                                   │
│                                                                              │
│  ┌─────────────────────────────────────────────────────────────────────┐   │
│  │                    Event Consumers (Kafka)                           │   │
│  │                                                                      │   │
│  │  user.* │ account.* │ transaction.* │ payment.* │ auth.* │ ...     │   │
│  └──────────────────────────────────┬──────────────────────────────────┘   │
│                                     │                                       │
│  ┌──────────────────────────────────┴──────────────────────────────────┐   │
│  │                        Event Processor                               │   │
│  │                                                                      │   │
│  │   Normalize → Enrich → Classify → Store → Index → Alert            │   │
│  └──────────────────────────────────┬──────────────────────────────────┘   │
│                                     │                                       │
│     ┌───────────────────────────────┼───────────────────────────────┐      │
│     │                               │                               │      │
│     ▼                               ▼                               ▼      │
│  ┌─────────────┐           ┌─────────────────┐           ┌─────────────┐  │
│  │ PostgreSQL  │           │  Elasticsearch  │           │   Alerting  │  │
│  │             │           │                 │           │             │  │
│  │ • Raw logs  │           │ • Full-text     │           │ • Pattern   │  │
│  │ • Aggregates│           │   search        │           │   detection │  │
│  │ • Time-series│          │ • Analytics     │           │ • Anomaly   │  │
│  └─────────────┘           └─────────────────┘           └─────────────┘  │
│                                                                              │
│  ┌─────────────────────────────────────────────────────────────────────┐   │
│  │                        Reporting Engine                              │   │
│  │                                                                      │   │
│  │   CTR Reports │ SAR Reports │ Compliance Reports │ Custom Reports   │   │
│  └─────────────────────────────────────────────────────────────────────┘   │
└─────────────────────────────────────────────────────────────────────────────┘
```

---

## Database Schema

> **[`docs/security/audit-logging.md`](../../security/audit-logging.md) wins** where this SQL is different: the event fields, the rights
> (two roles, no `UPDATE` on evidence), normal monthly partitions instead of TimescaleDB, no `login_attempts` table, and the retention
> times. The SQL is rewritten when the service is built; the list is in that doc, "Docs still to align".

```sql
-- Enable TimescaleDB extension
CREATE EXTENSION IF NOT EXISTS timescaledb;

-- Audit events (main audit log)
CREATE TABLE audit_events (
    id UUID DEFAULT gen_random_uuid(),
    event_time TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW(),
    
    -- Event identification
    event_id VARCHAR(255) UNIQUE NOT NULL,
    event_type VARCHAR(100) NOT NULL,
    event_category VARCHAR(50) NOT NULL,
    -- auth, user, account, transaction, payment, system, security
    event_action VARCHAR(50) NOT NULL,
    -- create, read, update, delete, login, logout, transfer, etc.
    
    -- Actor information
    actor_type VARCHAR(20) NOT NULL,
    -- user, system, admin, api_key
    actor_id VARCHAR(255),
    actor_email VARCHAR(255),
    actor_ip INET,
    actor_user_agent TEXT,
    actor_device_id VARCHAR(255),
    actor_location JSONB,
    
    -- Resource affected
    resource_type VARCHAR(100) NOT NULL,
    resource_id VARCHAR(255),
    resource_owner_id VARCHAR(255),
    
    -- Event details
    description TEXT,
    old_value JSONB,
    new_value JSONB,
    metadata JSONB DEFAULT '{}',
    
    -- Request context
    request_id VARCHAR(255),
    session_id VARCHAR(255),
    trace_id VARCHAR(255),
    
    -- Outcome
    outcome VARCHAR(20) NOT NULL,
    -- success, failure, error
    error_code VARCHAR(50),
    error_message TEXT,
    
    -- Risk scoring
    risk_score INT DEFAULT 0,
    risk_factors JSONB DEFAULT '[]',
    flagged BOOLEAN DEFAULT FALSE,
    flagged_reason TEXT,
    
    -- Compliance
    requires_review BOOLEAN DEFAULT FALSE,
    reviewed_at TIMESTAMP WITH TIME ZONE,
    reviewed_by VARCHAR(255),
    review_notes TEXT,
    
    -- Source service
    source_service VARCHAR(50) NOT NULL,
    source_version VARCHAR(20),
    
    PRIMARY KEY (id, event_time)
);

-- Convert to TimescaleDB hypertable
SELECT create_hypertable('audit_events', 'event_time');

-- Indexes
CREATE INDEX idx_audit_event_type ON audit_events(event_type, event_time DESC);
CREATE INDEX idx_audit_actor ON audit_events(actor_id, event_time DESC);
CREATE INDEX idx_audit_resource ON audit_events(resource_type, resource_id, event_time DESC);
CREATE INDEX idx_audit_category ON audit_events(event_category, event_time DESC);
CREATE INDEX idx_audit_flagged ON audit_events(flagged, event_time DESC) WHERE flagged = TRUE;
CREATE INDEX idx_audit_requires_review ON audit_events(requires_review) WHERE requires_review = TRUE;
CREATE INDEX idx_audit_request_id ON audit_events(request_id);
CREATE INDEX idx_audit_trace_id ON audit_events(trace_id);

-- Continuous aggregates for reporting
CREATE MATERIALIZED VIEW audit_daily_stats
WITH (timescaledb.continuous) AS
SELECT
    time_bucket('1 day', event_time) AS bucket,
    event_category,
    event_type,
    outcome,
    source_service,
    COUNT(*) as event_count,
    COUNT(*) FILTER (WHERE flagged = TRUE) as flagged_count,
    AVG(risk_score) as avg_risk_score
FROM audit_events
GROUP BY bucket, event_category, event_type, outcome, source_service;

-- Compliance events (reportable events)
CREATE TABLE compliance_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    audit_event_id UUID NOT NULL,
    event_time TIMESTAMP WITH TIME ZONE NOT NULL,
    
    compliance_type VARCHAR(50) NOT NULL,
    -- ctr, sar, gdpr_access, gdpr_delete, pci_access
    
    -- Affected party
    user_id UUID,
    account_id UUID,
    
    -- Transaction details (for CTR/SAR)
    transaction_amount DECIMAL(19, 4),
    transaction_currency VARCHAR(3),
    transaction_type VARCHAR(50),
    
    -- Report status
    status VARCHAR(20) DEFAULT 'pending',
    -- pending, filed, acknowledged, rejected
    report_id VARCHAR(100),
    filed_at TIMESTAMP WITH TIME ZONE,
    filed_by VARCHAR(255),
    
    -- Regulatory reference
    regulator VARCHAR(50),
    filing_deadline TIMESTAMP WITH TIME ZONE,
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_compliance_type ON compliance_events(compliance_type, status);
CREATE INDEX idx_compliance_deadline ON compliance_events(filing_deadline) WHERE status = 'pending';

-- Login attempts (for security monitoring)
CREATE TABLE login_attempts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    attempt_time TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW(),
    
    user_id UUID,
    email VARCHAR(255),
    ip_address INET NOT NULL,
    user_agent TEXT,
    
    success BOOLEAN NOT NULL,
    failure_reason VARCHAR(100),
    
    device_fingerprint VARCHAR(255),
    location JSONB,
    
    -- Risk factors
    is_new_device BOOLEAN DEFAULT FALSE,
    is_new_location BOOLEAN DEFAULT FALSE,
    is_tor_exit BOOLEAN DEFAULT FALSE,
    is_vpn BOOLEAN DEFAULT FALSE,
    is_suspicious BOOLEAN DEFAULT FALSE,
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_login_attempts_user ON login_attempts(user_id, attempt_time DESC);
CREATE INDEX idx_login_attempts_ip ON login_attempts(ip_address, attempt_time DESC);
CREATE INDEX idx_login_attempts_suspicious ON login_attempts(is_suspicious) WHERE is_suspicious = TRUE;

-- Data access log (for GDPR/privacy compliance)
CREATE TABLE data_access_log (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    event_id VARCHAR(255) UNIQUE NOT NULL,  -- the outbox can deliver an event twice
    access_time TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW(),
    
    accessor_type VARCHAR(20) NOT NULL,
    -- user, admin, support, system, api
    accessor_id VARCHAR(255) NOT NULL,
    accessor_role VARCHAR(50),
    
    -- Data accessed
    data_type VARCHAR(100) NOT NULL,
    -- user_profile, account_info, transaction_history, etc.
    data_owner_id VARCHAR(255) NOT NULL,
    resource_id VARCHAR(255),  -- which account, transfer or payment
    data_fields TEXT[],
    
    -- Access reason
    access_reason VARCHAR(200),
    ticket_reference VARCHAR(100),
    grant_id UUID,  -- set for break-glass reads (docs/security/authorization-design.md)
    
    -- Context
    request_id VARCHAR(255),
    ip_address INET,
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_data_access_owner ON data_access_log(data_owner_id, access_time DESC);
CREATE INDEX idx_data_access_accessor ON data_access_log(accessor_id, access_time DESC);
CREATE INDEX idx_data_access_resource ON data_access_log(resource_id, access_time DESC);
CREATE INDEX idx_data_access_grant ON data_access_log(grant_id) WHERE grant_id IS NOT NULL;

-- Suspicious patterns detected
CREATE TABLE suspicious_activities (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    detected_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW(),
    
    pattern_type VARCHAR(100) NOT NULL,
    -- velocity_spike, unusual_hours, geo_anomaly, amount_anomaly, etc.
    
    user_id UUID,
    account_id UUID,
    
    -- Pattern details
    description TEXT NOT NULL,
    evidence JSONB NOT NULL,
    related_events UUID[],
    
    -- Risk assessment
    risk_level VARCHAR(20) NOT NULL,
    -- low, medium, high, critical
    risk_score INT NOT NULL,
    
    -- Investigation
    status VARCHAR(20) DEFAULT 'new',
    -- new, investigating, escalated, dismissed, confirmed_fraud
    assigned_to VARCHAR(255),
    investigation_notes TEXT,
    
    -- Resolution
    resolved_at TIMESTAMP WITH TIME ZONE,
    resolved_by VARCHAR(255),
    resolution_type VARCHAR(50),
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_suspicious_status ON suspicious_activities(status, risk_level);
CREATE INDEX idx_suspicious_user ON suspicious_activities(user_id);

-- Report definitions
CREATE TABLE report_definitions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(100) UNIQUE NOT NULL,
    description TEXT,
    
    report_type VARCHAR(50) NOT NULL,
    -- compliance, operations, security, custom
    
    query_definition JSONB NOT NULL,
    -- Stores the report query/aggregation logic
    
    schedule_cron VARCHAR(50),
    -- For scheduled reports
    
    output_format VARCHAR(20) DEFAULT 'pdf',
    -- pdf, csv, xlsx, json
    
    recipients TEXT[],
    is_active BOOLEAN DEFAULT TRUE,
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- Generated reports
CREATE TABLE generated_reports (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    definition_id UUID REFERENCES report_definitions(id),
    
    report_type VARCHAR(50) NOT NULL,
    report_name VARCHAR(200) NOT NULL,
    
    period_start TIMESTAMP WITH TIME ZONE,
    period_end TIMESTAMP WITH TIME ZONE,
    
    parameters JSONB DEFAULT '{}',
    
    status VARCHAR(20) DEFAULT 'generating',
    -- generating, completed, failed
    
    file_path VARCHAR(500),
    file_size BIGINT,
    
    generated_at TIMESTAMP WITH TIME ZONE,
    generated_by VARCHAR(255),
    
    error_message TEXT,
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_reports_definition ON generated_reports(definition_id, created_at DESC);
CREATE INDEX idx_reports_type ON generated_reports(report_type, created_at DESC);

-- Data retention policies
CREATE TABLE retention_policies (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(100) UNIQUE NOT NULL,
    
    table_name VARCHAR(100) NOT NULL,
    retention_days INT NOT NULL,
    
    archive_before_delete BOOLEAN DEFAULT TRUE,
    archive_location VARCHAR(500),
    
    is_active BOOLEAN DEFAULT TRUE,
    last_run_at TIMESTAMP WITH TIME ZONE,
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

INSERT INTO retention_policies (name, table_name, retention_days, archive_before_delete) VALUES
    ('audit_events_7y', 'audit_events', 2555, TRUE),  -- 7 years for financial audits
    ('login_attempts_1y', 'login_attempts', 365, TRUE),
    ('data_access_log_5y', 'data_access_log', 1825, TRUE);
```

---

## REST API Specification

### Base URL
```
https://api.yourbank.com/v1/audit
```

### Audit Query Endpoints

#### GET /audit/events
Search audit events.

**Query Parameters:**
- `from_date`: Start date (ISO 8601)
- `to_date`: End date (ISO 8601)
- `actor_id`: Filter by actor
- `resource_type`: Filter by resource type
- `resource_id`: Filter by resource ID
- `event_type`: Filter by event type
- `event_category`: Filter by category
- `outcome`: success, failure, error
- `flagged`: Boolean
- `limit`: Max results (default 100)
- `offset`: Pagination offset

**Response (200 OK):**
```json
{
  "data": {
    "events": [
      {
        "id": "evt_123456789",
        "event_time": "2024-01-15T10:30:00Z",
        "event_type": "transaction.transfer.initiated",
        "event_category": "transaction",
        "event_action": "create",
        "actor": {
          "type": "user",
          "id": "usr_abc123",
          "email": "user@example.com",
          "ip": "192.168.1.100"
        },
        "resource": {
          "type": "transaction",
          "id": "txn_xyz789",
          "owner_id": "usr_abc123"
        },
        "description": "User initiated transfer of $1,000.00",
        "changes": {
          "amount": "1000.00",
          "currency": "USD",
          "to_account": "acc_dest456"
        },
        "outcome": "success",
        "risk_score": 15,
        "flagged": false,
        "source_service": "transaction-service"
      }
    ]
  },
  "meta": {
    "total": 1523,
    "limit": 100,
    "offset": 0
  }
}
```

---

#### GET /audit/events/{event_id}
Get single audit event details.

**Response (200 OK):**
```json
{
  "data": {
    "id": "evt_123456789",
    "event_time": "2024-01-15T10:30:00Z",
    "event_type": "transaction.transfer.initiated",
    "event_category": "transaction",
    "event_action": "create",
    "actor": {
      "type": "user",
      "id": "usr_abc123",
      "email": "user@example.com",
      "ip": "192.168.1.100",
      "user_agent": "Mozilla/5.0...",
      "location": {
        "city": "San Francisco",
        "country": "US",
        "lat": 37.7749,
        "lng": -122.4194
      }
    },
    "resource": {
      "type": "transaction",
      "id": "txn_xyz789",
      "owner_id": "usr_abc123"
    },
    "description": "User initiated transfer of $1,000.00",
    "old_value": null,
    "new_value": {
      "transaction_id": "txn_xyz789",
      "amount": "1000.00",
      "currency": "USD",
      "from_account": "acc_src123",
      "to_account": "acc_dest456",
      "status": "pending"
    },
    "metadata": {
      "idempotency_key": "idk_abc123"
    },
    "request_id": "req_xyz789",
    "trace_id": "trace_abc123",
    "outcome": "success",
    "risk_score": 15,
    "risk_factors": [],
    "flagged": false,
    "source_service": "transaction-service",
    "source_version": "1.5.0"
  }
}
```

---

#### GET /audit/users/{user_id}/activity
Get user's complete activity timeline.

**Response (200 OK):**
```json
{
  "data": {
    "user_id": "usr_abc123",
    "period": {
      "from": "2024-01-01T00:00:00Z",
      "to": "2024-01-15T23:59:59Z"
    },
    "summary": {
      "total_events": 156,
      "login_count": 12,
      "transaction_count": 45,
      "flagged_events": 0,
      "risk_score_avg": 8
    },
    "events": [
      {
        "event_time": "2024-01-15T10:30:00Z",
        "event_type": "transaction.transfer.initiated",
        "description": "Transferred $1,000.00 to John Smith",
        "outcome": "success"
      }
    ]
  }
}
```

---

### Compliance Endpoints

#### GET /audit/compliance/ctr
Get Currency Transaction Reports.

**Query Parameters:**
- `status`: pending, filed, all
- `from_date`: Start date
- `to_date`: End date

**Response (200 OK):**
```json
{
  "data": {
    "reports": [
      {
        "id": "ctr_123456",
        "user_id": "usr_abc123",
        "transaction_amount": "15000.00",
        "transaction_type": "cash_deposit",
        "filing_deadline": "2024-01-30T00:00:00Z",
        "status": "pending",
        "created_at": "2024-01-15T10:30:00Z"
      }
    ],
    "summary": {
      "pending": 3,
      "filed": 45,
      "overdue": 0
    }
  }
}
```

---

#### POST /audit/compliance/ctr/{ctr_id}/file
File a CTR with FinCEN.

**Request:**
```json
{
  "filing_method": "electronic",
  "filing_notes": "Standard currency transaction report"
}
```

**Response (200 OK):**
```json
{
  "data": {
    "ctr_id": "ctr_123456",
    "status": "filed",
    "filing_reference": "BSA-12345678",
    "filed_at": "2024-01-16T10:00:00Z"
  }
}
```

---

#### GET /audit/compliance/sar
Get Suspicious Activity Reports.

**Response (200 OK):**
```json
{
  "data": {
    "reports": [
      {
        "id": "sar_789012",
        "user_id": "usr_xyz789",
        "suspicious_activity_type": "structuring",
        "amount_involved": "28500.00",
        "narrative": "Multiple cash deposits just under $10,000 threshold",
        "status": "investigating",
        "risk_level": "high",
        "detected_at": "2024-01-14T08:00:00Z"
      }
    ]
  }
}
```

---

### Reports Endpoints

#### POST /audit/reports/generate
Generate a report.

**Request:**
```json
{
  "report_type": "transaction_summary",
  "period": {
    "from": "2024-01-01T00:00:00Z",
    "to": "2024-01-31T23:59:59Z"
  },
  "parameters": {
    "include_flagged": true,
    "group_by": "day"
  },
  "format": "pdf"
}
```

**Response (202 Accepted):**
```json
{
  "data": {
    "report_id": "rpt_abc123",
    "status": "generating",
    "estimated_completion": "2024-01-16T10:05:00Z"
  }
}
```

---

#### GET /audit/reports/{report_id}
Get report status and download link.

**Response (200 OK):**
```json
{
  "data": {
    "report_id": "rpt_abc123",
    "report_name": "Transaction Summary - January 2024",
    "status": "completed",
    "format": "pdf",
    "file_size": 524288,
    "download_url": "https://reports.yourbank.com/rpt_abc123.pdf",
    "download_expires_at": "2024-01-17T10:00:00Z",
    "generated_at": "2024-01-16T10:03:00Z"
  }
}
```

---

### Suspicious Activity Endpoints

#### GET /audit/suspicious
Get detected suspicious activities.

**Query Parameters:**
- `status`: new, investigating, escalated, resolved
- `risk_level`: low, medium, high, critical
- `user_id`: Filter by user

**Response (200 OK):**
```json
{
  "data": {
    "activities": [
      {
        "id": "sus_123456",
        "pattern_type": "velocity_spike",
        "user_id": "usr_abc123",
        "description": "Unusual number of transactions in short period",
        "evidence": {
          "transaction_count": 15,
          "time_window_minutes": 30,
          "normal_rate": 2
        },
        "risk_level": "high",
        "risk_score": 85,
        "status": "new",
        "detected_at": "2024-01-15T10:30:00Z"
      }
    ]
  }
}
```

---

#### POST /audit/suspicious/{id}/investigate
Start investigation.

**Request:**
```json
{
  "assigned_to": "compliance_officer@yourbank.com",
  "notes": "Initiating review of transaction pattern"
}
```

**Response (200 OK):**
```json
{
  "data": {
    "id": "sus_123456",
    "status": "investigating",
    "assigned_to": "compliance_officer@yourbank.com"
  }
}
```

---

## Kafka Events Consumed

| Event | Topic | Action |
|-------|-------|--------|
| *.created | banking.*.events | Log creation event |
| *.updated | banking.*.events | Log update with diff |
| *.deleted | banking.*.events | Log deletion |
| user.login.* | banking.user.events | Log login attempt |
| transaction.* | banking.transaction.events | Log + CTR check |
| payment.* | banking.payment.events | Log + compliance check |

---

## Event Processing

```java
// kafka/AuditEventConsumer.java
@Component
@RequiredArgsConstructor
@Slf4j
public class AuditEventConsumer {

    private final AuditService auditService;
    private final ComplianceService complianceService;
    private final PatternDetector patternDetector;
    private final RiskScorer riskScorer;

    @KafkaListener(
        topicPattern = "banking\\..*\\.events",
        groupId = "audit-service-cg"
    )
    @Transactional
    public void consumeEvent(ConsumerRecord<String, EventEnvelope> record,
                             Acknowledgment ack) {
        EventEnvelope event = record.value();
        try {
            // 1. Build and enrich the audit event
            AuditEvent auditEvent = auditService.buildFromEvent(event,
                    record.topic(), record.partition(), record.offset());

            // 2. Risk score
            RiskScore risk = riskScorer.score(auditEvent);
            auditEvent.setRiskScore(risk.getScore());
            auditEvent.setRiskFactors(risk.getFactors());
            auditEvent.setFlagged(risk.isFlagged());

            // 3. Compliance checks (CTR / SAR)
            ComplianceResult compliance = complianceService.checkTriggers(auditEvent);
            if (compliance.isRequiresCtr()) complianceService.createCtrEntry(auditEvent);
            if (compliance.isRequiresSar()) complianceService.flagForSar(auditEvent);

            // 4. Behavioral pattern detection (async, non-blocking main flow)
            patternDetector.analyzeAsync(auditEvent);

            // 5. Persist to TimescaleDB + index to Elasticsearch
            auditService.saveAndIndex(auditEvent);

            ack.acknowledge();
        } catch (Exception e) {
            log.error("Failed to process audit event eventId={}: {}",
                    event.getEventId(), e.getMessage(), e);
            throw e; // triggers DLQ via Spring Kafka error handler
        }
    }
}
```

---

## Risk Scoring

```java
// service/RiskScorer.java
@Service
@RequiredArgsConstructor
public class RiskScorer {

    private static final Set<String> HIGH_RISK_COUNTRIES =
            Set.of("KP", "IR", "SY", "CU", "RU");
    private static final BigDecimal CTR_THRESHOLD = new BigDecimal("10000");
    private static final BigDecimal ELEVATED_THRESHOLD = new BigDecimal("5000");
    private static final BigDecimal STRUCTURING_LOWER = new BigDecimal("9000");

    private final GeoService geoService;
    private final UserRiskRepository userRiskRepository;

    public RiskScore score(AuditEvent event) {
        List<RiskFactor> factors = new ArrayList<>();
        int score = 0;

        // Time-based risk (unusual hours 00-06)
        int hour = event.getEventTime().atZone(ZoneOffset.UTC).getHour();
        if (hour < 6) {
            score += 10;
            factors.add(new RiskFactor("UNUSUAL_HOURS", "Activity outside normal hours", 10));
        }

        // Transaction amount risk
        if ("transaction".equals(event.getEventCategory())) {
            BigDecimal amount = extractAmount(event);
            if (amount != null) {
                if (amount.compareTo(CTR_THRESHOLD) >= 0) {
                    score += 30;
                    factors.add(new RiskFactor("HIGH_AMOUNT", "Transaction >= $10,000", 30));
                } else if (amount.compareTo(ELEVATED_THRESHOLD) >= 0) {
                    score += 15;
                    factors.add(new RiskFactor("ELEVATED_AMOUNT", "Transaction >= $5,000", 15));
                }
                // Structuring indicator: just under CTR threshold
                if (amount.compareTo(STRUCTURING_LOWER) >= 0 &&
                        amount.compareTo(CTR_THRESHOLD) < 0) {
                    score += 25;
                    factors.add(new RiskFactor("POSSIBLE_STRUCTURING",
                            "Amount just under $10,000 threshold", 25));
                }
            }
        }

        // New device / location signals
        if (Boolean.TRUE.equals(event.getMetadata().get("is_new_device"))) {
            score += 15;
            factors.add(new RiskFactor("NEW_DEVICE", "Activity from new device", 15));
        }
        if (event.getActorLocation() != null) {
            if (geoService.isNewLocation(event.getActorId(), event.getActorLocation())) {
                score += 20;
                factors.add(new RiskFactor("NEW_LOCATION", "Activity from new location", 20));
            }
            if (HIGH_RISK_COUNTRIES.contains(event.getActorLocation().getCountry())) {
                score += 40;
                factors.add(new RiskFactor("HIGH_RISK_COUNTRY",
                        "Activity from high-risk country", 40));
            }
        }

        // Baseline from user's historical risk profile
        userRiskRepository.findByUserId(event.getActorId())
                .ifPresent(ur -> factors.add(
                        new RiskFactor("HISTORICAL_RISK", "User baseline risk", ur.getBaseRiskScore() / 10)));

        int finalScore = Math.min(score, 100);
        return new RiskScore(finalScore, factors, finalScore >= 50);
    }
}
```

---

## Pattern Detection

```java
// service/PatternDetector.java
@Service
@RequiredArgsConstructor
@Slf4j
public class PatternDetector {

    private static final long VELOCITY_WINDOW_MS = 30 * 60 * 1000L; // 30 min
    private static final int VELOCITY_MULTIPLIER = 5;

    private final AuditEventRepository auditRepository;
    private final SuspiciousActivityRepository suspiciousActivityRepository;
    private final StringRedisTemplate redisTemplate;

    @Async
    public CompletableFuture<Void> analyzeAsync(AuditEvent event) {
        // All checks run concurrently via virtual threads (Java 21)
        CompletableFuture.allOf(
            CompletableFuture.runAsync(() -> checkVelocitySpike(event)),
            CompletableFuture.runAsync(() -> checkStructuring(event))
        ).join();
        return CompletableFuture.completedFuture(null);
    }

    private void checkVelocitySpike(AuditEvent event) {
        if (!"transaction".equals(event.getEventCategory())) return;
        String userId = event.getActorId();
        if (userId == null) return;

        String key = "velocity:" + userId;
        long now = System.currentTimeMillis();
        long windowStart = now - VELOCITY_WINDOW_MS;

        redisTemplate.opsForZSet().add(key, String.valueOf(now), now);
        redisTemplate.opsForZSet().removeRangeByScore(key, 0, windowStart);
        Long count = redisTemplate.opsForZSet().size(key);
        if (count == null) return;

        if (count > VELOCITY_MULTIPLIER) {
            SuspiciousActivity activity = SuspiciousActivity.builder()
                    .patternType("velocity_spike")
                    .userId(UUID.fromString(userId))
                    .description("Unusual transaction velocity: " + count + " transactions in 30 minutes")
                    .riskLevel(count > VELOCITY_MULTIPLIER * 2 ? "critical" : "high")
                    .riskScore(Math.min((int)(count / VELOCITY_MULTIPLIER * 50), 100))
                    .build();
            suspiciousActivityRepository.save(activity);
        }
    }

    private void checkStructuring(AuditEvent event) {
        if (!"transaction".equals(event.getEventCategory())) return;
        String userId = event.getActorId();
        if (userId == null) return;

        Instant since = Instant.now().minus(24, ChronoUnit.HOURS);
        List<AuditEvent> recent = auditRepository.findTransactionsByActorInPeriod(userId, since);

        List<AuditEvent> justUnder = recent.stream()
                .filter(e -> {
                    BigDecimal amount = extractAmount(e);
                    return amount != null &&
                           amount.compareTo(new BigDecimal("8000")) >= 0 &&
                           amount.compareTo(new BigDecimal("10000")) < 0;
                })
                .toList();

        if (justUnder.size() >= 2) {
            SuspiciousActivity activity = SuspiciousActivity.builder()
                    .patternType("structuring")
                    .userId(UUID.fromString(userId))
                    .description("Possible structuring: " + justUnder.size() +
                            " transactions just under $10,000 in 24 hours")
                    .riskLevel("high")
                    .riskScore(85)
                    .build();
            suspiciousActivityRepository.save(activity);
        }
    }
}
```

---

## Compliance Reports

```java
// service/ComplianceReportService.java
@Service
@RequiredArgsConstructor
@Slf4j
public class ComplianceReportService {

    private final ComplianceEventRepository complianceRepository;
    private final AuditEventRepository auditRepository;
    private final ReportGenerator reportGenerator;
    private final EmailNotificationService emailService;

    @Value("${app.compliance.team-email}")
    private String complianceTeamEmail;

    @Scheduled(cron = "0 0 6 * * *") // Daily at 6 AM
    public void generateDailyCtrReport() {
        LocalDate yesterday = LocalDate.now().minusDays(1);
        List<ComplianceEvent> pendingCtrs = complianceRepository.findPendingCtrs(yesterday);

        byte[] report = reportGenerator.generate("daily_ctr_summary",
                Map.of("date", yesterday, "ctrs", pendingCtrs),
                ReportFormat.PDF);

        emailService.sendWithAttachment(complianceTeamEmail,
                "Daily CTR Summary - " + yesterday, report, "ctr_summary.pdf");

        log.info("Generated daily CTR report: {} pending CTRs", pendingCtrs.size());
    }

    public SarPackage generateSarPackage(UUID sarId) {
        ComplianceEvent sar = complianceRepository.findById(sarId)
                .orElseThrow(() -> new NotFoundException("SAR not found: " + sarId));

        Instant since = sar.getCreatedAt().minus(30, ChronoUnit.DAYS);
        List<AuditEvent> relatedEvents = auditRepository
                .findByResourceOwnerIdAfter(sar.getUserId().toString(), since);

        byte[] transactionList = reportGenerator.generate("sar_transaction_list",
                Map.of("events", relatedEvents), ReportFormat.CSV);

        return SarPackage.builder()
                .sar(sar)
                .supportingDocuments(List.of(transactionList))
                .generatedAt(Instant.now())
                .build();
    }
}
```

---

## Folder Structure

```
audit-service/
├── src/
│   ├── main/
│   │   ├── java/
│   │   │   └── com/yourbank/audit/
│   │   │       ├── AuditServiceApplication.java
│   │   │       ├── config/
│   │   │       │   ├── KafkaConfig.java
│   │   │       │   ├── ElasticsearchConfig.java
│   │   │       │   └── AsyncConfig.java
│   │   │       ├── domain/entity/
│   │   │       │   ├── AuditEvent.java
│   │   │       │   ├── ComplianceEvent.java
│   │   │       │   ├── LoginAttempt.java
│   │   │       │   └── SuspiciousActivity.java
│   │   │       ├── repository/
│   │   │       │   ├── AuditEventRepository.java
│   │   │       │   ├── ComplianceEventRepository.java
│   │   │       │   └── SuspiciousActivityRepository.java
│   │   │       ├── kafka/
│   │   │       │   └── AuditEventConsumer.java
│   │   │       ├── service/
│   │   │       │   ├── AuditService.java
│   │   │       │   ├── ComplianceService.java
│   │   │       │   ├── RiskScorer.java
│   │   │       │   ├── PatternDetector.java
│   │   │       │   ├── ComplianceReportService.java
│   │   │       │   └── RetentionService.java
│   │   │       ├── elasticsearch/
│   │   │       │   ├── AuditEventDocument.java
│   │   │       │   └── AuditSearchService.java
│   │   │       ├── controller/
│   │   │       │   ├── AuditController.java
│   │   │       │   ├── ComplianceController.java
│   │   │       │   └── ReportController.java
│   │   │       └── report/
│   │   │           └── ReportGenerator.java
│   │   └── resources/
│   │       ├── application.yml
│   │       ├── templates/
│   │       │   ├── daily_ctr_summary.jrxml
│   │       │   └── sar_transaction_list.jrxml
│   │       └── db/migration/
│   └── test/
│       └── java/com/yourbank/audit/
├── pom.xml
├── Dockerfile
└── README.md
```

---

## Monitoring Metrics

| Metric | Type | Description |
|--------|------|-------------|
| `audit_events_ingested_total` | Counter | Events ingested by type |
| `audit_events_processing_seconds` | Histogram | Event processing time |
| `audit_flagged_events_total` | Counter | Flagged events |
| `compliance_ctr_pending` | Gauge | Pending CTRs |
| `compliance_sar_pending` | Gauge | Pending SARs |
| `suspicious_activities_detected` | Counter | Detected patterns |
| `elasticsearch_index_lag_seconds` | Gauge | ES indexing lag |
| `reports_generated_total` | Counter | Reports generated |

---

## Data Retention

> **[`docs/security/audit-logging.md`](../../security/audit-logging.md#storage-and-retention) wins.** It has the times, the reason for each, and
> who removes the data. The table below is the old plan.

| Data Type | Retention Period | Archive | Regulatory Requirement |
|-----------|------------------|---------|------------------------|
| Audit Events | 7 years | S3 Glacier | SOX, BSA/AML |
| Login Attempts | 1 year | S3 | Security best practice |
| Data Access Logs | 5 years | S3 Glacier | GDPR, privacy laws |
| Compliance Events | 10 years | S3 Glacier | BSA/AML |
| Generated Reports | 7 years | S3 Glacier | SOX |

---

## Compliance Checklist

### BSA/AML
- [x] CTR for **cash** of **more than** $10,000 in one business day, several transactions added together
- [x] SAR filing capability
- [x] Transaction pattern monitoring
- [x] Customer risk profiling
- [x] Sanctions screening integration

### PCI-DSS
- [x] Log all access to cardholder data
- [x] Track all access to network resources
- [x] Retain audit logs for 1 year minimum
- [x] Tamper-evident logging

### GDPR
- [x] Log all personal data access
- [x] Support data subject access requests
- [x] Log consent changes
- [x] Right to erasure tracking

### SOX
- [x] Change management logging
- [x] Access control logging
- [x] Financial transaction audit trail
- [x] 7-year retention

