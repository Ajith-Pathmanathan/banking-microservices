# Docker Configuration

## Overview

This document covers the Docker configuration for local development and containerization of all banking microservices.

---

## Development Environment

### docker-compose.yml

```yaml
# infrastructure/docker/docker-compose.yml
version: '3.8'

services:
  #==============================================================================
  # DATABASES
  #==============================================================================
  postgres:
    image: postgres:15-alpine
    container_name: banking-postgres
    environment:
      POSTGRES_USER: banking
      POSTGRES_PASSWORD: banking_dev_password
      POSTGRES_DB: banking
    ports:
      - "5432:5432"
    volumes:
      - postgres_data:/var/lib/postgresql/data
      - ./init-db.sql:/docker-entrypoint-initdb.d/01-init.sql
      - ./create-databases.sql:/docker-entrypoint-initdb.d/02-create-databases.sql
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U banking"]
      interval: 5s
      timeout: 5s
      retries: 5
    networks:
      - banking-network

  redis:
    image: redis:7-alpine
    container_name: banking-redis
    ports:
      - "6379:6379"
    command: redis-server --appendonly yes --maxmemory 256mb --maxmemory-policy allkeys-lru
    volumes:
      - redis_data:/data
    healthcheck:
      test: ["CMD", "redis-cli", "ping"]
      interval: 5s
      timeout: 5s
      retries: 5
    networks:
      - banking-network

  #==============================================================================
  # MESSAGE BROKER
  #==============================================================================
  zookeeper:
    image: confluentinc/cp-zookeeper:7.5.0
    container_name: banking-zookeeper
    environment:
      ZOOKEEPER_CLIENT_PORT: 2181
      ZOOKEEPER_TICK_TIME: 2000
    ports:
      - "2181:2181"
    volumes:
      - zookeeper_data:/var/lib/zookeeper/data
      - zookeeper_logs:/var/lib/zookeeper/log
    networks:
      - banking-network

  kafka:
    image: confluentinc/cp-kafka:7.5.0
    container_name: banking-kafka
    depends_on:
      - zookeeper
    ports:
      - "9092:9092"
      - "29092:29092"
    environment:
      KAFKA_BROKER_ID: 1
      KAFKA_ZOOKEEPER_CONNECT: zookeeper:2181
      KAFKA_LISTENER_SECURITY_PROTOCOL_MAP: PLAINTEXT:PLAINTEXT,PLAINTEXT_HOST:PLAINTEXT
      KAFKA_ADVERTISED_LISTENERS: PLAINTEXT://kafka:29092,PLAINTEXT_HOST://localhost:9092
      KAFKA_OFFSETS_TOPIC_REPLICATION_FACTOR: 1
      KAFKA_TRANSACTION_STATE_LOG_MIN_ISR: 1
      KAFKA_TRANSACTION_STATE_LOG_REPLICATION_FACTOR: 1
      KAFKA_GROUP_INITIAL_REBALANCE_DELAY_MS: 0
      KAFKA_AUTO_CREATE_TOPICS_ENABLE: 'true'
    volumes:
      - kafka_data:/var/lib/kafka/data
    healthcheck:
      test: kafka-topics --bootstrap-server localhost:9092 --list
      interval: 10s
      timeout: 10s
      retries: 5
    networks:
      - banking-network

  kafka-ui:
    image: provectuslabs/kafka-ui:latest
    container_name: banking-kafka-ui
    depends_on:
      - kafka
    ports:
      - "8080:8080"
    environment:
      KAFKA_CLUSTERS_0_NAME: banking-local
      KAFKA_CLUSTERS_0_BOOTSTRAPSERVERS: kafka:29092
      KAFKA_CLUSTERS_0_ZOOKEEPER: zookeeper:2181
    networks:
      - banking-network

  #==============================================================================
  # OBSERVABILITY
  #==============================================================================
  prometheus:
    image: prom/prometheus:v2.47.0
    container_name: banking-prometheus
    ports:
      - "9090:9090"
    volumes:
      - ./prometheus/prometheus.yml:/etc/prometheus/prometheus.yml
      - ./prometheus/alerts.yml:/etc/prometheus/alerts.yml
      - prometheus_data:/prometheus
    command:
      - '--config.file=/etc/prometheus/prometheus.yml'
      - '--storage.tsdb.path=/prometheus'
      - '--web.enable-lifecycle'
    networks:
      - banking-network

  grafana:
    image: grafana/grafana:10.2.0
    container_name: banking-grafana
    ports:
      - "3000:3000"
    environment:
      GF_SECURITY_ADMIN_USER: admin
      GF_SECURITY_ADMIN_PASSWORD: admin
      GF_USERS_ALLOW_SIGN_UP: 'false'
    volumes:
      - ./grafana/provisioning:/etc/grafana/provisioning
      - ./grafana/dashboards:/var/lib/grafana/dashboards
      - grafana_data:/var/lib/grafana
    depends_on:
      - prometheus
    networks:
      - banking-network

  jaeger:
    image: jaegertracing/all-in-one:1.50
    container_name: banking-jaeger
    ports:
      - "5775:5775/udp"
      - "6831:6831/udp"
      - "6832:6832/udp"
      - "5778:5778"
      - "16686:16686"
      - "14268:14268"
      - "14250:14250"
      - "9411:9411"
    environment:
      COLLECTOR_ZIPKIN_HOST_PORT: 9411
    networks:
      - banking-network

  #==============================================================================
  # MICROSERVICES (for full local development)
  #==============================================================================
  api-gateway:
    build:
      context: ../../src/api-gateway
      dockerfile: Dockerfile
    container_name: banking-api-gateway
    ports:
      - "8000:8000"
    environment:
      - PORT=8000
      - IAM_SERVICE_URL=iam-service:8001
      - ACCOUNT_SERVICE_URL=account-service:8002
      - LEDGER_SERVICE_URL=ledger-service:8003
      - TRANSACTION_SERVICE_URL=transaction-service:8004
      - REDIS_URL=redis:6379
      - JAEGER_AGENT_HOST=jaeger
    depends_on:
      - redis
      - jaeger
    networks:
      - banking-network

  iam-service:
    build:
      context: ../../src/iam-service
      dockerfile: Dockerfile
    container_name: banking-iam-service
    ports:
      - "8001:8001"
      - "50051:50051"
    environment:
      - SPRING_PROFILES_ACTIVE=docker
      - DATABASE_URL=jdbc:postgresql://postgres:5432/iam_db
      - DATABASE_USERNAME=iam_user
      - DATABASE_PASSWORD=iam_password
      - REDIS_HOST=redis
      - KAFKA_BOOTSTRAP_SERVERS=kafka:29092
      - JAEGER_AGENT_HOST=jaeger
    depends_on:
      postgres:
        condition: service_healthy
      redis:
        condition: service_healthy
      kafka:
        condition: service_healthy
    networks:
      - banking-network

  account-service:
    build:
      context: ../../src/account-service
      dockerfile: Dockerfile
    container_name: banking-account-service
    ports:
      - "8002:8002"
      - "50052:50052"
    environment:
      - SPRING_PROFILES_ACTIVE=docker
      - DATABASE_URL=jdbc:postgresql://postgres:5432/account_db
      - DATABASE_USERNAME=account_user
      - DATABASE_PASSWORD=account_password
      - REDIS_HOST=redis
      - KAFKA_BOOTSTRAP_SERVERS=kafka:29092
      - IAM_SERVICE_URL=iam-service:50051
    depends_on:
      postgres:
        condition: service_healthy
      kafka:
        condition: service_healthy
    networks:
      - banking-network

  ledger-service:
    build:
      context: ../../src/ledger-service
      dockerfile: Dockerfile
    container_name: banking-ledger-service
    ports:
      - "8003:8003"
      - "50053:50053"
    environment:
      - DATABASE_URL=postgres://ledger_user:ledger_password@postgres:5432/ledger_db
      - REDIS_URL=redis:6379
      - KAFKA_BROKERS=kafka:29092
      - JAEGER_AGENT_HOST=jaeger
    depends_on:
      postgres:
        condition: service_healthy
      redis:
        condition: service_healthy
    networks:
      - banking-network

  transaction-service:
    build:
      context: ../../src/transaction-service
      dockerfile: Dockerfile
    container_name: banking-transaction-service
    ports:
      - "8004:8004"
      - "50054:50054"
    environment:
      - DATABASE_URL=postgres://transaction_user:transaction_password@postgres:5432/transaction_db
      - REDIS_URL=redis:6379
      - KAFKA_BROKERS=kafka:29092
      - LEDGER_SERVICE_URL=ledger-service:50053
      - ACCOUNT_SERVICE_URL=account-service:50052
    depends_on:
      - ledger-service
      - account-service
    networks:
      - banking-network

  payment-service:
    build:
      context: ../../src/payment-service
      dockerfile: Dockerfile
    container_name: banking-payment-service
    ports:
      - "8005:8005"
      - "50055:50055"
    environment:
      - SPRING_PROFILES_ACTIVE=docker
      - DATABASE_URL=jdbc:postgresql://postgres:5432/payment_db
      - KAFKA_BOOTSTRAP_SERVERS=kafka:29092
      - LEDGER_SERVICE_URL=ledger-service:50053
    depends_on:
      - ledger-service
      - kafka
    networks:
      - banking-network

  notification-service:
    build:
      context: ../../src/notification-service
      dockerfile: Dockerfile
    container_name: banking-notification-service
    ports:
      - "8006:8006"
    environment:
      - DATABASE_URL=postgres://notification_user:notification_password@postgres:5432/notification_db
      - REDIS_URL=redis:6379
      - KAFKA_BROKERS=kafka:29092
    depends_on:
      - postgres
      - redis
      - kafka
    networks:
      - banking-network

  audit-service:
    build:
      context: ../../src/audit-service
      dockerfile: Dockerfile
    container_name: banking-audit-service
    ports:
      - "8007:8007"
    environment:
      - SPRING_PROFILES_ACTIVE=docker
      - DATABASE_URL=jdbc:postgresql://postgres:5432/audit_db
      - KAFKA_BOOTSTRAP_SERVERS=kafka:29092
    depends_on:
      - postgres
      - kafka
    networks:
      - banking-network

volumes:
  postgres_data:
  redis_data:
  zookeeper_data:
  zookeeper_logs:
  kafka_data:
  prometheus_data:
  grafana_data:

networks:
  banking-network:
    driver: bridge
```

---

## Database Initialization Scripts

### init-db.sql

```sql
-- infrastructure/docker/init-db.sql

-- Create separate databases for each service
CREATE DATABASE iam_db;
CREATE DATABASE account_db;
CREATE DATABASE ledger_db;
CREATE DATABASE transaction_db;
CREATE DATABASE payment_db;
CREATE DATABASE notification_db;
CREATE DATABASE audit_db;

-- Create service users with limited permissions
CREATE USER iam_user WITH PASSWORD 'iam_password';
CREATE USER account_user WITH PASSWORD 'account_password';
CREATE USER ledger_user WITH PASSWORD 'ledger_password';
CREATE USER transaction_user WITH PASSWORD 'transaction_password';
CREATE USER payment_user WITH PASSWORD 'payment_password';
CREATE USER notification_user WITH PASSWORD 'notification_password';
CREATE USER audit_user WITH PASSWORD 'audit_password';

-- Grant permissions
GRANT ALL PRIVILEGES ON DATABASE iam_db TO iam_user;
GRANT ALL PRIVILEGES ON DATABASE account_db TO account_user;
GRANT ALL PRIVILEGES ON DATABASE ledger_db TO ledger_user;
GRANT ALL PRIVILEGES ON DATABASE transaction_db TO transaction_user;
GRANT ALL PRIVILEGES ON DATABASE payment_db TO payment_user;
GRANT ALL PRIVILEGES ON DATABASE notification_db TO notification_user;
GRANT ALL PRIVILEGES ON DATABASE audit_db TO audit_user;

-- Enable extensions on each database
\c iam_db
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

\c ledger_db
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

\c transaction_db
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

\c payment_db
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

\c notification_db
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

\c audit_db
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS timescaledb CASCADE;
```

---

## Service Dockerfiles

### Go Service Dockerfile

```dockerfile
# src/ledger-service/Dockerfile

# Build stage
FROM golang:1.22-alpine AS builder

WORKDIR /app

# Install build dependencies
RUN apk add --no-cache git ca-certificates

# Copy go mod files
COPY go.mod go.sum ./
RUN go mod download

# Copy source code
COPY . .

# Build binary
RUN CGO_ENABLED=0 GOOS=linux go build -a -installsuffix cgo -o main ./cmd/server

# Final stage
FROM alpine:3.19

WORKDIR /app

# Add ca-certificates for HTTPS calls
RUN apk --no-cache add ca-certificates tzdata

# Create non-root user
RUN adduser -D -g '' appuser

# Copy binary from builder
COPY --from=builder /app/main .

# Copy migrations
COPY --from=builder /app/db/migrations ./db/migrations

# Use non-root user
USER appuser

# Expose ports
EXPOSE 8003 50053

# Health check
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
    CMD wget --no-verbose --tries=1 --spider http://localhost:8003/health || exit 1

# Run
CMD ["./main"]
```

### Spring Boot Dockerfile

```dockerfile
# src/iam-service/Dockerfile

# Build stage
FROM gradle:8.5-jdk21-alpine AS builder

WORKDIR /app

# Copy gradle files
COPY build.gradle.kts settings.gradle.kts ./
COPY gradle ./gradle

# Download dependencies
RUN gradle dependencies --no-daemon

# Copy source
COPY src ./src

# Build
RUN gradle bootJar --no-daemon

# Final stage
FROM eclipse-temurin:21-jre-alpine

WORKDIR /app

# Create non-root user
RUN addgroup -S appgroup && adduser -S appuser -G appgroup

# Copy jar from builder
COPY --from=builder /app/build/libs/*.jar app.jar

# Use non-root user
USER appuser

# Expose ports
EXPOSE 8001 50051

# Health check
HEALTHCHECK --interval=30s --timeout=3s --start-period=60s --retries=3 \
    CMD wget --no-verbose --tries=1 --spider http://localhost:8001/actuator/health || exit 1

# JVM options
ENV JAVA_OPTS="-XX:+UseContainerSupport -XX:MaxRAMPercentage=75.0 -XX:+UseG1GC"

# Run
ENTRYPOINT ["sh", "-c", "java $JAVA_OPTS -jar app.jar"]
```

---

## Prometheus Configuration

```yaml
# infrastructure/docker/prometheus/prometheus.yml
global:
  scrape_interval: 15s
  evaluation_interval: 15s

alerting:
  alertmanagers:
    - static_configs:
        - targets: []

rule_files:
  - "alerts.yml"

scrape_configs:
  - job_name: 'prometheus'
    static_configs:
      - targets: ['localhost:9090']

  - job_name: 'api-gateway'
    static_configs:
      - targets: ['api-gateway:8000']
    metrics_path: /metrics

  - job_name: 'iam-service'
    static_configs:
      - targets: ['iam-service:8001']
    metrics_path: /actuator/prometheus

  - job_name: 'account-service'
    static_configs:
      - targets: ['account-service:8002']
    metrics_path: /actuator/prometheus

  - job_name: 'ledger-service'
    static_configs:
      - targets: ['ledger-service:8003']
    metrics_path: /metrics

  - job_name: 'transaction-service'
    static_configs:
      - targets: ['transaction-service:8004']
    metrics_path: /metrics

  - job_name: 'payment-service'
    static_configs:
      - targets: ['payment-service:8005']
    metrics_path: /actuator/prometheus

  - job_name: 'notification-service'
    static_configs:
      - targets: ['notification-service:8006']
    metrics_path: /metrics

  - job_name: 'audit-service'
    static_configs:
      - targets: ['audit-service:8007']
    metrics_path: /actuator/prometheus

  - job_name: 'postgres'
    static_configs:
      - targets: ['postgres-exporter:9187']

  - job_name: 'redis'
    static_configs:
      - targets: ['redis-exporter:9121']

  - job_name: 'kafka'
    static_configs:
      - targets: ['kafka-exporter:9308']
```

---

## Usage Commands

```bash
# Start all infrastructure
docker-compose up -d postgres redis kafka zookeeper

# Start all services
docker-compose up -d

# Start specific service
docker-compose up -d ledger-service

# View logs
docker-compose logs -f ledger-service

# Stop all
docker-compose down

# Stop and remove volumes (clean slate)
docker-compose down -v

# Rebuild specific service
docker-compose build ledger-service
docker-compose up -d ledger-service

# Scale service
docker-compose up -d --scale ledger-service=3
```

---

## Docker Compose Profiles

```yaml
# Use profiles for different environments
profiles:
  - name: infra
    services:
      - postgres
      - redis
      - kafka
      - zookeeper
  
  - name: observability
    services:
      - prometheus
      - grafana
      - jaeger
  
  - name: services
    services:
      - api-gateway
      - iam-service
      - account-service
      - ledger-service
      - transaction-service
```

Usage:
```bash
# Start only infrastructure
docker-compose --profile infra up -d

# Start infrastructure + observability
docker-compose --profile infra --profile observability up -d

# Start everything
docker-compose --profile infra --profile observability --profile services up -d
```

