# Authorization Design

Who may do what, in all 8 services. `docs/security/jwt-design.md` answers "who is calling, and how
strongly did they log in?"; this doc answers "may they do **this**?".

Sections: [Roles](#roles) · [Permissions](#permissions)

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
| `accounts:write` | Open an account in their own name |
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
