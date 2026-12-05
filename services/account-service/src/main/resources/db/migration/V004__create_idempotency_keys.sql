-- Request bookkeeping, not a financial record: rows expire and are deleted by a cleanup job,
-- so no version, deleted_at or soft delete. The permanent duplicate guard is the business-level key.
CREATE TABLE idempotency_keys(
    id UUID PRIMARY KEY DEFAULT gen_random_uuid() ,
    user_id UUID NOT NULL,
    idempotency_key VARCHAR(255)   NOT NULL,
    request_method VARCHAR(10) NOT NULL ,
    request_path VARCHAR(255) NOT NULL ,
    request_hash CHAR(64)  NOT NULL,
    status VARCHAR(20) NOT NULL ,
    response_status INT  ,
    response_body JSONB,
    locked_at TIMESTAMPTZ NOT NULL ,
    created_at TIMESTAMPTZ DEFAULT now() NOT NULL,
    expires_at TIMESTAMPTZ  NOT NULL ,
    CONSTRAINT uq_idempotency_keys_user_key UNIQUE (user_id, idempotency_key),
    CONSTRAINT ck_idempotency_keys_request_method CHECK ( request_method in ('PUT', 'POST', 'DELETE', 'PATCH')),
    CONSTRAINT ck_idempotency_keys_status CHECK ( status in ('completed','processing') ),
    CONSTRAINT ck_idempotency_keys_status_valid CHECK ( (status ='completed') = (response_status IS NOT NULL ) )
);
CREATE INDEX idx_idempotency_keys_expires_at ON idempotency_keys (expires_at);