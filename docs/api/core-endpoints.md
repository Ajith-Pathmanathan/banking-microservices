# Core Endpoints (v1)

The 10 client-facing endpoints (plus 1a, the email confirmation after registration, and 2a, the second step of a 2FA login) that the first releases build, designed against `docs/api/api-standards.md` (paths, verbs, status codes, Problem Details errors, cursor pagination). When a service overview shows a different shape for one of these endpoints, this file wins and the service doc gets fixed.

| # | Endpoint | Owner | Tier |
|---|---|---|---|
| 1 | `POST /v1/auth/register` | IAM | public |
| 1a | `POST /v1/auth/verify-email` | IAM | public |
| 2 | `POST /v1/auth/login` | IAM | public |
| 2a | `POST /v1/auth/mfa-verifications` | IAM | public |
| 3 | `POST /v1/accounts` | Account | default |
| 4 | `GET /v1/accounts` | Account | default |
| 5 | `GET /v1/accounts/{account_id}` | Account | default |
| 6 | `GET /v1/accounts/{account_id}/balances` | Account (data from Ledger via gRPC) | default |
| 7 | `GET /v1/accounts/{account_id}/transactions` | Transaction | default |
| 8 | `POST /v1/transfers` | Transaction | financial |
| 9 | `GET /v1/transfers/{transfer_id}` | Transaction | default |
| 10 | `POST /v1/payments` | Payment | financial |

---

## Shared rules

### Rate-limit tiers

From `docs/security/rate-limiting.md`, which has the exact rules. Over the limit → `429` `/problems/rate-limit-exceeded` with `Retry-After`.

| Tier | Counted by | Limit (burst) | Used for |
|---|---|---|---|
| public | IP | `login` 10/min (10) · `register` 5/min (5) · other `/v1/auth/**` 600/min (120) | `/v1/auth/**` |
| default | User | 100/min (30) | Every authenticated endpoint not in the next row |
| financial | User | 10/min (5), both endpoints together | `POST /v1/transfers`, `POST /v1/payments` |

One wide limit per IP (3,000/min) applies to every request on top. Only the `POST`s are financial: `GET /v1/transfers/{transfer_id}` moves no money and is polled while a transfer is pending, so it is in the default tier.

### Headers

- **Authenticated** endpoints (3–10): `Authorization: Bearer <jwt>`. The user ID always comes from the token.
- **Mutations** (`POST`): `X-Idempotency-Key: <uuid v4>` and `Content-Type: application/json`.
- **Optional on every request**: `X-Request-ID`.

**Exception: `/v1/auth/register`, `/v1/auth/verify-email`, `/v1/auth/login` and `/v1/auth/mfa-verifications` take no `X-Idempotency-Key`.** Keys are scoped to `(user_id, key)`, with `user_id` from the JWT (`docs/patterns/idempotency.md`), and these calls have no JWT yet. They are safe to retry without one (the full list of auth endpoints without a key, refresh and logout included, is in `idempotency.md`, "Endpoints without an idempotency key"):
- login changes no business state; a retry just issues a fresh token pair (`idempotency.md`: "Login: no idempotency key").
- mfa-verifications is single-use by design: the `mfa_token` works once, so a retry can't log in twice.
- register is idempotent by its data: `email` is unique, and the response is the same whether the address was new or already registered (see endpoint 1), so a retry can't create a second user.
- verify-email is single-use by design: the token works once, so a retry changes nothing. If the first answer got lost, the retry gets `422`, although the email is verified.

### Authentication level (`acr`)

The access token's `acr` claim says how the user logged in (`docs/security/jwt-design.md`, "2FA and acr"): `aal1` = password only, `aal2` = password + TOTP code.

| Endpoints | Required `acr` |
|---|---|
| 3, 4, 5, 6, 7, 9 | `aal1` |
| 8 `POST /v1/transfers`, 10 `POST /v1/payments` (money movement) | `aal2` |

A token below the required level gets `403` `/problems/insufficient-authentication-level` with `required_acr`. It is checked before the idempotency claim, so the `403` is never stored against the key.

### Common errors

Each endpoint below lists only its own problem types. In addition, these apply:

| Group | Problem types |
|---|---|
| **All endpoints** | `429` `/problems/rate-limit-exceeded` · `500` `/problems/internal-error` · `503` `/problems/service-unavailable` |
| **Authenticated** (3–10) | `401` `/problems/authentication-required` |
| **Mutations with a body** (1, 1a, 2, 3, 8, 10) | `400` `/problems/validation-error` |
| **Idempotent mutations** (3, 8, 10) | `400` `/problems/idempotency-key-missing` · `409` `/problems/idempotency-request-in-progress` · `422` `/problems/idempotency-key-reused` |

### What is never returned

`password_hash`, tokens other than the caller's own on login, full account numbers (always masked `******7890`), full external bank account numbers (last four only), card numbers, internal ledger IDs (`journal_entry_id`, ledger account IDs), saga step data, `idempotency_key`, other users' names or IDs.

---

## 1. `POST /v1/auth/register`

**Owner**: IAM Service · **Tier**: public

**Purpose**: Start registration of a new customer; sends a verification email.

**Headers**: `Content-Type: application/json`. No `Authorization`, no `X-Idempotency-Key` (see [Headers](#headers)).

**Request**

```json
{
  "email": "maria.lopez@example.com",
  "password": "Correct-Horse-42",
  "first_name": "Maria",
  "last_name": "Lopez",
  "phone_number": "+14155550123",
  "date_of_birth": "1991-04-23",
  "accept_terms": true
}
```

All fields are required.

| Field | Type | Rule |
|---|---|---|
| `email` | string | Valid address, at most 254 characters. Saved in lower case, returned as sent |
| `password` | string | At least 12 characters, at most 72 **bytes** in UTF-8, with an upper-case letter, a lower-case letter, a digit and a special character. A space is not a special character |
| `first_name`, `last_name` | string | Not blank, at most 254 characters |
| `phone_number` | string | E.164: a plus sign and 7 to 15 digits, the first one not 0 |
| `date_of_birth` | string | `YYYY-MM-DD`, in the past |
| `accept_terms` | boolean | Must be `true` |

**Success**: `200 OK`

```json
{
  "email": "maria.lopez@example.com",
  "status": "verification_pending"
}
```

- **The same `200` and body whether the email was new or already registered.** A `409 email already exists` would let anyone test which emails are customers of the bank (`api-standards.md`, Errors → Rules 2). If the address is taken, the owner gets an email "someone tried to register with your address" instead of a verification link.
- `200`, not `201`: nothing the caller can address exists yet (no user ID, no token, no `Location`). The user becomes usable only after the email link is confirmed.

**Errors** (plus common)

| Status | Type | When |
|---|---|---|
| `400` | `/problems/validation-error` | A field breaks a rule from the table above: `errors` has one entry for each invalid field. Or the body is missing or isn't valid JSON: `errors` is empty |

**Error example**: `400 Bad Request`, `Content-Type: application/problem+json`

```json
{
  "type": "/problems/validation-error",
  "title": "Request validation failed",
  "status": 400,
  "detail": "1 field is invalid.",
  "instance": "/v1/auth/register",
  "trace_id": "4bf92f3577b34da6a3ce929d0e0e4736",
  "errors": [
    {
      "field": "password",
      "message": "must have at least 12 characters, at most 72 bytes, and an upper-case letter, a lower-case letter, a digit and a special character"
    }
  ]
}
```

---

## 1a. `POST /v1/auth/verify-email`

**Owner**: IAM Service · **Tier**: public

**Purpose**: Confirm that the email address belongs to the customer, with the single-use token from the verification email. The token is valid for 24 hours.

**Headers**: `Content-Type: application/json`. No `Authorization`, no `X-Idempotency-Key` (see [Headers](#headers)).

**Request**

```json
{
  "token": "NGaFp0069nBrDxGfKc4fBIZu7PSOnUnit7ga0afJgj4"
}
```

| Field | Type | Required | Rule | Message |
|---|---|---|---|---|
| `token` | string | yes | Present | `is required` |
| `token` | string | yes | Exactly 43 characters: letters, digits, minus or underscore | `must be the 43-character token from the link` |

A request never gets both messages at once: an empty text gets only the second one.

**Success**: `200 OK`

```json
{
  "status": "email_verified"
}
```

- The value is fixed. No email, no user ID, no user status: whoever holds the link learns nothing about the customer.
- A user in `pending_verification` becomes `active`. A suspended user stays suspended; only the email counts as verified.
- **`POST`, not `GET`**: mail scanners open every link in an email, so a `GET` would use up the token before the customer clicks, and a token in the URL would end up in access logs. The link opens a page of the web app, and that page sends this `POST`.

**Errors** (plus common)

| Status | Type | When |
|---|---|---|
| `400` | `/problems/validation-error` | `token` is missing or has the wrong format: `errors` has one entry. Or the body is missing or isn't valid JSON: `errors` is empty |
| `422` | `/problems/verification-link-invalid` | The format is right, but the token is unknown, expired or already used |

The three `422` cases look the same, `detail` included, so that nobody can learn from the answer whether a token ever existed; only the service log has the reason.

**Error example**: `422 Unprocessable Content`, `Content-Type: application/problem+json`

```json
{
  "type": "/problems/verification-link-invalid",
  "title": "Verification link is not valid",
  "status": 422,
  "detail": "The verification link is invalid, expired or already used.",
  "instance": "/v1/auth/verify-email",
  "trace_id": "53348dfaae154c17837dab8190ba774a"
}
```

---

## 2. `POST /v1/auth/login`

**Owner**: IAM Service · **Tier**: public

**Purpose**: Exchange email + password for a short-lived access token and a long-lived refresh token.

**Headers**: `Content-Type: application/json`. No `Authorization`, no `X-Idempotency-Key`.

**Request**

```json
{
  "email": "maria.lopez@example.com",
  "password": "Correct-Horse-42"
}
```

**Success**: `200 OK`

```json
{
  "access_token": "eyJhbGciOiJSUzI1NiIsInR5cCI6ImF0K2p3dCIsImtpZCI6ImlhbS0yMDI2LTEyIn0…",
  "refresh_token": "q3Vb0kX9mR2tY7wL1cN5pE8sA4dF6gH0jK2zU9iO3eM",
  "token_type": "Bearer",
  "expires_in": 900
}
```

- `expires_in` is seconds until the access token expires (15 min). No user profile in the body: the client reads it with `GET /v1/users/me` when it needs it.
- The access token carries `acr: "aal1"` (password only). Token format and claims: `docs/security/jwt-design.md`. `refresh_token` is an opaque 43-character string.

**Success, user has 2FA on**: `200 OK` with no tokens yet. Continue with endpoint 2a.

```json
{
  "mfa_required": true,
  "mfa_token": "Vt7pQ2xK9mB4wR6zL1cY8nE3sJ5dH0gA2fU7iO4kT8M",
  "mfa_methods": ["totp"],
  "expires_in": 300
}
```

- The client branches on `mfa_required`. `200`, not `401`: the password check succeeded, so it is not an error. Not `202` either (`api-standards.md`, "No `202 Accepted`").
- `mfa_token` is opaque, single-use and valid for `expires_in` seconds (5 min). It is never accepted as an access token.

**Errors** (plus common)

| Status | Type | When |
|---|---|---|
| `400` | `/problems/validation-error` | Missing `email` or `password` |
| `401` | `/problems/invalid-credentials` | Unknown email, wrong password, **or** the user is locked after too many failed attempts (one answer for all three). Sends `WWW-Authenticate: Bearer` |
| `403` | `/problems/email-not-verified` | Correct password, but the email link was never confirmed |
| `403` | `/problems/user-locked` | Correct password, but the user is suspended |

The two `403`s are only returned **after** the password matched, so they reveal nothing to someone who doesn't know it. The same holds for the `mfa_required` body.

A lock after failed attempts is **not** a `403`: while it lasts, the password isn't checked at all. Otherwise an attacker could keep guessing and see from the `403` when they hit the right one (`docs/security/rate-limiting.md`, "In the services").

---

## 2a. `POST /v1/auth/mfa-verifications`

**Owner**: IAM Service · **Tier**: public

**Purpose**: Second login step for a user with 2FA on: exchange the `mfa_token` from login + a TOTP code for the normal token pair.

**Headers**: `Content-Type: application/json`. No `Authorization`, no `X-Idempotency-Key`.

**Request**

```json
{
  "mfa_token": "Vt7pQ2xK9mB4wR6zL1cY8nE3sJ5dH0gA2fU7iO4kT8M",
  "code": "492039"
}
```

**Success**: `200 OK`, the same body as login (`access_token`, `refresh_token`, `token_type`, `expires_in: 900`). The access token carries `acr: "aal2"`, and so does every token refreshed from this session.

**Errors** (plus common)

| Status | Type | When |
|---|---|---|
| `400` | `/problems/validation-error` | Missing `mfa_token`, or `code` is not 6 digits |
| `401` | `/problems/invalid-credentials` | Wrong or already-used code, or the user is locked (passwords and codes count together). After 5 wrong codes the `mfa_token` is deleted. Sends `WWW-Authenticate: Bearer` |
| `401` | `/problems/authentication-required` | `mfa_token` unknown, expired or already used: start again at login. Sends `WWW-Authenticate: Bearer` |
| `403` | `/problems/user-locked` | Correct code, but the user was suspended after the password step |

---

## 3. `POST /v1/accounts`

**Owner**: Account Service · **Tier**: default

**Purpose**: Open a new account of a given type for the caller.

**Headers**: `Authorization`, `X-Idempotency-Key`, `Content-Type: application/json`.

**Request**

```json
{
  "account_type": "checking",
  "currency": "USD",
  "nickname": "Bills"
}
```

`nickname` is optional (`null` or left out).

**Success**: `201 Created` · `Location: /v1/accounts/7c9e6679-7425-40de-944b-e07fc1f90ae7`

```json
{
  "id": "7c9e6679-7425-40de-944b-e07fc1f90ae7",
  "account_number": "******7890",
  "account_type": "checking",
  "currency": "USD",
  "nickname": "Bills",
  "status": "pending_activation",
  "is_primary": false,
  "created_at": "2026-12-11T09:12:30Z",
  "opened_at": null
}
```

`status` values: `pending_activation`, `active`, `frozen`, `closed`. Clients must accept unknown values.

**Errors** (plus common + idempotent mutation)

| Status | Type | When |
|---|---|---|
| `403` | `/problems/kyc-level-too-low` | Caller's KYC level is below what the account type needs |
| `422` | `/problems/unsupported-account-type` | `account_type` code doesn't exist, or `currency` isn't offered for it |
| `422` | `/problems/limit-exceeded` | Caller already has the maximum number of accounts |

---

## 4. `GET /v1/accounts`

**Owner**: Account Service · **Tier**: default

**Purpose**: List the caller's accounts (closed ones included, newest first).

**Headers**: `Authorization`.

**Request**: no body. Query: `limit`, `cursor` (`api-standards.md`, Pagination), optional `status` filter (`?status=active`).

**Success**: `200 OK`. Sort: `created_at DESC, id DESC`.

```json
{
  "items": [
    {
      "id": "7c9e6679-7425-40de-944b-e07fc1f90ae7",
      "account_number": "******7890",
      "account_type": "checking",
      "currency": "USD",
      "nickname": "Bills",
      "status": "active",
      "is_primary": true,
      "created_at": "2026-12-11T09:12:30Z",
      "opened_at": "2026-12-11T09:40:02Z"
    },
    {
      "id": "1d4e7f2a-9b3c-4d8e-a5f6-0b1c2d3e4f5a",
      "account_number": "******4321",
      "account_type": "savings",
      "currency": "USD",
      "nickname": null,
      "status": "active",
      "is_primary": false,
      "created_at": "2026-11-02T15:00:00Z",
      "opened_at": "2026-11-02T15:20:11Z"
    }
  ],
  "next_cursor": null,
  "has_more": false
}
```

No balances in the list: they live in the Ledger, and putting them here would make every account list call the Ledger. Use endpoint 6.

**Errors** (plus common)

| Status | Type | When |
|---|---|---|
| `400` | `/problems/validation-error` | Bad `limit` or unknown `status` value |
| `400` | `/problems/invalid-cursor` | `cursor` can't be decoded |

---

## 5. `GET /v1/accounts/{account_id}`

**Owner**: Account Service · **Tier**: default

**Purpose**: Read one of the caller's accounts.

**Headers**: `Authorization`.

**Request**: no body.

**Success**: `200 OK`. Same fields as one item of endpoint 4:

```json
{
  "id": "7c9e6679-7425-40de-944b-e07fc1f90ae7",
  "account_number": "******7890",
  "account_type": "checking",
  "currency": "USD",
  "nickname": "Bills",
  "status": "active",
  "is_primary": true,
  "created_at": "2026-12-11T09:12:30Z",
  "opened_at": "2026-12-11T09:40:02Z"
}
```

**Errors** (plus common)

| Status | Type | When |
|---|---|---|
| `400` | `/problems/validation-error` | `account_id` is not a UUID |
| `404` | `/problems/resource-not-found` | No such account, **or it belongs to another user**, or soft-deleted (identical body) |

---

## 6. `GET /v1/accounts/{account_id}/balances`

**Owner**: Account Service (checks the account belongs to the caller, then reads the balance from Ledger with the gRPC `GetBalance` call) · **Tier**: default

**Purpose**: Read the four balance components of one account.

**Headers**: `Authorization`.

**Request**: no body.

**Success**: `200 OK`

```json
{
  "account_id": "7c9e6679-7425-40de-944b-e07fc1f90ae7",
  "currency": "USD",
  "total": "1500.00",
  "available": "1200.00",
  "pending": "100.00",
  "hold": "200.00",
  "as_of": "2026-12-11T10:02:17Z"
}
```

- All four components are money strings sharing the one `currency` (`api-standards.md`, Money). `available` is lower than `total` because of the hold and the pending debit; a hold reduces `available`, never `total`.
- `as_of` is when the Ledger computed the figures, so a client can tell a cached value from a fresh one.
- No ledger account IDs or journal entries are exposed.

**Errors** (plus common)

| Status | Type | When |
|---|---|---|
| `400` | `/problems/validation-error` | `account_id` is not a UUID |
| `404` | `/problems/resource-not-found` | Not the caller's account (same body as missing) |
| `503` | `/problems/service-unavailable` | Ledger down or its circuit breaker is open. Never answered with a stale or zero balance |

---

## 7. `GET /v1/accounts/{account_id}/transactions`

**Owner**: Transaction Service (checks ownership with the Account Service over gRPC) · **Tier**: default

**Purpose**: The account's transaction history, newest first.

**Headers**: `Authorization`.

**Request**: no body. Query: `limit` (default 20, max 100), `cursor`, optional filters `type`, `status`.

**Success**: `200 OK`. Sort: `created_at DESC, id DESC`. Full request/response pair, including how page 2 is requested: `api-standards.md`, Pagination → "Example: transaction history of one account". One item:

```json
{
  "id": "a4d8e2b1-6f3c-4e97-8a05-1c9b7d3e6f20",
  "type": "internal_transfer",
  "direction": "outgoing",
  "status": "completed",
  "amount": "100.00",
  "currency": "USD",
  "description": "Dinner",
  "created_at": "2026-12-09T19:41:07Z"
}
```

`type`, `direction` and `status` are enums; clients must accept unknown values.

**Errors** (plus common)

| Status | Type | When |
|---|---|---|
| `400` | `/problems/validation-error` | Bad `limit`, unknown filter value, `account_id` not a UUID |
| `400` | `/problems/invalid-cursor` | `cursor` can't be decoded |
| `404` | `/problems/resource-not-found` | Not the caller's account |

---

## 8. `POST /v1/transfers`

**Owner**: Transaction Service (runs the transfer saga: validate → hold → debit → credit → release) · **Tier**: financial

**Purpose**: Move money from one of the caller's accounts to another account at this bank.

**Headers**: `Authorization`, `X-Idempotency-Key`, `Content-Type: application/json`.

**Request**: exactly one of `to_account_id` (one of the caller's own accounts) or `beneficiary_id` (a saved beneficiary at this bank).

```json
{
  "from_account_id": "7c9e6679-7425-40de-944b-e07fc1f90ae7",
  "beneficiary_id": "e2c4a6b8-1d3f-4a5c-9e7b-8d6f4b2a0c1e",
  "amount": "100.00",
  "currency": "USD",
  "description": "Dinner"
}
```

**Success**: `201 Created` · `Location: /v1/transfers/9b1f3c5d-7e2a-4b6c-8d0e-1f3a5c7e9b2d`

```json
{
  "id": "9b1f3c5d-7e2a-4b6c-8d0e-1f3a5c7e9b2d",
  "status": "pending",
  "from_account_id": "7c9e6679-7425-40de-944b-e07fc1f90ae7",
  "to_account_id": null,
  "beneficiary_id": "e2c4a6b8-1d3f-4a5c-9e7b-8d6f4b2a0c1e",
  "amount": "100.00",
  "currency": "USD",
  "description": "Dinner",
  "failure_reason": null,
  "created_at": "2026-12-11T10:05:00Z",
  "completed_at": null
}
```

- `201`, not `202`: the transfer resource exists as soon as the request is accepted, even though the saga is still running (`api-standards.md`, "No `202 Accepted`"). Follow progress with endpoint 9.
- `status` values: `pending_review`, `pending`, `completed`, `failed`. Clients must accept unknown values. `pending_review` means a person must approve the transfer first (large amount or weekend); it is still a `201`, with the amount on hold (`docs/security/authorization-design.md`, "Attribute rules"). A saga that fails later sets `failed` + `failure_reason`; it never turns this `201` into an error.
- No `balance_after`: that would need the saga to be finished, and it's Ledger data. Read endpoint 6.

**Errors** (plus common + idempotent mutation)

| Status | Type | When |
|---|---|---|
| `400` | `/problems/validation-error` | Amount not a positive decimal string, too many decimals for the currency, both or neither of `to_account_id`/`beneficiary_id`, `from_account_id == to_account_id` |
| `403` | `/problems/insufficient-authentication-level` | Token's `acr` is `aal1`; transfers need `aal2` (2FA) |
| `403` | `/problems/insufficient-permissions` | Caller is only an `authorized_user` on `from_account_id` (`docs/security/authorization-design.md`) |
| `404` | `/problems/resource-not-found` | `from_account_id`/`to_account_id` is not the caller's, or `beneficiary_id` is not one of the caller's beneficiaries |
| `409` | `/problems/account-frozen` | Source or destination account is frozen |
| `409` | `/problems/account-not-active` | Source or destination is `pending_activation` or `closed` |
| `422` | `/problems/insufficient-funds` | `available` of the source account is below `amount` |
| `422` | `/problems/limit-exceeded` | Daily or monthly transfer limit would be exceeded |
| `422` | `/problems/currency-mismatch` | `currency` differs from the source or destination account's currency (no FX on internal transfers) |

---

## 9. `GET /v1/transfers/{transfer_id}`

**Owner**: Transaction Service · **Tier**: default

**Purpose**: Read a transfer and its current status (how clients follow a `pending` transfer).

**Headers**: `Authorization`.

**Request**: no body.

**Success**: `200 OK`. Same shape as the `201` body of endpoint 8, here after the saga finished:

```json
{
  "id": "9b1f3c5d-7e2a-4b6c-8d0e-1f3a5c7e9b2d",
  "status": "completed",
  "from_account_id": "7c9e6679-7425-40de-944b-e07fc1f90ae7",
  "to_account_id": null,
  "beneficiary_id": "e2c4a6b8-1d3f-4a5c-9e7b-8d6f4b2a0c1e",
  "amount": "100.00",
  "currency": "USD",
  "description": "Dinner",
  "failure_reason": null,
  "created_at": "2026-12-11T10:05:00Z",
  "completed_at": "2026-12-11T10:05:01Z"
}
```

A failed transfer has `"status": "failed"` and a client-safe `failure_reason` code such as `"insufficient_funds"`, `"destination_account_closed"`, `"review_declined"` or `"review_expired"`: never a stack trace or the name of the saga step that failed.

**Errors** (plus common)

| Status | Type | When |
|---|---|---|
| `400` | `/problems/validation-error` | `transfer_id` is not a UUID |
| `404` | `/problems/resource-not-found` | No such transfer, or the caller doesn't hold its source account |

---

## 10. `POST /v1/payments`

**Owner**: Payment Service · **Tier**: financial

**Purpose**: Send money to an account at another bank over an external payment network (ACH only in `v1`).

**Headers**: `Authorization`, `X-Idempotency-Key`, `Content-Type: application/json`.

**Request**: the external bank details (routing and account number) are stored on the beneficiary, so they are never sent or returned here.

```json
{
  "from_account_id": "7c9e6679-7425-40de-944b-e07fc1f90ae7",
  "beneficiary_id": "5a7c9e1b-3d5f-4b7a-8c9e-0f2a4c6e8b1d",
  "method": "ach",
  "amount": "1500.00",
  "currency": "USD",
  "description": "Rent December"
}
```

**Success**: `201 Created` · `Location: /v1/payments/c3e5a7b9-2d4f-4c6e-8a0b-3d5f7b9c1e2a`

```json
{
  "id": "c3e5a7b9-2d4f-4c6e-8a0b-3d5f7b9c1e2a",
  "status": "pending",
  "method": "ach",
  "from_account_id": "7c9e6679-7425-40de-944b-e07fc1f90ae7",
  "beneficiary_id": "5a7c9e1b-3d5f-4b7a-8c9e-0f2a4c6e8b1d",
  "destination_bank_name": "First Example Bank",
  "destination_account_last_four": "4321",
  "amount": "1500.00",
  "currency": "USD",
  "fee_amount": "0.50",
  "description": "Rent December",
  "expected_settlement_date": "2026-12-14",
  "created_at": "2026-12-11T10:10:00Z"
}
```

- `fee_amount` shares the payment's `currency`. The hold placed on the source account covers `amount + fee_amount`.
- `status` values: `pending` → `submitted` → `settled`, or `returned` / `failed`. Clients must accept unknown values. A payment that needs approval starts as `pending_review`, with `expected_settlement_date: null` until it is approved (`docs/security/authorization-design.md`, "Attribute rules"). An ACH return days later changes `status`; it never changes this `201`.
- `GET /v1/payments/{payment_id}` (read it back) follows the same pattern as endpoint 9 and isn't part of the 10.

**Errors** (plus common + idempotent mutation)

| Status | Type | When |
|---|---|---|
| `400` | `/problems/validation-error` | Bad amount format, unknown `method`, missing `beneficiary_id` |
| `403` | `/problems/insufficient-authentication-level` | Token's `acr` is `aal1`; payments need `aal2` (2FA) |
| `403` | `/problems/insufficient-permissions` | Caller is only an `authorized_user` on `from_account_id` (`docs/security/authorization-design.md`) |
| `403` | `/problems/kyc-level-too-low` | International beneficiary and the caller's KYC level is below `standard` (can't happen while `ach` is the only method) |
| `404` | `/problems/resource-not-found` | `from_account_id` or `beneficiary_id` is not the caller's |
| `409` | `/problems/account-frozen` | Source account is frozen |
| `409` | `/problems/account-not-active` | Source account is `pending_activation` or `closed` |
| `422` | `/problems/insufficient-funds` | `available` is below `amount + fee_amount` |
| `422` | `/problems/limit-exceeded` | Daily or monthly payment limit would be exceeded |
| `422` | `/problems/currency-mismatch` | `currency` isn't the source account's currency, or `method` doesn't support it (ACH: USD only) |
| `503` | `/problems/service-unavailable` | Payment provider down or its circuit breaker is open. Nothing was held or sent |

---

## Follow-ups for the service docs (T6)

- **Gateway routes**: `/v1/accounts/*/transactions` needs its own route to the Transaction Service, placed before the `/v1/accounts/**` route. The `/v1/balances/**` route to the Ledger has no endpoint any more (balances are served by the Account Service).
- **IAM overview**: login has no `202` 2FA response (2FA is `200` + `mfa_required`, then endpoint 2a); no `data`/`meta` envelope.
- **Account overview**: no `balance` inside the account resource; `INVALID_ACCOUNT_TYPE` is `422`, not `400`.
- **Transaction overview**: no `202`, no `balance_after`, `403 ACCOUNT_NOT_OWNED` becomes `404`, `ACCOUNT_FROZEN` becomes `409`.
- **Payment overview**: `/payments/ach`, `/wire`, `/card/charge` become `POST /v1/payments` with `method`; destination details come from the beneficiary.
