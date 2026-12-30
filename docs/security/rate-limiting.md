# Rate Limiting

How often a caller may call, and what happens above that. `docs/security/jwt-design.md` answers "who is
calling?" and `docs/security/authorization-design.md` "may they do this?"; this doc answers "may they do it
**this often**?".

Sections: [Layers](#layers) · [Algorithm](#algorithm) · [Limits](#limits) · [The 429 response](#the-429-response) ·
[Redis keys](#redis-keys) · [When Redis is down](#when-redis-is-down) · [Docs still to align](#docs-still-to-align)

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
| `ip-auth` | IP | Every other `/v1/auth/**`: `verify-email`, `mfa-verifications`, `refresh`, `logout`, `logout-all` | 600 | 120 | 720 | A mobile network puts thousands of phones behind one IP, and each app refreshes every 15 min: this is enough for about 9,000. A refresh token can't be guessed, and 2FA codes have their own limit of 5, so this limit only stops floods |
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
| `ip-auth` | 10 | 1 | 120 |
| `ip-all` | 50 | 1 | 600 |
| `user-default` | 5 | 3 | 90 |
| `user-financial` | 1 | 6 | 30 |

### In the services

The gateway can't count these, because the key is inside the request body.

| Limit | Key | Rule | Enforced by | Over the limit |
|---|---|---|---|---|
| Failed logins | The user being logged in to | 5 wrong passwords or 2FA codes in a row → locked for **15 minutes** | IAM, `users.failed_login_attempts` and `users.locked_until` | `401` `/problems/invalid-credentials`, as for a wrong password |
| Emails to one address | The address **and the kind** of email | 3 per hour for each kind (verification, password reset). The "you are locked" email: once a day | IAM | The normal response, but no email is sent. An error would reveal that the address exists |

**Rules of the lock:**

1. **While a user is locked, IAM checks neither password nor code.** It answers `401` whatever was sent, and
   publishes `user.locked`, from which Notification emails the real owner and Audit keeps a record. If the right password gave `403` "locked" and a wrong one `401`, an
   attacker could keep guessing during the lock and would see when they hit the right one. The response
   must also take as long as a normal one, for a locked user **and for an unknown email**: IAM checks the password
   against a fixed dummy hash and ignores the result. Otherwise a fast answer means "not a customer".
2. **Only a completed login resets the counter**, 2FA included. If the password alone did, someone who knows it
   could reset the counter before every few codes. When the lock ends the counter stays, so the next wrong
   password locks again at once: about 4 guesses an hour. A password reset clears both.
3. **The lock blocks new logins, not existing sessions.** Refresh keeps working. Otherwise anyone who knows a
   customer's email could sign them out with five wrong passwords. A **suspended** user
   (`status = 'suspended'`) is different: staff decided that, and it ends every session.
4. **The counter goes up in one statement** (`SET failed_login_attempts = failed_login_attempts + 1`). Read, add
   and save would let parallel guesses all read the same number and never reach 5. Guesses already running when
   the lock starts still finish.
5. **The count is committed although the login fails.** Throwing the `401` from a `@Transactional` method rolls the
   count back, and then nobody is ever locked. Same trap and same fix as
   [Revoke, then fail](jwt-design.md#revoke-then-fail).
6. **Emails are counted per kind.** An attacker can lock a user 4 times an hour. With one shared limit, those lock emails
   would use it up, and the owner's password-reset email, the way out of the lock, would silently never arrive.

**Why 15 minutes, not longer:** the lock can be used against the customer, because an attacker can trigger it
on purpose. 15 minutes already slows guessing to 4 tries an hour.

**What it still costs:** after the first lock, one wrong password every 15 minutes keeps a customer out. At 10 tries a
minute, one IP can do that to about **150 customers**. Their open sessions keep working, and a password reset ends the
lock, but the attacker can start again. v1 accepts this. The real fix lets known devices log in anyway (KAN-266).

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
| **500 students behind one campus IP log in at 09:00** | 10 get in at once, then 10 a minute. The last one waits about **49 minutes** | **No, a known weakness**, and the same for customers of one mobile network. It is rare, because a session lasts 7 days without use and refreshes fall under `ip-auth`. Tripling the limit would still mean about 16 minutes, and triple every attacker's speed. The real fix is a CAPTCHA instead of a refusal, or a higher limit for known networks (advanced pass) |
| **One IP tries 1,000 emails, one password each** | 10 at once, then 10 a minute: about **99 minutes**. Each user gets one wrong password, so nobody is locked | **Partly.** It is slowed to about 14,400 tries a day, not stopped. Noticing "one IP, many emails" is detection (advanced pass). 2FA protects the money, because a transfer needs `aal2` |
| **1,000 IPs try one email** | Each IP sends one request, so the gateway sees nothing unusual. IAM locks the user after 5 wrong passwords; the tries after that are never checked | **Yes** for the password: about 4 guesses an hour after that. The cost: the real owner can't start a *new* login for as long as the attack lasts, except after a password reset. Open sessions keep working |

The last two show why both layers exist: the IP limit misses the third case and the lock misses the second.

---

## The 429 response

Example: the 11th quick login from one IP, with 2 tokens left in the `ip-login` bucket.

```
HTTP/1.1 429 Too Many Requests
Content-Type: application/problem+json
Retry-After: 4
X-RateLimit-Limit: 10
X-RateLimit-Remaining: 0
X-RateLimit-Reset: 58
```

```json
{
  "type": "/problems/rate-limit-exceeded",
  "title": "Too many requests",
  "status": 429,
  "detail": "Rate limit exceeded. Retry after 4 seconds.",
  "instance": "/v1/auth/login",
  "trace_id": "e4d3c2b1a0f9e8d7c6b5a4f3e2d1c0b9"
}
```

**The body never says which key was counted** (IP or user), the name of the limit, or whether an email
exists. The gateway logs the limit's name under the `trace_id`, so support can still find the reason.

### Headers

All numbers are whole **requests** or **seconds**, never tokens.

| Header | Meaning | How it is calculated |
|---|---|---|
| `Retry-After` | Seconds until **one** request will be accepted | `(requestedTokens − tokens left) ÷ replenishRate`, rounded up, at least 1 |
| `X-RateLimit-Limit` | The most requests that can be sent at once: the **burst** | `burstCapacity ÷ requestedTokens` |
| `X-RateLimit-Remaining` | How many can be sent right now | `tokens left ÷ requestedTokens`, rounded **down** |
| `X-RateLimit-Reset` | Seconds until the bucket is **full** again | `(burstCapacity − tokens left) ÷ replenishRate`, rounded up |

In the example: `(6 − 2) ÷ 1 = 4`, `60 ÷ 6 = 10`, `2 ÷ 6 = 0`, `(60 − 2) ÷ 1 = 58`.

- **`Limit` is the burst, not the number per minute.** `Remaining` counts down from the bucket size. With
  "100 per minute" in `Limit`, a user who has sent nothing would see 30 of 100 left.
- **`Reset` is a number of seconds, not a date.** The roadmap shows a Unix timestamp, as GitHub uses. That
  goes wrong when the phone's clock is wrong, and `Retry-After` is already in seconds.
- **`Retry-After` is not `Reset`.** After 4 seconds one login works; after 58 seconds all 10 do.

| Response | `Retry-After` | `X-RateLimit-*` |
|---|---|---|
| Any `429` | Always | Yes, for the limit that refused the request |
| Other authenticated responses | No (`503` has its own) | Yes, for the user limit, so a client can slow down in time |
| Other responses on public routes | No | No |
| Redis is down, nothing was counted | No (`503` has its own) | No. A made-up number is worse than none |

The `X-RateLimit-*` names are a convention, not a standard. The IETF is writing one (`RateLimit` and
`RateLimit-Policy`), still a draft in November 2026. Clients must therefore depend only on `429` and `Retry-After`.

### What a client must do

1. **Wait at least `Retry-After` seconds, plus a random extra** of up to the same length (jitter). Without it, every
   client that was refused together comes back together.
2. **Give up after 3 retries** and tell the user. If a retry gets another `429`, use the longer of the new
   `Retry-After` and double the last wait.
3. **Retry a mutation with the same `X-Idempotency-Key`.** A `429` is sent before the key is claimed, so nothing ran
   and nothing was stored. The same key also keeps it safe if an *earlier* try did get through.
4. **Never retry a login automatically.** Show the wait and let the person press the button again. An app that repeats a
   wrong password locks its own user out.

### What Spring doesn't do for us

The built-in `RequestRateLimiter` returns `429` with an **empty body and no `Retry-After`**. The gateway day must add:

- The Problem Details body and `Retry-After`, the same for the IP limit and the user limit.
- The three headers above in place of Spring's four (`X-RateLimit-Remaining`, `-Replenish-Rate`, `-Burst-Capacity`,
  `-Requested-Tokens`). Spring's `Remaining` has the same name but counts **tokens**: it would say 2 in the
  example, where no request is left. The others show our settings to everyone.
- **CORS for browsers.** JavaScript can read these headers only if they are listed in `Access-Control-Expose-Headers`. The
  `429` of the IP limit also needs the CORS headers themselves, and it is sent before the gateway's `globalcors`
  runs. Without them the web app sees a network error instead of a `429`.

---

## Redis keys

The gateway has **its own Redis**. Only the gateway reads or writes it.

| Key | Example | Value | TTL | Written by |
|---|---|---|---|---|
| `request_rate_limiter.{<limit>.<ip>}.tokens` | `request_rate_limiter.{ip-login.203.0.113.7}.tokens` | Tokens left | See below | Rate limiter script, on every request |
| `request_rate_limiter.{<limit>.<ip>}.timestamp` | `request_rate_limiter.{ip-login.203.0.113.7}.timestamp` | Time of the last refill, Unix seconds | Same | Same |
| `request_rate_limiter.{<limit>.<sub>}.tokens` and `.timestamp` | `request_rate_limiter.{user-default.8f14e45f-ceea-467f-a8c1-3b2d9e0f7a61}.tokens` | Same two values | See below | Same |
| `revoked:sid:<sid>` | `revoked:sid:5a9d3e7c-1b4f-4c2a-8e6d-0f9b7a3c5e21` | `1` | 960 s | Consumer of `session.revoked` ([deny-list](jwt-design.md#v1-strategy-for-issued-access-tokens-deny-list-by-sid)) |

- **The name format is Spring's**, so its tested script can be used unchanged. We choose only the part in braces.
- **The braces are a hash tag.** In a Redis Cluster they keep both keys of a bucket on one node, which a script needs.
- **`<limit>` is our limit's name, not the route's ID.** Spring's `RequestRateLimiter` filter puts the *route ID* there,
  so a user would get a separate 100 per minute on every route. Our own small filter calls the same
  `RedisRateLimiter` and passes the limit's name. We need that filter anyway for the `429` body.
- **Spring Cloud Gateway 4.2 or later is required.** In 4.1 this part is missing from the key, so `ip-login` and
  `ip-all` would share one bucket. The gateway overview still pins 4.1 (release train 2023.0.0).
- **An IPv6 address is cut to its first 64 bits** (`2001:db8:1:2::/64`). One home connection usually gets that whole
  range, so with full addresses one person would have billions of buckets.
- **No email address, token or other client text in a key.** An IP address is personal data too, but it is gone after
  at most 2 minutes. IAM's "3 emails per hour" counter lives in IAM's own Redis; its key must use a hash.

### TTL

```
TTL = 2 × burstCapacity ÷ replenishRate     (seconds, set again on every request)
```

| Limit | Empty → full | TTL |
|---|---|---|
| `ip-login` | 60 s | 120 s |
| `ip-register` | 60 s | 120 s |
| `ip-auth` | 12 s | 24 s |
| `ip-all` | 12 s | 24 s |
| `user-default` | 18 s | 36 s |
| `user-financial` | 30 s | 60 s |

**Why a bucket may expire:** a missing bucket counts as full. Even an empty one is full again after half its TTL, so
when the key disappears nobody gains a request. Without a TTL, every IP that ever called us would stay in memory.

### Tried out

Spring's own script (4.2.x) in Redis 7.4.12, with the `ip-login` settings (rate 1, cost 6, capacity 60), on 2026-12-15:

| Call | Allowed | Tokens left |
|---|---|---|
| 1 | yes | 54 |
| 2–9 | yes | 48 … 7 |
| 10 | yes | 1 |
| 11 | **no** | 1 |
| One more, 6 s later | yes | 1 |

The TTL was 120 s, as calculated. Call 10 left 1 token and not 0, because a second passed during the test and one
token came back. A refused call costs nothing: the bucket still had 1 token after call 11.

### Why one script, not `GET` then `SET`

Two gateway instances could both `GET` "6 tokens left", both accept a login that costs 6, and both `SET` 0. Two
logins passed on one login's tokens. Redis runs a Lua script **atomically**: nothing else runs between its read and
its write. The script also uses the clock of Redis, so gateway instances with different clocks still agree.

### Where the client IP comes from

In Kubernetes every connection to the gateway comes from the ingress. Using the connection's address would put **all
customers into one bucket**. The real IP is in `X-Forwarded-For`, but a client can write anything into that header too.

1. **Trust exactly the proxies we run.** Each proxy appends the address it saw at the *end*, so with one proxy the last
   entry is the true one: `XForwardedRemoteAddressResolver.maxTrustedIndex(1)`. Never `trustAll()`: it takes the
   *first* entry, which an attacker can fill in, and so gets a new bucket for every request.
2. **The gateway must be reachable only through the ingress.** Otherwise a caller goes around it and writes the last
   entry too. The gateway's `Service` becomes `ClusterIP`; today's `LoadBalancer` is a way around.
3. **The number of proxies is configuration.** Local development has none, so it uses the connection's address.
   Adding an edge provider later makes it 2. A wrong number means either one shared bucket or a fake IP.
4. **Switch Spring Boot's own handling off: `server.forward-headers-strategy: none`.** If it isn't set, Spring Boot turns it on
   by itself on Kubernetes, and `getRemoteAddress()` then returns the *first* entry of the header: the one a client can
   write. On a laptop it stays off, so a local test would never show the difference.
5. **The IP is resolved once**, in the IP limit's filter. Limits, logs and audit all use that result.

### Memory: `noeviction`

| Policy | When memory is full | Effect on the deny-list |
|---|---|---|
| `allkeys-lru` (in `docker-setup.md` today) | Deletes keys that weren't used recently | ❌ Can delete `revoked:sid:…`: **a logged-out or stolen session works again**, and nothing reports it |
| **`noeviction`** ✅ | Refuses writes; reads still work | Existing entries stay. New ones fail loudly, so the consumer retries and an alert fires |

`allkeys-lru` is right for a cache, where a lost key only costs a slower read. A lost key here is a security hole.
The policy applies to a whole Redis instance, which is why the gateway can't share one with caches.

**A full Redis is more dangerous than a stopped one.** Tried with Redis 7.4.12 and a full memory:

| Call | Result |
|---|---|
| Write a new `revoked:sid:…` | Error (`OOM command not allowed`) |
| Look that entry up | "Not revoked", **without an error** |
| Rate limiter script | Error, which Spring turns into "allowed" |

The lookup alone would let a logged-out session move money. So for money movement the **limiter's** error counts too
([When Redis is down](#when-redis-is-down)). It writes on every request, so it notices a full memory. Also alert at 75% of
`maxmemory`, well before that. Keep `appendonly yes`: a restart must not forget the revoked sessions.

---

## When Redis is down

The gateway then can't count requests and can't see revoked sessions. "Down" means **any** Redis error or timeout, in the
deny-list lookup **or** in the rate limiter.

| Group | Decision | Why |
|---|---|---|
| **Login, register and the other `/v1/auth/**`** | **Open** | Refusing would mean nobody can log in. The important barrier still stands: the lock after 5 wrong passwords is in **PostgreSQL**. We lose the slowdown per IP, so one IP can try many emails at full speed meanwhile |
| **Reads, and `POST /v1/accounts`** | **Open** | Decided in [`jwt-design.md`](jwt-design.md#v1-strategy-for-issued-access-tokens-deny-list-by-sid): a Redis outage must not hide everyone's balance. Worst case: a revoked session reads for up to 16 min |
| **Actions that stop harm**: freeze an account, suspend a user, sign a customer out, disable a staff user | **Open** | Refusing them would help the attacker. They can all be undone |
| **Every other change**: `POST /v1/transfers`, `POST /v1/payments`, approving a held one, unfreezing, staff roles, beneficiaries, contact details | **Closed**: `503` `/problems/service-unavailable` with `Retry-After: 10` | A revoked token must never move money, or prepare to: an approval or a new beneficiary is a step towards it. The client retries with the same `X-Idempotency-Key` |

- **Closed is the default for a change.** A new endpoint that isn't listed here is closed, like everything else that isn't
  listed (ADR-013). Stopping and releasing need separate endpoints (freeze / unfreeze), because the gateway doesn't read bodies.
- **Spring hides the error.** When Redis fails, `RedisRateLimiter` returns "allowed" with `-1` tokens left. Our filter reads
  `-1` as "not counted" and then applies this table.
- **Open is not silent.** Every request let through without a check is counted in a metric, and an alert fires at once.
- **`503`, not `429`**, for the closed group: the customer did nothing wrong.
- **Slow is worse than down.** Spring's limiter lets requests through only when Redis returns an *error*. The default
  timeout of the Redis client is **60 seconds**, so a hanging Redis would hang every request. Set
  `spring.data.redis.timeout` to 100 ms; after that it counts as down.
- **IAM's Redis is a separate one.** If that is down, logins with 2FA fail, because the `mfa_token` is stored there.

---

## Docs still to align

Done on Day 14: the limits in `docs/security/security-overview.md` and `docs/api/core-endpoints.md` follow this doc, and
so do the lock rules in `core-endpoints.md`, `docs/api/api-standards.md`, `docs/security/jwt-design.md` and the IAM
overview. Left for the days that build each part:

- **API Gateway day** (`docs/services/api-gateway/overview.md`):
  - Spring Cloud Gateway 4.1 → 4.2 or later.
  - IP limits → an own `WebFilter` before Spring Security. User limits → an own gateway filter. Both call
    `RedisRateLimiter` with the limit's name. The `RequestRateLimiter` blocks and their numbers go away.
  - The filters add the `429` body, `Retry-After` and our three headers, and switch Spring's headers off.
  - `X-Request-ID` and the CORS headers are set before the IP limit, so a `429` has them too. `Retry-After` and
    `X-RateLimit-*` go into `Access-Control-Expose-Headers`.
  - Client IP from `maxTrustedIndex`, with the number of proxies as configuration, and
    `server.forward-headers-strategy: none`.
  - `spring.data.redis.timeout: 100ms`, and open or closed per group when Redis is down (`-1` tokens
    included), with a metric and an alert.
- **Same day, infrastructure**:
  - `docs/infrastructure/docker/docker-setup.md`: one Redis with `allkeys-lru` for all services → an own Redis with
    `noeviction` for the gateway. IAM's `mfa_token`s must not be evicted either.
  - The gateway's Kubernetes `Service`: `LoadBalancer` → `ClusterIP`.
  - `docs/infrastructure/kubernetes/kubernetes-deployment.md`: remove the ingress annotations `rate-limit` and
    `rate-limit-window`. ingress-nginx has no annotations with these names, and 100 per minute per IP would
    contradict `ip-all`.
- **IAM days** (`docs/services/iam/overview.md`): the email limits per kind, and the `user.locked` event.
