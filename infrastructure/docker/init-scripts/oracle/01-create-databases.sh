#!/bin/bash
# Sourced by the Oracle startup runner on every start: no `set -e` or `exit` here,
# they would stop the runner itself. The heredoc is unquoted so the shell fills in
# LEDGER_DB_PASSWORD (passed in by compose.yml).
sqlplus -s / as sysdba <<SQL
WHENEVER SQLERROR EXIT SQL.SQLCODE
ALTER SESSION SET CONTAINER = XEPDB1;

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
END;
/

GRANT CREATE SESSION, CREATE TABLE, CREATE SEQUENCE,
      CREATE VIEW, CREATE PROCEDURE, CREATE TRIGGER
   TO ledger;

-- isolation: SQL*Plus help table is readable by PUBLIC by default
BEGIN
  EXECUTE IMMEDIATE 'REVOKE SELECT ON system.help FROM PUBLIC';
EXCEPTION WHEN OTHERS THEN NULL;
END;
/

EXIT
SQL
