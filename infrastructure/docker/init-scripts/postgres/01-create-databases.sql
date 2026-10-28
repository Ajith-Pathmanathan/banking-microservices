create database accounts_db;
create user accounts_user with password 'accounts_user_password';
grant all privileges on database accounts_db to accounts_user;

create database api_gateway_db;
create user api_gateway_user with password 'api_gateway_user_password';
grant all privileges on database api_gateway_db to api_gateway_user;

create database audit_db;
create user audit_user with password 'audit_user_password';
grant all privileges on database audit_db to audit_user;

create database iam_db;
create user iam_user with password 'iam_user_password';
grant all privileges on database iam_db to iam_user;

create database notifications_db;
create user notifications_user with password 'notifications_user_password';
grant all privileges on database notifications_db to notifications_user;

create database payments_db;
create user payments_user with password 'payments_user_password';
grant all privileges on database payments_db to payments_user;

create database transactions_db;
create user transactions_user with password 'transactions_user_password';
grant all privileges on database transactions_db to transactions_user;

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
