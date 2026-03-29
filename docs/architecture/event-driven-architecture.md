# Event-Driven Architecture

## Overview

Event-driven architecture (EDA) is the backbone of our banking system's asynchronous communication. Apache Kafka serves as our central event streaming platform, enabling loose coupling between services while maintaining a complete audit trail of all system activities.

---

## Why Event-Driven for Banking?

### Benefits

| Benefit | Description |
|---------|-------------|
| **Decoupling** | Services don't need to know about each other |
| **Scalability** | Add consumers without modifying producers |
| **Resilience** | If a service is down, events wait in queue |
| **Audit Trail** | Events provide natural audit logging |
| **Replay** | Can replay events to rebuild state |
| **Real-time** | Enables real-time processing and notifications |

### When to Use Events vs Direct Calls

| Scenario | Pattern | Reason |
|----------|---------|--------|
| Balance check before transfer | gRPC | Need immediate answer |
| Send notification after transfer | Kafka | Can be async, retry-safe |
| Log audit event | Kafka | Fire-and-forget, must persist |
| User authentication | gRPC | Need immediate response |
| Fraud detection scoring | Kafka | Can be processed async |
| Account creation | Kafka | Downstream services can react |

---

## Kafka Architecture

### Cluster Topology

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                            KAFKA CLUSTER                                     │
│                                                                              │
│  ┌──────────────────────────────────────────────────────────────────────┐  │
│  │                         ZooKeeper Ensemble                            │  │
│  │   ┌─────────┐     ┌─────────┐     ┌─────────┐                       │  │
│  │   │  ZK-1   │     │  ZK-2   │     │  ZK-3   │                       │  │
│  │   │ (Leader)│     │(Follower│     │(Follower│                       │  │
│  │   └─────────┘     └─────────┘     └─────────┘                       │  │
│  └──────────────────────────────────────────────────────────────────────┘  │
│                                                                              │
│  ┌──────────────────────────────────────────────────────────────────────┐  │
│  │                         Kafka Brokers                                 │  │
│  │   ┌─────────────┐  ┌─────────────┐  ┌─────────────┐                 │  │
│  │   │  Broker-1   │  │  Broker-2   │  │  Broker-3   │                 │  │
│  │   │  (Leader)   │  │  (Replica)  │  │  (Replica)  │                 │  │
│  │   │             │  │             │  │             │                 │  │
│  │   │ Partitions: │  │ Partitions: │  │ Partitions: │                 │  │
│  │   │ user.0,1    │  │ user.2,3    │  │ txn.0,1,2   │                 │  │
│  │   │ account.0   │  │ account.1   │  │ account.2   │                 │  │
│  │   └─────────────┘  └─────────────┘  └─────────────┘                 │  │
│  └──────────────────────────────────────────────────────────────────────┘  │
│                                                                              │
│  ┌──────────────────────────────────────────────────────────────────────┐  │
│  │                        Schema Registry                                │  │
│  │   • Stores Avro/Protobuf schemas                                     │  │
│  │   • Schema versioning and compatibility                              │  │
│  │   • Schema validation                                                │  │
│  └──────────────────────────────────────────────────────────────────────┘  │
└─────────────────────────────────────────────────────────────────────────────┘
```

### Topic Design

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                              TOPIC HIERARCHY                                 │
│                                                                              │
│  Domain Events (Business Events)                                            │
│  ├── banking.user.events              # User lifecycle events               │
│  ├── banking.account.events           # Account lifecycle events            │
│  ├── banking.transaction.events       # Transaction state changes           │
│  ├── banking.payment.events           # Payment processing events           │
│  └── banking.notification.events      # Notification requests               │
│                                                                              │
│  Command Topics (Request Processing)                                        │
│  ├── banking.transaction.commands     # Transaction requests                │
│  └── banking.payment.commands         # Payment requests                    │
│                                                                              │
│  Dead Letter Queues                                                         │
│  ├── banking.dlq.user.events          # Failed user events                  │
│  ├── banking.dlq.transaction.events   # Failed transaction events           │
│  └── banking.dlq.notification.events  # Failed notifications                │
│                                                                              │
│  Internal Topics                                                            │
│  ├── banking.audit.events             # Audit log (high retention)          │
│  └── banking.metrics.events           # Business metrics                    │
└─────────────────────────────────────────────────────────────────────────────┘
```

---

## Event Specifications

### Event Envelope Structure

All events follow a consistent envelope structure:

```json
{
  "event_id": "evt_550e8400-e29b-41d4-a716-446655440000",
  "event_type": "user.created",
  "event_version": "1.0",
  "source": "iam-service",
  "timestamp": "2024-01-15T10:30:00.000Z",
  "correlation_id": "req_123456789",
  "causation_id": "evt_previous_event_id",
  "metadata": {
    "trace_id": "abc123",
    "span_id": "def456",
    "user_agent": "iOS/1.2.3"
  },
  "data": {
    // Event-specific payload
  }
}
```

### Event Envelope Proto Definition

```protobuf
// events/v1/envelope.proto
syntax = "proto3";

package events.v1;

import "google/protobuf/any.proto";
import "google/protobuf/timestamp.proto";

message EventEnvelope {
  string event_id = 1;
  string event_type = 2;
  string event_version = 3;
  string source = 4;
  google.protobuf.Timestamp timestamp = 5;
  string correlation_id = 6;
  string causation_id = 7;
  EventMetadata metadata = 8;
  google.protobuf.Any data = 9;
}

message EventMetadata {
  string trace_id = 1;
  string span_id = 2;
  string user_id = 3;
  string ip_address = 4;
  string user_agent = 5;
  map<string, string> custom = 6;
}
```

---

## Event Catalog

### User Events (banking.user.events)

#### user.created
```json
{
  "event_type": "user.created",
  "data": {
    "user_id": "usr_123456789",
    "email": "user@example.com",
    "first_name": "John",
    "last_name": "Doe",
    "phone_number": "+1234567890",
    "created_at": "2024-01-15T10:30:00Z"
  }
}
```

#### user.verified
```json
{
  "event_type": "user.verified",
  "data": {
    "user_id": "usr_123456789",
    "verification_type": "email",
    "verified_at": "2024-01-15T10:35:00Z"
  }
}
```

#### user.kyc_completed
```json
{
  "event_type": "user.kyc_completed",
  "data": {
    "user_id": "usr_123456789",
    "kyc_level": "full",
    "document_type": "passport",
    "verified_by": "automated",
    "completed_at": "2024-01-15T11:00:00Z"
  }
}
```

#### user.suspended
```json
{
  "event_type": "user.suspended",
  "data": {
    "user_id": "usr_123456789",
    "reason": "fraud_suspected",
    "suspended_by": "system",
    "suspended_at": "2024-01-15T12:00:00Z"
  }
}
```

---

### Account Events (banking.account.events)

#### account.created
```json
{
  "event_type": "account.created",
  "data": {
    "account_id": "acc_123456789",
    "user_id": "usr_123456789",
    "account_type": "checking",
    "currency": "USD",
    "initial_balance": 0,
    "created_at": "2024-01-15T10:30:00Z"
  }
}
```

#### account.activated
```json
{
  "event_type": "account.activated",
  "data": {
    "account_id": "acc_123456789",
    "activated_at": "2024-01-15T10:32:00Z"
  }
}
```

#### account.frozen
```json
{
  "event_type": "account.frozen",
  "data": {
    "account_id": "acc_123456789",
    "reason": "suspicious_activity",
    "frozen_by": "compliance_team",
    "frozen_at": "2024-01-15T14:00:00Z"
  }
}
```

#### account.closed
```json
{
  "event_type": "account.closed",
  "data": {
    "account_id": "acc_123456789",
    "reason": "user_requested",
    "final_balance": 0,
    "closed_at": "2024-01-15T16:00:00Z"
  }
}
```

---

### Transaction Events (banking.transaction.events)

#### transaction.initiated
```json
{
  "event_type": "transaction.initiated",
  "data": {
    "transaction_id": "txn_123456789",
    "idempotency_key": "idk_550e8400-e29b-41d4-a716-446655440000",
    "type": "transfer",
    "from_account_id": "acc_111111111",
    "to_account_id": "acc_222222222",
    "amount": {
      "value": 10000,
      "currency": "USD"
    },
    "description": "Payment for services",
    "initiated_at": "2024-01-15T10:30:00Z",
    "initiated_by": "usr_123456789"
  }
}
```

#### transaction.processing
```json
{
  "event_type": "transaction.processing",
  "data": {
    "transaction_id": "txn_123456789",
    "processing_stage": "balance_check",
    "processing_at": "2024-01-15T10:30:01Z"
  }
}
```

#### transaction.completed
```json
{
  "event_type": "transaction.completed",
  "data": {
    "transaction_id": "txn_123456789",
    "from_account_id": "acc_111111111",
    "to_account_id": "acc_222222222",
    "amount": {
      "value": 10000,
      "currency": "USD"
    },
    "from_balance_after": {
      "value": 90000,
      "currency": "USD"
    },
    "to_balance_after": {
      "value": 110000,
      "currency": "USD"
    },
    "completed_at": "2024-01-15T10:30:02Z"
  }
}
```

#### transaction.failed
```json
{
  "event_type": "transaction.failed",
  "data": {
    "transaction_id": "txn_123456789",
    "error_code": "INSUFFICIENT_FUNDS",
    "error_message": "Available balance is insufficient for this transaction",
    "failed_at": "2024-01-15T10:30:02Z"
  }
}
```

#### transaction.reversed
```json
{
  "event_type": "transaction.reversed",
  "data": {
    "transaction_id": "txn_123456789",
    "reversal_transaction_id": "txn_987654321",
    "reason": "user_dispute",
    "reversed_at": "2024-01-16T10:00:00Z",
    "reversed_by": "support_agent_123"
  }
}
```

---

### Payment Events (banking.payment.events)

#### payment.initiated
```json
{
  "event_type": "payment.initiated",
  "data": {
    "payment_id": "pmt_123456789",
    "idempotency_key": "idk_550e8400-e29b-41d4-a716-446655440000",
    "type": "external_transfer",
    "rail": "ach",
    "source_account_id": "acc_111111111",
    "destination": {
      "type": "bank_account",
      "routing_number": "021000021",
      "account_number": "****6789",
      "account_holder_name": "Jane Doe"
    },
    "amount": {
      "value": 50000,
      "currency": "USD"
    },
    "initiated_at": "2024-01-15T10:30:00Z"
  }
}
```

#### payment.submitted
```json
{
  "event_type": "payment.submitted",
  "data": {
    "payment_id": "pmt_123456789",
    "rail": "ach",
    "external_reference": "ACH_REF_123456",
    "submitted_at": "2024-01-15T10:35:00Z",
    "expected_settlement": "2024-01-17T00:00:00Z"
  }
}
```

#### payment.completed
```json
{
  "event_type": "payment.completed",
  "data": {
    "payment_id": "pmt_123456789",
    "external_reference": "ACH_REF_123456",
    "completed_at": "2024-01-17T14:00:00Z"
  }
}
```

#### payment.failed
```json
{
  "event_type": "payment.failed",
  "data": {
    "payment_id": "pmt_123456789",
    "error_code": "INVALID_ACCOUNT",
    "error_message": "Destination account is invalid or closed",
    "failed_at": "2024-01-17T14:00:00Z",
    "is_retryable": false
  }
}
```

---

### Notification Events (banking.notification.events)

#### notification.requested
```json
{
  "event_type": "notification.requested",
  "data": {
    "notification_id": "ntf_123456789",
    "user_id": "usr_123456789",
    "type": "transaction_complete",
    "channels": ["push", "email"],
    "template": "transfer_completed",
    "template_data": {
      "amount": "$100.00",
      "recipient": "Jane Doe",
      "transaction_id": "txn_123456789"
    },
    "priority": "high",
    "requested_at": "2024-01-15T10:30:02Z"
  }
}
```

#### notification.sent
```json
{
  "event_type": "notification.sent",
  "data": {
    "notification_id": "ntf_123456789",
    "channel": "push",
    "provider": "firebase",
    "external_id": "fcm_msg_123456",
    "sent_at": "2024-01-15T10:30:03Z"
  }
}
```

#### notification.delivered
```json
{
  "event_type": "notification.delivered",
  "data": {
    "notification_id": "ntf_123456789",
    "channel": "push",
    "delivered_at": "2024-01-15T10:30:04Z"
  }
}
```

#### notification.failed
```json
{
  "event_type": "notification.failed",
  "data": {
    "notification_id": "ntf_123456789",
    "channel": "email",
    "error_code": "INVALID_EMAIL",
    "error_message": "Email address bounced",
    "failed_at": "2024-01-15T10:30:05Z"
  }
}
```

---

## Consumer Groups

### Consumer Group Design

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                           CONSUMER GROUPS                                    │
│                                                                              │
│  banking.transaction.events                                                  │
│  ├── notification-service-cg     (3 consumers)                              │
│  │   └── Processes: transaction.completed → send notifications              │
│  │                                                                           │
│  ├── audit-service-cg            (2 consumers)                              │
│  │   └── Processes: all transaction events → audit log                      │
│  │                                                                           │
│  └── analytics-service-cg        (2 consumers)                              │
│      └── Processes: all transaction events → metrics                        │
│                                                                              │
│  banking.user.events                                                         │
│  ├── account-service-cg          (2 consumers)                              │
│  │   └── Processes: user.created → create default account                   │
│  │                                                                           │
│  ├── notification-service-cg     (2 consumers)                              │
│  │   └── Processes: user.created → send welcome email                       │
│  │                                                                           │
│  └── audit-service-cg            (2 consumers)                              │
│      └── Processes: all user events → audit log                             │
└─────────────────────────────────────────────────────────────────────────────┘
```

### Consumer Implementation Pattern

```go
// consumer.go
package kafka

import (
    "context"
    "github.com/segmentio/kafka-go"
)

type EventHandler interface {
    Handle(ctx context.Context, event *EventEnvelope) error
    EventTypes() []string
}

type Consumer struct {
    reader   *kafka.Reader
    handlers map[string]EventHandler
}

func NewConsumer(brokers []string, topic, groupID string) *Consumer {
    return &Consumer{
        reader: kafka.NewReader(kafka.ReaderConfig{
            Brokers:        brokers,
            Topic:          topic,
            GroupID:        groupID,
            MinBytes:       10e3, // 10KB
            MaxBytes:       10e6, // 10MB
            CommitInterval: time.Second,
            StartOffset:    kafka.FirstOffset,
        }),
        handlers: make(map[string]EventHandler),
    }
}

func (c *Consumer) RegisterHandler(handler EventHandler) {
    for _, eventType := range handler.EventTypes() {
        c.handlers[eventType] = handler
    }
}

func (c *Consumer) Start(ctx context.Context) error {
    for {
        select {
        case <-ctx.Done():
            return ctx.Err()
        default:
            msg, err := c.reader.FetchMessage(ctx)
            if err != nil {
                log.Error("Failed to fetch message", "error", err)
                continue
            }
            
            event, err := c.deserializeEvent(msg.Value)
            if err != nil {
                log.Error("Failed to deserialize event", "error", err)
                c.sendToDLQ(msg)
                c.reader.CommitMessages(ctx, msg)
                continue
            }
            
            handler, ok := c.handlers[event.EventType]
            if !ok {
                log.Warn("No handler for event type", "type", event.EventType)
                c.reader.CommitMessages(ctx, msg)
                continue
            }
            
            if err := handler.Handle(ctx, event); err != nil {
                log.Error("Handler failed", "error", err, "event", event.EventID)
                c.sendToDLQ(msg)
            }
            
            c.reader.CommitMessages(ctx, msg)
        }
    }
}
```

---

## Dead Letter Queue Handling

### DLQ Strategy

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                           DLQ PROCESSING                                     │
│                                                                              │
│  Original Event                                                              │
│       │                                                                      │
│       ▼                                                                      │
│  ┌─────────────┐     Failure     ┌─────────────┐                           │
│  │  Consumer   │ ──────────────► │     DLQ     │                           │
│  │  Service    │                 │   Topic     │                           │
│  └─────────────┘                 └──────┬──────┘                           │
│                                         │                                    │
│                                         ▼                                    │
│                              ┌─────────────────────┐                        │
│                              │   DLQ Processor     │                        │
│                              │                     │                        │
│                              │ 1. Analyze failure  │                        │
│                              │ 2. Alert if needed  │                        │
│                              │ 3. Retry if fixed   │                        │
│                              │ 4. Archive if dead  │                        │
│                              └─────────────────────┘                        │
└─────────────────────────────────────────────────────────────────────────────┘
```

### DLQ Event Structure

```json
{
  "dlq_id": "dlq_123456789",
  "original_event": { /* original event envelope */ },
  "original_topic": "banking.transaction.events",
  "original_partition": 2,
  "original_offset": 12345,
  "consumer_group": "notification-service-cg",
  "failure_reason": "handler_error",
  "error_message": "SMTP server unreachable",
  "error_stack_trace": "...",
  "retry_count": 3,
  "first_failure_at": "2024-01-15T10:30:00Z",
  "last_failure_at": "2024-01-15T10:33:00Z"
}
```

---

## Event Sourcing Considerations

### When to Use Event Sourcing

| Use Case | Event Sourcing | Rationale |
|----------|----------------|-----------|
| Transaction history | Yes | Complete audit trail required |
| Account balance | No | CQRS with snapshots |
| User preferences | No | Simple CRUD sufficient |
| Fraud detection | Yes | Need to replay events |

### Event Store Implementation

```go
// For services using event sourcing
type EventStore interface {
    // Append events to an aggregate's stream
    Append(ctx context.Context, aggregateID string, expectedVersion int, events []Event) error
    
    // Load all events for an aggregate
    Load(ctx context.Context, aggregateID string) ([]Event, error)
    
    // Load events from a specific version
    LoadFrom(ctx context.Context, aggregateID string, fromVersion int) ([]Event, error)
    
    // Subscribe to events (for projections)
    Subscribe(ctx context.Context, fromPosition int64) (<-chan Event, error)
}
```

---

## Monitoring and Alerting

### Key Metrics

| Metric | Description | Alert Threshold |
|--------|-------------|-----------------|
| `kafka_consumer_lag` | Messages behind | > 1000 |
| `kafka_consumer_errors` | Processing errors | > 10/min |
| `kafka_dlq_messages` | DLQ queue depth | > 100 |
| `kafka_producer_errors` | Publish failures | > 5/min |
| `kafka_processing_time_p99` | Handler latency | > 5s |

### Grafana Dashboard Queries

```promql
# Consumer lag by group
sum(kafka_consumergroup_lag) by (consumergroup, topic)

# Processing rate
rate(kafka_consumer_messages_total[5m])

# Error rate
rate(kafka_consumer_errors_total[5m]) / rate(kafka_consumer_messages_total[5m])

# DLQ depth
kafka_topic_partition_current_offset{topic=~"banking.dlq.*"}
```

---

## Next Steps

1. Review [Saga Pattern](../patterns/saga-pattern.md) for distributed transactions
2. Understand [Idempotency](../patterns/idempotency.md) for safe event processing
3. Explore individual [Service Events](../services/)

