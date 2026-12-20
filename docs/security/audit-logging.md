# Audit Logging

What the bank records about every important action, so that "who did this, when, and why?" always has an answer.

Sections: [The audit event](#the-audit-event) · [What must be audited](#what-must-be-audited) ·
[Nobody can change it](#nobody-can-change-it) · [Storage and retention](#storage-and-retention) ·
[Docs still to align](#docs-still-to-align)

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
- **Nothing changed** (a refused request, or one that failed at once): both are `null`. A transfer that fails *later* did
  change: its status went from `pending` to `failed`.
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
| `actor_user_agent`, `actor_device_id`, `actor_location` | More personal data than "who did this?" needs. For fraud checks, IAM has its own table, `login_audit` |
| `event_action` | The second half of `event_type` |
| `id` | `event_id` already identifies the row. How it stays unique on a hypertable is KAN-256 |
| `request_id` | `trace_id` does the same job |
| `error_message` | Free text, which can contain anything. `error_code` says why |
| `reviewed_at`, `reviewed_by`, `review_notes` | They need an `UPDATE`. A review is a new event, like `break_glass.reviewed` |
| `source_version` | Nobody sends it, and no question needs it |

### How it maps to `data_access_log`

Successful **reads** by staff go to `data_access_log`, as decided in
[authorization-design.md](authorization-design.md#what-the-audit-entry-contains). Everything else goes to `audit_events`: also *refused* reads,
because `data_access_log` has no column for the result, and `audit.viewed`, because there the resource is the log and not a customer.

| Column | From the event |
|---|---|
| `event_id`, `access_time` | `event_id`, `timestamp`. `access_time` loses `DEFAULT NOW()`, like `event_time` |
| `accessor_type`, `accessor_id`, `ip_address` | `actor.type` (always `staff`), `actor.id`, `actor.ip` |
| `data_type`, `resource_id` | `resource.type` (`user`, `account`, `transfer`, …), `resource.id` |
| `data_owner_id` | `resource.owner_id`, or each ID in `details.owner_ids` |
| `data_fields` | `details.fields`: names of fields, never values |
| `access_reason`, `ticket_reference` | `reason`, `ticket`. For break-glass: `'break_glass'` and the ticket from the token |
| `grant_id` | `details.grant_id`, only for break-glass |
| `trace_id` (new, instead of `request_id`) | `metadata.trace_id` |

- `accessor_role` goes away: the service doesn't know the role, and the permission already says that it is `staff`.
- **A list with several customers** (compliance opens the held transfers) is still one event. `resource.owner_id` is `null`, and `details.owner_ids`
  has each customer on that page. Audit writes **one row per customer**, so "who read customer X?" finds this read too.
- So `event_id` alone isn't unique here. The unique key is `event_id`, `data_owner_id` and `access_time` (the partition column).

---

## What must be audited

> **Every action that changes something is audited, whether it worked or not. So is every staff read of customer data, and
> every refused attempt to read somebody else's.**

How to read the table:

- **Written when**: **S** = success, **D** = denied, **F** = failed ([the difference](#fields)).
- **Before/after**: *new* = only `after`, because something was created. *name only* = the field's name with `"[redacted]"`.
- **Topic**: where the **S** event goes. *domain* is the service's normal topic, *audit* is `banking.audit.events`.
  **D and F always go to *audit***, except where the table says otherwise ([why](#how-events-reach-audit)).
- The number after an endpoint is its number in `docs/api/core-endpoints.md`.

### IAM (`banking.user.events`)

| Action | `event_type` | Written when | Before/after | Topic |
|---|---|---|---|---|
| Register, `POST /v1/auth/register` (1) | `user.created` | S, F (email already used; the client is never told) | new | domain |
| Email or phone verified | `user.verified` | S | Yes | domain |
| KYC level changed | `user.kyc_completed` | S, F | Yes | domain |
| Login, `POST /v1/auth/login` (2) and `mfa-verifications` (2a). S once, when the session is created. `details.step` says whether the password or the code was wrong | `user.logged_in` | S, D | No | domain |
| Locked after 5 wrong passwords | `user.locked` | S | No. `details.locked_until` | domain |
| Session ended: logout, logout-all, a reused refresh token, signed out by staff | `session.revoked` | S, D | No. `details.revoke_reason` | domain |
| Password reset requested | `user.password_reset_requested` | S | No | domain |
| Password changed or reset | `user.password_changed` | S, D | name only | domain |
| 2FA turned on or off | `user.2fa_enabled`, `user.2fa_disabled` | S, D | Yes | domain |
| Contact details changed | `user.contact_changed` | S, D, F | name only | domain |
| Customer suspended or reinstated | `user.suspended`, `user.reactivated` | S, D, F | Yes | domain |
| User closed | `user.closed` | S, D, F | Yes, with the role that was removed | domain |
| Staff user created or disabled | `staff.created`, `staff.disabled` | S, D, F | new / Yes | domain |
| Staff role or 2FA reset: proposed, rejected | `user.role_proposed`, `user.role_rejected`, `user.2fa_reset_proposed`, `user.2fa_reset_rejected` | S, D, F | No. `details` has the proposed role | domain |
| Staff role or 2FA reset: approved, so it takes effect | `user.role_changed`, `user.2fa_reset` | S, D, F | Yes. `details.proposed_by` | domain |
| [Break-glass](authorization-design.md#break-glass-access): each step | `break_glass.requested`, `.approved`, `.denied`, `.started`, `.ended`, `.reviewed` | S, D, F | No | domain |
| A customer's profile read by staff | `user.viewed` | S, D | No | audit |

`break_glass.denied` with `success` is a compliance officer who said no. `break_glass.approved` with `denied` is somebody
who tried to approve and may not.

### Account (`banking.account.events`)

| Action | `event_type` | Written when | Before/after | Topic |
|---|---|---|---|---|
| Open an account, `POST /v1/accounts` (3) | `account.created` | S, D, F | new | domain |
| Status change | `account.activated`, `.frozen`, `.unfrozen`, `.dormant`, `.closing`, `.closed` | S, D, F | Yes | domain |
| Holder added or removed | `account.holder_added`, `account.holder_removed` | S, D, F | Yes: the holder's user ID and holder role | domain |
| `primary` handed over | `account.primary_changed` | S, D, F | Yes | domain |
| Beneficiary added or removed | `beneficiary.added`, `beneficiary.removed` | S, D, F | new / No. Never the name or account number | domain |
| Account or balances read by staff, or a refused read by anyone | `account.viewed` | S (staff only), D | No. Never the balance | audit |

### Ledger (`banking.ledger.events`)

| Action | `event_type` | Written when | Before/after | Topic |
|---|---|---|---|---|
| Ledger account opened | `ledger_account.created` | S, F | new | domain |
| Journal entry posted | `journal.created` | S, F | new: type, amount, currency, transfer or payment ID | domain |
| Correction (reversal). It is a new entry, so the event has the same name | `journal.created` with `after.entry_type = "reversal"` and `after.reversal_of` | S, F | new. `reason` is required | domain |
| Hold placed, released or captured | `hold.created`, `hold.released`, `hold.captured` | S, F | new / Yes | domain |
| Daily reconciliation | `reconciliation.completed` | S, F (the books don't balance) | No. `details` has the number of differences | domain |

Only services call the Ledger, so the actor is a service or a job. The customer is found through `trace_id` and the transfer or payment ID.

### Transaction and Payment (`banking.transaction.events`, `banking.payment.events`)

| Action | `event_type` | Written when | Before/after | Topic |
|---|---|---|---|---|
| Create, `POST /v1/transfers` (8), `POST /v1/payments` (10) | `transfer.created`, `payment.created` | S, D, F | new | domain |
| Sent to review | `transfer.review_requested`, `payment.review_requested` | S | No: it was created as `pending_review`. `details.rules`, e.g. `["AR-1"]` | domain |
| Approved or rejected by compliance | `transfer.approved`, `.rejected`, `payment.approved`, `.rejected` | S, D, F | Yes | domain |
| Nobody decided within 72 h (the job) | `transfer.review_expired`, `payment.review_expired` | S | Yes | domain |
| Payment sent to the network | `payment.submitted` | S | Yes | domain |
| Completed | `transfer.completed`, `payment.settled` | S | Yes | domain |
| Failed after it was created | `transfer.failed`, `payment.failed` | F | Yes, `error_code` = `failure_reason` | **domain**: the transfer really did change |
| Scheduled transfer cancelled | `transfer.cancelled` | S, D, F | Yes | domain |
| Payment returned or refunded | `payment.returned`, `payment.refunded` | S | Yes | domain |
| Transfer, payment or history read by staff, or a refused read by anyone | `transfer.viewed`, `payment.viewed`, `transactions.viewed` | S (staff only), D | No | audit |

A rejected or expired review is itself the end of the transfer. There is no second `transfer.failed`.

### Notification, Audit and the gateway

| Service | Action | `event_type` | Written when | Before/after | Topic |
|---|---|---|---|---|---|
| Notification | Preferences changed. Switching off the security alerts is what a thief does first | `notification.preferences_changed` | S, D | Yes | audit |
| Notification | Device added or removed | `notification.device_added`, `.device_removed` | S, D | No. Never the push token | audit |
| Audit | **Somebody searched, read or exported the audit log** | `audit.viewed`, `audit.exported` | S, D | No. `details` has the filters and the number of results | none: written directly |
| Audit | Status of a compliance report or an investigation changed (designed with CTR and SAR, advanced pass) | `compliance.status_changed` | S, D, F | Yes | none: written directly |
| Audit | A month moved to cold storage, or old CTR/SAR records removed ([how](#how-a-month-leaves-the-database)) | `audit.month_archived`, `audit.records_removed` | S, F | No. `details` has the table, the month or the IDs, and the checksum | none: written directly |
| The service that was wrong | An earlier event was wrong ([how](#when-an-audit-event-is-wrong)) | `audit.corrected` | S | Yes: the wrong and the right values | audit |
| Gateway | Valid token, but not the permission for this route (`403`) | `route.refused` | D | No. `details` has the method and the route pattern | audit |

### Reads: staff always, customers never

- **Staff reading customer data is always recorded**, also when the read is allowed. There is no ownership check that could
  stop them, so the record is the only control. It finds the employee who looks up a neighbour. Reasons for normal
  support reads are KAN-257.
- **A customer reading their own data is not recorded.** It is their own data, so there is nothing to prove. It would be by far
  the largest part of the log, and would hide the rest.
- **A refused read is always recorded, for customers too.** One is a mistyped link. Five in a minute is somebody trying IDs.

One request is one event, also when it returns a list. Then `resource.id` is `null` and `resource.owner_id` says whose list it was
([several customers](#how-it-maps-to-data_access_log): `details.owner_ids`).

### What is not audited

| What | Why not | Where it is instead |
|---|---|---|
| Health checks and metrics | No person, no customer data, every few seconds | Nowhere |
| `429` responses | An attacker could fill the audit log with them. The result of an attack on a login *is* recorded: `user.locked` | Metrics |
| `400` responses | The request was malformed, so nobody decided anything | Application log |
| `401` for a missing or expired token | Normal every 15 minutes, and we don't know who it is | Application log, metrics |
| The customer's own successful reads | See above | Application log |
| `POST /v1/auth/refresh` that works | Not a new login: the same session continues. A *reused* token is recorded as `session.revoked` | `refresh_tokens` |
| A replayed answer (same `X-Idempotency-Key`) | Nothing happened the second time | Application log |
| Service-to-service reads (`GetUser`, `ValidateOwnership`, `GetBalance`) | Part of a request that is recorded itself | Traces, by `trace_id` |
| `balance.updated`, `transfer.processing` | The first has balances in it and repeats `journal.created`; the second is a step, not a result | Kafka only |
| Notifications sent, and read markers | Not evidence about money or access | Notification Service |
| An `admin` listing staff users | No customer data. Changes to staff are recorded | Application log |

### How events reach Audit

| | Way 1: the domain topic | Way 2: `banking.audit.events` |
|---|---|---|
| **For** | Something **changed**: an account was frozen, a transfer failed | **Nothing changed**, so no domain event exists: staff reads, refused actions, actions that failed at once |
| **Who reads it** | Audit, and others such as Notification | Only Audit |
| **How** | Outbox, in the same transaction as the change | Outbox, in its own short transaction |

**Why refused actions never go to a domain topic**: a refused transfer is `transfer.created` with `denied`. Notification reads
the domain topic and could tell the customer "your transfer was created". So domain topics have only things that happened.
The exception on purpose is Notification's own two events: no other service needs them, so they use way 2, but in the
same transaction as the change.

**One event serves everyone.** A domain event has the fields from [The audit event](#fields) plus what other consumers need. Audit
**copies only the fields it knows** and drops the rest. `user.created` contains an email for the welcome message; it must
not get into the log. An event without a required field goes to the dead letter queue, with an alert.

**Two special cases:**

- **Audit itself** writes its own events straight into its own table; for `audit.viewed`, before it returns the data. A trip through Kafka adds
  nothing. Writing this event doesn't create another one, so there is no endless loop.
- **The gateway** has no database and so no outbox. It sends `route.refused` directly to Kafka. If that fails, the event is
  lost and only the application log has it. The request is refused either way.

### If the event can't be saved

| Situation | What happens | Why |
|---|---|---|
| **Way 1**: a change, and the outbox row can't be written | Everything is rolled back → `503` `/problems/service-unavailable`. **No event, no change** | Otherwise money could move without a record |
| **Way 2**: a staff read | The order is: save the event, **then** return the data. Can't be saved → `503`, and no data. **No event, no access** | The same rule as for [break-glass](authorization-design.md#no-audit-entry-no-access), now for every staff read |
| **Way 2**: a refused or failed action | The answer stays the same (`403`, `422`, …). Error log with the `trace_id`, and an alert | There is nothing to roll back. Changing the answer wouldn't bring the event back |
| **Both**: saved in the outbox, but Kafka or Audit is down | The customer notices nothing. The event waits and arrives later, with the time of the action | That is what the outbox is for |
| **Both**: it arrives twice | Stored once, by `event_id` (KAN-256) | The outbox delivers *at least* once |

**So v1 can lose an event only about something that did *not* happen**: a refused or failed action, including `route.refused`.
A change or a staff read is never without its event.

For a `409` or `422`, the event goes into the same short transaction that stores the answer for the idempotency key
(`docs/patterns/idempotency.md`).

### Questions an auditor asks

| Question | Event | Where in it |
|---|---|---|
| Who changed this user's role? | `user.role_changed` | `actor.id` approved it, `details.proposed_by` proposed it; `before` and `after` have the roles |
| Who looked at this customer's account in December? | `account.viewed` | `actor.id`, searched by `resource.owner_id` and time |
| Who released this 15,000 USD transfer, and why was it stopped? | `transfer.approved`, `transfer.review_requested` | `actor.id` and `reason`; `details.rules` |
| Did anybody try to open accounts that aren't theirs? | `account.viewed` with `denied` | Many events with the same `actor.id` |
| Who has read the audit log? | `audit.viewed` | `actor.id`, `details` |

### Names that change in older docs

| Old name | Now | Why |
|---|---|---|
| `user.login_success`, `user.login_failed` | `user.logged_in` with `success` or `denied` | The name says what was tried; the result is a field |
| `transaction.initiated`, `.completed`, `.failed` | `transfer.created`, `.completed`, `.failed` | The resource is called `transfer` in the API |
| `payment.initiated`, `payment.completed` | `payment.created`, `payment.settled` | The same, and `settled` is the status in the API |
| `transaction.reversed` | `journal.created` with `reversal_of` | A correction is a new journal entry |

Notification listens to `transaction.completed` today, so its list changes in the same step.

---

## Nobody can change it

Two goals that are easy to mix up:

- **Prevent**: the change is refused. Rights, triggers and WORM storage do this.
- **Notice**: the change happens, but we can prove it afterwards. A hash chain does *only* this.

### The options

| Option | The application | A database administrator (owner or superuser) | Someone with the server | Cost |
|---|---|---|---|---|
| **Rights** (`GRANT` / `REVOKE`) ✅ v1 | **Stopped**, if it doesn't own the table | Not stopped: an owner can give itself every right back, and a superuser isn't checked at all | Not stopped | Almost none: two roles, no work at run time |
| **A trigger** that refuses changes | Stopped | Stops a mistake, not a decision: the owner can switch the trigger off. A trigger for each row also doesn't see a `TRUNCATE` | Not stopped | A little: code to maintain, and it gets in the way when old data is removed |
| **Hash chain**: each row contains the hash of the row before it | Not stopped, but noticed | Not stopped. **Noticed only if the newest hash is also kept somewhere else**; otherwise they calculate the whole chain again | The same | Medium: rows must be written one after the other, and a job must check the chain |
| **WORM storage** (S3 Object Lock, compliance mode) | Stopped | Stopped: nobody can delete before the date, not even the account's root user | Stopped for the copy in S3, which is on another system | High: a second store, a delay before the copy exists, and a mistake can't be removed either |

### The choice for v1: rights, with two roles

| Role | Used by | May | Must never |
|---|---|---|---|
| **`audit_owner`** | Only the migrations (Flyway), as a separate step before the service starts. Later also the job that removes old partitions | Owns `audit_db` and every table in it | Be used by the running service. Its password isn't in the service's configuration or in its Vault path |
| **`audit_app`** | The running Audit Service | The rights below, nothing else | Own anything, be a member of `audit_owner`, or be a superuser |

**The rights of `audit_app`:**

| Table | `SELECT` | `INSERT` | `UPDATE` | `DELETE` | `TRUNCATE` |
|---|---|---|---|---|---|
| `audit_events`, `data_access_log` (**evidence**) | ✅ | ✅ | — | — | — |
| `compliance_events`, `suspicious_activities`, `generated_reports` (**work**: their status changes) | ✅ | ✅ | ✅ | — | — |
| `report_definitions`, `retention_policies` (settings, changed by a migration) | ✅ | — | — | — | — |

Once, as superuser:

```sql
CREATE ROLE audit_owner LOGIN PASSWORD '…';
CREATE ROLE audit_app   LOGIN PASSWORD '…';
CREATE DATABASE audit_db OWNER audit_owner;
REVOKE ALL ON DATABASE audit_db FROM PUBLIC;
GRANT CONNECT ON DATABASE audit_db TO audit_app;
```

In a migration, as `audit_owner`:

```sql
GRANT USAGE ON SCHEMA public TO audit_app;
GRANT SELECT, INSERT ON audit_events, data_access_log TO audit_app;
GRANT SELECT, INSERT, UPDATE ON compliance_events, suspicious_activities, generated_reports TO audit_app;
GRANT SELECT ON report_definitions, retention_policies TO audit_app;
```

- **There is no `REVOKE` for the tables.** A new role has no rights, so we give only what is needed. A new table is closed until a
  migration opens it.
- **The service needs no `UPDATE` on the evidence.** An event that arrives twice is skipped with `ON CONFLICT DO NOTHING`, which works
  with `SELECT` and `INSERT`. A review is a new event.
- **`UPDATE` on the work tables is safe**, because each change of status is an event too. The evidence stays in `audit_events`.

**Why rights and not a trigger?** The same decision as for the Ledger (migration V004): nothing to run and nothing to
switch off. Against the application, a trigger adds nothing. Against an owner who wants to change something, it doesn't help.

**Why not the roadmap's way?** Day 61 has `REVOKE UPDATE, DELETE … FROM audit_user` and two rules with `DO INSTEAD NOTHING`:

- Today `audit_user` **owns** `audit_db`, so it would own the tables too. It could give itself the rights back, and `TRUNCATE` isn't even mentioned.
- The rules make a forbidden `DELETE` answer `DELETE 0`, without an error. The bug stays hidden. It must fail loudly.

### Tried out

In a throwaway `postgres:15-alpine` (15.19), with a small table `audit_lab` owned by `audit_owner`:

| Round | As | Command | Result |
|---|---|---|---|
| **1. Rights taken from the owner** | `audit_owner`, after `REVOKE UPDATE, DELETE … FROM audit_owner` | `UPDATE`, `DELETE` | Refused: `permission denied for table audit_lab` |
| | | `TRUNCATE` | ❌ **Works**: the table is empty |
| | | `GRANT UPDATE … TO audit_owner`, then `UPDATE` | ❌ **Works**: `UPDATE 1`, the row is changed |
| **2. A role that isn't the owner** | `audit_app`, with only `SELECT` and `INSERT` | `INSERT`, `SELECT` | Works, as it should |
| | | `UPDATE`, `DELETE`, `TRUNCATE` | Refused: `permission denied for table audit_lab` |
| | | `DROP TABLE` | Refused: `must be owner of table audit_lab` |
| | | `GRANT UPDATE … TO audit_app`, then `UPDATE` | Only a warning, `no privileges were granted`; the `UPDATE` is still refused |

**Why round 1 failed**: the owner can always give itself a right back, and `TRUNCATE` is a separate right that the `REVOKE` didn't name.

### What stops it?

| What happens | What stops it in v1 |
|---|---|
| A bug in the Audit Service runs an `UPDATE` | **The database**: `permission denied for table audit_events`. The service logs an error and raises an alert |
| An attacker has the password of `audit_app` | **Changing and deleting: the database**, as above. But **nothing stops** them from *reading* the log or *adding* false events. They can't hide what is really there. Then: a new password (`secret-rotation.md`) |
| An administrator deletes a row | **Nothing yet, and nobody would notice** |
| Someone with the server changes the database files | **Nothing yet, and nobody would notice** |

**What v1 does not protect against**: whoever has `audit_owner`, the superuser or the server can change the log without a trace. Day 62
(hash chain, with a signed daily hash in a *separate* store) makes that **noticeable**, but not impossible. Only WORM storage, in the
advanced pass, keeps a copy that they can't touch. Even a hash chain doesn't notice a false event that was *added* at the end.

Until then, few people have the password of `audit_owner`, and no running service has it.

### When an audit event is wrong

For example, a bug in the Transaction Service wrote the wrong currency.

1. The wrong event **stays**. Nobody edits it, not even to help.
2. The service that wrote it sends a **new** event, `audit.corrected`, in the same release that fixes the bug:
   `resource.type = "audit_event"`, `resource.id` = the `event_id` of the wrong event, `before` = the wrong values, `after` = the right ones,
   and `reason` and `ticket`, which are both required here.
3. A search that finds an event also shows its corrections. Both stay visible: what we wrote first, and what is right.

There is no endpoint and no permission for this, on purpose. Otherwise `compliance` or an `admin` could "correct" the record of their
own actions.

**One case can't be solved like this**: something that should never have been in the log, such as a password. A new event doesn't
remove it. A secret is changed at once, so that the logged value is worthless. Removing personal data is part of GDPR erasure
(Day 63 and the advanced pass). The real protection is the [allow-list](#before-and-after) that keeps it out.

---

## Storage and retention

### Where an event is kept

**Two places, not three.** The roadmap moves data from PostgreSQL to TimescaleDB after 90 days. But TimescaleDB is an extension *of*
PostgreSQL, so that would move data from a database to itself.

| Place | What | How long | Who can read it |
|---|---|---|---|
| **Hot**: `audit_db`, normal PostgreSQL tables with one partition per month | Every new event | **13 full months** after the end of its month | The Audit Service, in seconds |
| **Cold**: object storage (S3 or compatible), one encrypted file per table and month | Months that left the database | Until the total time in the next table is over | Nobody directly. A month is loaded into a separate table when somebody asks |

- **Why 13 months?** PCI DSS wants 12 months in total and the latest 3 at once. With 13, a whole year is always searchable, also
  in the middle of a month. One rule covers both.
- **Why no TimescaleDB in v1?** Monthly partitions are part of PostgreSQL, and our image (`postgres:15-alpine`) doesn't have the extension.
  Compression and automatic statistics are for the advanced pass.
- **Elasticsearch isn't a place to keep evidence.** If it comes later, it is a copy for searching, with the same end date.
- **Kafka isn't either.** A topic only has to keep events until Audit has read them.

### How long

The time counts from the action, except where the table says otherwise.

| Record type | Table | In the database | In total | Reason | Law or choice? |
|---|---|---|---|---|---|
| **Money**: transfers, payments, journal entries, holds | `audit_events` | 13 months | **7 years** | US bank records: 5 years (BSA, 31 CFR 1010.430(d)). The 2 extra years: see below | 5 years **law**, 7 **our choice** |
| **Security**: logins, locks, sessions, passwords, roles | `audit_events` | 13 months | **7 years** | At least 12 months, the latest 3 at once (PCI DSS 10.5.1). Longer, because a disputed transfer needs the login that belongs to it (`session_id`) | 12 months **standard**, 7 years **our choice** |
| **Break-glass**: the grant, from request to review | `audit_events` | 13 months | **7 years** | It explains the reads below, so it must never be gone before them | **Our choice** |
| **Use of the audit log**, and corrections | `audit_events` | 13 months | **7 years** | Same table | **Our choice** |
| **Staff reads** of customer data, also during break-glass | `data_access_log` | 13 months | **5 years** | Complaints about a nosy employee can come late. But it is also a log about employees and customers, so not longer than needed. PCI DSS 10.5.1 if card data is involved | 12 months **standard**, 5 years **our choice** |
| **CTR** records | `compliance_events`, `generated_reports` | The whole time | **7 years from the report** | 5 years from the date of the report (31 CFR 1010.306(a)(2)) | 5 years **law**, 7 **our choice** |
| **SAR** records with their supporting documents, also a decision *not* to file | `compliance_events`, `suspicious_activities`, `generated_reports` | The whole time | **7 years from filing**, or from the decision | 5 years from the date of *filing* (31 CFR 1020.320(d)) | 5 years **law** for a filed SAR, the rest **our choice** |

- **Why 7 years for events, if the law says 5?** The documents behind a SAR must be kept for 5 years from the *filing*, not from the
  action. A SAR filed 18 months after a transfer needs that transfer's event for 6½ years. With 7 years there is room for 2.
  If the activity is older than that, the case needs its own copy (legal hold, advanced pass).
- **One table, one time.** Whole months are removed, so all events in `audit_events` live equally long.
- **CTR and SAR records stay in the database**: there are few, their status changes, and a deadline may be running.
- **"7 years because of SOX" is not our reason.** The 7 years in 17 CFR 210.2-06 are for the *external accountant's* audit papers. Many
  banks still choose 7.
- **"For ever, to be safe" is not allowed either.** GDPR Article 5(1)(e): personal data not longer than needed. IDs and IP addresses are personal data.

**Checked**: the four US rules, in the text published by Cornell LII (December 2026). **Only from secondary sources**: PCI DSS 10.5.1.
**Not checked**: the rules of other countries. A lawyer decides the final numbers, not this doc.

### How a month leaves the database

`audit_app` may not delete, and that stays so. A separate scheduled job, `audit-service/retention-job`, does it as **`audit_owner`**. It
isn't part of the running service and gets the password only when it starts.

Once a month, for each partition that is older than 13 full months:

1. **Export** the month to one encrypted file, with the number of rows and a SHA-256 checksum.
2. **Read the file back** and compare both. If they differ, stop and raise an alert. Nothing is removed.
3. **In one transaction**: save the event `audit.month_archived` (table, month, rows, checksum, end date of the file) and drop the partition.
   Never a `DELETE` of single rows. `lock_timeout` is **5 seconds**: if the lock isn't free, the job gives up and tries again an hour later.

Other rules:

- **Why the `lock_timeout`?** Dropping a partition locks the whole table. While the job waits behind a long search, every new `INSERT` waits behind
  the job. Tried out: without the timeout, an `INSERT` into another month hung; with it, the `INSERT` worked at once.
- **The end**: the storage removes the file by itself on its end date (a lifecycle rule per table). `audit.month_archived` still says what was
  in it and why it is gone.
- **CTR and SAR records**: the same job deletes the ones whose time is over, and saves `audit.records_removed` with their IDs in the same transaction.
- **The job's storage account** may add files, but not delete them or remove old versions (versioning is on). Without Object Lock, the
  administrator of the storage still can: the same open point as in [What stops it?](#what-stops-it).
- **The same job creates the partitions for the next 3 months.** Without a partition, PostgreSQL refuses the `INSERT`, and no event could be
  stored. An alert fires if next month's partition is missing.
- **If the job doesn't run, nothing is lost.** Data stays longer than planned. An alert fires after 7 days.
- **During an investigation or a court case**, compliance asks for the job and the lifecycle rule to be switched off. A real legal hold for
  one customer is in the advanced pass.

The roadmap (Day 63) says "archive, never delete". That is right for the step from hot to cold. At the end of the total time, we do remove.

### An auditor asks

| Question | Where | How fast |
|---|---|---|
| "Show me a login from **4 months** ago" | `audit_db`, `audit_events`: `user.logged_in`, by `resource_owner_id` and `event_time` | **Seconds**, with a normal search |
| "… from **3 years** ago" | The file of that month | **One working day** (our target, not tested): load the month into a separate table, compare the checksum, search |
| "… from **8 years** ago" | Gone, on purpose | At once: this table is the answer, and `audit.month_archived` was itself kept for 7 years |

---

## Docs still to align

Done on Day 15: `docs/services/audit/overview.md` says that this doc wins and has the right CTR rule. `docs/architecture/event-driven-architecture.md`
says what `banking.audit.events` is for. Left for the days that build each part:

**Day 61 — tables and consumer** (`docs/services/audit/overview.md`, `learning/ENTERPRISE_ROADMAP.md`):

- `audit_events`: the changes in [How it maps](#how-it-maps-to-audit_events). `event_time` without a default, the new lists for `actor_type` and
  `outcome`, and the columns that go away. `reviewed_at`, `reviewed_by` and `review_notes` are among them, because they need an `UPDATE`.
- `event_id` stays unique on a partitioned table: KAN-256. It is the same problem with normal partitions as with TimescaleDB.
- `data_access_log`: the changes in [the second mapping](#how-it-maps-to-data_access_log), and monthly partitions too.
- No `login_attempts` table. No TimescaleDB: monthly partitions instead of `create_hypertable`, a normal query instead of the continuous aggregate.
- **Two roles**: `infrastructure/docker/init-scripts/postgres/01-create-databases.sh`, `compose.yml`, `.env.example` and Vault have only `audit_user`, who
  **owns** `audit_db`. It becomes `audit_owner` and `audit_app`. The same in `docker-setup.md` and `step-by-step-guide.md`.
- The roadmap's `REVOKE UPDATE, DELETE … FROM audit_user` isn't enough while `audit_user` is the owner ([tried out](#tried-out)), and its two
  `DO INSTEAD NOTHING` rules go away. Its table `audit_log` is our `audit_events`.
- The consumer's `topicPattern` `banking\..*\.events` also matches `banking.dlq.user.events`: Audit would read its own failed events again. Use a
  list of the seven topics.
- A dead letter topic for Audit, with an alert.

**Day 62 — hash chain**: the signed daily hash goes to a store that `audit_owner` can't write to. The chain must survive a dropped month: the
last hash of the month goes into `audit.month_archived`.

**Day 63 — reports and retention**:

- `retention_policies`: the numbers from [How long](#how-long) instead of 7, 1 and 5 years, and the two places.
- The retention job, its alerts and the bucket with its lifecycle rules.
- CTR: only for **cash**, **more than** 10,000 USD, all deposits (or all withdrawals) of one business day added together. `RiskScorer` uses `>= 10000` for every
  transaction. That is a risk signal, not a CTR, and the constant needs another name.

**IAM days**: `login_audit` keeps the device and the email for fraud checks. It needs its own, short time (proposal: 90 days).

**Other tickets**: reasons for normal staff reads (KAN-257).
