#!/bin/bash
set -euo pipefail
psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres <<SQL

create database accounts_db;
create user accounts_user with password '${ACCOUNTS_DB_PASSWORD:? add ACCOUNTS_DB_PASSWORD}';
grant all privileges on database accounts_db to accounts_user;
alter database accounts_db owner to accounts_user;

create database api_gateway_db;
create user api_gateway_user with password '${API_GATEWAY_DB_PASSWORD:? add API_GATEWAY_DB_PASSWORD}';
grant all privileges on database api_gateway_db to api_gateway_user;
alter database api_gateway_db owner to api_gateway_user;

create database audit_db;
create user audit_user with password '${AUDIT_DB_PASSWORD:? add AUDIT_DB_PASSWORD}';
grant all privileges on database audit_db to audit_user;
alter database audit_db owner to audit_user;

create database iam_db;
create user iam_user with password '${IAM_DB_PASSWORD:? add IAM_DB_PASSWORD}';
grant all privileges on database iam_db to iam_user;
alter database iam_db owner to iam_user;

create database notifications_db;
create user notifications_user with password '${NOTIFICATIONS_DB_PASSWORD:? add NOTIFICATIONS_DB_PASSWORD}';
grant all privileges on database notifications_db to notifications_user;
alter database notifications_db owner to notifications_user;


create database payments_db;
create user payments_user with password '${PAYMENTS_DB_PASSWORD:? add PAYMENTS_DB_PASSWORD}';
grant all privileges on database payments_db to payments_user;
alter database payments_db owner to payments_user;

create database transactions_db;
create user transactions_user with password '${TRANSACTIONS_DB_PASSWORD:? add TRANSACTIONS_DB_PASSWORD}';
grant all privileges on database transactions_db to transactions_user;
alter database transactions_db   owner to transactions_user;

-- isolation: PUBLIC can connect to every database by default
revoke connect on database accounts_db from public;
grant connect on database accounts_db to accounts_user;
revoke connect on database api_gateway_db from public;
grant connect on database api_gateway_db to api_gateway_user;
revoke connect on database audit_db from public;
grant connect on database audit_db to audit_user;
revoke connect on database iam_db from public;
grant connect on database iam_db to iam_user;
revoke connect on database notifications_db from public;
grant connect on database notifications_db to notifications_user;
revoke connect on database payments_db from public;
grant connect on database payments_db to payments_user;
revoke connect on database transactions_db from public;
grant connect on database transactions_db to transactions_user;

SQL
