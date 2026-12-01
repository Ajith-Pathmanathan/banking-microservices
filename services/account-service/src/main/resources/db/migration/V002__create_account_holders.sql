CREATE TABLE account_holders
(
    id         UUID PRIMARY KEY     DEFAULT gen_random_uuid(),
    account_id UUID        NOT NULL,
    user_id    UUID        NOT NULL,
    role       VARCHAR(15) NOT NULL,
    added_at   TIMESTAMPTZ  NOT NULL DEFAULT now(),
    added_by   UUID        NOT NULL,
    removed_by UUID,
    removed_at TIMESTAMPTZ,
    version    BIGINT      NOT NULL DEFAULT 0,
    CONSTRAINT fk_account_holders_account FOREIGN KEY (account_id) REFERENCES accounts (id),
    CONSTRAINT ck_account_holders_role CHECK ( role IN ('primary', 'holder', 'authorized_user') ),
    CONSTRAINT ck_account_holders_removed_after_added CHECK  (removed_at >= added_at),
    CONSTRAINT ck_account_holders_removed_by CHECK ((removed_at IS NULL) = (removed_by IS NULL))
);
CREATE UNIQUE INDEX uk_account_holders_account_user ON account_holders (account_id, user_id) WHERE removed_at IS NULL;
CREATE UNIQUE INDEX uk_account_holders_primary ON account_holders (account_id) WHERE role = 'primary' AND removed_at IS NULL;
CREATE INDEX idx_account_holders_user_id ON account_holders (user_id) WHERE removed_at IS NULL;
