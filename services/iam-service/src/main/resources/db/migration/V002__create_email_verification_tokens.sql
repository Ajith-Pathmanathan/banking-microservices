-- Creates email_verification_tokens: one row per issued verification link (KAN-33).
CREATE TABLE email_verification_tokens(
    id  UUID   NOT NULL DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL ,
    token_hash CHAR(64) NOT NULL  ,
    expires_at TIMESTAMPTZ NOT NULL ,
    used_at TIMESTAMPTZ ,
    created_at TIMESTAMPTZ  NOT NULL  DEFAULT now(),
    CONSTRAINT fk_email_verification_tokens_user_id FOREIGN KEY (user_id) REFERENCES users(id),
    CONSTRAINT uq_email_verification_tokens_token_hash UNIQUE (token_hash),
    CONSTRAINT pk_email_verification_tokens PRIMARY KEY (id)
);
CREATE INDEX idx_email_verification_tokens_user_id ON email_verification_tokens(user_id);
