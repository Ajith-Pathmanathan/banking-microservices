# Notification Service

## Overview

The Notification Service handles all outbound communications to users - push notifications, emails, SMS, and in-app messages. It is event-driven, consuming events from Kafka and delivering notifications through multiple channels based on user preferences.

> **Tech Choice: Go (Golang)**
> 
> Notification Service is built with Go because:
> - High throughput for processing thousands of notifications/second
> - Simple, stateless workers that scale horizontally
> - Efficient handling of concurrent API calls to providers
> - Low memory footprint for high-volume processing
> - Excellent for background job processing

---

## Responsibilities

| Responsibility | Description |
|----------------|-------------|
| **Push Notifications** | Send mobile push via FCM/APNS |
| **Email Delivery** | Transactional and marketing emails |
| **SMS Messages** | OTP codes, alerts, verification |
| **In-App Notifications** | Real-time in-app messages |
| **Template Management** | Manage notification templates |
| **User Preferences** | Respect notification preferences |
| **Delivery Tracking** | Track delivery status |
| **Rate Limiting** | Prevent notification spam |
| **Scheduling** | Schedule future notifications |
| **Localization** | Multi-language support |

---

## Tech Stack

| Component | Technology |
|-----------|------------|
| **Language** | Go 1.22+ |
| **Framework** | Gin |
| **Database** | PostgreSQL 15 + Redis |
| **Queue** | Apache Kafka |
| **Push** | Firebase FCM, Apple APNS |
| **Email** | SendGrid / AWS SES |
| **SMS** | Twilio / AWS SNS |
| **Template Engine** | Go templates / MJML |
| **Scheduler** | go-cron |
| **Metrics** | Prometheus |

---

## Architecture

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                           NOTIFICATION SERVICE                               │
│                                                                              │
│  ┌─────────────────────────────────────────────────────────────────────┐   │
│  │                        Event Consumer (Kafka)                        │   │
│  │                                                                      │   │
│  │   user.created  transaction.completed  payment.settled  ...        │   │
│  └──────────────────────────────────┬──────────────────────────────────┘   │
│                                     │                                       │
│  ┌──────────────────────────────────┴──────────────────────────────────┐   │
│  │                        Notification Router                           │   │
│  │                                                                      │   │
│  │   Event → Template → User Preferences → Channel Selection → Queue   │   │
│  └──────────────────────────────────┬──────────────────────────────────┘   │
│                                     │                                       │
│  ┌──────────────────────────────────┴──────────────────────────────────┐   │
│  │                        Delivery Workers                              │   │
│  │                                                                      │   │
│  │   ┌─────────────┐ ┌─────────────┐ ┌─────────────┐ ┌─────────────┐  │   │
│  │   │   Push      │ │   Email     │ │    SMS      │ │   In-App    │  │   │
│  │   │   Worker    │ │   Worker    │ │   Worker    │ │   Worker    │  │   │
│  │   └──────┬──────┘ └──────┬──────┘ └──────┬──────┘ └──────┬──────┘  │   │
│  │          │               │               │               │          │   │
│  └──────────┼───────────────┼───────────────┼───────────────┼──────────┘   │
│             │               │               │               │              │
└─────────────┼───────────────┼───────────────┼───────────────┼──────────────┘
              │               │               │               │
              ▼               ▼               ▼               ▼
       ┌──────────┐    ┌──────────┐    ┌──────────┐    ┌──────────┐
       │ FCM/APNS │    │ SendGrid │    │  Twilio  │    │ WebSocket│
       └──────────┘    └──────────┘    └──────────┘    └──────────┘
```

---

## Database Schema

```sql
-- Notification templates
CREATE TABLE notification_templates (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(100) UNIQUE NOT NULL,
    event_type VARCHAR(100) NOT NULL,
    -- user.created, transaction.completed, etc.
    
    -- Channels
    push_enabled BOOLEAN DEFAULT TRUE,
    email_enabled BOOLEAN DEFAULT TRUE,
    sms_enabled BOOLEAN DEFAULT FALSE,
    in_app_enabled BOOLEAN DEFAULT TRUE,
    
    -- Push template
    push_title TEXT,
    push_body TEXT,
    push_data JSONB DEFAULT '{}',
    
    -- Email template
    email_subject TEXT,
    email_body_html TEXT,
    email_body_text TEXT,
    
    -- SMS template
    sms_body TEXT,
    
    -- In-app template
    in_app_title TEXT,
    in_app_body TEXT,
    in_app_action JSONB,
    -- {action_type, action_url, action_data}
    
    -- Localization
    translations JSONB DEFAULT '{}',
    -- {locale: {push_title, push_body, ...}}
    
    -- Settings
    priority VARCHAR(20) DEFAULT 'normal',
    -- critical, high, normal, low
    category VARCHAR(50),
    -- transaction, security, marketing, system
    
    is_active BOOLEAN DEFAULT TRUE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_templates_event ON notification_templates(event_type);

-- Sample templates
INSERT INTO notification_templates (name, event_type, push_title, push_body, email_subject, sms_body) VALUES
    ('welcome_email', 'user.created', 
     'Welcome to YourBank! 🎉', 
     'Your account has been created successfully.',
     'Welcome to YourBank - Let''s get started!',
     'Welcome to YourBank! Your account is ready.'),
    
    ('transfer_received', 'transaction.credit.completed',
     'Money Received! 💰',
     'You received {{.Amount}} from {{.SenderName}}',
     'You received {{.Amount}}',
     'YourBank: You received {{.Amount}} from {{.SenderName}}'),
    
    ('transfer_sent', 'transaction.debit.completed',
     'Transfer Successful ✓',
     '{{.Amount}} sent to {{.RecipientName}}',
     'Your transfer of {{.Amount}} is complete',
     'YourBank: {{.Amount}} sent to {{.RecipientName}}'),
    
    ('login_alert', 'user.login.new_device',
     'New Login Detected 🔐',
     'New login from {{.DeviceName}} in {{.Location}}',
     'Security Alert: New login detected',
     'YourBank Alert: New login from {{.Location}}. Not you? Call us.');

-- User notification preferences
CREATE TABLE notification_preferences (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL UNIQUE,
    
    -- Global settings
    push_enabled BOOLEAN DEFAULT TRUE,
    email_enabled BOOLEAN DEFAULT TRUE,
    sms_enabled BOOLEAN DEFAULT TRUE,
    in_app_enabled BOOLEAN DEFAULT TRUE,
    
    -- Category preferences
    category_settings JSONB DEFAULT '{
        "transaction": {"push": true, "email": true, "sms": false},
        "security": {"push": true, "email": true, "sms": true},
        "marketing": {"push": false, "email": true, "sms": false},
        "system": {"push": true, "email": true, "sms": false}
    }',
    
    -- Quiet hours
    quiet_hours_enabled BOOLEAN DEFAULT FALSE,
    quiet_hours_start TIME,
    quiet_hours_end TIME,
    timezone VARCHAR(50) DEFAULT 'UTC',
    
    -- Preferred locale
    locale VARCHAR(10) DEFAULT 'en-US',
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_preferences_user ON notification_preferences(user_id);

-- User devices (for push notifications)
CREATE TABLE user_devices (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL,
    
    device_token VARCHAR(500) NOT NULL,
    platform VARCHAR(20) NOT NULL,
    -- ios, android, web
    device_name VARCHAR(100),
    device_model VARCHAR(100),
    os_version VARCHAR(50),
    app_version VARCHAR(50),
    
    is_active BOOLEAN DEFAULT TRUE,
    last_active_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    
    UNIQUE(user_id, device_token)
);

CREATE INDEX idx_devices_user ON user_devices(user_id);
CREATE INDEX idx_devices_token ON user_devices(device_token);

-- Notifications sent
CREATE TABLE notifications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL,
    template_id UUID REFERENCES notification_templates(id),
    
    -- Event source
    event_id VARCHAR(255),
    event_type VARCHAR(100),
    event_payload JSONB,
    
    -- Content (rendered)
    channel VARCHAR(20) NOT NULL,
    -- push, email, sms, in_app
    title TEXT,
    body TEXT,
    data JSONB,
    
    -- Delivery status
    status VARCHAR(20) DEFAULT 'pending',
    -- pending, queued, sent, delivered, failed, read
    
    -- Provider info
    provider VARCHAR(50),
    provider_message_id VARCHAR(255),
    provider_response JSONB,
    
    -- Timestamps
    queued_at TIMESTAMP WITH TIME ZONE,
    sent_at TIMESTAMP WITH TIME ZONE,
    delivered_at TIMESTAMP WITH TIME ZONE,
    read_at TIMESTAMP WITH TIME ZONE,
    failed_at TIMESTAMP WITH TIME ZONE,
    
    -- Error handling
    error_message TEXT,
    retry_count INT DEFAULT 0,
    next_retry_at TIMESTAMP WITH TIME ZONE,
    
    -- Metadata
    priority VARCHAR(20) DEFAULT 'normal',
    category VARCHAR(50),
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_notifications_user ON notifications(user_id);
CREATE INDEX idx_notifications_status ON notifications(status);
CREATE INDEX idx_notifications_created ON notifications(created_at);
CREATE INDEX idx_notifications_retry ON notifications(next_retry_at) 
    WHERE status = 'failed' AND retry_count < 3;

-- In-app notifications (for real-time feed)
CREATE TABLE in_app_notifications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    notification_id UUID REFERENCES notifications(id),
    user_id UUID NOT NULL,
    
    title TEXT NOT NULL,
    body TEXT NOT NULL,
    icon VARCHAR(100),
    action JSONB,
    
    is_read BOOLEAN DEFAULT FALSE,
    read_at TIMESTAMP WITH TIME ZONE,
    
    expires_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_in_app_user ON in_app_notifications(user_id);
CREATE INDEX idx_in_app_unread ON in_app_notifications(user_id, is_read) 
    WHERE is_read = FALSE;

-- Email logs
CREATE TABLE email_logs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    notification_id UUID REFERENCES notifications(id),
    
    from_email VARCHAR(255) NOT NULL,
    to_email VARCHAR(255) NOT NULL,
    subject TEXT NOT NULL,
    body_html TEXT,
    body_text TEXT,
    
    provider VARCHAR(50) NOT NULL,
    provider_message_id VARCHAR(255),
    
    status VARCHAR(20) DEFAULT 'sent',
    -- sent, delivered, opened, clicked, bounced, spam
    
    opened_at TIMESTAMP WITH TIME ZONE,
    clicked_at TIMESTAMP WITH TIME ZONE,
    bounced_at TIMESTAMP WITH TIME ZONE,
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_email_notification ON email_logs(notification_id);
CREATE INDEX idx_email_to ON email_logs(to_email);

-- SMS logs
CREATE TABLE sms_logs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    notification_id UUID REFERENCES notifications(id),
    
    to_phone VARCHAR(20) NOT NULL,
    body TEXT NOT NULL,
    
    provider VARCHAR(50) NOT NULL,
    provider_message_id VARCHAR(255),
    
    status VARCHAR(20) DEFAULT 'sent',
    -- sent, delivered, failed
    
    segments INT DEFAULT 1,
    cost DECIMAL(10, 4),
    
    delivered_at TIMESTAMP WITH TIME ZONE,
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_sms_notification ON sms_logs(notification_id);

-- Scheduled notifications
CREATE TABLE scheduled_notifications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL,
    template_id UUID REFERENCES notification_templates(id),
    
    scheduled_for TIMESTAMP WITH TIME ZONE NOT NULL,
    data JSONB DEFAULT '{}',
    
    status VARCHAR(20) DEFAULT 'scheduled',
    -- scheduled, processing, completed, cancelled
    
    processed_at TIMESTAMP WITH TIME ZONE,
    
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX idx_scheduled_time ON scheduled_notifications(scheduled_for) 
    WHERE status = 'scheduled';
```

---

## REST API Specification

### Base URL
```
https://api.yourbank.com/v1
```

### Notification Preferences

#### GET /notifications/preferences
Get user notification preferences.

**Response (200 OK):**
```json
{
  "data": {
    "push_enabled": true,
    "email_enabled": true,
    "sms_enabled": true,
    "in_app_enabled": true,
    "categories": {
      "transaction": {
        "push": true,
        "email": true,
        "sms": false
      },
      "security": {
        "push": true,
        "email": true,
        "sms": true
      },
      "marketing": {
        "push": false,
        "email": true,
        "sms": false
      }
    },
    "quiet_hours": {
      "enabled": true,
      "start": "22:00",
      "end": "08:00",
      "timezone": "America/New_York"
    },
    "locale": "en-US"
  }
}
```

---

#### PATCH /notifications/preferences
Update notification preferences.

**Request:**
```json
{
  "categories": {
    "marketing": {
      "push": true,
      "email": false
    }
  },
  "quiet_hours": {
    "enabled": true,
    "start": "23:00",
    "end": "07:00"
  }
}
```

**Response (200 OK):**
```json
{
  "data": {
    "message": "Preferences updated successfully"
  }
}
```

---

### Device Management

#### POST /notifications/devices
Register a device for push notifications.

**Request:**
```json
{
  "device_token": "fcm_token_abc123...",
  "platform": "android",
  "device_name": "Pixel 8 Pro",
  "device_model": "Pixel 8 Pro",
  "os_version": "Android 14",
  "app_version": "2.5.0"
}
```

**Response (201 Created):**
```json
{
  "data": {
    "device_id": "dev_123456789",
    "registered_at": "2024-01-15T10:30:00Z"
  }
}
```

---

#### DELETE /notifications/devices/{device_id}
Unregister a device.

**Response (204 No Content)**

---

### In-App Notifications

#### GET /notifications
Get user's notification feed.

**Query Parameters:**
- `limit`: Number of notifications (default: 20, max: 100)
- `offset`: Pagination offset
- `unread_only`: Filter to unread only (boolean)

**Response (200 OK):**
```json
{
  "data": {
    "notifications": [
      {
        "id": "notif_123456789",
        "title": "Money Received! 💰",
        "body": "You received $500.00 from John Smith",
        "icon": "money_received",
        "action": {
          "type": "navigate",
          "destination": "/transactions/txn_abc123"
        },
        "is_read": false,
        "created_at": "2024-01-15T10:30:00Z"
      },
      {
        "id": "notif_987654321",
        "title": "Transfer Successful ✓",
        "body": "$100.00 sent to Jane Doe",
        "icon": "transfer_sent",
        "action": {
          "type": "navigate",
          "destination": "/transactions/txn_xyz789"
        },
        "is_read": true,
        "created_at": "2024-01-14T15:00:00Z"
      }
    ],
    "unread_count": 5
  },
  "meta": {
    "total": 42,
    "limit": 20,
    "offset": 0
  }
}
```

---

#### POST /notifications/{notification_id}/read
Mark notification as read.

**Response (204 No Content)**

---

#### POST /notifications/read-all
Mark all notifications as read.

**Response (200 OK):**
```json
{
  "data": {
    "marked_read": 5
  }
}
```

---

### Admin/Internal APIs

#### POST /internal/notifications/send
Send notification directly (internal use).

**Request:**
```json
{
  "user_id": "usr_123456789",
  "template": "custom_alert",
  "channels": ["push", "email"],
  "data": {
    "title": "Important Update",
    "body": "Your account requires attention",
    "action_url": "/account/verify"
  },
  "priority": "high"
}
```

**Response (202 Accepted):**
```json
{
  "data": {
    "notification_ids": [
      "notif_push_abc123",
      "notif_email_xyz789"
    ]
  }
}
```

---

## Kafka Events Consumed

| Event | Topic | Action |
|-------|-------|--------|
| user.created | banking.user.events | Send welcome email |
| user.verified | banking.user.events | Send verification confirmation |
| user.login.new_device | banking.user.events | Send security alert |
| user.password_changed | banking.user.events | Send password change notification |
| transaction.completed | banking.transaction.events | Send transaction notification |
| payment.settled | banking.payment.events | Send payment confirmation |
| payment.failed | banking.payment.events | Send payment failure alert |
| account.created | banking.account.events | Send account opened notification |
| account.frozen | banking.account.events | Send account frozen alert |

---

## Event Processing

```go
// consumer/event_consumer.go
package consumer

import (
    "context"
    "encoding/json"
    
    "github.com/segmentio/kafka-go"
)

type EventConsumer struct {
    reader          *kafka.Reader
    notificationSvc *NotificationService
    logger          *zap.Logger
}

func (c *EventConsumer) Start(ctx context.Context) error {
    for {
        select {
        case <-ctx.Done():
            return ctx.Err()
        default:
            msg, err := c.reader.ReadMessage(ctx)
            if err != nil {
                c.logger.Error("Failed to read message", zap.Error(err))
                continue
            }
            
            if err := c.processMessage(ctx, msg); err != nil {
                c.logger.Error("Failed to process message",
                    zap.Error(err),
                    zap.String("topic", msg.Topic),
                    zap.String("key", string(msg.Key)),
                )
            }
        }
    }
}

func (c *EventConsumer) processMessage(ctx context.Context, msg kafka.Message) error {
    var event BaseEvent
    if err := json.Unmarshal(msg.Value, &event); err != nil {
        return fmt.Errorf("failed to unmarshal event: %w", err)
    }
    
    // Route to appropriate handler
    switch event.Type {
    case "user.created":
        return c.handleUserCreated(ctx, msg.Value)
    case "transaction.completed":
        return c.handleTransactionCompleted(ctx, msg.Value)
    case "payment.settled":
        return c.handlePaymentSettled(ctx, msg.Value)
    case "user.login.new_device":
        return c.handleNewDeviceLogin(ctx, msg.Value)
    default:
        c.logger.Debug("Ignoring unhandled event type", zap.String("type", event.Type))
        return nil
    }
}

func (c *EventConsumer) handleTransactionCompleted(ctx context.Context, data []byte) error {
    var event TransactionCompletedEvent
    if err := json.Unmarshal(data, &event); err != nil {
        return err
    }
    
    // Determine template based on transaction direction
    var templateName string
    if event.Payload.Direction == "credit" {
        templateName = "transfer_received"
    } else {
        templateName = "transfer_sent"
    }
    
    // Create notification request
    req := NotificationRequest{
        UserID:     event.Payload.UserID,
        Template:   templateName,
        EventID:    event.EventID,
        EventType:  event.Type,
        Data: map[string]interface{}{
            "Amount":        formatCurrency(event.Payload.Amount, event.Payload.Currency),
            "SenderName":    event.Payload.SenderName,
            "RecipientName": event.Payload.RecipientName,
            "TransactionID": event.Payload.TransactionID,
        },
        Priority: "high",
        Category: "transaction",
    }
    
    return c.notificationSvc.QueueNotification(ctx, req)
}
```

---

## Notification Routing

```go
// service/notification_router.go
package service

type NotificationRouter struct {
    templateRepo   *TemplateRepository
    preferenceRepo *PreferenceRepository
    deviceRepo     *DeviceRepository
    
    pushWorker   *PushWorker
    emailWorker  *EmailWorker
    smsWorker    *SmsWorker
    inAppWorker  *InAppWorker
}

func (r *NotificationRouter) Route(ctx context.Context, req NotificationRequest) error {
    // 1. Get template
    template, err := r.templateRepo.FindByName(ctx, req.Template)
    if err != nil {
        return fmt.Errorf("template not found: %w", err)
    }
    
    // 2. Get user preferences
    prefs, err := r.preferenceRepo.GetByUserID(ctx, req.UserID)
    if err != nil {
        // Use defaults if no preferences set
        prefs = DefaultPreferences()
    }
    
    // 3. Check quiet hours
    if r.isQuietHours(prefs) && req.Priority != "critical" {
        // Schedule for end of quiet hours
        return r.scheduleForLater(ctx, req, prefs.QuietHoursEnd)
    }
    
    // 4. Determine channels based on template + preferences + category
    channels := r.determineChannels(template, prefs, req.Category)
    
    // 5. Render templates
    rendered, err := r.renderTemplates(template, req.Data, prefs.Locale)
    if err != nil {
        return fmt.Errorf("failed to render templates: %w", err)
    }
    
    // 6. Queue to appropriate workers
    var errs []error
    
    if channels.Push {
        devices, _ := r.deviceRepo.GetActiveByUserID(ctx, req.UserID)
        for _, device := range devices {
            notification := PushNotification{
                UserID:      req.UserID,
                DeviceToken: device.Token,
                Platform:    device.Platform,
                Title:       rendered.PushTitle,
                Body:        rendered.PushBody,
                Data:        rendered.PushData,
                Priority:    req.Priority,
            }
            if err := r.pushWorker.Queue(ctx, notification); err != nil {
                errs = append(errs, err)
            }
        }
    }
    
    if channels.Email {
        email := EmailNotification{
            UserID:   req.UserID,
            Subject:  rendered.EmailSubject,
            BodyHTML: rendered.EmailBodyHTML,
            BodyText: rendered.EmailBodyText,
        }
        if err := r.emailWorker.Queue(ctx, email); err != nil {
            errs = append(errs, err)
        }
    }
    
    if channels.SMS && prefs.SMSEnabled {
        sms := SmsNotification{
            UserID: req.UserID,
            Body:   rendered.SmsBody,
        }
        if err := r.smsWorker.Queue(ctx, sms); err != nil {
            errs = append(errs, err)
        }
    }
    
    if channels.InApp {
        inApp := InAppNotification{
            UserID: req.UserID,
            Title:  rendered.InAppTitle,
            Body:   rendered.InAppBody,
            Action: rendered.InAppAction,
        }
        if err := r.inAppWorker.Queue(ctx, inApp); err != nil {
            errs = append(errs, err)
        }
    }
    
    if len(errs) > 0 {
        return fmt.Errorf("some channels failed: %v", errs)
    }
    
    return nil
}
```

---

## Push Notification Worker

```go
// worker/push_worker.go
package worker

type PushWorker struct {
    fcmClient  *messaging.Client
    apnsClient *apns2.Client
    notifRepo  *NotificationRepository
    logger     *zap.Logger
}

func (w *PushWorker) Process(ctx context.Context, notif PushNotification) error {
    var (
        messageID string
        err       error
    )
    
    switch notif.Platform {
    case "android":
        messageID, err = w.sendFCM(ctx, notif)
    case "ios":
        messageID, err = w.sendAPNS(ctx, notif)
    case "web":
        messageID, err = w.sendWebPush(ctx, notif)
    default:
        return fmt.Errorf("unsupported platform: %s", notif.Platform)
    }
    
    // Update notification status
    status := "sent"
    if err != nil {
        status = "failed"
        w.logger.Error("Push notification failed",
            zap.String("user_id", notif.UserID),
            zap.Error(err),
        )
    }
    
    if err := w.notifRepo.UpdateStatus(ctx, notif.ID, status, messageID); err != nil {
        w.logger.Error("Failed to update notification status", zap.Error(err))
    }
    
    return err
}

func (w *PushWorker) sendFCM(ctx context.Context, notif PushNotification) (string, error) {
    message := &messaging.Message{
        Token: notif.DeviceToken,
        Notification: &messaging.Notification{
            Title: notif.Title,
            Body:  notif.Body,
        },
        Data: notif.Data,
        Android: &messaging.AndroidConfig{
            Priority: w.mapPriority(notif.Priority),
            Notification: &messaging.AndroidNotification{
                ClickAction: "OPEN_NOTIFICATION",
                Sound:       "default",
            },
        },
    }
    
    return w.fcmClient.Send(ctx, message)
}

func (w *PushWorker) sendAPNS(ctx context.Context, notif PushNotification) (string, error) {
    notification := &apns2.Notification{
        DeviceToken: notif.DeviceToken,
        Topic:       "com.yourbank.app",
        Payload: payload.NewPayload().
            AlertTitle(notif.Title).
            AlertBody(notif.Body).
            Sound("default").
            MutableContent().
            Custom("data", notif.Data),
    }
    
    if notif.Priority == "critical" {
        notification.Priority = apns2.PriorityHigh
    }
    
    res, err := w.apnsClient.Push(notification)
    if err != nil {
        return "", err
    }
    
    if !res.Sent() {
        // Handle token invalidation
        if res.Reason == apns2.ReasonBadDeviceToken {
            w.handleInvalidToken(ctx, notif.DeviceToken)
        }
        return "", fmt.Errorf("APNS error: %s", res.Reason)
    }
    
    return res.ApnsID, nil
}
```

---

## Email Worker

```go
// worker/email_worker.go
package worker

type EmailWorker struct {
    sendgridClient *sendgrid.Client
    userClient     *UserServiceClient
    notifRepo      *NotificationRepository
    logger         *zap.Logger
}

func (w *EmailWorker) Process(ctx context.Context, notif EmailNotification) error {
    // Get user email
    user, err := w.userClient.GetUser(ctx, notif.UserID)
    if err != nil {
        return fmt.Errorf("failed to get user: %w", err)
    }
    
    from := mail.NewEmail("YourBank", "noreply@yourbank.com")
    to := mail.NewEmail(user.FullName, user.Email)
    
    message := mail.NewSingleEmail(from, notif.Subject, to, notif.BodyText, notif.BodyHTML)
    
    // Add tracking
    message.SetClickTracking(true, true)
    message.SetOpenTracking(true, "--open-tracking--")
    
    // Add categories for analytics
    message.AddCategories(notif.Category)
    
    // Send email
    response, err := w.sendgridClient.Send(message)
    if err != nil {
        return fmt.Errorf("failed to send email: %w", err)
    }
    
    if response.StatusCode >= 400 {
        return fmt.Errorf("sendgrid error: %s", response.Body)
    }
    
    // Extract message ID from headers
    messageID := response.Headers["X-Message-Id"][0]
    
    // Log email
    if err := w.notifRepo.LogEmail(ctx, EmailLog{
        NotificationID: notif.ID,
        FromEmail:      "noreply@yourbank.com",
        ToEmail:        user.Email,
        Subject:        notif.Subject,
        Provider:       "sendgrid",
        MessageID:      messageID,
        Status:         "sent",
    }); err != nil {
        w.logger.Error("Failed to log email", zap.Error(err))
    }
    
    return nil
}
```

---

## SMS Worker

```go
// worker/sms_worker.go
package worker

type SmsWorker struct {
    twilioClient *twilio.RestClient
    userClient   *UserServiceClient
    notifRepo    *NotificationRepository
    logger       *zap.Logger
}

func (w *SmsWorker) Process(ctx context.Context, notif SmsNotification) error {
    // Get user phone
    user, err := w.userClient.GetUser(ctx, notif.UserID)
    if err != nil {
        return fmt.Errorf("failed to get user: %w", err)
    }
    
    if user.PhoneNumber == "" {
        w.logger.Warn("User has no phone number", zap.String("user_id", notif.UserID))
        return nil
    }
    
    params := &api.CreateMessageParams{}
    params.SetTo(user.PhoneNumber)
    params.SetFrom("+15551234567") // Your Twilio number
    params.SetBody(notif.Body)
    
    resp, err := w.twilioClient.Api.CreateMessage(params)
    if err != nil {
        return fmt.Errorf("failed to send SMS: %w", err)
    }
    
    // Log SMS
    if err := w.notifRepo.LogSms(ctx, SmsLog{
        NotificationID: notif.ID,
        ToPhone:        user.PhoneNumber,
        Body:           notif.Body,
        Provider:       "twilio",
        MessageID:      *resp.Sid,
        Segments:       *resp.NumSegments,
        Status:         "sent",
    }); err != nil {
        w.logger.Error("Failed to log SMS", zap.Error(err))
    }
    
    return nil
}
```

---

## Template Rendering

```go
// service/template_renderer.go
package service

import (
    "bytes"
    "html/template"
    "text/template"
)

type TemplateRenderer struct {
    cache map[string]*template.Template
}

type RenderedContent struct {
    PushTitle     string
    PushBody      string
    PushData      map[string]string
    EmailSubject  string
    EmailBodyHTML string
    EmailBodyText string
    SmsBody       string
    InAppTitle    string
    InAppBody     string
    InAppAction   map[string]interface{}
}

func (r *TemplateRenderer) Render(
    tmpl *NotificationTemplate,
    data map[string]interface{},
    locale string,
) (*RenderedContent, error) {
    // Get localized templates
    localized := r.getLocalizedContent(tmpl, locale)
    
    rendered := &RenderedContent{}
    
    // Render each template field
    if localized.PushTitle != "" {
        rendered.PushTitle = r.renderString(localized.PushTitle, data)
    }
    if localized.PushBody != "" {
        rendered.PushBody = r.renderString(localized.PushBody, data)
    }
    if localized.EmailSubject != "" {
        rendered.EmailSubject = r.renderString(localized.EmailSubject, data)
    }
    if localized.EmailBodyHTML != "" {
        rendered.EmailBodyHTML = r.renderString(localized.EmailBodyHTML, data)
    }
    if localized.SmsBody != "" {
        rendered.SmsBody = r.renderString(localized.SmsBody, data)
    }
    
    // Parse push data
    rendered.PushData = r.renderPushData(tmpl.PushData, data)
    
    return rendered, nil
}

func (r *TemplateRenderer) renderString(tmplStr string, data map[string]interface{}) string {
    tmpl, err := template.New("").Parse(tmplStr)
    if err != nil {
        return tmplStr
    }
    
    var buf bytes.Buffer
    if err := tmpl.Execute(&buf, data); err != nil {
        return tmplStr
    }
    
    return buf.String()
}

func (r *TemplateRenderer) getLocalizedContent(
    tmpl *NotificationTemplate,
    locale string,
) *LocalizedContent {
    // Try exact locale match (e.g., "en-US")
    if content, ok := tmpl.Translations[locale]; ok {
        return content
    }
    
    // Try language only (e.g., "en")
    lang := strings.Split(locale, "-")[0]
    if content, ok := tmpl.Translations[lang]; ok {
        return content
    }
    
    // Fall back to default (English)
    return &LocalizedContent{
        PushTitle:     tmpl.PushTitle,
        PushBody:      tmpl.PushBody,
        EmailSubject:  tmpl.EmailSubject,
        EmailBodyHTML: tmpl.EmailBodyHTML,
        EmailBodyText: tmpl.EmailBodyText,
        SmsBody:       tmpl.SmsBody,
        InAppTitle:    tmpl.InAppTitle,
        InAppBody:     tmpl.InAppBody,
    }
}
```

---

## Folder Structure

```
notification-service/
├── cmd/
│   └── server/
│       └── main.go
├── internal/
│   ├── config/
│   │   └── config.go
│   ├── consumer/
│   │   ├── event_consumer.go
│   │   └── handlers.go
│   ├── domain/
│   │   ├── notification.go
│   │   ├── template.go
│   │   ├── preference.go
│   │   └── device.go
│   ├── repository/
│   │   ├── notification_repo.go
│   │   ├── template_repo.go
│   │   ├── preference_repo.go
│   │   └── device_repo.go
│   ├── service/
│   │   ├── notification_service.go
│   │   ├── notification_router.go
│   │   └── template_renderer.go
│   ├── worker/
│   │   ├── push_worker.go
│   │   ├── email_worker.go
│   │   ├── sms_worker.go
│   │   └── inapp_worker.go
│   ├── handler/
│   │   ├── preference_handler.go
│   │   ├── device_handler.go
│   │   ├── notification_handler.go
│   │   └── webhook_handler.go
│   └── client/
│       ├── fcm_client.go
│       ├── apns_client.go
│       ├── sendgrid_client.go
│       └── twilio_client.go
├── api/
│   └── proto/
│       └── notification/v1/notification.proto
├── migrations/
│   └── *.sql
├── templates/
│   ├── email/
│   │   ├── welcome.html
│   │   ├── transaction.html
│   │   └── security_alert.html
│   └── sms/
│       └── templates.json
├── config/
│   ├── config.yaml
│   └── config.prod.yaml
├── Dockerfile
├── docker-compose.yml
├── go.mod
├── go.sum
├── Makefile
└── README.md
```

---

## Error Handling & Retry Strategy

| Channel | Max Retries | Backoff | Notes |
|---------|-------------|---------|-------|
| Push | 3 | Exponential (1s, 2s, 4s) | Handle token invalidation |
| Email | 3 | Exponential (5s, 30s, 2m) | Log bounces |
| SMS | 2 | Fixed (5s) | Higher cost, limit retries |
| In-App | 1 | None | Store for later retrieval |

---

## Monitoring Metrics

| Metric | Type | Description |
|--------|------|-------------|
| `notifications_queued_total` | Counter | Notifications queued by channel |
| `notifications_sent_total` | Counter | Successful notifications by channel |
| `notifications_failed_total` | Counter | Failed notifications by channel/error |
| `notification_latency_seconds` | Histogram | Time from event to delivery |
| `push_tokens_invalid_total` | Counter | Invalid push tokens detected |
| `email_bounces_total` | Counter | Email bounces |
| `sms_segments_total` | Counter | Total SMS segments sent |
| `provider_errors_total` | Counter | Provider errors by provider |

---

## Edge Cases

### 1. Invalid Push Tokens
- Remove invalid tokens from database
- Don't retry pushes for invalid tokens
- Log for cleanup jobs

### 2. Email Bounces
- Hard bounce: Mark email as invalid
- Soft bounce: Retry later
- Spam reports: Unsubscribe user

### 3. SMS Character Limits
- Calculate segments before sending
- Truncate or split long messages
- Use URL shorteners for links

### 4. Rate Limiting
- Per-user: Max 10 notifications/minute
- Per-channel: Respect provider limits
- Batch similar notifications

### 5. Quiet Hours
- Respect user timezone
- Queue non-critical for later
- Allow critical notifications always

