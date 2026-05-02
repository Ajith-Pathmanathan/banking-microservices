# Notification Service

## Overview

The Notification Service handles all outbound communications to users - push notifications, emails, SMS, and in-app messages. It is event-driven, consuming events from Kafka and delivering notifications through multiple channels based on user preferences.

> **Tech Choice: Spring Boot (Java)**
> 
> Notification Service is built with Spring Boot because:
> - Spring Kafka @KafkaListener provides battle-tested consumer group management
> - Spring's async executor and virtual threads (Java 21) handle high-throughput delivery workers
> - Thymeleaf provides powerful HTML email templating with i18n support
> - Spring Scheduler + Quartz handles scheduled and retry notifications
> - Consistent tooling across all services in the platform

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
| **Language** | Java 21+ |
| **Framework** | Spring Boot 3.2+ |
| **Database** | PostgreSQL 15 + Redis |
| **ORM** | Spring Data JPA / Hibernate |
| **Queue** | Apache Kafka (Spring Kafka) |
| **Push** | Firebase FCM, Apple APNS |
| **Email** | SendGrid / AWS SES |
| **SMS** | Twilio / AWS SNS |
| **Template Engine** | Thymeleaf + MJML (pre-compiled) |
| **Scheduler** | Spring Scheduler + Quartz |
| **Metrics** | Micrometer + Prometheus |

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

```java
// kafka/NotificationEventConsumer.java
@Component
@RequiredArgsConstructor
@Slf4j
public class NotificationEventConsumer {

    private final NotificationRouter notificationRouter;
    private final KafkaTemplate<String, Object> dlqTemplate;

    @KafkaListener(
        topics = {"banking.transaction.events", "banking.user.events",
                  "banking.account.events", "banking.payment.events"},
        groupId = "notification-service-cg"
    )
    public void onEvent(@Payload EventEnvelope event, Acknowledgment ack) {
        try {
            notificationRouter.route(event);
            ack.acknowledge();
        } catch (Exception e) {
            log.error("Failed to process notification event eventId={}: {}",
                    event.getEventId(), e.getMessage(), e);
            dlqTemplate.send("banking.dlq.notification.events", event.getEventId(), event);
            ack.acknowledge();
        }
    }
}

// service/NotificationRouter.java
@Service
@RequiredArgsConstructor
@Slf4j
public class NotificationRouter {

    private final NotificationTemplateRepository templateRepository;
    private final NotificationPreferenceRepository preferenceRepository;
    private final UserDeviceRepository deviceRepository;
    private final PushNotificationService pushService;
    private final EmailNotificationService emailService;
    private final SmsNotificationService smsService;
    private final InAppNotificationService inAppService;
    private final TemplateRenderer templateRenderer;

    public void route(EventEnvelope event) {
        String templateName = resolveTemplateName(event);
        if (templateName == null) {
            log.debug("No template for event type: {}", event.getEventType());
            return;
        }

        NotificationTemplate template = templateRepository.findByName(templateName)
                .orElseThrow(() -> new TemplateNotFoundException(templateName));

        UUID userId = extractUserId(event);
        NotificationPreference prefs = preferenceRepository.findByUserId(userId)
                .orElse(NotificationPreference.defaults(userId));

        if (prefs.isQuietHours() && !event.isCritical()) {
            scheduleForLater(event, prefs);
            return;
        }

        Map<String, Object> data = buildTemplateData(event);
        RenderedContent rendered = templateRenderer.render(template, data, prefs.getLocale());

        List<CompletableFuture<Void>> deliveries = new ArrayList<>();

        if (template.isPushEnabled() && prefs.isPushEnabled()) {
            List<UserDevice> devices = deviceRepository.findActiveByUserId(userId);
            devices.forEach(device ->
                deliveries.add(pushService.sendAsync(device, rendered)));
        }
        if (template.isEmailEnabled() && prefs.isEmailEnabled()) {
            deliveries.add(emailService.sendAsync(userId, rendered));
        }
        if (template.isSmsEnabled() && prefs.isSmsEnabled()) {
            deliveries.add(smsService.sendAsync(userId, rendered));
        }
        if (template.isInAppEnabled() && prefs.isInAppEnabled()) {
            deliveries.add(inAppService.storeAsync(userId, rendered));
        }

        CompletableFuture.allOf(deliveries.toArray(new CompletableFuture[0])).join();
    }

    private String resolveTemplateName(EventEnvelope event) {
        return switch (event.getEventType()) {
            case "user.created"              -> "welcome_email";
            case "transaction.completed"     -> {
                String direction = (String) event.getData().get("direction");
                yield "credit".equals(direction) ? "transfer_received" : "transfer_sent";
            }
            case "user.login.new_device"     -> "login_alert";
            case "account.frozen"            -> "account_frozen_alert";
            default                          -> null;
        };
    }
}
```

---

## Push Notification Worker

```java
// service/PushNotificationService.java
@Service
@RequiredArgsConstructor
@Slf4j
public class PushNotificationService {

    private final FirebaseMessaging firebaseMessaging;   // FCM for Android + Web
    private final ApnsClient apnsClient;                 // Apple Push Notification Service
    private final NotificationRepository notificationRepository;

    @Async
    public CompletableFuture<Void> sendAsync(UserDevice device, RenderedContent rendered) {
        try {
            String messageId = switch (device.getPlatform()) {
                case "android", "web" -> sendFcm(device, rendered);
                case "ios"            -> sendApns(device, rendered);
                default -> throw new UnsupportedPlatformException(device.getPlatform());
            };
            notificationRepository.updateStatus(device.getId(), "sent", messageId);
        } catch (Exception e) {
            log.error("Push failed for device {}: {}", device.getId(), e.getMessage());
            notificationRepository.updateStatus(device.getId(), "failed", null);
        }
        return CompletableFuture.completedFuture(null);
    }

    private String sendFcm(UserDevice device, RenderedContent rendered) throws FirebaseMessagingException {
        Message message = Message.builder()
                .setToken(device.getDeviceToken())
                .setNotification(Notification.builder()
                        .setTitle(rendered.getPushTitle())
                        .setBody(rendered.getPushBody())
                        .build())
                .setAndroidConfig(AndroidConfig.builder()
                        .setPriority(AndroidConfig.Priority.HIGH)
                        .build())
                .build();
        return firebaseMessaging.send(message);
    }
}
```

---

## Email Worker

```java
// service/EmailNotificationService.java
@Service
@RequiredArgsConstructor
@Slf4j
public class EmailNotificationService {

    private final SendGrid sendGridClient;
    private final IamGrpcClient iamClient;
    private final EmailLogRepository emailLogRepository;

    @Value("${app.email.from:noreply@yourbank.com}")
    private String fromEmail;

    @Async
    public CompletableFuture<Void> sendAsync(UUID userId, RenderedContent rendered) {
        try {
            var user = iamClient.getUser(userId);

            Email from = new Email(fromEmail, "YourBank");
            Email to = new Email(user.getEmail(), user.getFullName());
            Mail mail = new Mail(from, rendered.getEmailSubject(), to,
                    new Content("text/html", rendered.getEmailBodyHtml()));

            Request request = new Request();
            request.setMethod(Method.POST);
            request.setEndpoint("mail/send");
            request.setBody(mail.build());
            Response response = sendGridClient.api(request);

            String messageId = response.getHeaders().get("X-Message-Id");
            emailLogRepository.save(EmailLog.builder()
                    .userId(userId)
                    .toEmail(user.getEmail())
                    .subject(rendered.getEmailSubject())
                    .provider("sendgrid")
                    .providerMessageId(messageId)
                    .status("sent")
                    .build());
        } catch (Exception e) {
            log.error("Email failed for user {}: {}", userId, e.getMessage());
        }
        return CompletableFuture.completedFuture(null);
    }
}
```

---

## SMS Worker

```java
// service/SmsNotificationService.java
@Service
@RequiredArgsConstructor
@Slf4j
public class SmsNotificationService {

    private final TwilioRestClient twilioClient;
    private final IamGrpcClient iamClient;
    private final SmsLogRepository smsLogRepository;

    @Value("${app.twilio.from-number}")
    private String fromNumber;

    @Async
    public CompletableFuture<Void> sendAsync(UUID userId, RenderedContent rendered) {
        try {
            var user = iamClient.getUser(userId);
            if (user.getPhoneNumber() == null || user.getPhoneNumber().isBlank()) {
                log.warn("User {} has no phone number", userId);
                return CompletableFuture.completedFuture(null);
            }

            Message message = Message.creator(
                    new PhoneNumber(user.getPhoneNumber()),
                    new PhoneNumber(fromNumber),
                    rendered.getSmsBody())
                    .create(twilioClient);

            smsLogRepository.save(SmsLog.builder()
                    .userId(userId)
                    .toPhone(user.getPhoneNumber())
                    .body(rendered.getSmsBody())
                    .provider("twilio")
                    .providerMessageId(message.getSid())
                    .status("sent")
                    .build());
        } catch (Exception e) {
            log.error("SMS failed for user {}: {}", userId, e.getMessage());
        }
        return CompletableFuture.completedFuture(null);
    }
}
```

---

## Template Rendering

```java
// service/TemplateRenderer.java
@Service
@RequiredArgsConstructor
public class TemplateRenderer {

    private final SpringTemplateEngine templateEngine;   // Thymeleaf

    public RenderedContent render(NotificationTemplate template,
                                  Map<String, Object> data,
                                  String locale) {
        Context ctx = new Context(Locale.forLanguageTag(locale), data);

        return RenderedContent.builder()
                .pushTitle(renderInline(template.getPushTitle(), data))
                .pushBody(renderInline(template.getPushBody(), data))
                .emailSubject(renderInline(template.getEmailSubject(), data))
                .emailBodyHtml(templateEngine.process(
                        "email/" + template.getName(), ctx))
                .smsBody(renderInline(template.getSmsBody(), data))
                .inAppTitle(renderInline(template.getInAppTitle(), data))
                .inAppBody(renderInline(template.getInAppBody(), data))
                .build();
    }

    // Simple {{variable}} substitution for short push/SMS strings
    private String renderInline(String template, Map<String, Object> data) {
        if (template == null) return null;
        String result = template;
        for (Map.Entry<String, Object> entry : data.entrySet()) {
            result = result.replace("{{" + entry.getKey() + "}}",
                    String.valueOf(entry.getValue()));
        }
        return result;
    }
}
```

---

## Folder Structure

```
notification-service/
├── src/
│   ├── main/
│   │   ├── java/
│   │   │   └── com/yourbank/notification/
│   │   │       ├── NotificationServiceApplication.java
│   │   │       ├── config/
│   │   │       │   ├── KafkaConfig.java
│   │   │       │   ├── FirebaseConfig.java
│   │   │       │   ├── AsyncConfig.java
│   │   │       │   └── ThymeleafConfig.java
│   │   │       ├── domain/entity/
│   │   │       │   ├── Notification.java
│   │   │       │   ├── NotificationTemplate.java
│   │   │       │   ├── NotificationPreference.java
│   │   │       │   └── UserDevice.java
│   │   │       ├── repository/
│   │   │       │   ├── NotificationRepository.java
│   │   │       │   ├── NotificationTemplateRepository.java
│   │   │       │   ├── NotificationPreferenceRepository.java
│   │   │       │   └── UserDeviceRepository.java
│   │   │       ├── kafka/
│   │   │       │   └── NotificationEventConsumer.java
│   │   │       ├── service/
│   │   │       │   ├── NotificationRouter.java
│   │   │       │   ├── TemplateRenderer.java
│   │   │       │   ├── PushNotificationService.java
│   │   │       │   ├── EmailNotificationService.java
│   │   │       │   ├── SmsNotificationService.java
│   │   │       │   └── InAppNotificationService.java
│   │   │       ├── controller/
│   │   │       │   ├── PreferenceController.java
│   │   │       │   ├── DeviceController.java
│   │   │       │   └── NotificationController.java
│   │   │       ├── grpc/
│   │   │       │   └── client/IamGrpcClient.java
│   │   │       └── dto/
│   │   │           ├── RenderedContent.java
│   │   │           └── EventEnvelope.java
│   │   ├── proto/
│   │   │   └── notification/v1/notification.proto
│   │   └── resources/
│   │       ├── application.yml
│   │       ├── templates/
│   │       │   └── email/
│   │       │       ├── welcome.html
│   │       │       ├── transaction.html
│   │       │       └── security_alert.html
│   │       └── db/migration/
│   │           ├── V1__create_notification_templates.sql
│   │           └── V2__create_notifications.sql
│   └── test/
│       └── java/com/yourbank/notification/
│           └── service/NotificationRouterTest.java
├── pom.xml
├── Dockerfile
└── docker-compose.yml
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

