-- Every journal entry must balance: >= 2 lines, one currency, SUM(debit) = SUM(credit).
-- Compound trigger: a row trigger may not read journal_lines (ORA-04091), so entry ids are
-- collected per row and each entry is checked once, AFTER STATEMENT.
-- Contract: insert ALL lines of an entry in ONE statement (INSERT ALL). Violations: ORA-20010.
CREATE OR REPLACE TRIGGER trg_journal_lines_balanced
FOR INSERT ON journal_lines
COMPOUND TRIGGER

  -- set of entry ids touched by this statement (key = RAWTOHEX(id)); reset at each statement
  TYPE t_id_set IS TABLE OF BOOLEAN INDEX BY VARCHAR2(32);
  g_entry_ids t_id_set;

  AFTER EACH ROW IS
  BEGIN
    g_entry_ids(RAWTOHEX(:NEW.journal_entry_id)) := TRUE;
  END AFTER EACH ROW;

  AFTER STATEMENT IS
    l_key      VARCHAR2(32);
    l_debits   NUMBER;
    l_credits  NUMBER;
    l_lines    PLS_INTEGER;
    l_currency PLS_INTEGER;
  BEGIN
    l_key := g_entry_ids.FIRST;

    WHILE l_key IS NOT NULL LOOP
      SELECT NVL(SUM(CASE WHEN direction = 'debit'  THEN amount END), 0),
             NVL(SUM(CASE WHEN direction = 'credit' THEN amount END), 0),
             COUNT(*),
             COUNT(DISTINCT currency)
        INTO l_debits, l_credits, l_lines, l_currency
        FROM journal_lines
       WHERE journal_entry_id = HEXTORAW(l_key);

      IF l_lines < 2 OR l_currency <> 1 OR l_debits <> l_credits THEN
        RAISE_APPLICATION_ERROR(-20010,
          'Journal entry ' || l_key || ' does not balance: debits=' || l_debits
          || ', credits=' || l_credits || ', lines=' || l_lines
          || ', currencies=' || l_currency);
      END IF;

      l_key := g_entry_ids.NEXT(l_key);
    END LOOP;
  END AFTER STATEMENT;

END trg_journal_lines_balanced;
/
