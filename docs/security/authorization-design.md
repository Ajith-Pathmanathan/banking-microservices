# Authorization Design

Who may do what, in all 8 services. `docs/security/jwt-design.md` answers "who is calling, and how
strongly did they log in?"; this doc answers "may they do **this**?".

Sections: [Roles](#roles) · [Permissions](#permissions) ·
[Role → permission matrix](#role--permission-matrix) · [Object-level rule](#object-level-rule) ·
[Attribute rules](#attribute-rules) · [Break-glass access](#break-glass-access) ·
[When a user is closed](#when-a-user-is-closed) · [Docs still to align](#docs-still-to-align)

Recorded as ADR-013 in `DECISION.md`.

---

## Roles

A role is a **job**, not a person and not a product. IAM stores it and turns it into permissions;
no other service ever sees a role name.

| Role | Who has it | What it is for | Must never |
|---|---|---|---|
| `customer` | Everyone who registers (`POST /v1/auth/register`). The default role | Their own money: open accounts, read them, transfer, pay | Reach anything belonging to another customer, or any staff operation |
| `support` | Customer support agents | Answer "where is my transfer?": read a customer's profile, accounts and history; sign a customer out when a phone is stolen | Move money, freeze an account, suspend a user, approve a transfer, or change a customer's contact details |
| `compliance` | Fraud and compliance officers | Stop harm and decide on risk: freeze accounts, suspend users, approve held transfers and payments, read the audit trail | Start a transfer or payment, create staff or choose their role (they only approve), or change an audit event |
| `admin` | A few platform administrators | Manage staff: create and disable staff users, propose their role | Move money, approve a transfer, read customer data in daily work, or change their **own** role |

**`admin` is the narrowest staff role for customer data, on purpose.** The roadmap gives admin "all
accounts, all operations". That breaks least privilege: one phished admin could empty accounts,
and then approve their own transfers. Here the admin proposes *who is staff*, a second person approves
it, and neither of them can touch money. When an admin really needs customer data in an emergency, they ask for
[break-glass access](#break-glass-access): temporary, approved by someone else and audited.

### Rules for staff

1. **One role per user.** Two roles on one person would undo the split above: `admin` +
   `compliance` could create a colleague and approve that colleague's work. Someone who changes
   job gets the new role *instead of* the old one.
2. **A staff user is never a customer.** An employee who banks here has two separate users, with
   different emails. Otherwise a support agent's own transfers would run on a staff login.
3. **Staff always need `aal2`**, for reads too. A customer's stolen password exposes one
   customer; a support agent's exposes all of them. IAM enforces it when it issues the token: below
   `aal2`, a staff user's `scope` has **no staff permissions**. Staff endpoints check `acr` as well.
4. **A staff role needs two people.** An `admin` proposes it, and `compliance` (`staff:approve`) approves it against the
   HR ticket. Until then the user gets no staff permissions. Otherwise one phished admin could create a
   `support` user, log in as that user and read every customer. The same goes for changing a role and for
   resetting a colleague's 2FA. Nobody can propose or approve for themselves, and registration never gives
   a staff role. **Disabling** a staff user needs no approval: stopping someone must be fast.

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
| `payments:approve` | Approve or reject a payment held for review | `compliance` |
| `audit:read` | Read audit events. Reading them is audited too | `compliance` |
| `staff:read` | List staff users and their roles | `admin` |
| `staff:manage` | Create and disable staff users, propose their role | `admin` |
| `staff:approve` | Approve or reject a proposed staff role or 2FA reset, never their own | `compliance` |
| `break-glass:request` | Ask for [break-glass access](#break-glass-access) to one customer's data | `admin` |
| `break-glass:approve` | Approve, deny, end early or review a break-glass request, never their own | `compliance` |
| `users:read-granted`, `accounts:read-granted`, `transactions:read-granted`, `transfers:read-granted`, `payments:read-granted` | Read the data of the **one** customer named in an active break-glass grant | No role. Only in a break-glass token |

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
| `grant` | Denied, except for the one customer in an active [break-glass grant](#break-glass-access). Always an audit entry |
| `public` | No token needed |
| `—` | Denied |
| A service name, in "Service only" | Only that service may call it (gRPC or Kafka). No human role can |

The number after an endpoint is its number in `docs/api/core-endpoints.md`. Rows marked † are
planned: their contract isn't designed yet, but who may use them is decided here.

| Service | Operation | Permission | `customer` | `support` | `compliance` | `admin` | Service only |
|---|---|---|---|---|---|---|---|
| **API Gateway** | Pass a request to a public route (`/v1/auth/**` except logout-all) | none | `public` | `public` | `public` | `public` | — |
| **API Gateway** | Pass a request to any other route: valid token **and** the route's permission | the route's | `own` | `any` | `any` | `staff`, `grant` | — |
| **API Gateway** | Read metrics (not routed from outside) | none | — | — | — | — | Prometheus |
| **IAM** | `POST /v1/auth/register` (1); always creates a `customer` | none | `public` | — | — | — | — |
| **IAM** | `POST /v1/auth/login` (2), `mfa-verifications` (2a), `refresh`, `logout` | none | `public` | `public` | `public` | `public` | — |
| **IAM** | `POST /v1/auth/logout-all` | any valid token | `own` | `own` | `own` | `own` | — |
| **IAM** | `GET /v1/users/me` | `profile:read` | `own` | — | — | — | — |
| **IAM** | Change own contact details † | `profile:write` | `own` | — | — | — | — |
| **IAM** | Close their own user † ([rules](#when-a-user-is-closed)) | `profile:close` | `own` | — | — | — | — |
| **IAM** | Read a customer's profile † | `users:read-any` | — | `any` | `any` | — | — |
| **IAM** | Sign a customer out everywhere † | `sessions:revoke-any` | — | `any` | `any` | — | — |
| **IAM** | Suspend or reinstate a customer † | `users:suspend` | — | — | `any` | — | — |
| **IAM** | List staff users and roles † | `staff:read` | — | — | — | `staff` | — |
| **IAM** | Create or disable staff, propose a role (never their own) † | `staff:manage` | — | — | — | `staff` | — |
| **IAM** | Approve a proposed staff role or 2FA reset (never their own) † | `staff:approve` | — | — | `staff` | — | — |
| **IAM** | Request break-glass access, start it once approved † | `break-glass:request` | — | — | — | `own` | — |
| **IAM** | Approve, deny, end early or review a break-glass request † | `break-glass:approve` | — | — | `staff` | — | — |
| **IAM** | Read the profile of the customer in the grant † | `users:read-granted` | — | — | — | `grant` | — |
| **IAM** | gRPC `GetUser` (KYC level, status) | none | — | — | — | — | Account, Transaction, Payment |
| **Account** | `POST /v1/accounts` (3) | `accounts:write` | `own` | — | — | — | — |
| **Account** | `GET /v1/accounts` (4), `GET /v1/accounts/{account_id}` (5) | `accounts:read` | `own` | — | — | — | — |
| **Account** | `GET /v1/accounts/{account_id}/balances` (6) | `accounts:read` | `own` | — | — | — | — |
| **Account** | Close an account † | `accounts:write` | `own` | — | — | — | — |
| **Account** | Hand the `primary` role of a joint account to another `holder` † | `accounts:write` | `own` | — | — | — | — |
| **Account** | List, add or remove beneficiaries † | `beneficiaries:read`, `beneficiaries:write` | `own` | — | — | — | — |
| **Account** | Read any customer's accounts and balances † | `accounts:read-any` | — | `any` | `any` | — | — |
| **Account** | Read accounts and balances of the customer in the grant † | `accounts:read-granted` | — | — | — | `grant` | — |
| **Account** | Freeze or unfreeze an account † | `accounts:freeze` | — | — | `any` | — | — |
| **Account** | gRPC `ValidateOwnership` | none | — | — | — | — | Transaction, Payment |
| **Account** | gRPC: read an account's status and currency, read a beneficiary † | none | — | — | — | — | Transaction, Payment |
| **Account** | gRPC: which accounts stop this user from being closed † | none | — | — | — | — | IAM |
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
| **Transaction** | Read history and transfers of the customer in the grant † | `transactions:read-granted`, `transfers:read-granted` | — | — | — | `grant` | — |
| **Transaction** | Approve or reject a held transfer † | `transfers:approve` | — | — | `any` | — | — |
| **Transaction** | gRPC: which transfers stop this user from being closed † | none | — | — | — | — | IAM |
| **Payment** | `POST /v1/payments` (10) | `payments:write` | `own` | — | — | — | — |
| **Payment** | `GET /v1/payments/{payment_id}` | `payments:read` | `own` | — | — | — | — |
| **Payment** | Read any payment † | `payments:read-any` | — | `any` | `any` | — | — |
| **Payment** | Read payments of the customer in the grant † | `payments:read-granted` | — | — | — | `grant` | — |
| **Payment** | Approve or reject a held payment † | `payments:approve` | — | — | `any` | — | — |
| **Payment** | gRPC: which payments stop this user from being closed † | none | — | — | — | — | IAM |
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
  transfers and payments. It can't *start* either, so it can never approve its own.
- **`admin`**: staff management only. No transfer, no payment, and no customer data except through a
  break-glass `grant`.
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

The matrix needs six customer permissions that no v1 endpoint uses yet: `profile:write`,
`profile:close`, `beneficiaries:read`, `beneficiaries:write`, `notifications:read` and `notifications:write`. They are
**not issued in tokens yet**. Each joins the customer table above and the scope table in
`jwt-design.md` when its endpoint is designed, so tokens don't grow for nothing. Changing contact
details and adding a beneficiary will also need `aal2`: both change where money can go. So will closing
the user, because it can't be undone.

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

---

## Attribute rules

The permission and the object-level rule say "this caller may transfer from this account". Attribute
rules look at **this** transfer: how much, where to, when. A rule that matches has one of two results:

- **Refused**: an error. No transfer exists and no money is touched.
- **Needs review**: not an error. The transfer **is created** (`201`) with status `pending_review`, and
  waits for a person with `transfers:approve` or `payments:approve`.

### The rules

| ID | Condition | Attributes, and where each comes from | Owning service | When it matches |
|---|---|---|---|---|
| **AR-1** Large amount | `amount` is **more than** the review threshold of its currency (USD: `10000.00`) | `amount`, `currency`: the validated request, and `currency` must equal the account's. Threshold: service configuration | Transaction, Payment | **Review**: `201`, `pending_review` |
| **AR-2** International payment | The beneficiary is at a bank abroad **and** the caller's KYC level is below `standard` | `beneficiary_type = 'international'`: the saved beneficiary (Account, gRPC). `kyc_level`: IAM, gRPC `GetUser` | Payment | **Refused**: `403` `/problems/kyc-level-too-low` |
| **AR-3** Weekend | The request arrives on a Saturday or Sunday in `America/New_York` | Time: the service's own clock | Transaction, Payment | **Review**: `201`, `pending_review` |

Amount limits (daily, monthly) and the balance check are business rules that already exist
(`docs/api/core-endpoints.md`). They aren't repeated here, but they have a place in the
[order of checks](#order-of-checks-for-post-v1transfers).

**AR-1: a second person, not a second factor.** The roadmap says "over 10,000 requires 2FA", but
every transfer already needs `aal2`. 2FA proves *who* is asking. It doesn't help when the real
customer is being tricked by a scammer, or the phone is in the wrong hands. A second person can.

- **Exactly `10000.00` is not over the limit.** In code: `amount.compareTo(threshold) > 0`, never
  `equals`, because `10000.0` and `10000.00` are not `equals` in `BigDecimal`.
- **Other currencies** have their own fixed threshold, set by compliance to be worth roughly 10,000 USD.
  There is no live conversion: the result would change with the exchange rate, and the rule would
  stop working when the rate service is down. **A currency without a threshold always needs review.**
- The amount is compared without the fee. Splitting 15,000 into two transfers of 7,500 passes AR-1.
  Only the daily limit stops that, and it is high where AR-1 matters: a `premium_checking` account (50,000 a
  day) can send five times 10,000.00 without a review. Adding up the last 24 h is Day 53 (KAN-69).

**AR-2: "KYC level 2" is `standard`.** The levels of `users.kyc_level`, in order: `none` (0), `basic` (1),
`standard` (2), `full` (3). So `standard` and `full` pass.

- Compare by an explicit rank, never as strings: alphabetically, `full` comes before `none`.
- It applies to payments only. A transfer always stays inside this bank.
- v1 sends ACH only, which is domestic, so AR-2 can't match until an international method is added. It is
  decided now so that the method can't be released without it.

**AR-3: the weekend is the bank's weekend, not the customer's.** It runs from Saturday 00:00 up to, but
not including, Monday 00:00 in New York. One zone for everyone, because the question is whether the
bank's own staff are at work.

- Use `ZoneId.of("America/New_York")`, not a fixed `-05:00`, which is wrong in summer.
- Servers run in UTC, so convert first: Sunday 23:30 in New York is already Monday 04:30 UTC, and it is
  still the weekend. A time sent by the client is never used.
- Reviewing *every* weekend transfer, even 50.00, follows the roadmap but is a lot of manual work. A
  minimum amount or a risk score is the likely next step (Day 53).

**When an attribute can't be read** (IAM or Account doesn't answer): `503` `/problems/service-unavailable`
with `Retry-After`. Fail closed, as in the [object-level rule](#when-the-check-fails).

### While a transfer waits for review

| Question | Answer |
|---|---|
| What does the customer see? | The transfer with `status: "pending_review"`, and the amount in `hold`, so `available` is lower. The app says "We're checking this transfer". They are **not told which rule matched**: a fraudster would learn how to avoid it |
| Where is the money? | Still in the account, reserved by a hold. Without the hold it could be spent before the approval |
| Two rules match? | One review, listing both rules. One decision settles it |
| Approved | Checked **again**, because days may have passed: is the user who started it still `active` (IAM), is the account still `active`, do they still hold it? All yes → `pending` → `completed`. Any no → `failed`, hold released. Without the first check, a thief's transfer from Saturday could be approved on Monday, after the user was suspended on Sunday |
| Two decisions at once? | The first one wins ([below](#only-one-decision-counts)) |
| Does it count toward the daily limit? | Yes, on the day it was **created**. If it fails, the amount is given back to that day |
| Rejected | Hold released, `failed`, `failure_reason: "review_declined"` |
| Nobody decides within **72 h** | The same as a rejection, with `failure_reason: "review_expired"`. Silence is never approval. 72 h gives a Saturday transfer all of Monday |

Payments work the same way: `pending_review` → `pending` → `submitted` → `settled`. Nothing is sent to the
payment network before the approval.

The customer is notified of the decision. The review stores the matched rule IDs, the values they used,
who decided, when and why, and an audit event is written.

#### Only one decision counts

A review can end in three ways: approved, rejected or expired. Two officers, or an officer and the expiry job,
can act in the same second. One conditional update decides:

```sql
UPDATE transfer_reviews
   SET status = :decision, decided_by = :sub, decided_at = now()
 WHERE transfer_id = :transfer_id AND status = 'open';
```

One row changed → this decision counts. No row → someone else was first, and the caller gets `409`
`/problems/invalid-state-transition`. The hold is released, or the saga continued, only **after** this
update. Otherwise a transfer could be reported as failed and still be paid. An approval after 72 h is
refused by the same statement (`AND created_at > now() - interval '72 hours'`), even if the job is late.

**Known gap**: an employee who banks here has a separate customer user, and the system doesn't know both
are the same person. "Never decide on your own or your family's transfer" is a staff rule in v1, checked
afterwards in the audit trail.

### Order of checks for `POST /v1/transfers`

| # | Check | Where | If it fails | Stored for the idempotency key? |
|---|---|---|---|---|
| 1 | Token valid and not revoked | Gateway | `401` | No |
| 2 | Scope `transfers:write` | Gateway, then Transaction again | `403` `insufficient-permissions` | No |
| 3 | `acr` is `aal2` | Transaction | `403` `insufficient-authentication-level` | No |
| 4 | Key present, body well-formed | Transaction | `400` | No |
| — | **Idempotency claim** | Transaction | `409` in progress, `422` key reused, or the stored response is replayed | — |
| 5 | Ownership of the source, then the destination or beneficiary | Transaction → Account | `404`; `403` for an `authorized_user` | Yes |
| 6 | Accounts active, currency matches | Transaction → Account | `409` / `422` | Yes |
| 7 | Rules that **refuse**: limits, balance (for a payment, AR-2 comes first) | Transaction → Ledger | `422` (AR-2: `403`) | Yes |
| 8 | Rules that **review**: AR-1 and AR-3, both always evaluated | Transaction | Never an error: the status becomes `pending_review` instead of `pending` | — |
| 9 | Save the transfer and the stored `201` in one transaction | Transaction | `500`, `503` | No (no `5xx` ever is) |
| 10 | Saga: validate → hold → **wait here if `pending_review`** → debit → credit → release | Transaction → Ledger | `failed` + `failure_reason`; the `201` stands | — |

**Why the claim sits between 4 and 5.**

- *After 1–4*: those depend only on the token and the request. The client can fix them (log in with 2FA)
  and retry with the **same** key, so nothing may be stored.
- *Before 5–8*: those depend on data that changes. Suppose the first request succeeded, used up the daily
  limit, and its response was lost. If the limit ran before the claim, the retry would get `422` for a
  transfer that worked. With the claim first, it gets the stored `201`. The weekend works the same way: a
  Saturday transfer retried on Monday is not judged again.

So a `403` from AR-2 **is** stored. After raising their KYC level, the customer sends a new request with a
new key.

**Why refusals run before reviews**: nobody should spend time approving a transfer that can't happen.

### Four cases

Each caller has an `aal2` token, holds the account, and has enough balance and limit.

| Request | AR-1 | AR-2 | AR-3 | Result |
|---|---|---|---|---|
| Transfer of 10,000.00 USD on a Tuesday | no, not *more than* | — | no | `201`, `pending` |
| Transfer of 10,000.01 USD on a Tuesday | **yes** | — | no | `201`, `pending_review` |
| Transfer of 50.00 USD on a Saturday | no | — | **yes** | `201`, `pending_review` |
| International payment by a `basic` user, any amount or day | not reached | **yes** | not reached | `403` `/problems/kyc-level-too-low` |

"Enough limit" matters in the second case. The Account overview gives a `checking` account a daily limit of
10,000, so there the answer is `422` `/problems/limit-exceeded`. In practice AR-1 is for
`premium_checking` and `business` accounts.

### To fix on the service days

- **Transaction and Payment overviews**: add `pending_review` to the status lists, and a place to store the
  review (rules, decision, decided by, reason).
- **Ledger holds**: `HoldExpiryJob` releases a hold at `expires_at`. A hold for a review must outlive the 72 h,
  or the money is free again before the decision.
- **Payment overview**: `ComplianceService` sends payments of 10,000 *or more* to review as "CTR". That is a
  different rule: a CTR is a report to the US authorities about **cash** over 10,000, not an approval.
  AR-1 replaces it for payments.
- **Account overview**: its KYC order has `enhanced`; IAM's V001 calls that level `standard`. With the wrong
  list, `indexOf("standard")` is `-1` and the user fails every KYC check.

---

## Break-glass access

Like the glass over a fire alarm: anyone can see it was used, and afterwards someone asks why. An
`admin` normally can't read customer data. In an emergency they can, for **one customer**, for **at most
60 minutes**, after **someone else** approves, and never without an audit entry.

### When it may be used

Only when a customer is affected **now**, and the people who normally have access can't solve it. Two examples:

- **A transfer is stuck.** On Saturday night a saga failed halfway: the money left one account and didn't
  arrive in the other. An engineer must read that customer's transfer and balances to find out why.
- **The app shows wrong data.** A customer reports someone else's transactions in their history. An
  engineer must compare what is stored with what the app shows.

Not for: routine support questions (that is `support`), curiosity, testing, or saving time.

### What it can never do

| Never, even in an emergency | What stops it |
|---|---|
| Edit or delete a journal line | No permission for it exists. The Ledger's database user has no `UPDATE` or `DELETE` there |
| Change or delete an audit event | No permission for it exists |
| Approve its own request | `break-glass:approve` belongs to `compliance` only, and a user has one role. The database also checks `approved_by <> requested_by` |
| Move money, approve a transfer, freeze an account, manage staff | A break-glass token has **only** the approved `…:read-granted` permissions, not even the admin's normal ones |

**It only reads.** If an account must be frozen at night, the on-call compliance officer does it with their
own permission. That person is needed anyway, to approve the request. A stuck transfer is repaired by
the saga or by a reversing journal entry, not by someone editing data.

### The steps

| # | Step | Who | What happens |
|---|---|---|---|
| 1 | **Request** | `admin`, logged in with `aal2` | Gives the customer ID, a reason, a ticket number and the permissions needed. All are required |
| 2 | **Approve** or deny | `compliance`, a different person | Sees the whole request. Only possible within 30 min of the request. Nobody available → no access |
| 3 | **Start** | The same `admin` | Enters a fresh TOTP code. IAM creates a **new, separate session** and its token. Only possible within 30 min of the request, so an approval can't be kept for later |
| 4 | **Use** | The same `admin` | Reads that customer's data. Every read is logged |
| 5 | **End** | Automatic | 60 min after the start, or earlier ([below](#ending-it-early)) |
| 6 | **Review** | `compliance`, not the approver | Within 2 business days: compares what was read with the reason. Anything unexplained becomes a security incident |

When a grant starts, all of `compliance` is notified at once, so a misuse doesn't stay hidden until the review.

**Why 60 minutes?** Finding the cause of a stuck transfer takes longer than one 15-minute token. But
the limit must be short enough that a forgotten session is closed the same evening. It can't be
extended: whoever needs more time makes a new request, and the approver decides again.

### The token

The break-glass token is a normal access token with two differences:

- `scope` has only the approved permissions, e.g. `accounts:read-granted transfers:read-granted`.
- One extra claim says what it is for:

```json
"break_glass": {
  "grant_id": "0c8f2b6e-4a1d-4f73-9b5e-7d2a6c1e8f90",
  "customer_id": "3f6c2a8e-9b1d-4e7a-a5c3-2d8f0b6e4a91",
  "ticket": "INC-2041"
}
```

A service that sees a `read-granted` permission runs the [object-level rule](#object-level-rule) with
`break_glass.customer_id` in the place of `sub`. Any other customer's data is `404`, and the attempt is logged.

**Why not reuse `accounts:read-any`?** A service that forgot to look at the claim would then open every
customer's account. With its own name, a service that doesn't know `accounts:read-granted` simply refuses.

**Can the session be refreshed? Yes, but not past the 60 minutes.** Its `auth_sessions.expires_at` is the start
+ 60 min instead of + 30 days, and no refresh changes it.

- Each access token expires after 15 min or at the end of the session, **whichever is first**. One
  60-minute token would be simpler, but it would outlive its entry in the gateway's deny-list (960 s):
  a revoked token would work again.
- A refresh copies the permissions **from the grant**, not from the admin's role.

With the 60 s of clock skew, access can last 61 minutes.

### Ending it early

The session is ended by revoking its `sid`, exactly as in
[Logout and revocation](jwt-design.md#logout-and-revocation):

- the admin is finished and logs out of the break-glass session;
- a `compliance` officer ends it (`revoke_reason = break_glass_revoked`);
- the admin's staff user is disabled or changes role: all their sessions are revoked, this one too.

The token stops working within about 5 s. If Redis is down, reads fail open there, so it could work until
it expires: at most 16 min. The admin's normal session is a different `sid` and continues.

### No audit entry, no access

> **If the audit entry can't be written, access is not given.**

"Grant access, then send an event to Kafka" breaks this rule: when Kafka is down, the access exists and
the event is lost. The outbox from Day 12 solves it, for both kinds of event:

| Event | Written by | Rule |
|---|---|---|
| **The grant**: requested, approved or denied, started, ended, reviewed | IAM | Saved in IAM's outbox in the **same transaction** as the change itself. The token is signed only after the commit |
| **Each read** while it is active | The service that was asked (IAM, Account, Transaction, Payment) | Saved in that service's outbox **before** the data is returned. If it can't be saved → `503` `/problems/service-unavailable`, and no data |

```
BEGIN
  UPDATE break_glass_grants SET status = 'active', started_at = now(), …
   WHERE id = :grant_id AND status = 'approved' AND requested_by = :sub
     AND requested_at > now() - interval '30 minutes'                     -- must change 1 row
  INSERT INTO auth_sessions (…, expires_at)  VALUES (…, now() + 60 min)
  INSERT INTO outbox_events (event_type, …)  VALUES ('break_glass.started', …)
COMMIT                        -- any failure: nothing is saved, no session exists
sign the token
```

The 30 minutes are checked **in this statement**, not by a cleanup job: a late job must never mean longer
access. The approval in step 2 is a conditional update with the same time check.

If Kafka or the Audit Service is down, access still works: the entry is already safe in the outbox and is
delivered later.

### What the audit entry contains

**The grant** → `audit_events`, one row per event, all with the same `resource_id`:

| What | Column |
|---|---|
| What happened | `event_type`: `break_glass.requested`, `.approved`, `.denied`, `.started`, `.ended`, `.reviewed`; `event_category = 'security'` |
| Which grant | `resource_type = 'break_glass_grant'`, `resource_id` = grant ID |
| Who did this step | `actor_id`, `actor_type`, `actor_ip`. For `.started`: the admin |
| Who approved | `metadata.approver_id`, repeated in `.started` so that one row answers the question |
| Why | `description` = the reason as written in the request |
| Ticket | `metadata.ticket` |
| Customer affected | `resource_owner_id` |
| What was allowed | `metadata.scopes` |
| Start | `event_time` of `.started` |
| End | Planned: `metadata.expires_at`. Real: `event_time` of `.ended`, with `metadata.end_reason` (`expired`, `logout`, `revoked`) |
| Session | `session_id` = the break-glass `sid` |
| Severity | `.started` has `flagged = TRUE`, `flagged_reason = 'break_glass'`, `requires_review = TRUE` |

**Each read** → `data_access_log`, one row per request:

| What | Column |
|---|---|
| When | `access_time` |
| Who | `accessor_id`, `accessor_type = 'staff'`, `ip_address` |
| Whose data | `data_owner_id` = the customer in the grant |
| What | `data_type` (`account`, …), `data_fields`, and **`resource_id`** (which account or transfer) |
| Why | `access_reason = 'break_glass'`, `ticket_reference`. The full reason is in the grant |
| Which grant | **`grant_id`**: leads to the approver and the reason |

`resource_id`, `grant_id` and `event_id` were missing in the Audit overview and are added there. One event is
stored once per customer: an outbox can deliver it twice, and one read must not be counted as two. All columns:
[audit-logging.md](audit-logging.md#how-it-maps-to-data_access_log).

- Both times are set by the service **when it happened**, not when the event arrived at Audit.
- IDs only, no names or balances: an audit log full of personal data would be a second place to leak from.
- `.ended` for an expired grant is written by a small job. If the job is late, access has stopped anyway,
  because the session and the token expire by themselves.

### The test question

*"Who read customer X's account last Saturday night, why, and who allowed it?"*

```sql
SELECT d.access_time, d.accessor_id AS who, d.data_type, d.resource_id,
       COALESCE(g.description, d.access_reason) AS why, d.ticket_reference,
       g.metadata->>'approver_id' AS allowed_by
FROM data_access_log d
LEFT JOIN audit_events g ON g.resource_id = d.grant_id::text
                        AND g.event_type = 'break_glass.started'
WHERE d.data_owner_id = :customer_x
  AND d.access_time >= '2026-12-12 18:00 America/New_York'
  AND d.access_time <  '2026-12-13 06:00 America/New_York'
ORDER BY d.access_time;
```

| access_time | who | data_type | resource_id | why | ticket | allowed_by |
|---|---|---|---|---|---|---|
| 2026-12-13 04:10 UTC | admin A | `account` | account 7c9e… | Transfer 9b1f… stuck after debit, customer has no money | INC-2041 | compliance officer C |

Three details make this work:

- 23:10 on Saturday in New York is already **Sunday** in UTC. Searching "Saturday" in UTC misses it.
- The `LEFT JOIN` also shows normal `support` reads, which have no grant. An inner join would hide them.
- For a joint account, search by `resource_id` too: the read is logged under the customer in the grant,
  not under the other holder.

### To fix on the service days

- **IAM**: a `break_glass_grants` table with `CHECK (approved_by <> requested_by)` and `CHECK (reviewed_by NOT IN (requested_by, approved_by))`; a refresh that
  takes the permissions from the grant when the session has one.
- **A fake approver**: an admin can't create a `compliance` user alone to approve their own request, because the role
  itself needs a second person ([rule 4](#rules-for-staff)). Two dishonest people together still can; the
  notification and the review are what would catch that.
- **Audit overview**: `audit_events` has `reviewed_at`, `reviewed_by` and `review_notes`, which need an `UPDATE`. Nobody may
  change an audit event, so a review is a **new** event (`break_glass.reviewed`) and those columns go away
  ([audit-logging.md](audit-logging.md#docs-still-to-align)).
- **Outside this design**: someone with direct access to a database or to Vault doesn't pass through any of
  these checks. Controlling that (privileged access management) is in the advanced pass.

---

## When a user is closed

*"If a user is deleted, what happens to their accounts?"* **Nothing is deleted, and the accounts come first.**

> **A user can be closed only when they are not `primary` on any account that is still open, and none
> of their transfers or payments is unfinished.**

Closing the user first would leave accounts with money that nobody can reach. Closing means
`users.status = 'closed'` and `deleted_at` set (ADR-007). It is final: someone who comes back registers as a
new user.

### What happens to each thing

| Thing | Blocks the closure? | What changes | What stays |
|---|---|---|---|
| **Their own accounts** | **Yes**, until each one is `closed`. An account can't be closed while it holds money, so the balance must be 0 in all four components | Nothing: they are already closed | The account rows, with the `primary` holder row as proof of who owned them |
| **Joint account, user is `holder` or `authorized_user`** | No | Their `account_holders` row gets `removed_at` and `removed_by` | The account, its money, and everyone else's access |
| **Joint account, user is `primary`** | **Yes**, until they hand the `primary` role to another `holder`, or close the account | After the handover they are a `holder`: the row above applies | The account, with a new `primary` |
| **A frozen account** | **Yes**, if they are `primary`. It can't be closed until the freeze is lifted, so nobody escapes an investigation by leaving | — | The freeze |
| **Transfers and payments they started** | **Yes**, while `pending_review`, `pending` or `submitted` | Scheduled transfers are cancelled, because nobody would be left to stop them | All finished ones |
| **Login sessions** | No | All revoked, `revoke_reason = user_closed`. Tokens stop within about 5 s | The session rows, as evidence |
| **Roles** | No | The `user_roles` row is deleted **by our code** | The audit event names the role that was removed |
| **Ledger and audit records** | No | **Nothing, ever** | Everything. They contain the user's ID, which still points to a row in `users` |

If something blocks, the answer is `409` `/problems/user-closure-blocked`, listing every blocker, so the customer can fix
them all at once. Nothing has changed at that point.

A **suspended** user can't log in, so they can't close themselves either.

### The steps, in order

| # | Step | Owner |
|---|---|---|
| 1 | The customer empties and closes their accounts, and hands over any joint account where they are `primary` | Account (balance from Ledger) |
| 2 | The customer asks to close their user, with an `aal2` token | IAM |
| 3 | Ask Account, Transaction and Payment for blockers. Any blocker → `409`. Any of them doesn't answer → `503`, and nothing is closed | IAM |
| 4 | In **one transaction**: set `closed` and `deleted_at`, revoke all sessions, delete the role, write `user.closed` and `session.revoked` to the outbox | IAM |
| 5 | Deny-list the sessions | Gateway |
| 6 | Set `removed_at` on their rows in accounts that are still open | Account |
| 7 | Cancel their scheduled transfers | Transaction |
| 8 | Send the goodbye message; store the audit event | Notification, Audit |

**Steps 5–8 run from the Kafka events, so they happen a moment later.** After step 4 the user can't log in or
refresh, but a token they already have works for about 5 s more (up to 16 min for reads if Redis is down). That is
acceptable: it is their own access to their own data, and Account refuses to open an account for a user who
isn't `active`. Each step can run twice without harm, because Kafka may deliver an event twice.

**Why isn't step 6 done before step 4?** If step 4 then failed, the customer would still exist but would have lost
their joint account.

**One small gap**: between steps 3 and 4 the customer could open a new account on another device. So in step 6 the
Account Service checks again. If it finds an open account where this user is `primary`, it keeps the row and
raises an alert, and staff contact the customer. The money is never lost, only unreachable for a while.

### Example: one account with 25.00, and one joint account

Maria has a checking account with 25.00, and is a `holder` on a joint account where Tom is `primary`.

| # | What happens | Result |
|---|---|---|
| 1 | Maria asks to close her user | `409`: the checking account is still open. Nothing changed. The joint account isn't listed |
| 2 | She transfers the 25.00 to the joint account. Once it is `completed`, she closes the checking account | `active` → `closing` → `closed` |
| 3 | She asks again | Her user is `closed` and her sessions end |
| 4 | Account handles `user.closed` | Her row on the joint account gets `removed_at` |
| 5 | Tom opens the joint account | `200`, as before. The 25.00 is there, and so is the history |

If **Maria** were the `primary`, step 1 would list the joint account too. She would first hand the role to Tom.

### To fix on the IAM and Account days

- **`ON DELETE CASCADE` on `user_roles`** (IAM overview) never fires, because the user row is updated, not deleted. Without
  explicit code a closed user keeps their role. The same goes for every other `CASCADE` on `users`. Use
  `ON DELETE RESTRICT`, so that a real `DELETE` by mistake fails instead of wiping data.
- **A closed user's email stays taken.** `uq_users_email` (V001) covers closed users too, so nobody can register
  with it again. Add `WHERE deleted_at IS NULL` to the index in a new migration.
- **`closed` without `deleted_at`** is possible today. Add `CHECK ((status = 'closed') = (deleted_at IS NOT NULL))`.
- **Handing over `primary`**: change the old `primary` to `holder` first, then the new one, in one transaction.
  `uk_account_holders_primary` (V002) refuses the opposite order.
- **Staff users** have no accounts: an `admin` disabling one runs steps 4, 5 and 8 only.
- **Erasing personal data** (GDPR) is separate: bank records must be kept for years, so a closed user is
  anonymised only after that. Advanced pass.

---

## Docs still to align

Done on Day 13: the authorization section of `docs/security/security-overview.md` is now a summary that points
here, and the IAM overview says that this doc wins for role and permission names. Left for the days that
build each part, in addition to the "To fix" lists above:

- **IAM days** (`docs/services/iam/overview.md`):
  - Seed data of `roles`, `permissions` and `role_permissions` → the [Roles](#roles) and [Permissions](#permissions) tables. `user`
    becomes `customer`, `premium` goes away, and `accounts:create` becomes `accounts:write`.
  - `user_roles` has the primary key `(user_id, role_id)`, which allows several roles per user. One role needs
    `UNIQUE (user_id)`.
  - `user_roles` also needs a status (`proposed`, `active`) and `approved_by`, next to the existing `granted_by`, with
    `CHECK (approved_by <> granted_by)`. A refresh or login reads only `active` roles.
  - The `CheckPermission` gRPC call goes away: services check the token's `scope`.
  - The `roles` fields in API examples and in `User` (`shared/proto/src/main/proto/iam/v1/iam.proto`) → removed,
    because no other service may see a role name.
- **Account days** (`docs/services/account/overview.md`): freezing an account uses
  `hasAnyRole('COMPLIANCE', 'ADMIN', 'SUPPORT')` → `hasAuthority('SCOPE_accounts:freeze')`, which only `compliance` has.
- **API Gateway day**: `roles` with a `ROLE_` prefix → `scope` (already listed in `jwt-design.md`).
- **Rate limiting**: settled on Day 14. There are no Premium, Business or Partner tiers; every user has the same limits
  (`docs/security/rate-limiting.md`).
- **`learning/QUICK_REFERENCE.md`**: the JWT example still has `email` and `roles`.
