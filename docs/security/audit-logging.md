# Audit Logging

What the bank records about every important action, so that "who did this, when, and why?" always has an answer.

Sections: [The audit event](#the-audit-event)

---

## The audit event

An audit event is one fact about one action: who did what, to which thing, when, and with what result.
It is never changed. A correction is a new event.

It travels in the normal event envelope (`docs/architecture/event-driven-architecture.md`), so there is no second
format. The envelope says what happened, when and where; `data` holds the rest. `correlation_id`, `causation_id` and
`span_id` are left out: `trace_id` already connects everything that belongs to one request.

### Fields

"The service" is the one where the action happened. A field that is empty is sent as `null`, not left out.

| Field | Meaning | Example | Required | Who fills it in |
|---|---|---|---|---|
| **Identity** | | | | |
| `event_id` | This one event. The outbox can deliver it twice; the ID shows that it is the same one | `"d41f7a60-…"` (UUID, no `evt_` prefix) | Yes | The service |
| `event_version` | Version of this format | `"1.0"` | Yes | The service |
| `timestamp` | When the action **happened**, in UTC. Set together with the change and stored in the outbox row. Not the time of sending or arriving | `"2026-12-11T10:05:00.000Z"` | Yes | The service's clock, never the client's |
| `source` | Where it happened | `"transaction-service"` | Yes | The service |
| `metadata.trace_id` | The request: the same ID as in the logs and in the error body | `"8c5e1f…"` (32 hex) | Yes | Tracing. A scheduled job starts its own trace |
| **Action** | | | | |
| `event_type` | What was done: `<thing>.<past tense>` | `"transfer.created"` | Yes | The service |
| **Actor** | | | | |
| `actor.type` | What kind of actor ([list](#actor-types)) | `"customer"` | Yes | The service |
| `actor.id` | Who: `users.id`, or the name of the service or job | `"3f6c2a8e-…"` | Yes, except for `anonymous` | `sub` from the token; services and jobs use their own fixed name |
| `actor.ip` | Where the request came from | `"203.0.113.24"` | For people | The gateway finds it once (`docs/security/rate-limiting.md`); services pass it on |
| `actor.session_id` | The login session | `"5a9d3e7c-…"` | For people who are logged in | `sid` from the token |
| `actor.token_id` | Which access token. An ID, not the token itself | `"c2a9e4f1-…"` | For people who are logged in | `jti` from the token |
| `actor.client_id` | Which app | `"banking-mobile"` | For people who are logged in | `client_id` from the token |
| **Resource** | | | | |
| `resource.type` | What kind of thing | `"transfer"` | Yes | The service |
| `resource.id` | Which one | `"9b1f3c5d-…"` | If it exists: a refused `POST` created nothing | The service |
| `resource.owner_id` | The customer it belongs to | `"3f6c2a8e-…"` | If the service knows it (see below) | The service, from its own data |
| **Result** | | | | |
| `result.outcome` | `success`, `denied` or `failed` | `"denied"` | Yes | The service |
| `result.error_code` | Why it didn't work: the problem type from `docs/api/api-standards.md`. Without an HTTP answer (a saga step, a job): the `failure_reason` code | `"/problems/insufficient-permissions"` | For `denied` and `failed` | The service |
| **Change** | | | | |
| `before`, `after` | The changed values, old and new ([rule](#before-and-after)) | `{"status": "active"}`, `{"status": "frozen"}` | When something changed | The service, in the same transaction as the change |
| **Why** | | | | |
| `reason` | Why a staff member did it | `"Five transfers of 9900.00 USD …"` | For every change by staff | The staff member, in the request |
| `ticket` | The case or incident | `"INC-2041"` | For break-glass; otherwise if there is one | The staff member, in the request |
| `details` | The few extra facts one kind of event needs | `{"approver_id": "…"}` for `break_glass.started` | No | The service |

**`denied` is not `failed`.** Denied means *not allowed*. Failed means *allowed, but it didn't work*.

| Outcome | HTTP status | Example |
|---|---|---|
| `success` | `2xx` | The transfer was created |
| `denied` | `401`, `403`, and `404` from the [object-level rule](authorization-design.md#object-level-rule) | A customer asks for somebody else's account |
| `failed` | `409`, `422`, `5xx` | Not enough money; the account is frozen; the Ledger doesn't answer |

- **The name says what was tried, the result says whether it happened.** A refused transfer is `transfer.created` with
  `denied`. Whoever counts transfers must filter on `success`.
- **A `201` is not the end of a transfer.** `transfer.created` with `success` means that the request was accepted. If the
  saga fails later, that is a second event about the same `resource.id`.
- **`resource.owner_id`**: for an account, its `primary` holder; for a transfer or payment, the customer who started it.
  So a search for a joint account must also use the account ID. If the object-level rule answers `404`, the service
  doesn't know whose account it is, or whether it exists: `owner_id` is `null` and `resource.id` is the ID that was asked for.

### Actor types

| `actor.type` | Who | Example of `actor.id` | Example |
|---|---|---|---|
| `customer` | A customer, using a customer permission | `users.id` | Creates a transfer |
| `staff` | An employee, using a staff permission | `users.id` | Compliance freezes an account |
| `service` | One of our services, acting by itself | `transaction-service` | The saga marks a transfer as failed |
| `scheduled_job` | A job started by the clock | `ledger-service/hold-expiry-job` | Releases a hold that has expired |
| `anonymous` | Somebody who isn't logged in and whom we can't identify | `null` | A login with an unknown email. The IP is recorded, the email isn't |

- There is no `system`: it doesn't say who. Services and jobs always give their name.
- The service doesn't need the role, which isn't in the token. The **permission** that the endpoint needs decides:
  `accounts:freeze` is a staff permission, so the actor is `staff`.
- A wrong password for a user who exists: `actor.type` is `anonymous`, because nobody proved who they are. The user is
  the resource.

### Before and after

> **Only the fields that changed, and only if they are allowed in the log.**

- **Something was created**: `before` is `null`; `after` has the few fields that matter for the question "what was created?".
- **Nothing changed** (denied, failed): both are `null`.
- **Money** is a decimal string with its currency, as in `docs/api/api-standards.md`: `"amount": "100.00", "currency": "USD"`.
- **The field may not be in the log, but its change matters** (a new email): its name with `"[redacted]"` on both sides:
  `{"email": "[redacted]"}`. The log shows *that* it changed, by whom and when.
- Each service lists the fields it **allows**. A list of forbidden fields would miss the next new column.

**Never in an event**, in any field:

- passwords and their hashes, tokens, 2FA codes and secrets, API keys, private keys;
- names, emails, phone numbers, addresses, dates of birth, ID document numbers;
- full account or card numbers, and the CVV. Use the account's UUID;
- balances;
- text written by a customer, like a transfer's `description`: it can contain anything;
- whole request or response bodies.

Two things need care. An IP address and a user ID are still **personal data**; they stay because without them the log can't
say who it was. And `reason` is free text: no code can fully stop a name in it, so the staff screen must say "IDs only,
no names".

### Example 1: a customer creates a transfer

```json
{
  "event_id": "d41f7a60-2c8b-4e35-9f17-6b0a3d5c8e21",
  "event_type": "transfer.created",
  "event_version": "1.0",
  "source": "transaction-service",
  "timestamp": "2026-12-11T10:05:00.000Z",
  "metadata": {
    "trace_id": "8c5e1f7a3b9d4062a7c4e8f1d2b60935"
  },
  "data": {
    "actor": {
      "type": "customer",
      "id": "3f6c2a8e-9b1d-4e7a-a5c3-2d8f0b6e4a91",
      "ip": "203.0.113.24",
      "session_id": "5a9d3e7c-1b4f-4c2a-8e6d-0f9b7a3c5e21",
      "token_id": "c2a9e4f1-7d3b-4b58-8a06-e5f1d9c37b42",
      "client_id": "banking-mobile"
    },
    "resource": {
      "type": "transfer",
      "id": "9b1f3c5d-7e2a-4b6c-8d0e-1f3a5c7e9b2d",
      "owner_id": "3f6c2a8e-9b1d-4e7a-a5c3-2d8f0b6e4a91"
    },
    "result": {
      "outcome": "success",
      "error_code": null
    },
    "before": null,
    "after": {
      "status": "pending",
      "from_account_id": "7c9e6679-7425-40de-944b-e07fc1f90ae7",
      "beneficiary_id": "e2c4a6b8-1d3f-4a5c-9e7b-8d6f4b2a0c1e",
      "amount": "100.00",
      "currency": "USD"
    },
    "reason": null,
    "ticket": null,
    "details": null
  }
}
```

### Example 2: compliance freezes an account

```json
{
  "event_id": "6e0b9c37-5f1a-4d82-b3e4-a97c20d8f165",
  "event_type": "account.frozen",
  "event_version": "1.0",
  "source": "account-service",
  "timestamp": "2026-12-11T14:22:37.418Z",
  "metadata": {
    "trace_id": "f27d90b4c6184ae3952b7e0d1c8fa643"
  },
  "data": {
    "actor": {
      "type": "staff",
      "id": "b85d1e94-3a7c-4f26-9c0e-71d4f6a2e830",
      "ip": "198.51.100.7",
      "session_id": "e1704c9b-86d2-4a3f-b5e8-2c9f7d0a6b14",
      "token_id": "09f3b7d5-e428-4c61-a97d-5b8e1f60c2a3",
      "client_id": "banking-web"
    },
    "resource": {
      "type": "account",
      "id": "7c9e6679-7425-40de-944b-e07fc1f90ae7",
      "owner_id": "3f6c2a8e-9b1d-4e7a-a5c3-2d8f0b6e4a91"
    },
    "result": {
      "outcome": "success",
      "error_code": null
    },
    "before": {
      "status": "active"
    },
    "after": {
      "status": "frozen"
    },
    "reason": "Five transfers of 9900.00 USD to new beneficiaries within two hours",
    "ticket": "CASE-1187",
    "details": null
  }
}
```

From this JSON alone:

| Question | Answer | Field |
|---|---|---|
| Who froze the account? | Staff member `b85d1e94-…` | `actor` |
| Why? | Five transfers of 9900.00 USD to new beneficiaries; case CASE-1187 | `reason`, `ticket` |
| What was the status before? | `active` | `before.status` |
| Which request was it? | `f27d90b4…` | `metadata.trace_id` |

### How it maps to `audit_events`

In the table in `docs/services/audit/overview.md`, `event_id`, `event_type` and `trace_id` keep their names, `timestamp` goes to
`event_time`, and `source` to `source_service`. `actor.type`, `actor.id` and `actor.ip` go to `actor_type`, `actor_id` and
`actor_ip`, and `actor.session_id` to `session_id`. `resource.type`, `resource.id` and `resource.owner_id` go to `resource_type`,
`resource_id` and `resource_owner_id`. `result.outcome` goes to `outcome` and `result.error_code` to `error_code`. `before` and
`after` go to `old_value` and `new_value`, and `reason` to `description`, as break-glass already does. `ticket`, `actor.token_id`,
`actor.client_id`, `event_version` and everything in `details` go into `metadata`. The Audit Service fills in `event_category`
(from `event_type`), `risk_score`, `risk_factors`, `flagged`, `flagged_reason` and `requires_review` itself, once, when it inserts the row.

Two columns change:

- **`event_time` loses `DEFAULT NOW()`.** An event without a time must be refused, not get the time of arrival.
- **The allowed values** of `actor_type` and `outcome` become the lists above. Today they are `user, system, admin, api_key`
  and `success, failure, error`.

No longer needed:

| Column | Why |
|---|---|
| `actor_email` | Personal data. `actor_id` is enough |
| `actor_user_agent`, `actor_device_id`, `actor_location` | More personal data than "who did this?" needs. `login_attempts` has its own copies for fraud checks |
| `event_action` | The second half of `event_type` |
| `id` | `event_id` already identifies the row. How it stays unique on a hypertable is KAN-256 |
| `request_id` | `trace_id` does the same job |
| `error_message` | Free text, which can contain anything. `error_code` says why |
| `reviewed_at`, `reviewed_by`, `review_notes` | They need an `UPDATE`. A review is a new event, like `break_glass.reviewed` |
| `source_version` | Nobody sends it, and no question needs it |

Staff **reads** go to `data_access_log`, as decided in
[authorization-design.md](authorization-design.md#what-the-audit-entry-contains).
