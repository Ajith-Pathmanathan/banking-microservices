#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR/../docker"

set -a; source .env; set +a

vault_cli() { docker compose -f compose.yml exec -T vault vault "$@"; }
vault_cli status >/dev/null || { echo "ERROR: Vault is not running" >&2; exit 1; }
DATABASES=(accounts-db api-gateway-db audit-db iam-db ledger-db
           notifications-db payments-db transactions-db)

for db in "${DATABASES[@]}"; do
  prefix="$(echo "$db" | tr 'a-z-' 'A-Z_')"
  pass_var="${prefix}_PASSWORD"
  # usernames are fixed by the init scripts: accounts-db -> accounts_user; Oracle uses "ledger"
  if [[ "$db" == "ledger-db" ]]; then
    user="ledger"
  else
    user="$(echo "${db%-db}" | tr '-' '_')_user"
  fi
  pass="${!pass_var:?$pass_var is missing in .env}"
  # JSON on stdin, so the password never appears in argv (ps, docker events)
  printf '{"username":"%s","password":"%s"}' "$user" "$pass" \
    | vault_cli kv put "secret/databases/$db" -
  echo "ok $db"
done
for key in stripe twilio; do
  vault_cli kv put "secret/api-keys/$key" value="dev-placeholder"
  echo "ok $key"
done

rc=0
vault_cli kv get secret/jwt/private-key >/dev/null 2>&1 || rc=$?

case "$rc" in
  0) echo "skip private-key (already exists)" ;;
  2) # generate first, so a failed openssl never stores an empty key
     private_key="$(openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 2>/dev/null)"
     [[ -n "$private_key" ]] || { echo "ERROR: openssl produced no key" >&2; exit 1; }
     printf '%s\n' "$private_key" | vault_cli kv put secret/jwt/private-key value=-
     echo "ok private-key (generated)" ;;
  *) echo "ERROR: vault kv get failed (exit $rc)" >&2; exit 1 ;;
esac
vault_cli kv get -field=value secret/jwt/private-key \
  | openssl pkey -pubout \
  | vault_cli kv put secret/jwt/public-key value=-
echo "ok public-key"
