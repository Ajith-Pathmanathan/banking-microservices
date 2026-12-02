CREATE TABLE journal_entries(
    id RAW(16)  DEFAULT SYS_GUID() ,
    idempotency_key  VARCHAR2(255)  NOT NULL,
    entry_type VARCHAR2(20) NOT NULL,
    description VARCHAR2(100),
    created_at TIMESTAMP WITH TIME ZONE  DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT pk_journal_entries PRIMARY KEY (id),
    CONSTRAINT uq_journal_entries_idempotency_key UNIQUE (idempotency_key)
);
CREATE TABLE journal_lines(
    id RAW(16)  DEFAULT SYS_GUID(),
    journal_entry_id RAW(16) NOT NULL,
    ledger_account_id RAW(16) NOT NULL,
    direction VARCHAR2(10) NOT NULL,
    amount NUMBER(19,4)  NOT NULL,
    currency CHAR(3) NOT NULL ,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL ,
    CONSTRAINT ck_journal_lines_amount CHECK ( amount>0 ),
    CONSTRAINT ck_journal_lines_direction CHECK ( direction IN ('debit', 'credit')),
    CONSTRAINT fk_journal_lines_journal_entry_id FOREIGN KEY (journal_entry_id) REFERENCES journal_entries (id),
    CONSTRAINT fk_journal_lines_ledger_account_id FOREIGN KEY (ledger_account_id) REFERENCES ledger_accounts (id),
    CONSTRAINT pk_journal_lines PRIMARY KEY (id)
);

 CREATE INDEX idx_journal_lines_entry ON journal_lines(journal_entry_id);
 CREATE INDEX idx_journal_lines_account ON journal_lines(ledger_account_id,created_at);