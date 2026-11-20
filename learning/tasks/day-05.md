# Day 5: Security Foundation — Secrets Management

**Goal**: Remove every real password from the repo, generate new ones, and prove a client can read a secret from Vault at runtime.
**Why a bank cares**: A leaked credential can expose customer money and data, and auditors expect you to show where each secret lives and how it gets rotated. Git never forgets, so a secret that was committed once must be treated as burned.
**Prerequisites**: Day 2 Postgres/Oracle ✅ · Day 4 committed ✅ (`9c085ab`) · `.env` is git-ignored ✅ · Docker stack running ❌ (T0) · A Spring Boot service ❌ (none exist yet, see DONE WHEN)
**Time**: ~2h (15 min reading + task estimates adding up to 105 min)
**Advanced version**: [`learning/tasks/advanced/day-05-advanced.md`](advanced/day-05-advanced.md) — after the project is done.

---

## Part 1 — Learn (15 min read)

- **Secret**: anything that grants access: passwords, API keys, private keys, tokens. Usernames and public keys aren't secrets.
- **Injected at runtime**: the app receives the secret when it starts, from the environment or a secrets manager. It's never in the code or the image.
- **Why Git is the worst place**: deleting a secret only removes it from the newest commit. Every clone still has the old ones, so the fix is to **rotate** (replace the value), not just delete it.
- **Rotation**: replacing a secret with a new value on a schedule, or immediately after a leak. Doing it without downtime usually means a short period when both old and new are valid.
- **Vault**: a server that stores secrets, controls who can read each one, and records access. **HashiCorp Vault** runs anywhere. **AWS Secrets Manager** is hosted for you but ties you to AWS.
- **KV v2**: Vault's versioned key-value store, mounted at `secret/` in dev mode. The CLI path is `secret/databases/iam-db`; the HTTP API path has an extra `/data/`: `secret/data/databases/iam-db`.
- **Dev mode**: Vault starts unsealed, stores everything **in memory**, and loses it on restart. It's only for local work, which is why today's seed script must be safe to re-run.
- **Encryption in transit vs at rest**: in transit protects data moving over a network (TLS); at rest protects data on disk. A bank needs both.
- **RS256 keys**: IAM signs JWTs with the **private** key, a real secret. Other services verify with the **public** key, which can be shared freely.

**Research questions** (answer in 2–3 lines each in your notes):
1. How often should database passwords be rotated?
2. What's the difference between encryption at rest and in transit?
3. How do banks rotate keys without downtime? (Look up the JWT `kid` header and overlapping credentials.)
4. Vault vs AWS Secrets Manager: which would you choose for this project, and why?

**Resources**: [Vault dev server](https://developer.hashicorp.com/vault/docs/concepts/dev-server) · [Vault KV v2](https://developer.hashicorp.com/vault/docs/secrets/kv/kv-v2) · [Postgres image: initialization scripts](https://hub.docker.com/_/postgres) · [OWASP Secrets Management Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/Secrets_Management_Cheat_Sheet.html)

---

## Part 2 — Build

Run the commands from `infrastructure/docker/` unless a task says otherwise.

### T0. Start the stack  (~5 min)
- **Requirements**: Postgres and Oracle are running, using your existing volumes.
- **Hint**: use `up -d`. Don't add `-v` to any `down` command today, because that deletes the database volumes.
- **Verify**: `docker compose -f compose.yml ps` shows `pg_db_primary` and `oracle_db_primary` healthy. Oracle can take a few minutes.

### T1. Clean up `.env` and create `.env.example`  (~15 min)
- **Modify**: `infrastructure/docker/.env`, `infrastructure/docker/compose.yml`, `.gitignore`
- **Create**: `infrastructure/docker/.env.example`
- **Requirements**:
  - Add new values for `ACCOUNTS_DB_PASSWORD`, `API_GATEWAY_DB_PASSWORD`, `AUDIT_DB_PASSWORD`, `IAM_DB_PASSWORD`, `NOTIFICATIONS_DB_PASSWORD`, `PAYMENTS_DB_PASSWORD`, `TRANSACTIONS_DB_PASSWORD`, `LEDGER_DB_PASSWORD` and `VAULT_DEV_ROOT_TOKEN_ID`.
  - Remove the duplicate `GRAFANA_ADMIN_USER` and `GRAFANA_ADMIN_PASSWORD` lines.
  - `.env.example` has the same keys with placeholders only, such as `IAM_DB_PASSWORD=change-me`.
  - In `compose.yml`, change `${KAFKA_UI_USER}` and `${KAFKA_UI_PASSWORD}` to the `:?` form.
  - Add `*.pem` and `*.key` to `.gitignore`.
- **Hint**: generate values with `openssl rand -hex 24`. Hex has no quotes or `$`, which would break SQL and shell.
- **Verify**: `docker compose -f compose.yml config --quiet` exits 0, and `git check-ignore infrastructure/docker/.env.example` (from the repo root) prints nothing.

### T2. Remove the Postgres passwords from Git  (~25 min)
- **Modify**: `git mv init-scripts/postgres/01-create-databases.sql init-scripts/postgres/01-create-databases.sh`, then edit it. Also edit `compose.yml`.
- **Requirements**:
  - The script reads all 7 passwords from environment variables, and stops if one is missing.
  - The `pg_db_primary` service passes those 7 variables in `environment:`, using `${VAR:?}`.
  - Your **existing** database users get the new passwords as well.
- **Hint**: the shape of the script, using an unquoted heredoc so the shell fills in the variables:
  ```bash
  #!/bin/bash
  set -euo pipefail
  psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres <<SQL
  create user iam_user with password '${IAM_DB_PASSWORD:?}';
  SQL
  ```
  Init scripts only run on an **empty** volume, so yours won't run again. Use `alter user iam_user with password '...';` through `docker exec` for each of the 7 existing users, then recreate the container with `docker compose -f compose.yml up -d --no-deps pg_db_primary`.
- **Verify** the script on a throwaway database, which leaves your real data alone:
  ```bash
  docker run -d --name pg-init-test --env-file .env \
    -v "$PWD/init-scripts/postgres:/docker-entrypoint-initdb.d:ro" postgres:15-alpine
  docker logs pg-init-test 2>&1 | grep -c 'CREATE ROLE'   # wait ~15s, expect 7
  docker rm -f pg-init-test
  ```

### T3. Remove the Oracle password from Git  (~15 min)
- **Modify**: `git mv init-scripts/oracle/01-create-databases.sql init-scripts/oracle/01-create-databases.sh`, then edit it. Also edit `compose.yml`.
- **Requirements**:
  - Pass `LEDGER_DB_PASSWORD` to `oracle_db_primary`.
  - The script runs the existing SQL through `sqlplus -s / as sysdba <<SQL`, using the variable as the password.
  - Add an `ELSE` branch to the `IF n = 0` block with `ALTER USER ledger IDENTIFIED BY "..."`, so an existing user gets the new password.
- **Hint**: Oracle's startup runner **sources** `.sh` files, so `exit` or `set -e` can stop the runner itself. Don't use them in this script. Keep `XEPDB1` for now, which is what your container actually has, even though the docs say `FREEPDB1`.
- **Verify**: recreate the container, wait until it's healthy, then:
  ```bash
  docker exec oracle-ledger bash -c 'echo "select user from dual;" | sqlplus -s "ledger/$LEDGER_DB_PASSWORD@XEPDB1"'
  ```
  It should print `LEDGER`.

### T4. Add Vault to Compose  (~10 min)
- **Modify**: `infrastructure/docker/compose.yml`
- **Requirements**: a `vault` service using `hashicorp/vault:2.2.1`, in dev mode, on `bank-network`, with `restart: unless-stopped`. Publish the port as `127.0.0.1:8200:8200`. Don't add a volume, because dev mode is in memory.
- **Hint**: the settings that matter:
  ```yaml
  cap_add: [IPC_LOCK]
  environment:
    VAULT_DEV_ROOT_TOKEN_ID: ${VAULT_DEV_ROOT_TOKEN_ID:?}
    VAULT_DEV_LISTEN_ADDRESS: 0.0.0.0:8200
    VAULT_ADDR: http://127.0.0.1:8200
    VAULT_TOKEN: ${VAULT_DEV_ROOT_TOKEN_ID:?}
  ```
  For the healthcheck use `["CMD", "vault", "status"]`. Add a comment saying dev mode is local-only; ADR-008 covers real environments.
- **Verify**: `docker compose -f compose.yml exec vault vault status` shows `Sealed false` and `Storage Type inmem`.

### T5. Write the seed script  (~20 min)
- **Create**: `infrastructure/scripts/seed-vault.sh` (executable)
- **Requirements**: running it creates this structure, and running it twice is safe:
  ```
  secret/databases/{accounts-db,api-gateway-db,audit-db,iam-db,ledger-db,
                    notifications-db,payments-db,transactions-db}   -> username, password
  secret/api-keys/{stripe,twilio}                                   -> value (placeholder only)
  secret/jwt/{private-key,public-key}                               -> value
  ```
  - Database passwords come from `.env`, so Vault and the databases always agree.
  - API keys are obvious fakes such as `dev-placeholder`. Never put a real key here.
  - The JWT keys are generated by the script and **never written to disk**.
- **Hint**:
  - Load the file with `set -a; source .env; set +a`, and run the CLI with `docker compose -f compose.yml exec -T vault vault ...`.
  - `-T` lets you pipe stdin, and `value=-` makes Vault read the value from it:
    ```bash
    openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 2>/dev/null \
      | docker compose -f compose.yml exec -T vault vault kv put secret/jwt/private-key value=-
    ```
  - `vault kv get` exits with code 2 when a path doesn't exist. Use that to skip key generation when the key is already there, otherwise each re-run silently replaces your signing key.
  - Get the public key by reading the private key back and piping it through `openssl pkey -pubout`.
- **Verify**: `vault kv list secret/databases` shows 8 entries. Run the script a second time, then check that `vault kv get -field=value secret/jwt/private-key` is unchanged.

### T6. Prove a runtime read  (~10 min)
- **Requirements**: a short-lived client takes a password from Vault and logs in to Postgres with it. Nothing is written to a file, and the image is the stock one.
- **Hint**: `-e PGPASSWORD` with no value passes your shell's variable into the container:
  ```bash
  export PGPASSWORD=$(docker compose -f compose.yml exec -T vault vault kv get -field=password secret/databases/iam-db)
  docker run --rm --network docker_bank-network -e PGPASSWORD postgres:15-alpine \
    psql -h pg_db_primary -U iam_user -d iam_db -c 'select current_user'
  unset PGPASSWORD
  ```
- **Verify**: that prints `iam_user`. Repeat with `export PGPASSWORD=iam_user_password`, the old password. It must **fail**, which proves the rotation worked.

### T7. Document the rotation policy  (~5 min)
- **Create**: `docs/security/secret-rotation.md`
- **Requirements**: a table with one row each for database passwords, JWT signing keys, third-party API keys and the Vault root token. Columns: how often, how it's done without downtime, what to do after a leak. Use your research answers and give a reason for each frequency.
- **Verify**: read the JWT row and check that it explains how old tokens stay valid during the switch.

---

## Part 3 — DONE WHEN

Run the first check from the repo root:

- [ ] `git grep -iE 'password|secret|api_key' -- ':!*.md'` returns no real value. Lines such as `${IAM_DB_PASSWORD:?}` are references, so they're fine.
- [ ] Every credential comes from Vault or the untracked `.env`
- [ ] A short-lived client reads a secret from Vault at runtime and logs in with it (T6), and the secret is in neither the image nor the repo
- [ ] `.env.example` is committed with placeholders only

**Trimmed from the roadmap**: it says a *service* reads the secret, but no service exists yet. T6 proves the same idea with a stock client. Reading through Spring Cloud Vault moves to your first Spring Boot service in Phase 2.

---

## Part 4 — Pitfalls

1. **Believing a deleted secret is gone.** The old passwords are still in your Git history. That's why you create new values and don't reuse them.
2. **Passing `-v` to `docker compose down`.** It deletes `pgData` and `oracleData`. Use `alter user` to change passwords on the existing databases.
3. **Forgetting to pass variables through Compose.** `.env` only fills in `compose.yml`. A container sees a variable only if it's listed under that service's `environment:`.
4. **Forgetting to re-run the seed script.** Dev Vault is empty after every restart. If a read returns "No value found", this is probably why.
5. **Printing secrets by accident.** `docker compose config` without `--quiet` prints every resolved password, so don't paste its output anywhere.

---

## Deferred to the advanced pass (after the project)

Vault production mode (storage, unseal, TLS, audit log) · per-service policies and AppRole auth instead of the root token · dynamic database credentials · Vault transit engine (a later payments task expects a transit key from Day 5) · Docker secrets and `*_PASSWORD_FILE` · secret scanning with gitleaks and a pre-commit hook · automated rotation and JWT `kid` key rollover · separate migration and runtime DB users · regulation (PCI DSS, SOC 2) · runbook for a leaked credential.
Full details: [`learning/tasks/advanced/day-05-advanced.md`](advanced/day-05-advanced.md) (generate with `/day-task 5 advanced`)
