# JWT Design

The token model every service trusts. IAM issues the tokens; the API Gateway checks them on
every request with IAM's public key; services behind the gateway read the claims they need.

Sections: [Access token](#access-token) · [Lifetimes](#lifetimes) · [Refresh flow](#refresh-flow) ·
[Logout and revocation](#logout-and-revocation) · [2FA and acr](#2fa-and-acr) · [Why RS256, not HS256](#why-rs256-not-hs256)

---

## Access token

A short-lived JWT, sent as `Authorization: Bearer <token>` on every call. It follows the JWT
profile for OAuth 2.0 access tokens (RFC 9068). Anyone holding it can **read** the payload
(base64url is encoding, not encryption), so it carries no secrets and no PII.

### Header

| Field | Value | Why |
|---|---|---|
| `alg` | `RS256` | Signed by IAM's private key, checked with the public key. The verifier pins this value; it never trusts the token's own `alg` (see [Verifier rules](#verifier-rules)). |
| `typ` | `at+jwt` | RFC 9068 type for access tokens. Stops a different kind of JWT signed by the same key (an ID token, a 2FA challenge token) from being accepted as an access token. |
| `kid` | `iam-2026-12` | Which key signed it. The gateway picks the public key with this `kid` from IAM's JWKS (`/.well-known/jwks.json`), which is what makes key rollover possible without logging anyone out (`docs/security/secret-rotation.md`). Format: `iam-<year>-<month the key was created>`. |

### Claims

| Claim | Example | Meaning | Who reads it |
|---|---|---|---|
| `iss` | `"https://iam.banking.local"` | Issuer: who minted the token. One fixed string. | Gateway (must equal the configured issuer) |
| `sub` | `"3f6c2a8e-9b1d-4e7a-a5c3-2d8f0b6e4a91"` | The user: `users.id` (UUID) from IAM's V001 migration. Not the `usr_…` form, not the email. | Gateway (passes it on); every service, for ownership checks (a live `account_holders` row for `sub`, see `docs/security/authorization-design.md`) and to scope idempotency keys `(user_id, key)` |
| `aud` | `"banking-api"` | Audience: who the token is for. A token minted for another audience (an admin console, a partner API) is rejected here. | Gateway (must contain `banking-api`) |
| `client_id` | `"banking-mobile"` | Which client app got the token (`banking-mobile`, `banking-web`). Required by RFC 9068. | Audit Service, rate limiting and fraud rules per client; not used for access decisions |
| `iat` | `1796981400` | Issued at, seconds since epoch (2026-12-11 09:30:00 UTC). | Gateway (rejects tokens from the future, beyond clock skew); audit |
| `exp` | `1796982300` | Expires at, seconds since epoch. `iat` + 900 (15 min; see [Lifetimes](#lifetimes)). | Gateway (must be in the future, allowing ≤ 60 s skew) |
| `jti` | `"b7e4d2a1-6c3f-4a8e-9d5b-1f2e3c4a5b6d"` | Unique ID of this one token (UUID v4). | Audit Service (which token did this) |
| `sid` | `"5a9d3e7c-1b4f-4c2a-8e6d-0f9b7a3c5e21"` | The login session this token belongs to: every access token minted from one login, and every refresh of it, shares one `sid`. | IAM (logout and reuse detection revoke by `sid`); gateway [deny-list](#logout-and-revocation); audit |
| `acr` | `"aal2"` | How strongly the user authenticated: `aal1` = password only, `aal2` = password + second factor (NIST SP 800-63B levels). | Transaction and Payment services: money-moving endpoints require `aal2` (see [2FA and acr](#2fa-and-acr)) |
| `scope` | `"accounts:read transfers:write …"` | What the token allows: **one space-separated string**, `<resource>:<action>` (`read`/`write` for customers; staff actions are in `docs/security/authorization-design.md`). | Gateway and services, as Spring authorities `SCOPE_accounts:read` etc. |
| `break_glass` | `{"grant_id": "…", "customer_id": "…", "ticket": "INC-2041"}` | **Only in break-glass tokens**; every other token leaves it out. The one customer an admin may read in an emergency (`docs/security/authorization-design.md`, "Break-glass access"). | Services that accept a `…:read-granted` scope; audit |

No `nbf`: a token is valid from the moment it is issued, so `nbf` would always equal `iat`
and only cost bytes. The verifier still checks `nbf` if a token ever carries one.

#### Scopes

Names follow the Day 11 resources (`docs/api/core-endpoints.md`). A normal customer gets all
of them. Staff tokens carry a different set, from the role → permission tables in
`docs/security/authorization-design.md`; partner or read-only tokens later get a smaller one.

| Scope | Endpoints |
|---|---|
| `profile:read` | `GET /v1/users/me` |
| `accounts:read` | `GET /v1/accounts`, `GET /v1/accounts/{id}`, `GET /v1/accounts/{id}/balances` |
| `accounts:write` | `POST /v1/accounts` |
| `transactions:read` | `GET /v1/accounts/{id}/transactions` |
| `transfers:read` | `GET /v1/transfers/{id}` |
| `transfers:write` | `POST /v1/transfers` |
| `payments:read` | `GET /v1/payments/{id}` |
| `payments:write` | `POST /v1/payments` |

Why `scope` and not a custom `permissions` array: Spring Security's resource server turns
`scope` into `SCOPE_…` authorities out of the box, so `hasAuthority("SCOPE_transfers:write")`
works with no custom converter. It is also the name every OAuth tool and RFC expects.

A scope says what *kind* of call is allowed. It never says *which* account: ownership is
checked by the service against `sub` on every request.

### Claims we leave out, and why

Every claim is sent on every request, and once issued it can't change until the token expires.
The test for each one: does a service need it to decide **this** request, every time?

| Left out | Reason |
|---|---|
| `roles` | Spring authorises on scopes, not roles. IAM turns the user's role into a scope set **when it issues the token**; services check scopes. A second list would be two sources of truth for the same decision. Staff tokens get different scopes (and possibly a different `aud`), not a `roles` claim; the roles are in `docs/security/authorization-design.md`. |
| `kyc_level` | Only two operations need it (`POST /v1/accounts` and, later, international payments; `403 /problems/kyc-level-too-low`), and both are rare. KYC can also go **up** in the middle of a session (verification finishes), and a token claim would stay stale for up to 15 min. The Account and Payment Services ask IAM over gRPC at that moment, so the answer is always current. |
| `email`, `first_name`, `last_name`, `phone_number`, `date_of_birth` | PII. The payload ends up in gateway logs, browser storage and crash reports, readable by anyone. The client reads the profile with `GET /v1/users/me`. |
| Account numbers / account IDs | PII-adjacent, and they change (new account opened) while the token lives. Ownership is checked against the database, not the token. |
| `status`, `email_verified` | Checked at login and refresh: a suspended or unverified user never gets a token. Suspending a user mid-session is handled by [revocation](#logout-and-revocation), not by a claim. |
| A 2FA boolean (`2fa_verified`) | Replaced by `acr`, a standard claim with levels instead of a yes/no (see [2FA and acr](#2fa-and-acr)). |
| `auth_time` | Not needed for the basic step-up rule (`acr` alone). To add if step-up ever needs "2FA in the last N minutes" (see [2FA and acr](#2fa-and-acr)). |
| `nbf` | Always equal to `iat` here (see above). |

### Full example

A made-up token for a made-up user, never a real one. Signature left out: decoding the header
and payload in any jwt.io-style tool gives exactly the tables above.

```
eyJhbGciOiJSUzI1NiIsInR5cCI6ImF0K2p3dCIsImtpZCI6ImlhbS0yMDI2LTEyIn0.eyJpc3MiOiJodHRwczovL2lhbS5iYW5raW5nLmxvY2FsIiwic3ViIjoiM2Y2YzJhOGUtOWIxZC00ZTdhLWE1YzMtMmQ4ZjBiNmU0YTkxIiwiYXVkIjoiYmFua2luZy1hcGkiLCJjbGllbnRfaWQiOiJiYW5raW5nLW1vYmlsZSIsImlhdCI6MTc5Njk4MTQwMCwiZXhwIjoxNzk2OTgyMzAwLCJqdGkiOiJiN2U0ZDJhMS02YzNmLTRhOGUtOWQ1Yi0xZjJlM2M0YTViNmQiLCJzaWQiOiI1YTlkM2U3Yy0xYjRmLTRjMmEtOGU2ZC0wZjliN2EzYzVlMjEiLCJhY3IiOiJhYWwyIiwic2NvcGUiOiJwcm9maWxlOnJlYWQgYWNjb3VudHM6cmVhZCBhY2NvdW50czp3cml0ZSB0cmFuc2FjdGlvbnM6cmVhZCB0cmFuc2ZlcnM6cmVhZCB0cmFuc2ZlcnM6d3JpdGUgcGF5bWVudHM6cmVhZCBwYXltZW50czp3cml0ZSJ9.SIGNATURE-NOT-INCLUDED
```

Decoded header:

```json
{
  "alg": "RS256",
  "typ": "at+jwt",
  "kid": "iam-2026-12"
}
```

Decoded payload:

```json
{
  "iss": "https://iam.banking.local",
  "sub": "3f6c2a8e-9b1d-4e7a-a5c3-2d8f0b6e4a91",
  "aud": "banking-api",
  "client_id": "banking-mobile",
  "iat": 1796981400,
  "exp": 1796982300,
  "jti": "b7e4d2a1-6c3f-4a8e-9d5b-1f2e3c4a5b6d",
  "sid": "5a9d3e7c-1b4f-4c2a-8e6d-0f9b7a3c5e21",
  "acr": "aal2",
  "scope": "profile:read accounts:read accounts:write transactions:read transfers:read transfers:write payments:read payments:write"
}
```

Header + payload are about 600 bytes encoded; with the RS256 signature (2048-bit key, 342
characters) the whole token is about 940 bytes. `scope` is the largest claim, about 30% of the
payload: the first thing to shorten if the size ever matters.

### Verifier rules

The gateway checks every token **locally** with the public key, with no call to IAM. A token
that fails any rule gets `401 /problems/authentication-required` with `WWW-Authenticate: Bearer`.
The rules, in order:

1. **`alg` is pinned to `RS256`** in the verifier's configuration. The token's own `alg` is never
   used to choose the algorithm, so `alg: none` and the HS256-with-the-public-key trick both fail
   (algorithm confusion, RFC 8725 §2.1).
2. **`typ` is `at+jwt`.** Nimbus (under Spring Security) accepts only `JWT` or no `typ` by
   default, so the decoder must be configured to require `at+jwt`.
3. **Signature checked with the key whose `kid` matches**, taken from IAM's JWKS. Unknown `kid` →
   refresh the JWKS once (a new key may just have been published), then reject. No `kid` → reject.
4. **`iss`** equals `https://iam.banking.local` exactly.
5. **`aud`** contains `banking-api`.
6. **`exp`** is in the future and **`iat`** not in the future; **`nbf`**, if present, is in
   the past. Clock skew allowed: **at most 60 s**, so a token lives at most 16 minutes.
7. **`sub`, `jti`, `sid`, `scope`** are present; a token without them is malformed.

Only after these pass does the gateway look at `scope` (route allowed?) and pass the request on.
Services behind the gateway check `scope`, `acr` and ownership against `sub` for their own
endpoints; they never trust a user ID sent in a header or body instead of the token.

---

## Lifetimes

| Setting | Value | Why |
|---|---|---|
| Access token TTL | **15 min** (`expires_in: 900`) | A stolen access token can't be revoked (it is checked locally, with no call to IAM), so its TTL is the longest a thief can use it: at most 15 min of reading balances or, with `acr: aal2`, starting transfers. The customer never sees this number: the app refreshes silently in the background. Shorter (5 min) quadruples refresh traffic to IAM for little gain once logout revokes the session (see [Logout and revocation](#logout-and-revocation)). |
| Refresh token idle timeout | **7 days** | A phone left in a drawer, or a refresh token copied from an old backup, stops working after a week of no use. Someone who opens the banking app at least once a week (most active customers) never has to type a password. Every refresh resets this clock, because rotation (see [Refresh flow](#refresh-flow)) issues a new refresh token each time. |
| Refresh token absolute lifetime | **30 days** from login | Even a session used every day ends after 30 days, and the customer types their password (and does 2FA) again. This caps how long a stolen-but-undetected refresh token chain can live, and re-checks the user regularly: a changed password, a locked account or a new 2FA requirement takes effect within a month at most. Rotation never extends it: the deadline is stored once on the session row, which a refresh never changes. |
| Clock skew allowed | **60 s** | Gateway and IAM run on different hosts with NTP-synced clocks, usually a few ms apart; 60 s covers a badly drifted node without breaking valid tokens. It adds to the theft window, so it stays small: a stolen access token lives at most 15 min + 60 s = 16 min. |

**Why 15 min is what makes logout work.** Logout revokes the session in IAM's DB, but
it can't touch access tokens already issued. The short access TTL is what makes that good
enough: after logout, or after IAM revokes a session because a phone was reported stolen, the
access token in hand dies by itself within ≤ 16 min, and no new one can be minted. The Redis
[deny-list](#logout-and-revocation) closes that last gap only for the cases that can't wait.

**Key rotation uses the same number.** Step 3 of the JWT key rollover in
`docs/security/secret-rotation.md` waits "at least one access-token lifetime (15 min) plus clock
skew" before removing the old key: that is 15 min + 60 s, the numbers above. If the access TTL
ever changes, that wait changes with it.

### Settling 7 days vs 30 days

The roadmap says refresh tokens live 30 days; `security-overview.md` and the IAM overview say
7 days. They are describing two different limits with one number each. Both are kept: **7 days
idle, 30 days absolute.** A single 7-day limit with rotation would let an active session live
forever (each refresh starts a new 7 days); a single 30-day limit would leave an unused token
on a lost phone working for a month.

This needs two timestamps in IAM, not the one `expires_at` in the IAM overview's
`refresh_tokens` table: an idle expiry per token (`refresh_tokens.expires_at`, created + 7 d) and
an absolute expiry per session (`auth_sessions.expires_at`, login + 30 d). A refresh is accepted
only if both are in the future (see the [storage sketch](#storage-sketch-iam-auth_sessions-and-refresh_tokens)).

---

## Refresh flow

The access token lives 15 min; the refresh token gets the client a new one without a password.
Every refresh **rotates** the refresh token (the old one works once), and a used token that
comes back is treated as stolen: the whole login session is killed. This follows the OAuth 2.0
Security BCP (RFC 9700 §4.14).

### Refresh token format

- **Opaque, not a JWT.** 32 bytes (256 bits) from `SecureRandom`, base64url without padding:
  43 characters, e.g. `q3Vb0kX9mR2tY7wL1cN5pE8sA4dF6gH0jK2zU9iO3eM`. It means nothing on its
  own; only IAM's database gives it meaning, so IAM can revoke it with one `UPDATE`. A JWT
  refresh token would be valid by signature alone, exactly what we don't want for a 30-day
  credential.
- **Stored hashed.** IAM stores `SHA-256(token)`, never the token. A DB dump then holds no live
  sessions. SHA-256 (not BCrypt) is enough: the token is 256 random bits, not a guessable
  password, so there is nothing to brute-force, and the hash must be fast and deterministic so
  it can be looked up by index.
- **Transport for v1: the JSON body** (same as Day 11's login). v1's first client is the
  mobile app, which keeps it in the OS keystore (Keychain / Android Keystore); an HTTP-only
  cookie only helps a browser and brings CSRF protection with it, so it waits for the web app
  (with PKCE, deferred to the advanced pass).

### Storage sketch (IAM, `auth_sessions` and `refresh_tokens`)

Not the migration (that comes on the IAM days): the tables and why. One row per **login**
(the session, the "family"), and one row per **refresh token** issued in it.

`auth_sessions`: everything that belongs to the login, stored once.

| Column | Type | Meaning |
|---|---|---|
| `id` | `UUID` PK | The session. Equals the access token's `sid` |
| `user_id` | `UUID NOT NULL` → `users(id)` | Whose session |
| `acr` | `VARCHAR(10) NOT NULL` | `aal1` / `aal2` from the login; never changes (see [2FA and acr](#2fa-and-acr)) |
| `created_at` | `TIMESTAMPTZ NOT NULL` | Login time |
| `expires_at` | `TIMESTAMPTZ NOT NULL` | Absolute expiry: `created_at + 30 d` (see [Lifetimes](#lifetimes)); `+ 60 min` for a break-glass session |
| `revoked_at` | `TIMESTAMPTZ` | Set by logout, logout-all, password change, fraud lock, reuse detection. Not null = every token of the session is dead |
| `revoke_reason` | `VARCHAR(30)` | `logout`, `logout_all`, `password_change`, `fraud_lock`, `refresh_token_reuse`, `break_glass_revoked`, `user_closed` |

`refresh_tokens`: one row per token ever issued.

| Column | Type | Meaning |
|---|---|---|
| `id` | `UUID` PK | The token |
| `session_id` | `UUID NOT NULL` → `auth_sessions(id)` | Its session |
| `token_hash` | `CHAR(64) NOT NULL` **`UNIQUE`** | Hex SHA-256 of the token. The `UNIQUE` index is also the lookup index for refresh |
| `created_at` | `TIMESTAMPTZ NOT NULL` | When issued |
| `expires_at` | `TIMESTAMPTZ NOT NULL` | Idle expiry: `created_at + 7 d` |
| `used_at` | `TIMESTAMPTZ` | Set when this token is exchanged. Not null = may never be accepted again |
| `replaced_by` | `UUID` → `refresh_tokens(id)` | The token this one was exchanged for (helps the audit trail) |

Indexes:
- `refresh_tokens UNIQUE (token_hash)`: every refresh finds its row by hash, and a collision
  (practically impossible with 256 bits) fails loudly instead of matching two rows.
- `refresh_tokens (session_id)`: the audit trail of one session.
- `auth_sessions (user_id) WHERE revoked_at IS NULL`: "log out everywhere" and
  revoke-on-password-change find the user's live sessions.

**Why revocation lives on the session row, not on the token rows.** Revoking with
`UPDATE refresh_tokens SET revoked_at = now() WHERE session_id = :sid` looks complete, but it
isn't. In PostgreSQL's READ COMMITTED, that `UPDATE` only sees rows that existed when it
started. A refresh of the same session that is running at that moment inserts its new token
**after** that, so the new token is never revoked: a live token in a "revoked" session.
(Reproduced on PostgreSQL 15 in the Day 12 review.) With one session row that every refresh
locks (`SELECT … FOR UPDATE`) and every revoke updates, the two can't overlap: either the revoke
waits for the refresh and the new token dies with the session, or the refresh waits for the
revoke and sees `revoked_at`. It is Day 7's `SELECT … FOR UPDATE` on the account row, applied
to a login session.

Rows are never deleted on use; they are the evidence trail for "which device refreshed when".
A cleanup job removes sessions (and their tokens) whose `expires_at` is long past (retention
set with Audit).

### `POST /v1/auth/refresh`

**Tier**: public (no `Authorization`: the access token may already be expired). **No
`X-Idempotency-Key`**: like login there is no JWT to scope the key to, and a retry must not
return a refresh token that was already handed out.

Request:

```json
{
  "refresh_token": "q3Vb0kX9mR2tY7wL1cN5pE8sA4dF6gH0jK2zU9iO3eM"
}
```

`200 OK`, the same shape as login:

```json
{
  "access_token": "eyJhbGciOiJSUzI1NiIsInR5cCI6ImF0K2p3dCIsImtpZCI6ImlhbS0yMDI2LTEyIn0…",
  "refresh_token": "Hn4Lw8cQ1xZ6vB3mT9kR5yP2sJ7dG0fA4uE8iW1oN6c",
  "token_type": "Bearer",
  "expires_in": 900
}
```

Errors: `400` `/problems/validation-error` (field missing or not 43 base64url characters).
Every other failure (unknown, expired, used, revoked, user suspended) is the same `401`
`/problems/authentication-required` with `WWW-Authenticate: Bearer`: the client can't tell
which, so an attacker learns nothing from probing. IAM logs the real reason.

Steps, in IAM:

1. `hash = SHA-256(refresh_token)`.
2. **Begin transaction.** `SELECT … FROM refresh_tokens WHERE token_hash = :hash`.
   No row → `401`.
3. **Lock the session:** `SELECT … FROM auth_sessions WHERE id = :session_id FOR UPDATE`. From
   here on, every refresh and every revoke of this session runs one at a time.
4. Session `revoked_at IS NOT NULL` or `expires_at <= now()` (30-day absolute) → `401`.
5. Token `used_at IS NOT NULL` → **reuse detected**: go to [Reuse detection](#reuse-detection).
6. Token `expires_at <= now()` (7-day idle) → `401`.
7. Load the user: `status = 'active'`, else revoke the session and `401` (a
   suspended user's session ends at the next refresh, ≤ 15 min; see
   [Revoke, then fail](#revoke-then-fail)). `locked_until` is **not** checked: the lock after failed
   logins blocks new logins only. Otherwise anyone who knows a customer's email could sign them out
   with five wrong passwords (`docs/security/rate-limiting.md`).
8. **Claim the token:**
   `UPDATE refresh_tokens SET used_at = now() WHERE id = :id AND used_at IS NULL`.
   Row count must be **1**. With the session lock held it always is; the check stays as a
   safety net, so a bug in the locking can never mint two pairs from one token.
9. Insert the new row: new random token, same `session_id`, `expires_at = now() + 7 d`; set the
   old row's `replaced_by`.
10. **Commit**, then sign the new access token (same `sid`, a fresh `jti`, the session's `acr`)
    and return both. A break-glass session takes its scopes from the grant, not from the role, and
    `exp` is never later than the session's `expires_at`.

Steps 8 and 9 are one transaction: either the old token is used **and** a new one exists, or
neither. Two parallel refreshes with the same token queue on the session lock: the first wins,
the second then finds `used_at` set and is treated as reuse (see "False alarms" below).

#### Revoke, then fail

Steps 5 (reuse) and 7 (user no longer active) both revoke the session and then answer `401`. The
revoke, and the `session.revoked` outbox event written with it, must **commit even though the
request fails**, or the session is never marked revoked, the audit trail has no
`revoke_reason` and the gateway never deny-lists the `sid`.

In Spring, throwing the `401` exception from the `@Transactional` method rolls the revoke back.
Don't fix that with `REQUIRES_NEW`: the outer transaction holds the session lock from step 3,
so a new inner transaction updating the same row would wait for it forever (a self-deadlock).
Instead, return a result (e.g. a sealed `RefreshOutcome` with `ReuseDetected` and
`UserInactive` cases) so the transaction commits, and map it to `401` in the controller; or
mark the exception `@Transactional(noRollbackFor = SessionRevokedException.class)`.

### Reuse detection

A used token can come back for only two reasons: someone copied it, or a bug. IAM can't
tell whether the copy is in the attacker's hands or the user's, so it trusts neither:

1. `UPDATE auth_sessions SET revoked_at = now(), revoke_reason = 'refresh_token_reuse' WHERE id = :sid`
   (one row, already locked in step 3). Every token of the family, including the newest one,
   whoever holds it, is dead from this commit on, because every refresh checks the session.
2. In the same transaction, write the `session.revoked` event to the outbox for the gateway's
   deny-list, Audit and Notification (see [Logout and revocation](#logout-and-revocation)).
3. Commit, then return `401` `/problems/authentication-required`.

The revoke must commit even though the request fails: see
[Revoke, then fail](#revoke-then-fail).

**What the real user experiences:** the app's next refresh fails with `401`, it drops its
tokens and shows the login screen ("For your security, please log in again"), and the user
gets a push or email: "We signed you out on all sessions of this device because of unusual
activity. If this wasn't you, change your password." Any access token already issued (to the
user or the attacker) would work until its `exp`, ≤ 16 min; the [deny-list](#logout-and-revocation)
on `sid` cuts that to seconds.

**False alarms.** An app that sends two refreshes at once (two screens waking up together), or
retries after the response was lost on a bad network, presents a used token and gets logged
out. v1 accepts that: the client must run **one refresh at a time** (single-flight: other
requests wait for the refresh in progress). A short grace window for the lost-response case is
deferred to the advanced pass.

### Sequence: login, refresh, stolen token replayed

```mermaid
sequenceDiagram
    autonumber
    actor U as User's app
    actor A as Attacker
    participant IAM
    participant DB as IAM DB (auth_sessions, refresh_tokens)

    U->>IAM: POST /v1/auth/login (email, password)
    IAM->>DB: INSERT session S + RT1
    IAM-->>U: 200 AT1 + RT1

    Note over U,A: RT1 is copied (malware, backup, logs)

    U->>IAM: POST /v1/auth/refresh (RT1)
    IAM->>DB: lock session S (FOR UPDATE), claim RT1 → 1 row
    IAM->>DB: INSERT RT2 (session S)
    IAM-->>U: 200 AT2 + RT2

    A->>IAM: POST /v1/auth/refresh (RT1)
    IAM->>DB: lock session S, RT1 has used_at: reuse
    IAM->>DB: UPDATE auth_sessions S SET revoked_at
    IAM-->>A: 401 authentication-required

    U->>IAM: POST /v1/auth/refresh (RT2)
    IAM->>DB: lock session S → revoked
    IAM-->>U: 401 → login screen, "please log in again"
```

### Walking it with a stolen token

- **Attacker replays after the user has refreshed (the diagram):** the attacker loses access
  at the replay (steps 8–11): they get no new tokens, and the session is revoked. Yes, the real
  user's next refresh also fails (steps 12–14), because RT2 belongs to the revoked session; they
  log in again. An access token the attacker might already hold dies at its `exp` (≤ 16 min).
- **Attacker refreshes first:** the attacker gets AT2 + RT2 and the user still holds RT1. At the
  user's next refresh (≤ 15 min later, when AT1 expires), RT1 is a used token: reuse
  detected, the session is revoked, and the attacker's RT2 dies with it. The attacker loses
  access at that moment (their AT2 lasts until its `exp`); the user's refresh fails too and
  they log in again.

Either way a stolen refresh token gives at most one refresh, and the theft is detected at the
next refresh by whoever comes second. If the user never opens the app again, the stolen chain
still dies at the 7-day idle or 30-day absolute limit.

---

## Logout and revocation

Two things can be revoked, and they behave differently:

- **Sessions and their refresh tokens** live in IAM's DB. Revoking a session is one
  `UPDATE auth_sessions SET revoked_at = now()` on its row (taking the same lock as a refresh),
  effective at once: no new access token can be minted from it.
- **Access tokens already issued** are checked by the gateway with the public key alone. IAM
  can't reach into them; left alone they keep working until `exp` (≤ 15 min + 60 s skew = 16 min).

### v1 strategy for issued access tokens: deny-list by `sid`

| Option | Trade-off |
|---|---|
| (a) Short TTL only | Zero cost per request and nothing new to run, but every revocation, including "the fraud team just locked this account", leaves the old access token working for up to 16 min: up to 16 min of transfers on a hijacked account. |
| **(b) Redis deny-list keyed by `sid`** ✅ | One Redis `GET` per request (sub-millisecond; the gateway already calls the same Redis for rate limiting on every request), plus a consumer to keep it filled. In return a revoked session stops within about a second. |

**v1 picks (b).** The fraud-lock case has to stop *now*, and (a) can't. Keyed by `sid`, not
`jti`: one entry per session covers every access token minted in it (each refresh mints a new
`jti` but keeps the `sid`), and "log out everywhere" is one entry per session.

How it works:

1. IAM revokes the session row(s) in its DB and, in the same transaction, writes a
   `session.revoked` event `{user_id, sids[], reason}` to its outbox, which publishes it to
   `banking.user.events`. (Gateway Redis is the gateway's own store: IAM never writes to it
   directly.)
2. The gateway consumes the event and, for each `sid`, writes
   `SET revoked:sid:<sid> 1 EX 960`. TTL = the longest an access token of that session can
   still live: 900 s TTL + 60 s skew. After that, every token of the session has expired on its
   own, and the entry would only waste memory.
3. On every request, after the [verifier rules](#verifier-rules) pass, the gateway checks
   `EXISTS revoked:sid:<sid>`. Present → `401` `/problems/authentication-required`.

Propagation is the outbox poll + Kafka + one Redis write: about a second, written below as
"≤ 5 s" to leave room for a slow consumer.

**If Redis is down:** the gateway can't tell whether a session is revoked.
- **Reads fail open**, and so do `POST /v1/accounts`, which moves no money, and actions that stop harm
  (freeze, suspend, sign out): the request is let through, and an alert fires.
  The worst case is the old bound from option (a), 16 min of read access, while turning a Redis outage into "nobody can see their balance" would
  make the cache a single point of failure for the whole bank. (Spring Cloud Gateway's Redis
  rate limiter fails open in the same situation.)
- **Money-moving calls (`POST /v1/transfers`, `POST /v1/payments`) and every other change fail closed:** `503`
  `/problems/service-unavailable` with `Retry-After`. A revoked token must never move money;
  customers can retry in a minute. The full table, and why a *full* Redis counts as down too:
  `docs/security/rate-limiting.md`, "When Redis is down".

### The three cases

| | What IAM revokes | Access tokens already issued | Old token can still call `GET /v1/accounts` for |
|---|---|---|---|
| **`POST /v1/auth/logout`** (this device) | This session (its `auth_sessions` row) | `sid` deny-listed | **≤ 5 s** (Redis down: ≤ 16 min) |
| **`POST /v1/auth/logout-all`**, or password change / reset | Every live session of the user (`UPDATE auth_sessions … WHERE user_id = :sub AND revoked_at IS NULL`) | Every one of those `sid`s deny-listed | **≤ 5 s** on every device (Redis down: ≤ 16 min) |
| **Fraud lock** (fraud team suspends the user) | `users.status = 'suspended'` **and** all sessions revoked, as above | Every `sid` deny-listed; `reason = fraud_lock` | **≤ 5 s** (Redis down: ≤ 16 min of reads, but **0** money movement, which fails closed) |

Case details:

- **Logout.** `POST /v1/auth/logout` with the refresh token in the body,
  `{ "refresh_token": "…" }`, like OAuth token revocation (RFC 7009). IAM hashes it, finds its
  session and revokes it. No `Authorization` needed: when a user taps "Log out" after the app
  was idle, the access token has usually expired, and a logout that depended on it would fail
  while the session stayed alive for days. Holding the refresh token is the proof: whoever has
  it could use it anyway, so letting them end the session gives them nothing. Always `204`,
  also for an unknown, expired or already revoked token, so logout can't be used to test
  whether a token is valid. The client deletes both tokens locally whatever the answer.
- **Logout everywhere / password change.** `POST /v1/auth/logout-all` with
  `Authorization: Bearer <access_token>` (`sub` comes from it; if it has expired, the app
  refreshes first), `204`. A password change or reset also revokes every session, the current
  one included: the app logs in again with the new password. A thief holding a session from the
  old password is out.
- **No `X-Idempotency-Key`** on either: both are naturally idempotent (revoking a revoked
  session changes nothing). The full list of auth endpoints without a key is in
  `docs/patterns/idempotency.md`.
- **Fraud lock.** Not a customer endpoint: an internal IAM call from the fraud/ops tools
  (gRPC, staff only, audited). The suspended status also blocks login (`403`
  `/problems/user-locked`) and refresh ([step 7](#post-v1authrefresh)), so the user can't get a
  new token while the case is open. Notification tells the customer to call the bank.

Reuse detection in the [refresh flow](#reuse-detection) is a fourth trigger: it revokes one
`sid` exactly like logout, with `reason = refresh_token_reuse`.

---

## 2FA and acr

`acr` (authentication context class) says **how** the user proved who they are. Services
decide on it; a yes/no `2fa_verified` flag set once at login and never re-checked is what
this replaces.

### Levels

| `acr` | Means | How it's earned |
|---|---|---|
| `aal1` | Password only | `POST /v1/auth/login` for a user without 2FA |
| `aal2` | Password + a second factor | `POST /v1/auth/login` then `POST /v1/auth/mfa-verifications` with a valid TOTP code |

Names are NIST SP 800-63B's authenticator assurance levels, so an auditor reads them without a
glossary. v1's second factor is TOTP (RFC 6238, 6 digits, 30 s step, ±1 step allowed, a code
can't be used twice). SMS is not offered: SIM swap makes it weak for a bank. The enrolment
screens (QR code, recovery codes) are designed with the IAM service, under the rules below.

### Enrolling a second factor

`aal2` is only as strong as the step that binds the factor to the user. Someone with only the
stolen password gets an `aal1` session. If that session could register a TOTP app, the attacker
would enrol their own phone, log in again at `aal2` and move money, and every check in this
design would pass. So, whatever the screens look like:

1. **The first factor needs proof beyond the password.** An `aal1` session alone can't bind it:
   binding also needs a one-time code sent to the email address or phone number verified at
   onboarding, or happens inside the onboarding/KYC flow itself.
2. **Adding, replacing or removing a factor** when the user already has one needs `aal2`.
   Losing the only factor goes through recovery codes or a support process with identity
   checks, never through `aal1`.
3. **The contact details used in rule 1** (email, phone) can only be changed at `aal2`,
   otherwise rule 1 can be bypassed by changing them first.
4. **Cool-down and notice:** a newly bound factor can't authorise payments to beneficiaries
   added in the next 24 h, and every enrolment is announced on the existing channels ("A new
   authenticator was added. Not you? Call us.").

### Which endpoint needs which level

| Endpoints (`docs/api/core-endpoints.md`) | Required `acr` | Why |
|---|---|---|
| Reads: 4, 5, 6, 7, 9 and `GET /v1/users/me` | `aal1` | Seeing your own data. A stolen password alone can't move money, as long as enrolment follows the [rules above](#enrolling-a-second-factor) |
| 3 `POST /v1/accounts` | `aal1` | Opens an empty account in the user's own name: no money moves, and the KYC check guards it |
| 8 `POST /v1/transfers` | **`aal2`** | Moves money |
| 10 `POST /v1/payments` | **`aal2`** | Moves money out of the bank, hard to recall |

Rule of thumb: anything that moves money, or later changes where money can go (adding a
beneficiary, changing the phone number or password), needs `aal2`.

The owning service checks it (Transaction for 8, Payment for 10), after the gateway's
[verifier rules](#verifier-rules) and **before** the idempotency claim. So a `403` here is
never stored against the `X-Idempotency-Key`, and the same request can be retried with the same
key once the user has an `aal2` token.

A weak token gets:

```
HTTP/1.1 403 Forbidden
Content-Type: application/problem+json

{
  "type": "/problems/insufficient-authentication-level",
  "title": "Stronger authentication required",
  "status": 403,
  "detail": "This operation needs two-factor authentication.",
  "instance": "/v1/transfers",
  "required_acr": "aal2",
  "trace_id": "4bf92f3577b34da6a3ce929d0e0e4736"
}
```

`403`, not `401`: the token is valid, it just isn't strong enough, which is our `403` meaning
("authenticated, but not allowed"). RFC 9470 (OAuth step-up) uses `401` with
`WWW-Authenticate: Bearer error="insufficient_user_authentication"`, but our clients answer
every `401` by refreshing the token, and a refresh keeps `aal1`: the app would loop. On this
`403` the app sends the user to log in with 2FA (or to enrolment, if they have no second
factor yet).

### Login when the user has 2FA on

Two steps, and no access token until both are done.

**Step 1, `POST /v1/auth/login`** (unchanged request). Password correct and 2FA on →
`200 OK`, with a different body:

```json
{
  "mfa_required": true,
  "mfa_token": "Vt7pQ2xK9mB4wR6zL1cY8nE3sJ5dH0gA2fU7iO4kT8M",
  "mfa_methods": ["totp"],
  "expires_in": 300
}
```

`200` with a different body, not `401` with a new problem type: the password check
**succeeded**, so an error would be wrong for logs and alerts (a failed-login spike) and for
client code that treats `401` as "credentials bad, show an error". The client branches on
`mfa_required`. Like the `403`s on login, this body comes only after the password matched, so
it tells nobody without the password whether 2FA is on.

**Step 2, `POST /v1/auth/mfa-verifications`**: `{ "mfa_token": "…", "code": "492039" }` → the
normal login body (`access_token`, `refresh_token`, `token_type`, `expires_in: 900`), with
`acr: "aal2"` in the access token. Wrong code → `401` `/problems/invalid-credentials`.
Unknown, expired or used `mfa_token` → `401` `/problems/authentication-required` (start the
login again).

### The `mfa_token`

- **Opaque**, 256 bits from `SecureRandom`, base64url (like the refresh token). Not a JWT, so
  the gateway can never mistake it for an access token: it has no `typ: at+jwt`, no signature,
  nothing to verify. (Were it a JWT, it would need its own `typ`, e.g. `mfa+jwt`, and
  `aud: iam`, and [verifier rule 2](#verifier-rules) would reject it.)
- **Stored in IAM's Redis** as `mfa:<sha256(token)>` → `{user_id, attempts}`, with
  `EX 300`: 5 min to open the authenticator app and type the code.
- **Single use:** on a correct code IAM `DEL`s the key and issues tokens only if `DEL` returned
  1, so two parallel submissions can't both log in.
- **Limited attempts:** each wrong code increments `attempts` and the user's
  `failed_login_attempts` (the same lock as wrong passwords). After 5 wrong codes the
  `mfa_token` is deleted and the user is locked for 15 min. Only a completed login (code included)
  resets the counter, not the correct password alone (`docs/security/rate-limiting.md`).

### Refresh keeps the login's `acr`

The `acr` is a property of the **session**: IAM stores it once on the session row
([storage sketch](#storage-sketch-iam-auth_sessions-and-refresh_tokens)), and every refresh copies
it into the new access token. Refreshing never upgrades a password-only session to `aal2`, and never
downgrades an `aal2` one. The only way to `aal2` is to enter a code.

Consequence: an `aal2` session stays `aal2` for up to 30 days (absolute lifetime). v1 accepts
that because transfers are also bounded by limits (`/problems/limit-exceeded`) and the
revocation rules above. Asking for the code again per transfer, or after N minutes
(`auth_time`), is the advanced step-up (PSD2 dynamic linking).

---

## Why RS256, not HS256

HS256 signs and verifies with **one shared secret**, so every party that can check a token
can also mint one. In this system the gateway verifies every request, and the services behind
it may verify too: with HS256 the same secret would sit in the config of up to 8 services, and
a leak of any one of them (a misconfigured Vault policy, a heap dump, a debug log, a copied
`.env`) would let the attacker sign `sub` = any customer, `acr: "aal2"`, `scope` with
`transfers:write`, and move anyone's money with tokens the gateway can't tell from real ones.
RS256 splits the two jobs: IAM alone holds the **private key** (in Vault) and is the only
service that can sign; everyone else verifies with the **public key**, which is safe to publish
at IAM's JWKS endpoint (`/.well-known/jwks.json`) because it can't create a signature. A leak
of a verifier's config then reveals nothing that can forge a token, and rotating the key is a
change in one service, not eight (`docs/security/secret-rotation.md`). The cost is small: a
bigger signature (about 340 characters on every request) and slower signing, which IAM pays
once per token; RSA verification, the part done on every request, is fast.

Recorded as ADR-012 in `DECISION.md`, with the rest of this design.

---

## Docs still to align

Done on Day 12: the claim examples and lifetime tables in `docs/security/security-overview.md`
and `docs/services/iam/overview.md` now point here, and `docs/api/core-endpoints.md` uses the
token formats above. Left for the days that build each part:

- **API Gateway day** (`docs/services/api-gateway/overview.md`): the authorities converter reads
  `roles` with a `ROLE_` prefix → default `scope` → `SCOPE_` mapping; require `typ: at+jwt`;
  add the `revoked:sid:<sid>` check, its `banking.user.events` consumer, and the
  fail-open/fail-closed rule per route.
- **IAM days** (`docs/services/iam/overview.md`):
  - `refresh_tokens` and `user_sessions` → the
    [storage sketch](#storage-sketch-iam-auth_sessions-and-refresh_tokens): `auth_sessions`
    (`acr`, absolute `expires_at`, `revoked_at`) and `refresh_tokens` (`session_id`, `used_at`,
    `replaced_by`, `UNIQUE (token_hash)`).
  - Login's `202` + `2fa_token` → `200` + `mfa_required` / `mfa_token`; `/auth/verify-2fa` →
    `POST /v1/auth/mfa-verifications`; logout keeps its `refresh_token` body but drops the required
    `Authorization` header and always returns `204`; 2FA enrolment follows
    [the enrolment rules](#enrolling-a-second-factor); `/auth/…` →
    `/v1/auth/…`; refresh token in the JSON body, not a cookie, in v1.
  - The `ValidateToken` gRPC call: the gateway verifies locally with JWKS and doesn't need it.
- **Roadmap, IAM login day** (`learning/ENTERPRISE_ROADMAP.md`): "refresh token (30 day expiry)"
  → 7-day idle + 30-day absolute; claims `user_id, email, roles, kyc_level` → the
  [claim set](#claims).
