CREATE TABLE ledger_accounts (
    id                 RAW(16)       DEFAULT SYS_GUID()  NOT NULL,
    account_id         RAW(16)                           NOT NULL,
    account_type       VARCHAR2(20)                      NOT NULL,
    currency           CHAR(3)                           NOT NULL,
    total_balance      NUMBER(19,4)  DEFAULT 0           NOT NULL,
    hold_balance       NUMBER(19,4)  DEFAULT 0           NOT NULL,
    pending_balance    NUMBER(19,4)  DEFAULT 0           NOT NULL,
    available_balance  NUMBER(19,4)  DEFAULT 0           NOT NULL,
    version            NUMBER(19)    DEFAULT 0           NOT NULL,
    status             VARCHAR2(20)  DEFAULT 'active'    NOT NULL,
    created_at         TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    updated_at         TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    deleted_at         TIMESTAMP WITH TIME ZONE,

    CONSTRAINT pk_ledger_accounts                 PRIMARY KEY (id),
    CONSTRAINT uq_ledger_accounts_account_id      UNIQUE (account_id),
    CONSTRAINT ck_ledger_accounts_account_type    CHECK (account_type IN ('asset','liability','equity','income','expense')),
    CONSTRAINT ck_ledger_accounts_status          CHECK (status IN ('active','frozen','closed')),
    CONSTRAINT ck_ledger_accounts_hold_balance    CHECK (hold_balance >= 0),
    CONSTRAINT ck_ledger_accounts_pending_balance CHECK (pending_balance >= 0),
    CONSTRAINT ck_ledger_accounts_invariant       CHECK (available_balance = total_balance - hold_balance - pending_balance)
);
