CREATE TABLE users(
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email VARCHAR(255) NOT NULL ,
    email_verified BOOLEAN NOT NULL DEFAULT FALSE,
    password_hash VARCHAR(255) NOT NULL ,
    first_name VARCHAR(255) NOT NULL ,
    last_name VARCHAR(255) NOT NULL ,
    phone_number VARCHAR(20) NOT NULL ,
    phone_verified BOOLEAN NOT NULL DEFAULT FALSE,
    date_of_birth DATE NOT NULL ,
    status VARCHAR(20) NOT NULL DEFAULT 'pending_verification',
    kyc_level VARCHAR(20) NOT NULL DEFAULT 'none',
    failed_login_attempts INT NOT NULL DEFAULT 0,
    locked_until TIMESTAMPTZ,
    last_login_at TIMESTAMPTZ,
    last_login_ip INET,
    version BIGINT NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    deleted_at TIMESTAMPTZ,
    CONSTRAINT ck_users_status CHECK ( status IN ('pending_verification','active','suspended','closed') ),
    CONSTRAINT ck_users_kyc_level CHECK ( kyc_level IN ('none','basic','standard','full')  ),
    CONSTRAINT ck_users_failed_login_attempts CHECK (failed_login_attempts >= 0)
);
CREATE INDEX idx_users_phone_number ON users (phone_number);
CREATE UNIQUE INDEX uq_users_email ON users (lower(email));