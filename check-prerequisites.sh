#!/bin/bash

# Color codes
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

echo -e "${YELLOW}🔍 Checking Banking Microservices Prerequisites...${NC}\n"

# Array of tools and minimum versions
declare -A tools_min_versions=(
    ["java"]="21"
    ["mvn"]="3.9"
    ["docker"]="20.10"
    ["git"]="2.35"
    ["psql"]="12"
)

all_installed=true
prerequisites_ok=0
prerequisites_missing=0

# Check Java
if command -v java &> /dev/null; then
    JAVA_VERSION=$(java -version 2>&1 | grep -oP 'version "\K[0-9]+' | head -1)
    if [ -n "$JAVA_VERSION" ] && [ "$JAVA_VERSION" -ge 21 ]; then
        echo -e "${GREEN}✅ Java${NC}: $(java -version 2>&1 | grep version)"
        prerequisites_ok=$((prerequisites_ok + 1))
    else
        echo -e "${RED}❌ Java${NC}: Found version $JAVA_VERSION, but need 21+"
        prerequisites_missing=$((prerequisites_missing + 1))
        all_installed=false
    fi
else
    echo -e "${RED}❌ Java${NC}: NOT INSTALLED"
    prerequisites_missing=$((prerequisites_missing + 1))
    all_installed=false
fi

# Check Maven
if command -v mvn &> /dev/null; then
    echo -e "${GREEN}✅ Maven${NC}: $(mvn --version | head -1)"
    prerequisites_ok=$((prerequisites_ok + 1))
else
    echo -e "${RED}❌ Maven${NC}: NOT INSTALLED"
    prerequisites_missing=$((prerequisites_missing + 1))
    all_installed=false
fi

# Check Docker
if command -v docker &> /dev/null; then
    echo -e "${GREEN}✅ Docker${NC}: $(docker --version)"
    prerequisites_ok=$((prerequisites_ok + 1))
else
    echo -e "${RED}❌ Docker${NC}: NOT INSTALLED"
    prerequisites_missing=$((prerequisites_missing + 1))
    all_installed=false
fi

# Check Docker Compose
if docker compose version &> /dev/null || command -v docker-compose &> /dev/null; then
    echo -e "${GREEN}✅ Docker Compose${NC}: Available"
    prerequisites_ok=$((prerequisites_ok + 1))
else
    echo -e "${RED}❌ Docker Compose${NC}: NOT INSTALLED"
    prerequisites_missing=$((prerequisites_missing + 1))
    all_installed=false
fi

# Check Git
if command -v git &> /dev/null; then
    echo -e "${GREEN}✅ Git${NC}: $(git --version)"
    prerequisites_ok=$((prerequisites_ok + 1))
else
    echo -e "${RED}❌ Git${NC}: NOT INSTALLED"
    prerequisites_missing=$((prerequisites_missing + 1))
    all_installed=false
fi

# Check PostgreSQL Client
if command -v psql &> /dev/null; then
    echo -e "${GREEN}✅ PostgreSQL Client${NC}: $(psql --version)"
    prerequisites_ok=$((prerequisites_ok + 1))
else
    echo -e "${RED}❌ PostgreSQL Client${NC}: NOT INSTALLED"
    prerequisites_missing=$((prerequisites_missing + 1))
    all_installed=false
fi

# Check Protocol Buffers (optional)
if command -v protoc &> /dev/null; then
    echo -e "${GREEN}✅ Protocol Buffers${NC}: $(protoc --version)"
else
    echo -e "${YELLOW}⚠️  Protocol Buffers${NC}: Optional (needed for Day 6+)"
fi

echo ""
echo -e "${YELLOW}Summary:${NC}"
echo -e "${GREEN}✅ Installed:${NC} $prerequisites_ok"
echo -e "${RED}❌ Missing:${NC} $prerequisites_missing"
echo ""

if [ "$all_installed" = true ]; then
    echo -e "${GREEN}🎉 All prerequisites installed! You're ready for Day 1.${NC}"
    echo ""
    echo "Next steps:"
    echo "1. Review DEVELOPMENT.md for local setup"
    echo "2. Start infrastructure: docker-compose up -d"
    echo "3. Move on to Day 2 tasks"
    exit 0
else
    echo -e "${RED}⚠️  Missing prerequisites. Install them before continuing.${NC}"
    echo ""
    echo "Installation guide: See DEVELOPMENT.md"
    exit 1
fi

