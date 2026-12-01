#!/bin/bash

# Executed (file is +x) by the gvenzl/oracle-free image on every start, from
# /container-entrypoint-startdb.d. Any SQL error exits non-zero (WHENEVER SQLERROR EXIT)
# and the image then stops the container on purpose (fail fast), so the script must stay
# idempotent: create the user if missing, otherwise rotate its password.
# The heredoc is unquoted so the shell fills in LEDGER_DB_PASSWORD and
# LEDGER_APP_DB_PASSWORD (passed in by compose.yml).
sqlplus -s / as sysdba <<SQL
WHENEVER SQLERROR EXIT SQL.SQLCODE
ALTER SESSION SET CONTAINER = FREEPDB1;

DECLARE
  n NUMBER;
BEGIN
  SELECT COUNT(*) INTO n FROM dba_users WHERE username = 'LEDGER';
  IF n = 0 THEN
    EXECUTE IMMEDIATE 'CREATE USER ledger IDENTIFIED BY "${LEDGER_DB_PASSWORD}" DEFAULT TABLESPACE users QUOTA UNLIMITED ON users';
  ELSE
    -- existing user: rotate to the current password from .env
    EXECUTE IMMEDIATE 'ALTER USER ledger IDENTIFIED BY "${LEDGER_DB_PASSWORD}"';
  END IF;

  SELECT COUNT(*) INTO n FROM dba_users WHERE username = 'LEDGER_APP';
  IF n = 0 THEN
    EXECUTE IMMEDIATE 'CREATE USER ledger_app IDENTIFIED BY "${LEDGER_APP_DB_PASSWORD}"';
  ELSE
    -- existing user: rotate to the current password from .env
    EXECUTE IMMEDIATE 'ALTER USER ledger_app IDENTIFIED BY "${LEDGER_APP_DB_PASSWORD}"';
  END IF;
END;
/

GRANT CREATE SESSION, CREATE TABLE, CREATE SEQUENCE,
      CREATE VIEW, CREATE PROCEDURE, CREATE TRIGGER
   TO ledger;

-- login only: table access comes from LEDGER's object grants (T4)
GRANT CREATE SESSION
   TO ledger_app;

-- isolation: SQL*Plus help table is readable by PUBLIC by default
BEGIN
  EXECUTE IMMEDIATE 'REVOKE SELECT ON system.help FROM PUBLIC';
EXCEPTION WHEN OTHERS THEN NULL;
END;
/

EXIT
SQL
