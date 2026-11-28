CREATE TABLE accounts
(
    id                UUID PRIMARY KEY     default gen_random_uuid(),
    account_number    VARCHAR(20) NOT NULL UNIQUE,
    user_id           UUID        NOT NULL,
    account_type      VARCHAR(20) NOT NULL,
    status            VARCHAR(20) NOT NULL DEFAULT 'pending_activation',
    currency          CHAR(3)     NOT NULL,
    status_reason     VARCHAR(200),
    status_changed_at TIMESTAMPTZ,
    opened_at         TIMESTAMPTZ,
    closed_at         TIMESTAMPTZ,
    closed_reason     VARCHAR(200),
    version           BIGINT      NOT NULL DEFAULT 0,
    deleted_at        TIMESTAMPTZ,
    created_at        TIMESTAMPTZ          DEFAULT now() NOT NULL,
    updated_at        TIMESTAMPTZ          DEFAULT now() NOT NULL,
    created_by        UUID        NOT NULL,
    updated_by        UUID        NOT NULL,
    CONSTRAINT ck_accounts_account_type CHECK ( account_type IN ('checking', 'savings', 'premium_checking', 'business')),
    CONSTRAINT ck_accounts_currency CHECK ( currency ~ '^[A-Z]{3}$'
) ,
    CONSTRAINT ck_accounts_closed_consistency CHECK ( (status = 'closed') = (closed_at IS NOT NULL )  ),
    CONSTRAINT ck_accounts_status CHECK ( status IN ('pending_activation', 'active', 'frozen', 'dormant', 'closed','closing')),
    CONSTRAINT ck_accounts_closed_after_opened CHECK (closed_at IS NULL OR closed_at >= opened_at)
    );
CREATE INDEX idx_accounts_user_id on accounts (user_id) WHERE deleted_at IS NULL;
CREATE INDEX idx_accounts_status on accounts (status) WHERE deleted_at IS NULL;


