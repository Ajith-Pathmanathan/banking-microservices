# Secret Rotation Policy

How often each kind of secret in the banking platform is replaced, how we replace it without
taking the system down, and what we do when one leaks.

Two ideas make zero-downtime rotation possible for every row below:

1. **Overlap.** For a short time, both the old and the new secret are accepted. Clients move to
   the new one, and only then is the old one removed.
2. **Indirection.** Services never hold a secret in code, image or Git. They read it from Vault
   (or the untracked `.env` in local dev), so rotating means changing one value in one place.

## Policy

| Secret | How often (and why) | How it's done without downtime | What to do after a leak |
|--------|---------------------|--------------------------------|-------------------------|
| **Database passwords** (one user per service DB, e.g. `iam_user`, `ledger`) | **Every 90 days.** A password can leak silently (logs, a laptop, Git history) and we may never notice. 90 days caps how long a silent leak stays useful, while staying rare enough that the manual process is not a burden. The long-term goal is Vault dynamic credentials that live for hours, which makes this row mostly automatic. | **Two users per service, used in turn** (`iam_user_a`, `iam_user_b`). Set a new password on the user that is *not* in use, write it to Vault, and restart or refresh the service so its connection pool opens new connections with it. Open connections keep working, because Postgres and Oracle check the password only at login. Once no session uses the old user, change its password too. Without two users: `ALTER USER ... PASSWORD` then restart the service straight after; this causes a short reconnect blip, which is acceptable in dev. | 1. Change the password immediately (`ALTER USER`), even if it causes a short outage; a known leak beats uptime. 2. Update Vault and restart the service. 3. Kill sessions still logged in as that user (`pg_terminate_backend` / `ALTER SYSTEM KILL SESSION`). 4. Check the DB audit log for logins from unknown hosts. 5. If the leak was in Git, the old value stays in history forever: treat it as public and never reuse it. |
| **JWT signing keys** (RS256 key pair owned by IAM) | **Every 90 days.** The private key only lives in IAM and Vault, and access tokens expire after 15 minutes, so a stolen key is the main risk, not old tokens. 90 days limits how long a stolen key can mint tokens without us knowing, and running the rollover every quarter keeps the process tested so it works when we need it in a hurry. | **Key rollover with the `kid` header.** Every token carries a `kid` (key ID) in its header, and the gateway checks the signature with the public key that has that `kid`, taken from IAM's JWKS endpoint (a list of public keys). Steps: 1) generate key 2 and **publish its public key** in JWKS next to key 1, but keep signing with key 1. Wait until every verifier has refreshed its JWKS cache. 2) **Switch signing to key 2.** New tokens get `kid=2`; tokens already issued still say `kid=1` and still verify, because key 1's public key is still in JWKS. 3) **Wait at least one access-token lifetime** (15 min) plus clock skew, so every `kid=1` token has expired on its own. 4) Remove key 1 from JWKS. No user is logged out at any step. Refresh tokens are not affected: they are stored in IAM's database, not signed with this key. | 1. Generate a new key and sign with it straight away. 2. **Remove the leaked key from JWKS immediately**, with no overlap. Every token signed with it now fails, including forged ones; users get a 401 and the client silently uses its refresh token to get a new access token. 3. If the attacker might also have reached the database, revoke all refresh tokens too, which logs everyone out. 4. Search the gateway and audit logs for tokens with the leaked `kid` that IAM never issued. |
| **Third-party API keys** (payment processor, SMS/email provider, etc.) | **Every 90 days, or sooner if the provider requires it.** These keys sit partly outside our control: the provider's dashboard, their support staff and our ops team all see them. A leaked key can spend money or send messages in the bank's name, so the window must stay short. Most providers also do not expire keys on their own, so without a policy a key would live forever. | **Two active keys at the provider.** Most providers let you have two keys at once. Create a new key in the provider's console, write it to Vault, roll the services that use it, and watch the provider's dashboard until all traffic uses the new key. Then revoke the old key. If a provider allows only one key, rotate in a quiet window and rely on retries with idempotency keys to cover the brief gap. | 1. **Revoke the key at the provider first**, even though that integration stops working for a moment. The circuit breaker opens and requests queue or fail cleanly instead of hanging. 2. Create a new key, store it in Vault, restart the consumers. 3. Check the provider's logs for calls we did not make (payments, messages sent) and raise disputes with the provider. 4. Tell compliance if customer data or money was involved. |
| **Vault root token** | **Not kept at all; a new one is made for each use and revoked straight after.** The root token can read and change every secret, so a long-lived one is the single most dangerous secret in the system. In local dev, `VAULT_DEV_ROOT_TOKEN_ID` is a fixed value only for convenience; dev Vault holds no real data and is wiped on restart. | **Nothing depends on it, so there is nothing to keep running.** Services log in with their own limited identities (AppRole / Kubernetes auth with per-service policies), never with the root token. Create the root token only for setup or emergencies with `vault operator generate-root`, which needs a quorum of unseal key holders, and `vault token revoke` it as soon as the task is done. Revoking it affects no service. | 1. `vault token revoke <token>` immediately. 2. Read the Vault audit log to see exactly what was read or changed with it. 3. **Assume every secret it could reach is leaked** and rotate them all, following the rows above. 4. Review policies and auth methods for anything the attacker might have added (new tokens, new policies, new auth roles) and remove it. |

## How the JWT rollover keeps old tokens valid

This is the part that is easiest to get wrong, so step by step:

```
Time  ───────────────────────────────────────────────────────────────▶

JWKS     [ key1 ]     [ key1, key2 ]                    [ key2 ]
Signing   key1          key1        │ key2 ...........................
                                    │
                         publish    switch      wait ≥ 15 min    remove
                         key2       signing     (+ clock skew)   key1
```

- A token is checked with the public key whose `kid` matches the token header, not with
  "the current key". That is why tokens signed with key 1 keep working after IAM starts
  signing with key 2: key 1 is still listed in JWKS.
- Key 2 is published **before** it is used. If IAM signed with key 2 first, a gateway with a
  cached JWKS would not know `kid=2` yet and would reject valid tokens.
- Key 1 is removed only after the longest-lived token it could have signed has expired
  (access tokens live 15 minutes). After that, removing it cannot break a valid token.
- In a leak we skip the overlap on purpose: breaking every `kid=1` token is the goal, and
  refresh tokens get users back in without a new login.

## Current state in this project

- Local dev: rotation is manual. Passwords are generated with `openssl rand -hex 24`, stored in
  the untracked `infrastructure/docker/.env`, and loaded into dev Vault by
  `infrastructure/scripts/seed-vault.sh`.
- Deferred to the advanced pass: Vault dynamic DB credentials, AppRole auth, automated JWT
  `kid` rollover, and a full leaked-credential runbook.

Related: [`security-overview.md`](security-overview.md) (token lifetimes, Vault setup).
