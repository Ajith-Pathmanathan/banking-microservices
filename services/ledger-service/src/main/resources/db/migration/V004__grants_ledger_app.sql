-- Least privilege for the application user: the journal is append-only for LEDGER_APP
-- (SELECT, INSERT; no UPDATE/DELETE), enforced by Oracle, not by code. Grants chosen
-- over a trigger: no runtime cost and nothing to disable. They don't bind the owner
-- LEDGER; an owner-level immutability trigger is deferred (KAN-194).
GRANT SELECT, INSERT, UPDATE ON ledger_accounts TO ledger_app;
GRANT SELECT, INSERT ON journal_entries TO ledger_app;
GRANT SELECT, INSERT ON journal_lines TO ledger_app;
