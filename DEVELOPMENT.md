# Development Environment Setup Guide

This guide walks you through setting up your local development environment for all 8 microservices.

## Prerequisites Checklist

Run the commands below to verify each prerequisite is installed:

### 1. Java 21+

```bash
java -version
```

Expected output should show Java 21+:
```
openjdk version "21.0.x"
```

**If not installed:**
- macOS: `brew install openjdk@21`
- Linux: `sudo apt-get install openjdk-21-jdk`
- Windows: Download from [adoptium.net](https://adoptium.net)

---

### 2. Maven 3.9+

```bash
mvn --version
```

Expected output:
```
Apache Maven 3.9.x
```

**If not installed:**
- macOS: `brew install maven`
- Linux: `sudo apt-get install maven`
- Windows: Download from [maven.apache.org](https://maven.apache.org)

---

### 3. Docker & Docker Compose

```bash
docker --version
docker-compose --version
```

Expected versions:
- Docker 20.10+
- Docker Compose 1.29+ (or Docker Desktop with integrated compose)

**If not installed:**
- Follow instructions at [docker.com](https://www.docker.com/products/docker-desktop)

---

### 4. PostgreSQL Client

```bash
psql --version
```

Expected output:
```
psql (PostgreSQL) 12+
```

**If not installed:**
- macOS: `brew install postgresql`
- Linux: `sudo apt-get install postgresql-client`
- Windows: Download from [postgresql.org](https://www.postgresql.org/download/windows)

### 4b. Oracle (Ledger Service only — no local install)

The Ledger Service runs on Oracle Database 23ai Free (ADR-010) inside Docker (`gvenzl/oracle-free:23-slim`). You do **not** need a local Oracle client: use `sqlplus` inside the container.

- Give Docker at least **6 GB RAM** in total (Oracle alone takes ~2 GB).
- First start takes 1-3 minutes while the database is created; wait for the container to be **healthy**.
- On Apple Silicon, use the `gvenzl/oracle-free` image (it publishes arm64 builds).

---

### 5. Git

```bash
git --version
```

Expected output:
```
git version 2.40+
```

**If not installed:**
- macOS: `brew install git`
- Linux: `sudo apt-get install git`
- Windows: Download Git Bash from [git-scm.com](https://git-scm.com)

---

### 6. Protocol Buffer Compiler (optional for now, needed for Day 6+)

```bash
protoc --version
```

Expected output:
```
libprotoc 3.21+
```

**If not installed:**
- macOS: `brew install protobuf`
- Linux: `sudo apt-get install protobuf-compiler`
- Windows: Download from [protobuf releases](https://github.com/protocolbuffers/protobuf/releases)

---

## Project Structure

Once you clone this repo, the structure should look like this:

```
banking-microservices/
├── services/                    # All 8 microservices
│   ├── api-gateway/
│   ├── iam-service/
│   ├── account-service/
│   ├── ledger-service/
│   ├── transaction-service/
│   ├── payment-service/
│   ├── notification-service/
│   └── audit-service/
├── shared/                      # Shared libraries and protos
│   ├── proto/
│   ├── libraries/
│   └── config/
├── infrastructure/              # Docker, Kubernetes, scripts
│   ├── docker/
│   ├── kubernetes/
│   └── scripts/
├── docs/                        # Architecture & design docs
└── README.md, DECISION.md, etc.
```

---

## Quick Start

### Step 1: Verify Prerequisites

Save this as `check-env.sh` and run it:

```bash
#!/bin/bash

echo "🔍 Checking prerequisites..."

tools=("java" "mvn" "docker" "git" "psql" "protoc")

for tool in "${tools[@]}"; do
    if command -v $tool &> /dev/null; then
        echo "✅ $tool: $(${tool} --version 2>&1 | head -1)"
    else
        echo "❌ $tool: NOT FOUND"
    fi
done

echo ""
echo "✅ When all tools show above, you're ready!"
```

### Step 2: Clone & Setup

```bash
# Clone repository
git clone https://github.com/yourname/banking-microservices.git
cd banking-microservices

# Verify .gitignore exists
ls -la | grep gitignore
```

### Step 3: Create Local Environment

Copy template and customize for your machine:

```bash
cp infrastructure/config/.env.example .env.local
```

### Step 4: Start Infrastructure (Docker Compose)

This starts all databases, message queues, monitoring:

```bash
docker-compose up -d
```

Check services are running:

```bash
docker-compose ps
```

Expected output:
```
CONTAINER ID   IMAGE                NAMES
xxxx           postgres:15          banking-postgres
xxxx           confluentinc/cp-kafka banking-kafka
xxxx           redis:7              banking-redis
...
```

### Step 5: Verify Databases

Connect to PostgreSQL:

```bash
psql -h localhost -U banking_user -d iam_db
```

Test query:
```sql
SELECT version();
```

Connect to Oracle (Ledger):

```bash
docker exec -it oracle-ledger sqlplus ledger/<password>@FREEPDB1
```

Test query:
```sql
SELECT USER, SYS_CONTEXT('USERENV', 'CON_NAME') FROM dual;   -- expect LEDGER, FREEPDB1
```

---

## Environment Variables

For local development, create `.env.local`:

```bash
# Database
DB_HOST=localhost
DB_PORT=5432
DB_USER=banking_user
DB_PASSWORD=secure_password_change_me

# Kafka
KAFKA_BOOTSTRAP_SERVERS=localhost:9092

# Redis
REDIS_HOST=localhost
REDIS_PORT=6379

# JWT (generate these)
JWT_SECRET_KEY=your_secret_key_here
JWT_PUBLIC_KEY=your_public_key_here

# Services
IAM_SERVICE_PORT=8001
ACCOUNT_SERVICE_PORT=8002
LEDGER_SERVICE_PORT=8003
TRANSACTION_SERVICE_PORT=8004
PAYMENT_SERVICE_PORT=8005
NOTIFICATION_SERVICE_PORT=8006
AUDIT_SERVICE_PORT=8007
API_GATEWAY_PORT=8000
```

---

## IDE Setup (IntelliJ IDEA / VS Code)

### IntelliJ IDEA

1. Open project: `File → Open → Select banking-microservices`
2. Configure JDK: `Project Settings → Project → SDK → Add JDK 21`
3. Enable annotation processing: `Settings → Compiler → Annotation Processors → Enable`
4. Install plugins:
   - Spring Boot Assistant
   - Protocol Buffers (for proto file highlighting)

### VS Code

Install extensions:

- Extension Pack for Java
- Spring Boot Extension Pack
- Protocol Buffers

---

## Troubleshooting

### Docker Permission Denied

```bash
# Add user to docker group (Linux)
sudo usermod -aG docker $USER
newgrp docker
```

### PostgreSQL Connection Refused

```bash
# Check container is running
docker ps | grep postgres

# Check logs
docker logs banking-postgres

# Verify port 5432 is accessible
nc -zv localhost 5432
```

### Java Version Wrong

```bash
# Check active Java
java -version

# Switch to Java 21 (if you have multiple versions)
# macOS:
export JAVA_HOME=$(/usr/libexec/java_home -v 21)

# Linux:
sudo update-alternatives --config java
```

---

## What's Next?

Once all prerequisites are installed and docker-compose is running:

1. **Day 2**: Database schema setup (Next task)
2. **Day 3**: Kafka topics setup
3. **Day 4**: Monitoring stack
4. **etc.**

```bash
# Start with Day 1 checklist:
echo "✅ Prerequisites installed"
echo "✅ .gitignore created"
echo "✅ DECISION.md populated"
echo "✅ Project structure initialized"
echo "✅ Git configured"

# You're done with Day 1! 🎉
```

---

## Reference Commands

```bash
# View all running services
docker-compose ps

# View logs for a service
docker-compose logs -f postgres

# Stop all services
docker-compose down

# Stop specific service
docker-compose stop iam-service

# Remove all containers and data (CAUTION!)
docker-compose down -v

# Rebuild an image
docker-compose build --no-cache postgres
```

