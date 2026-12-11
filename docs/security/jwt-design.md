# JWT Design

The token model every service trusts. IAM issues the tokens; the API Gateway checks them on
every request with IAM's public key; services behind the gateway read the claims they need.

Sections: [Access token](#access-token) · [Lifetimes](#lifetimes) · Refresh flow (T3) ·
Logout and revocation (T4) · 2FA step-up (T5) · Why RS256, not HS256 (T6)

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
| `sub` | `"3f6c2a8e-9b1d-4e7a-a5c3-2d8f0b6e4a91"` | The user: `users.id` (UUID) from IAM's V001 migration. Not the `usr_…` form, not the email. | Gateway (passes it on); every service, for ownership checks (`account.user_id = sub`) and to scope idempotency keys `(user_id, key)` |
| `aud` | `"banking-api"` | Audience: who the token is for. A token minted for another audience (an admin console, a partner API) is rejected here. | Gateway (must contain `banking-api`) |
| `client_id` | `"banking-mobile"` | Which client app got the token (`banking-mobile`, `banking-web`). Required by RFC 9068. | Audit Service, rate limiting and fraud rules per client; not used for access decisions |
| `iat` | `1796981400` | Issued at, seconds since epoch (2026-12-11 09:30:00 UTC). | Gateway (rejects tokens from the future, beyond clock skew); audit |
| `exp` | `1796982300` | Expires at, seconds since epoch. `iat` + 900 (15 min; see [Lifetimes](#lifetimes)). | Gateway (must be in the future, allowing ≤ 60 s skew) |
| `jti` | `"b7e4d2a1-6c3f-4a8e-9d5b-1f2e3c4a5b6d"` | Unique ID of this one token (UUID v4). | Audit Service (which token did this); the optional deny-list (T4) |
| `sid` | `"5a9d3e7c-1b4f-4c2a-8e6d-0f9b7a3c5e21"` | The login session this token belongs to: every access token minted from one login, and every refresh of it, shares one `sid`. | IAM (logout and reuse detection revoke by `sid`, T3/T4); gateway deny-list (T4); audit |
| `acr` | `"aal2"` | How strongly the user authenticated: `aal1` = password only, `aal2` = password + second factor (NIST SP 800-63B levels). | Transaction and Payment services: money-moving endpoints require `aal2` (T5) |
| `scope` | `"accounts:read transfers:write …"` | What the token allows: **one space-separated string**, `<resource>:<read\|write>`. | Gateway and services, as Spring authorities `SCOPE_accounts:read` etc. |

No `nbf`: a token is valid from the moment it is issued, so `nbf` would always equal `iat`
and only cost bytes. The verifier still checks `nbf` if a token ever carries one.

#### Scopes

Names follow the Day 11 resources (`docs/api/core-endpoints.md`). A normal customer gets all
of them; staff, partner or read-only tokens later get a smaller set.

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
| `roles` | Only one role exists today (`customer`), and Spring authorises on scopes. IAM turns the user's role into a scope set **when it issues the token**; services check scopes. A second list would be two sources of truth for the same decision. If staff tokens arrive, they get different scopes (and possibly a different `aud`), not a `roles` claim. |
| `kyc_level` | Only one endpoint needs it (`POST /v1/accounts`, `403 /problems/kyc-level-too-low`), and opening an account is rare. KYC can also go **up** in the middle of a session (verification finishes), and a token claim would stay stale for up to 15 min. The Account Service asks IAM over gRPC at the moment it opens the account, so the answer is always current. |
| `email`, `first_name`, `last_name`, `phone_number`, `date_of_birth` | PII. The payload ends up in gateway logs, browser storage and crash reports, readable by anyone. The client reads the profile with `GET /v1/users/me`. |
| Account numbers / account IDs | PII-adjacent, and they change (new account opened) while the token lives. Ownership is checked against the database, not the token. |
| `status`, `email_verified` | Checked at login and refresh: a locked or unverified user never gets a token. Locking a user mid-session is handled by revocation (T4), not by a claim. |
| `two_factor_verified` / `2fa_verified` | Replaced by `acr`, a standard claim with levels instead of a boolean (T5). |
| `auth_time` | Not needed for the basic step-up rule (`acr` alone). Considered again in T5 if step-up needs "2FA in the last N minutes". |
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
characters) the whole token is about 940 bytes. `scope` is the largest claim, about 40% of the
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

### Follow-ups for T6 (old docs that disagree)

- `docs/security/security-overview.md`: the `BankingTokenClaims` class and `generateAccessToken`
  put `email`, `roles`, `permissions`, `kyc_level` and `2fa_verified` in the token. Replace with
  the claims above.
- `docs/services/api-gateway/overview.md`: the authorities converter reads the `roles` claim with
  a `ROLE_` prefix. Use the default `scope` → `SCOPE_` mapping, and require `typ: at+jwt`.
- `docs/services/iam/overview.md`: token examples with `roles` and `usr_…` IDs.

---

## Lifetimes

| Setting | Value | Why |
|---|---|---|
| Access token TTL | **15 min** (`expires_in: 900`) | A stolen access token can't be revoked (it is checked locally, with no call to IAM), so its TTL is the longest a thief can use it: at most 15 min of reading balances or, with `acr: aal2`, starting transfers. The customer never sees this number: the app refreshes silently in the background. Shorter (5 min) quadruples refresh traffic to IAM for little gain once logout revokes the refresh token (T4). |
| Refresh token idle timeout | **7 days** | A phone left in a drawer, or a refresh token copied from an old backup, stops working after a week of no use. Someone who opens the banking app at least once a week (most active customers) never has to type a password. Every refresh resets this clock, because rotation (T3) issues a new refresh token each time. |
| Refresh token absolute lifetime | **30 days** from login | Even a session used every day ends after 30 days, and the customer types their password (and does 2FA) again. This caps how long a stolen-but-undetected refresh token chain can live, and re-checks the user regularly: a changed password, a locked account or a new 2FA requirement takes effect within a month at most. Rotation never extends it: every refresh token in a session (`sid`) carries the session's original 30-day deadline. |
| Clock skew allowed | **60 s** | Gateway and IAM run on different hosts with NTP-synced clocks, usually a few ms apart; 60 s covers a badly drifted node without breaking valid tokens. It adds to the theft window, so it stays small: a stolen access token lives at most 15 min + 60 s = 16 min. |

**Why 15 min is what makes logout work.** Logout (T4) revokes the refresh token in IAM's DB, but
it can't touch access tokens already issued. The short access TTL is what makes that good
enough: after logout, or after IAM revokes a session because a phone was reported stolen, the
access token in hand dies by itself within ≤ 16 min, and no new one can be minted. A Redis
deny-list (T4) closes that last gap only for the cases that can't wait.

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
`refresh_tokens` table: an idle expiry per token (`issued_at + 7 d`) and an absolute expiry per
session (`login_at + 30 d`, the same for every token with that `sid`). A refresh is accepted only
if both are in the future. The schema is designed in T3.

### Follow-ups for T6 (lifetimes)

- `docs/security/security-overview.md`, "Token Configuration" table: "Refresh Token | 7 days"
  → "7 days idle, 30 days absolute".
- `docs/services/iam/overview.md`, "Token Lifetimes" table: same change; `refresh_tokens` gets an
  absolute-expiry column per session (T3).
- `learning/ENTERPRISE_ROADMAP.md`, IAM implementation day: "Generate refresh token (30 day
  expiry)" and `saveRefreshToken(…, expiresIn=30days)` → 7-day idle expiry plus a 30-day session
  deadline.
- Already consistent, no change: `expires_in: 900` in `docs/api/core-endpoints.md` and the IAM
  overview; the 15-minute wait in `docs/security/secret-rotation.md`.
