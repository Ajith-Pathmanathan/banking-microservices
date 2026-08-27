# Shared Resources

This directory contains resources shared across all microservices.

## Structure

- **`proto/`** - Protocol Buffer definitions for service contracts (gRPC)
  - `common/v1/` - Shared message types (Money, Error, Pagination)
  - `iam/v1/` - IAM Service contracts
  - `account/v1/` - Account Service contracts
  - `ledger/v1/` - Ledger Service contracts
  - `transaction/v1/` - Transaction Service contracts
  - `payment/v1/` - Payment Service contracts
  - `notification/v1/` - Notification Service contracts
  - `audit/v1/` - Audit Service contracts

- **`libraries/`** - Shared Java libraries
  - `banking-commons/` - Common utilities (Money, error handling, etc.)
  - `banking-security/` - JWT, authentication middlewares
  - `banking-events/` - Event publishing/consumption library
  - `banking-grpc/` - gRPC utilities and interceptors

- **`config/`** - Shared configuration templates
  - Logging configs
  - Metrics configs
  - Spring Cloud config

## Generated Code

Proto files are compiled into Java classes and included as dependencies in each service's `pom.xml`:

```xml
<dependency>
    <groupId>com.banking</groupId>
    <artifactId>banking-protos</artifactId>
    <version>1.0.0</version>
</dependency>
```

## How to Add Shared Code

1. Create file in `proto/` or `libraries/`
2. Test locally
3. Commit and tag a version
4. Update consuming services' dependencies

