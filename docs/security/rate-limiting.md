# Rate Limiting

How often a caller may call, and what happens above that. `docs/security/jwt-design.md` answers "who is
calling?" and `docs/security/authorization-design.md` "may they do this?"; this doc answers "may they do it
**this often**?".

Sections: [Layers](#layers) · [Algorithm](#algorithm) · [Limits](#limits)

---

## Layers

No single place can stop every kind of abuse, because each one sees something different.

| Layer | Stops | Can't see | In v1? |
|---|---|---|---|
| **Edge** (Cloudflare, AWS Shield) | Traffic floods, before they use up our network or CPU | Who the user is, or whether a login succeeded | **No, documented only.** There is no public deployment to protect yet |
| **Gateway** | One IP or one user sending too many requests | What a request means: the gateway doesn't read bodies, so it doesn't know which email a login is for or how much a transfer is worth | **Yes**, with counters in Redis |
| **Service** | Too many of one *operation*, e.g. wrong passwords for one user | Traffic to the other services | **Yes**, where the operation needs it. First case: IAM's lock after failed logins (`users.failed_login_attempts`, `users.locked_until`) |

The gateway is **not** DDoS protection. It must accept a request before it can refuse it, so a large enough
flood wins anyway. That is the edge's job, and the gap stays open until there is one.

### Order inside the gateway

```mermaid
flowchart LR
    C[Client] --> IP{IP limit}
    IP -->|over| R1[429]
    IP -->|ok| A{Token, deny-list, scope}
    A -->|fails| R2[401 / 403]
    A -->|ok, or public route| U{User limit}
    U -->|over| R3[429]
    U -->|ok, or no user| S[Service]
```

1. **IP limit.** The only key known before the token is checked.
2. **Authentication**: the [verifier rules](jwt-design.md#verifier-rules), the `revoked:sid` deny-list, then the
   route's scope.
3. **User limit**, keyed by the token's `sub`. Public routes (`/v1/auth/**`) have no user and skip it.
4. **Forward** to the service.

**Why two limits:** the IP limit covers callers we can't identify (logins, forged tokens), and the user limit
is fair to people who share an IP and still holds when one user switches between many IPs.

**The IP limit can't be a gateway filter.** Spring Security runs as a `WebFilter`, and all `WebFilter`s run before
any Spring Cloud Gateway filter, whatever its `@Order`. A `RequestRateLimiter` on a route therefore always
runs *after* authentication. That is right for the user limit. The IP limit must be its own `WebFilter`, ordered
before Spring Security; otherwise a flood of bad tokens gets its `401`s without ever being limited.

---

## Algorithm

| Algorithm | Allows bursts? | Memory per caller | Main weakness |
|---|---|---|---|
| Fixed window | Yes, by accident | One counter | The edge of the window: 100 requests at 10:00:59 and 100 more at 10:01:00 both pass, twice the limit in two seconds |
| Sliding window (log) | Up to the limit | One entry **per request** | Memory: 100,000 users at 100 requests a minute is up to 10 million entries |
| Leaky bucket (queue) | No, it evens them out | The waiting requests | Adds delay: a normal burst waits in line although the system is idle |
| **Token bucket** ✅ | Yes, up to a size we choose | Two numbers: tokens left, last refill time | A full bucket *plus* its refill can be used within one minute (see below) |

A sliding window can also be estimated from two counters. That fixes the memory, but the count is then
approximate, and the burst still can't be set separately.

**v1 uses a token bucket**, for both the IP and the user limit:

1. **It fits how real clients behave.** A banking app that opens loads the profile, accounts, balances and history
   at once, then nothing for a minute. That is a burst, not abuse. Burst and average are two separate
   settings, so a screen can load quickly while the average stays low.
2. **Small, constant memory.** Two numbers per caller, however many requests they send.
3. **Spring Cloud Gateway already has it.** `RequestRateLimiter` with Redis is a token bucket whose check runs
   as one atomic Lua script, so several gateway instances can't both hand out the last token. We don't
   write and test our own. On its own this would be a weak reason; it decides between options that both work.

**What it costs: the limit is an average, not a hard maximum.** A caller who has been quiet starts with a full
bucket, so in one minute they can send:

```
most requests in one minute = burst + refill in that minute
```

Example: 10 logins per minute with a burst of 10 allows **20** in the first minute, then 10 per minute after that.
With a burst of 5 it is 15. Two things follow:

- Where the exact number matters, choose a small burst.
- A rule that must hold exactly is not a rate limit. "Lock after N wrong passwords" and "at most N transfers a
  day" are counted by the service in its own database.

---

## Limits

These are starting values. Nothing is measured yet, so check them against real traffic before relying on them.

### At the gateway

Over any of these → `429` `/problems/rate-limit-exceeded`.

| Limit | Key | Endpoints | Per minute | Burst | Most in one minute | Why this number |
|---|---|---|---|---|---|---|
| `ip-login` | IP | `POST /v1/auth/login` | 10 | 10 | 20 | A person needs one or two tries. Every try costs us a BCrypt hash |
| `ip-register` | IP | `POST /v1/auth/register`, and later every public endpoint that sends an email (resend verification, forgot password) | 5 | 5 | 10 | Nobody registers often, and each call can send an email to a stranger |
| `ip-auth` | IP | Every other `/v1/auth/**`: `mfa-verifications`, `refresh`, `logout`, `logout-all` | 60 | 60 | 120 | Apps behind one IP refresh every 15 min: 500 of them make about 33 calls a minute |
| `ip-all` | IP | Everything, the three above included | 3,000 | 600 | 3,600 | Wide on purpose: an office or mobile network shares one IP. It only stops floods |
| `user-default` | `sub` | Every authenticated endpoint not in `user-financial` | 100 | 30 | 130 | Opening the app takes about 5–10 calls. Scraping takes thousands |
| `user-financial` | `sub` | `POST /v1/transfers`, `POST /v1/payments`, counted together | 10 | 5 | 15 | Nobody types more than a few transfers a minute |

- **A request must pass every limit that matches it.** A login counts against `ip-login` and `ip-all`. An
  authenticated request counts against `ip-all` and **one** user limit.
- **A user limit is one bucket per user**, shared by all the endpoints in its row, not one per route.
- **Only the `POST`s are financial.** `GET /v1/transfers/{transfer_id}` moves no money, and an app polls it while a
  transfer is pending. It belongs in `user-default`.
- **Staff get the same user limits.** A support agent's stolen session can then read at most about 100 pages a minute.

#### As Spring settings

Spring refills per **second**, so a slower limit makes each request cost several tokens:

```
requests per minute = replenishRate × 60 ÷ requestedTokens
burst in requests   = burstCapacity ÷ requestedTokens
```

| Limit | `replenishRate` | `requestedTokens` | `burstCapacity` |
|---|---|---|---|
| `ip-login` | 1 | 6 | 60 |
| `ip-register` | 1 | 12 | 60 |
| `ip-auth` | 1 | 1 | 60 |
| `ip-all` | 50 | 1 | 600 |
| `user-default` | 5 | 3 | 90 |
| `user-financial` | 1 | 6 | 30 |

### In the services

The gateway can't count these, because the key is inside the request body.

| Limit | Key | Rule | Enforced by | Over the limit |
|---|---|---|---|---|
| Failed logins | The user being logged in to | 5 wrong passwords or 2FA codes in a row → locked for **15 minutes** | IAM, `users.failed_login_attempts` and `users.locked_until` | `401` `/problems/invalid-credentials`, as for a wrong password |
| Emails to one address | The address | 3 per hour, all kinds together | IAM | The normal response, but no email is sent. An error would reveal that the address exists |

**Rules of the lock:**

1. **While a user is locked, IAM checks neither password nor code.** It answers `401` whatever was sent, and
   tells the real owner by email. If the right password gave `403` "locked" and a wrong one `401`, an
   attacker could keep guessing during the lock and would see when they hit the right one. The response
   must also take as long as a normal one, so IAM still computes a hash and ignores the result.
2. **Only a completed login resets the counter**, 2FA included. If the password alone did, someone who knows it
   could reset the counter before every few codes. When the lock ends the counter stays, so the next wrong
   password locks again at once: about 4 guesses an hour. A password reset clears both.
3. **The lock blocks new logins, not existing sessions.** Refresh keeps working. Otherwise anyone who knows a
   customer's email could sign them out with five wrong passwords. A **suspended** user
   (`status = 'suspended'`) is different: staff decided that, and it ends every session.
4. **The counter goes up in one statement** (`SET failed_login_attempts = failed_login_attempts + 1`). Read, add
   and save would let parallel guesses all read the same number and never reach 5.

**Why 15 minutes, not longer:** the lock can be used against the customer, because an attacker can trigger it
on purpose. 15 minutes already makes guessing useless and costs the real owner less.

### No Premium, Business or Partner tier in v1

`docs/security/authorization-design.md` left this question open. The answer: **every user has the same limits.**

- **The gateway can't see them.** `premium` and `business` are account types, not roles, and they are not in the
  token. A lookup on every request would make the gateway depend on the Account Service.
- **They don't need more.** A premium customer uses the same app at the same speed. A business paying 500
  salaries needs one bulk-payment endpoint, not 500 fast calls.
- **There are no partners yet.** A partner is a program with its own contract, so its limit would be keyed by
  `client_id`. Design it together with the partner API (advanced pass).

### Not a rate limit: transfers per day

"At most N transfers, or X USD, a day" is a **business limit**. The Transaction and Payment Services count it
in their own databases and answer `422` `/problems/limit-exceeded`. Waiting a minute doesn't help there, so
it must not look like a `429`.

### Three cases

| Case | What happens | Good enough? |
|---|---|---|
| **500 students behind one campus IP log in at 09:00** | 10 get in at once, then 10 a minute. The last one waits about **49 minutes** | **No, a known weakness.** It is rare, because a session lasts 7 days without use and refreshes fall under `ip-auth`. Tripling the limit would still mean about 16 minutes, and triple every attacker's speed. The real fix is a CAPTCHA instead of a refusal, or a higher limit for known networks (advanced pass) |
| **One IP tries 1,000 emails, one password each** | 10 at once, then 10 a minute: about **99 minutes**. Each user gets one wrong password, so nobody is locked | **Partly.** It is slowed to about 14,400 tries a day, not stopped. Noticing "one IP, many emails" is detection (advanced pass). 2FA protects the money, because a transfer needs `aal2` |
| **1,000 IPs try one email** | Each IP sends one request, so the gateway sees nothing unusual. IAM locks the user after 5 wrong passwords; the other 995 tries are never checked | **Yes** for the password: about 4 guesses an hour after that. The cost: the real owner can't start a *new* login meanwhile. Open sessions keep working |

The last two show why both layers exist: the IP limit misses the third case and the lock misses the second.
