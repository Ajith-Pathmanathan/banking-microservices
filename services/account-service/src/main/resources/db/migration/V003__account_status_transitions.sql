-- Enforces the account status FSM (Day 7, KAN-163).
-- Source of truth: docs/services/account/overview.md, "Allowed transitions" (12 rows).
-- Change that table, this list and the Java AccountStatus enum in the same commit.

-- @formatter:off
CREATE FUNCTION enforce_account_status_transition()
    RETURNS trigger AS $$
BEGIN
    IF NEW.status = OLD.status THEN
        RETURN NEW;
    END IF;

    IF OLD.status = 'closed' THEN
        RAISE EXCEPTION 'closed accounts cannot be reopened'
            USING ERRCODE = 'check_violation', CONSTRAINT = 'ck_accounts_status_transition';
    END IF;

    IF (OLD.status, NEW.status) NOT IN (
        ('pending_activation', 'active'),
        ('pending_activation', 'closed'),
        ('active',             'frozen'),
        ('active',             'dormant'),
        ('active',             'closing'),
        ('dormant',            'active'),
        ('dormant',            'frozen'),
        ('dormant',            'closing'),
        ('frozen',             'active'),
        ('closing',            'active'),
        ('closing',            'frozen'),
        ('closing',            'closed')
    ) THEN
        RAISE EXCEPTION 'illegal account status transition % -> %', OLD.status, NEW.status
            USING ERRCODE = 'check_violation', CONSTRAINT = 'ck_accounts_status_transition';
    END IF;

    NEW.status_changed_at := now();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_account_status_transition
    BEFORE UPDATE OF status ON accounts
    FOR EACH ROW
    WHEN (NEW.status IS DISTINCT FROM OLD.status)
    EXECUTE FUNCTION enforce_account_status_transition();
-- @formatter:on
