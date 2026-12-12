# Authorization Design

Who may do what, in all 8 services. `docs/security/jwt-design.md` answers "who is calling, and how
strongly did they log in?"; this doc answers "may they do **this**?".

Sections: [Roles](#roles) · [Permissions](#permissions) ·
[Role → permission matrix](#role--permission-matrix) · [Object-level rule](#object-level-rule)

---

## Roles

A role is a **job**, not a person and not a product. IAM stores it and turns it into permissions;
no other service ever sees a role name.

| Role | Who has it | What it is for | Must never |
|---|---|---|---|
| `customer` | Everyone who registers (`POST /v1/auth/register`). The default role | Their own money: open accounts, read them, transfer, pay | Reach anything belonging to another customer, or any staff operation |
| `support` | Customer support agents | Answer "where is my transfer?": read a customer's profile, accounts and history; sign a customer out when a phone is stolen | Move money, freeze an account, suspend a user, approve a transfer, or change a customer's contact details |
| `compliance` | Fraud and compliance officers | Stop harm and decide on risk: freeze accounts, suspend users, approve held transfers, read the audit trail | Start a transfer or payment, manage staff or roles, or change an audit event |
| `admin` | A few platform administrators | Manage staff: create and disable staff users, assign their role | Move money, approve a transfer, read customer data in daily work, or change their **own** role |

**`admin` is the narrowest staff role for customer data, on purpose.** The roadmap gives admin "all
accounts, all operations". That breaks least privilege: one phished admin could empty accounts,
and then approve their own transfers. Here the admin decides *who is staff*, and can't use that
to touch money. When an admin really needs customer data in an emergency, they ask for
break-glass access: temporary, approved by someone else and audited.

### Rules for staff

1. **One role per user.** Two roles on one person would undo the split above: `admin` +
   `compliance` could create a colleague and approve that colleague's work. Someone who changes
   job gets the new role *instead of* the old one.
2. **A staff user is never a customer.** An employee who banks here has two separate users, with
   different emails. Otherwise a support agent's own transfers would run on a staff login.
3. **Staff always need `aal2`**, for reads too. A customer's stolen password exposes one
   customer; a support agent's exposes all of them.
4. **Staff roles are only assigned by an `admin`**, never through registration, and never to
   themselves.

### What happened to the old role names

`docs/security/security-overview.md` and the IAM overview list `user`, `premium` and `business`.
The test for each one: does it allow a different **kind** of action, or only a different **number**?

| Old name | Now | Why |
|---|---|---|
| `user` | `customer` | Same thing, clearer name: staff are users too (rows in IAM's `users`) |
| `premium` | Not a role | A premium customer does the same actions with higher limits. That is a number, checked by the limit rules. The product already exists as the account type `premium_checking` |
| `business` | Not a role | A business account has the same actions too, and exists as the account type `business`. Several people sharing one business account with different rights is a question about *that account*, not about the user, and is advanced work |

### Services are not roles

When the Transaction Service calls the Ledger, no role is involved: the caller is a service, not
a person. Operations that only another service may call are marked "service only", and no
human role gets them, `admin` included.

---

## Permissions

A permission is one allowed action, written **`resource:action`**. The resource is the plural name
from the API path (`accounts`, `transfers`); the action is a verb, lower-case, with hyphens.

### Customer permissions

Exactly the scopes from `docs/security/jwt-design.md` ([Scopes](jwt-design.md#scopes)), where each
one is mapped to its endpoints. All of them mean **the caller's own data only**.

| Permission | Allows |
|---|---|
| `profile:read` | Read their own profile |
| `accounts:read` | List and read their own accounts and balances |
| `accounts:write` | Open an account in their own name, and later close it |
| `transactions:read` | Read the history of their own accounts |
| `transfers:read` | Read their own transfers |
| `transfers:write` | Transfer from their own account |
| `payments:read` | Read their own payments |
| `payments:write` | Pay from their own account |

### Staff permissions

| Permission | Allows | Role |
|---|---|---|
| `users:read-any` | Read any customer's profile | `support`, `compliance` |
| `accounts:read-any` | Read any customer's accounts and balances (account numbers stay masked) | `support`, `compliance` |
| `transactions:read-any` | Read any account's history | `support`, `compliance` |
| `transfers:read-any` | Read any transfer | `support`, `compliance` |
| `payments:read-any` | Read any payment | `support`, `compliance` |
| `sessions:revoke-any` | Sign a customer out everywhere (stolen phone) | `support`, `compliance` |
| `accounts:freeze` | Freeze and unfreeze an account | `compliance` |
| `users:suspend` | Suspend and reinstate a customer (the fraud lock in `jwt-design.md`) | `compliance` |
| `transfers:approve` | Approve or reject a transfer held for review | `compliance` |
| `audit:read` | Read audit events. Reading them is audited too | `compliance` |
| `staff:read` | List staff users and their roles | `admin` |
| `staff:manage` | Create and disable staff users, assign their role | `admin` |

No staff role has `transfers:write`, `payments:write` or `accounts:write`: staff never act with a
customer's money, not even "to help".

A permission is added here first, then used in code. If an action isn't in these tables, nobody
may do it.

### `read` and `read-any` are different permissions

`accounts:read` means "read accounts **I hold**"; the service then checks that the caller holds
this one. `accounts:read-any` means "read **any** customer's account", with no ownership check and
an audit entry instead.

If both were called `accounts:read`, the service couldn't tell a customer from a support agent.
It would have to look at the role, or skip the ownership check for everyone who has the
permission, which lets every customer read every account. With two names the mistake is harder
to make, and a code search for `read-any` finds every place where ownership is skipped.

Compare permissions as **whole strings**. A check such as `startsWith("accounts:read")` also
matches `accounts:read-any`. Spring's `hasAuthority("SCOPE_accounts:read")` is exact, so it is safe.

### From role to token

1. **IAM stores** user → role → permissions.
2. **At login and at every refresh**, IAM loads the permissions of the user's *current* role and
   writes them into the token's `scope` claim.
3. **Services check `scope` only.** There is no `roles` claim
   ([why](jwt-design.md#claims-we-leave-out-and-why)), so renaming or splitting a role changes
   IAM's data and no other service.

A token already issued keeps its scopes until it expires (≤ 16 min with clock skew). That is too
long for someone who was just dismissed, so **changing or removing a staff role also revokes all
of that user's sessions**, which stops their tokens within about 5 s
([Logout and revocation](jwt-design.md#logout-and-revocation)).

---

## Role → permission matrix

**Anything not listed here is denied**, for every role and every service. A new endpoint is
closed until it has a row.

How to read a cell:

| Cell | Meaning |
|---|---|
| `own` | Allowed on the caller's own data only. The service checks ownership on top of the permission |
| `any` | Allowed on any customer's data. No ownership check, always an audit entry |
| `staff` | Allowed on staff users, not on customers |
| `public` | No token needed |
| `—` | Denied |
| A service name, in "Service only" | Only that service may call it (gRPC or Kafka). No human role can |

The number after an endpoint is its number in `docs/api/core-endpoints.md`. Rows marked † are
planned: their contract isn't designed yet, but who may use them is decided here.

| Service | Operation | Permission | `customer` | `support` | `compliance` | `admin` | Service only |
|---|---|---|---|---|---|---|---|
| **API Gateway** | Pass a request to a public route (`/v1/auth/**` except logout-all) | none | `public` | `public` | `public` | `public` | — |
| **API Gateway** | Pass a request to any other route: valid token **and** the route's permission | the route's | `own` | `any` | `any` | `staff` | — |
| **API Gateway** | Read metrics (not routed from outside) | none | — | — | — | — | Prometheus |
| **IAM** | `POST /v1/auth/register` (1); always creates a `customer` | none | `public` | — | — | — | — |
| **IAM** | `POST /v1/auth/login` (2), `mfa-verifications` (2a), `refresh`, `logout` | none | `public` | `public` | `public` | `public` | — |
| **IAM** | `POST /v1/auth/logout-all` | any valid token | `own` | `own` | `own` | `own` | — |
| **IAM** | `GET /v1/users/me` | `profile:read` | `own` | — | — | — | — |
| **IAM** | Change own contact details † | `profile:write` | `own` | — | — | — | — |
| **IAM** | Read a customer's profile † | `users:read-any` | — | `any` | `any` | — | — |
| **IAM** | Sign a customer out everywhere † | `sessions:revoke-any` | — | `any` | `any` | — | — |
| **IAM** | Suspend or reinstate a customer † | `users:suspend` | — | — | `any` | — | — |
| **IAM** | List staff users and roles † | `staff:read` | — | — | — | `staff` | — |
| **IAM** | Create or disable staff, assign a role (never their own) † | `staff:manage` | — | — | — | `staff` | — |
| **IAM** | gRPC `GetUser` (KYC level, status) | none | — | — | — | — | Account, Payment |
| **Account** | `POST /v1/accounts` (3) | `accounts:write` | `own` | — | — | — | — |
| **Account** | `GET /v1/accounts` (4), `GET /v1/accounts/{account_id}` (5) | `accounts:read` | `own` | — | — | — | — |
| **Account** | `GET /v1/accounts/{account_id}/balances` (6) | `accounts:read` | `own` | — | — | — | — |
| **Account** | Close an account † | `accounts:write` | `own` | — | — | — | — |
| **Account** | List, add or remove beneficiaries † | `beneficiaries:read`, `beneficiaries:write` | `own` | — | — | — | — |
| **Account** | Read any customer's accounts and balances † | `accounts:read-any` | — | `any` | `any` | — | — |
| **Account** | Freeze or unfreeze an account † | `accounts:freeze` | — | — | `any` | — | — |
| **Account** | gRPC `ValidateOwnership` | none | — | — | — | — | Transaction, Payment |
| **Ledger** | gRPC `GetBalance` | none | — | — | — | — | Account, Transaction, Payment |
| **Ledger** | Open a ledger account | none | — | — | — | — | Account |
| **Ledger** | Create, release or capture a hold | none | — | — | — | — | Transaction, Payment |
| **Ledger** | gRPC `CreateJournalEntry` (a correction is a new, reversing entry) | none | — | — | — | — | Transaction, Payment |
| **Ledger** | Edit or delete a posted journal line | none | — | — | — | — | — |
| **Transaction** | `GET /v1/accounts/{account_id}/transactions` (7) | `transactions:read` | `own` | — | — | — | — |
| **Transaction** | `POST /v1/transfers` (8) | `transfers:write` | `own` | — | — | — | — |
| **Transaction** | `GET /v1/transfers/{transfer_id}` (9) | `transfers:read` | `own` | — | — | — | — |
| **Transaction** | Read any account's history † | `transactions:read-any` | — | `any` | `any` | — | — |
| **Transaction** | Read any transfer † | `transfers:read-any` | — | `any` | `any` | — | — |
| **Transaction** | Approve or reject a held transfer † | `transfers:approve` | — | — | `any` | — | — |
| **Payment** | `POST /v1/payments` (10) | `payments:write` | `own` | — | — | — | — |
| **Payment** | `GET /v1/payments/{payment_id}` | `payments:read` | `own` | — | — | — | — |
| **Payment** | Read any payment † | `payments:read-any` | — | `any` | `any` | — | — |
| **Notification** | Read own notifications and preferences † | `notifications:read` | `own` | — | — | — | — |
| **Notification** | Change preferences, devices, read markers † | `notifications:write` | `own` | — | — | — | — |
| **Notification** | Send a notification (from a Kafka event or the internal call) | none | — | — | — | — | IAM, Account, Transaction, Payment |
| **Audit** | Search and read audit events † | `audit:read` | — | — | `any` | — | — |
| **Audit** | Write an audit event (from Kafka) | none | — | — | — | — | Every service |
| **Audit** | Edit or delete an audit event | none | — | — | — | — | — |

### Reading the columns

- **`customer`**: only `own`, everywhere. The permission alone is never enough: the service also
  checks that this account, transfer or payment is theirs.
- **`support`**: reads, plus one action, signing a customer out. Nothing here touches money.
- **`compliance`**: the same reads, plus the stops (freeze, suspend) and the decision on held
  transfers. It can't *start* a transfer, so it can never approve its own.
- **`admin`**: staff management only. No transfer, no payment, no customer data.
- **Two rows are `—` in every column**, services included: nobody edits journal lines or audit
  events. For the Ledger the database enforces it: `LEDGER_APP` has no `UPDATE` or `DELETE` on
  journal tables (migration V004). The schema owner `LEDGER` still could; a trigger that stops
  the owner too is advanced work (KAN-194). The Audit tables need the same grants when they are built.

### What the gateway checks and what it leaves to the service

The gateway checks the token and the permission of the route. It can't check `own`: whether an
account belongs to the caller is in the Account Service's database. So the gateway is the first
check, never the only one, and **every service checks the permission again** for its own
endpoints. If a route is misconfigured, the service still refuses.

### Planned permissions

The matrix needs five customer permissions that no v1 endpoint uses yet: `profile:write`,
`beneficiaries:read`, `beneficiaries:write`, `notifications:read` and `notifications:write`. They are
**not issued in tokens yet**. Each joins the customer table above and the scope table in
`jwt-design.md` when its endpoint is designed, so tokens don't grow for nothing. Changing contact
details and adding a beneficiary will also need `aal2`: both change where money can go.

---

## Object-level rule

> **A customer can reach an account only if `account_holders` has a live row (`removed_at IS NULL`)
> for that account and the token's `sub`. Everything that belongs to an account follows the same rule.**

A permission says *what kind* of call is allowed; this rule says *which* account. Without it, any
customer could change the ID in `GET /v1/accounts/{account_id}` and read someone else's money. That is
broken object level authorization, number 1 in the OWASP API Security Top 10 (2023).

### Why `account_holders`, not `accounts.user_id`

The owner is stored in two places: `accounts.user_id` (V001) and the `primary` row in
`account_holders` (V002). Only one can decide access.

- `accounts.user_id` holds **one** user, so a joint holder would get `404` on their own account.
- `account_holders` knows every holder, their role, and when they were removed.

So `account_holders` decides. `accounts.user_id` only records the customer who opened the account,
and is **never used for authorization**. This means `POST /v1/accounts` must insert the account
and its `primary` row in **one transaction**, or the customer can't see the account they just opened.

### What each holder may do

| Role in `account_holders` | Read account, balances, history | Move money out | Close the account |
|---|---|---|---|
| `primary` | ✅ | ✅ | ✅ |
| `holder` (joint) | ✅ | ✅ | — |
| `authorized_user` | ✅ | — | — |
| Removed (`removed_at` set) or no row | — | — | — |

`authorized_user` is read-only in v1. There are no per-person spending limits yet, so letting them
move money would mean *all* the money. Giving more later is easy; taking it back is not.

These are roles **on one account**. They have nothing to do with the roles in [Roles](#roles): the same
`customer` can be `primary` on one account and `authorized_user` on another.

### The check is part of the query

```sql
SELECT a.*, h.role AS holder_role
FROM accounts a
JOIN account_holders h ON h.account_id = a.id
WHERE a.id = :account_id
  AND a.deleted_at IS NULL
  AND h.user_id = :sub          -- from the token, never from the request
  AND h.removed_at IS NULL;
```

No row → `404`. "Doesn't exist" and "not yours" are the same empty result, so the code can't
accidentally answer them differently, and there is no separate `if` to forget. Loading the account
by ID first and comparing afterwards has both problems.

`GET /v1/accounts` uses the same join without `a.id`, so joint accounts appear in the list too.

### Where the check runs

| Data | Owning service | Rule |
|---|---|---|
| Account, balances (5, 6) | Account | The query above. For balances it runs **before** the Ledger is called: the Ledger doesn't know who owns an account |
| Account history (7) | Transaction | gRPC `ValidateOwnership(account_id, sub)` to Account; any live holder |
| New transfer (8), new payment (10) | Transaction, Payment | `ValidateOwnership` on `from_account_id`; role must be `primary` or `holder`. For a transfer's `to_account_id`, any live holder |
| One transfer (9), one payment | Transaction, Payment | Load it, then `ValidateOwnership` on its **source account**; any live holder |
| Beneficiaries | Account | They belong to a person, not to an account: `beneficiaries.user_id = :sub` in the query |
| Notifications, preferences, devices | Notification | `user_id = :sub` in the query |
| Profile | IAM | `users.id = :sub`; the path has no ID to change (`/v1/users/me`) |

**A transfer follows its source account, not the person who made it.** A joint holder sees the
transfer in the account's history, so opening it must work too. And someone removed from the
account stops seeing its transfers, including the ones they made.

**Staff don't go through this rule.** Their `…:read-any` calls use separate back-office endpoints with
their own queries and an audit entry. There is no "or is staff" inside the customer query: that is
how an ownership check ends up skipped for everyone.

### When the check fails

| Situation | Answer |
|---|---|
| No live holder row: a stranger, a removed holder, or an unknown ID | `404` `/problems/resource-not-found`, the same body in all three cases |
| Live row, but the role is too low (`authorized_user` starts a transfer) | `403` `/problems/insufficient-permissions`. Nothing is leaked: they can already see this account |
| The Account Service doesn't answer (timeout, circuit breaker open) | `503` `/problems/service-unavailable` with `Retry-After`. **Fail closed**, for reads too: "I couldn't check" is never "yes" |

A "yes" from `ValidateOwnership` is not cached in v1. A cached one would let a removed holder keep
moving money until it expired.

### Three cases

`GET /v1/accounts/{account_id}`, with a valid token that has `accounts:read`:

| Caller | Holder row | Status |
|---|---|---|
| The owner | `primary`, live | `200` |
| A stranger | none | `404` |
| A removed joint holder | `holder`, `removed_at` set | `404` |

A live joint holder gets `200`; with `accounts.user_id = sub` they would have got `404`. The query was
run for all four callers on PostgreSQL 15 with migrations V001 and V002.

### To fix on the service days

- **`ValidateOwnership`** (Account overview): the answer has `is_owner`, which is misleading for an
  `authorized_user`. Return the holder role, or "none". `shared/proto` has no Account contract yet,
  so this is free to change.
- **Account overview**: `account_holders.permissions` (JSONB) isn't in V002; the role replaces it.
  `existsByAccountIdAndUserId` and `hasPermission` don't filter `removed_at`, so a removed holder still passes
  (KAN-186).
- **Exactly one live `primary` per account** isn't enforced yet (KAN-179).
