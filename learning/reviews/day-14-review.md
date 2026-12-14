# Code Review: Day 14 — Rate Limiting & DDoS Protection (KAN-30, T1–T6)
**Date**: 2026-12-15 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 11

Branch `feature/KAN-30-day-14-rate-limiting`, commits `d982ae9` … `c7a51f9`. Line numbers refer to `c7a51f9`.
Files: `docs/security/rate-limiting.md` (new), `security-overview.md`, `jwt-design.md`, `authorization-design.md` (all
`docs/security/`), `docs/api/api-standards.md`, `docs/api/core-endpoints.md`, `docs/services/api-gateway/overview.md`,
`docs/services/iam/overview.md`, `docs/implementation/step-by-step-guide.md`, `docs/DOCUMENTATION-MAP.md`,
`learning/QUICK_REFERENCE.md`.

> **Not an independent review.** The same assistant wrote Day 14 and this review. Where possible, findings were
> checked against source code or by running them. Read F1–F5 yourself before you merge.

## Summary
**Verdict**: 🟡 Ready after fixes
**DONE WHEN**: 4/4 met · **Findings**: fix now 🔴 0 · 🟠 5 · 🟡 3 · advanced 🟡 3 · 🔵 0

The base is good: limits before *and* after authentication, one atomic script, exact header definitions and honest
weak spots. The major findings share one theme: **a protection was designed for the normal case, and the unusual case
turns it off or turns it against the customer.** Redis is full instead of down (F1), the action isn't in the table
(F2), thousands of customers share one mobile IP (F3), the attacker triggers our own emails (F4), the platform
changes what "client IP" means (F5). The most important lesson is F1: the doc claimed something that nobody had tried,
and trying it took five minutes.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 4 | Same idempotency key after a `429`; money fails closed, with a hole (F1, F2) |
| Architecture & patterns | 4 | Right layer for each limit |
| Code quality | 4 | Only the IAM example; the rollback bug was found, the timing leak was not (F6) |
| Naming & structure | 5 | Limit names are used everywhere the same way |
| Tests | n/a | Design day; listed in KAN-268 |
| Security | 3 | F1, F2, F4, F5 |
| Infrastructure | 4 | Own Redis with `noeviction`; ingress-nginx is retired (F10) |
| Observability & ops | 3 | Alerts are named, thresholds mostly not |
| Documentation & collaboration | 5 | One doc wins, all others point to it |
| System architecture | 4 | Redis is now needed to move money; high availability is already in KAN-265 |

## Findings

### F1. 🟠 With a full Redis, a logged-out session can move money
**Where**: `docs/security/rate-limiting.md:356`, `:358-361`, `:373`
**Category**: Security

**What's wrong**
The doc says that when memory is full the limiter "behaves as if Redis were down". For transfers that would mean
`503`. It isn't what happens. Tried with Redis 7.4.12, `noeviction` and a full memory:

| Call | Result |
|---|---|
| Write a new `revoked:sid:new` | `OOM command not allowed` |
| `EXISTS revoked:sid:new` | `0`, i.e. "not revoked", **without any error** |
| Rate limiter script | `OOM command not allowed`, which Spring's `RedisRateLimiter` turns into **allowed** |

**Why it matters (explained)**
*Fail closed* means: if we can't check, we refuse. A check can also give a wrong answer without failing. Here the read
works, but the fact it looks for was never written. Scenario: a phone is stolen, the customer signs out everywhere, and
Redis is full. The entry isn't saved, the gateway finds nothing, and the thief's token moves money for up to
16 minutes. An attacker with many IPs can even cause it, since each new IP creates keys.

**How to fix**
For money movement, treat **any** Redis error as "closed", including the limiter's write. Spring hides that error: it
returns `allowed = true` with `-1` tokens left. Our filter must read `-1` as "not counted" → `503`. If Redis can't
write, the limiter's write fails too, so no money moves until memory is free.

**Learn more**
- Fail-open and fail-closed; "read works, write fails" as its own failure mode
- [Redis key eviction](https://redis.io/docs/latest/develop/reference/eviction/) · `RedisRateLimiter.java` in Spring Cloud Gateway

### F2. 🟠 Actions that aren't in the "Redis is down" table are open
**Where**: `docs/security/rate-limiting.md:369-373`, `docs/security/jwt-design.md:446`
**Category**: Security

**What's wrong**
Only `POST /v1/transfers` and `POST /v1/payments` are closed. `jwt-design.md` says "everything else fails open". That
includes **approving a held transfer**, approving a staff role, adding a beneficiary and changing an email or phone
number.

**Why it matters (explained)**
ADR-013 uses *deny by default*: what isn't listed is refused. This table does the opposite. Scenario: a compliance
officer's session is revoked because the laptop is gone. Redis is down, so the old token still approves a held 50,000
transfer. The rule "a revoked token must never move money" is broken by an endpoint nobody listed.

**How to fix**
Turn the default around: **every change is closed unless it is listed as open.** One exception is needed: actions that
*stop* harm (freeze, suspend, sign out, disable staff) stay open, because refusing them helps the attacker.

**Learn more**
- Deny by default (OWASP Authorization Cheat Sheet) · ADR-013

### F3. 🟠 60 refreshes a minute per IP signs out customers on mobile networks
**Where**: `docs/security/rate-limiting.md:104`
**Category**: Architecture

**What's wrong**
`ip-auth` allows 60 calls a minute for `refresh`, `logout` and 2FA together. The reason given counts 500 apps behind one IP.
The next row says that "an office or mobile network shares one IP", and a mobile network shares it among many more.

**Why it matters (explained)**
Mobile operators put thousands of phones behind one IPv4 address (*carrier-grade NAT*). Each app refreshes every 15
minutes, so 60 a minute is enough for 900 apps. With 2,000 active customers on one address, half of the refreshes get
`429`, and the app stops working for people who did nothing wrong. They can't even log out. The limit also protects
little: a refresh token has 256 random bits, so nobody can guess one, and 2FA codes already have their own limit of 5.

**How to fix**
Raise `ip-auth` to 600 a minute with a burst of 120: enough for about 9,000 apps per address, and still only 10 calls a
second. `ip-login` stays strict, because passwords *can* be guessed; say in the first case that mobile networks are
affected too.

**Learn more**
- Carrier-grade NAT (RFC 6598) · choosing a limit from the thing it protects

### F4. 🟠 An attacker can use up the customer's password-reset emails
**Where**: `docs/security/rate-limiting.md:141`, `:145-146`
**Category**: Security

**What's wrong**
Two rules collide. Each lock sends the owner an email, and one address gets at most 3 emails an hour, "all kinds
together". Also, nothing says *how* IAM sends it: Notification sends emails, and no event exists for a lock.

**Why it matters (explained)**
An attacker can lock a user 4 times an hour. The first three lock emails use up the hour. Now the real owner asks for a
password reset, the only way out of the lock. The response is the normal `200`, but no email is sent, **silently**. Each
rule is right alone; together they lock the customer out completely.

**How to fix**
Count **per kind**, so one kind can't use up another. Send the lock email at most once a day per user. IAM publishes
`user.locked` on `banking.user.events`, Notification sends the email, and Audit gets its record from the same event.

**Learn more**
- Feature interaction: test two protections *together* · `docs/architecture/event-driven-architecture.md`

### F5. 🟠 On Kubernetes, Spring Boot already replaces the client IP, with the one an attacker can fake
**Where**: `docs/security/rate-limiting.md:339-349`
**Category**: Security

**What's wrong**
The doc says `getRemoteAddress()` is the ingress's address. On Kubernetes it isn't. If `server.forward-headers-strategy`
isn't set, Spring Boot detects the platform and turns on Netty's handling of `X-Forwarded-For`
(`NettyWebServerFactoryCustomizer`). Netty takes the **first** entry (`DefaultHttpForwardedHeaderHandler`), the one the client
can write.

**Why it matters (explained)**
`maxTrustedIndex(1)` reads the header itself and stays correct. But any other code that uses `getRemoteAddress()`, such as
the fallback when the header is missing, a log line or an audit entry, gets a value the attacker may have chosen. With a
proxy that *appends* to the header, "1,000 logins from 1,000 IPs" may be one machine. It also works differently on a
laptop than in the cluster, so a local test never shows it.

**How to fix**
Set `server.forward-headers-strategy: none` and resolve the IP in one place, with `maxTrustedIndex`. Everything (limits,
logs, audit) uses that result.

**Learn more**
- [Spring Boot: running behind a front-end proxy](https://docs.spring.io/spring-boot/how-to/webserver.html#howto.webserver.use-behind-a-proxy-server)

### F6. 🟡 The response time shows which emails are registered
**Where**: `docs/services/iam/overview.md:1225-1226`, `docs/security/rate-limiting.md:147-148`
**Category**: Security

**What's wrong**
The lock rule demands the same response time. The example follows it for a locked user, but an **unknown** email is
refused at once, without a hash.

**Why it matters (explained)**
BCrypt with cost 12 takes a few hundred milliseconds on purpose. An answer after 5 ms means "not a customer". The text
of the response is the same, but the clock gives the answer away (a *timing side channel*). The result is a clean list
of the bank's customers for phishing.

**How to fix**
For an unknown or locked user, check the password against a fixed dummy hash with the same cost, then answer `401`.

**Learn more**
- [OWASP Authentication Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/Authentication_Cheat_Sheet.html), "Authentication and Error Messages"

### F7. 🟡 The doc understates what the lock costs the customer
**Where**: `docs/security/rate-limiting.md:162-163`, `:188`
**Category**: Docs

**What's wrong**
"15 minutes … costs the real owner less" is true for one lock. But rule 2 locks again after **one** more wrong
password, so one request every 15 minutes keeps a customer out for as long as the attacker likes.

**Why it matters (explained)**
One IP may try 10 logins a minute, so it can keep 10 × 15 = **150 customers** locked. A design may have a weakness; it may
not hide it, because then nobody plans for it.

**How to fix**
State the number and the way out (password reset) and link the real fix, KAN-266.

### F8. 🟡 Two docs give different Redis timeouts
**Where**: `docs/architecture/communication-patterns.md:343`, `docs/security/rate-limiting.md:377-379`
**Category**: Docs

**What's wrong**
The general table says 1 s and 3 retries for Redis, the new doc 100 ms. The gateway isn't named as an exception.

**Why it matters (explained)**
Whoever builds the gateway from the table gets up to 4 seconds of waiting per Redis call, several times per request, in front of
*every* request of the bank. When Redis hangs, the gateway hangs.

**How to fix**
Add a row "API Gateway → Redis: 100 ms, no retry".

### F9. 🟡 Advanced (KAN-266): the login lock can be used against the customer
**Where**: `docs/security/rate-limiting.md:149-151` · **Category**: Security

F7 makes the weakness visible; this ticket removes it. A *device cookie* lets a known phone log in while strangers are
locked out. The ticket also covers the missing final stop: about 96 guesses a day are possible forever, while NIST SP
800-63B-4 (3.2.2) allows at most 100 failures in a row.

### F11. 🟡 Advanced (KAN-268): no tests for limits, Redis failure and the lock
**Category**: Tests. See [Missing tests](#missing-tests).

## Architecture review (whole application)

Day 14 fits the design: the gateway stays free of business rules, and IAM owns everything about logins. The new
dependency is worth saying out loud: **without the gateway's Redis no money moves.** That is the right choice, and it
makes Redis high availability a requirement before go-live (already in KAN-265).

### F10. 🟡 Advanced (KAN-267): the planned ingress controller is retired
**Where**: `docs/infrastructure/kubernetes/kubernetes-deployment.md:335-366`
**Category**: Architecture (system)

**What's wrong**: The plan uses ingress-nginx. Its repository is archived (last push March 2026).
**Why it matters**: It is the first thing the internet reaches and it holds our TLS keys, but it gets no more security fixes.
It also fills in the `X-Forwarded-For` that every IP limit depends on.
**How to fix**: Choose between the Kubernetes Gateway API and a cloud load balancer, and record it as an ADR before roadmap Day 95.
**Learn more**: [Kubernetes Gateway API](https://gateway-api.sigs.k8s.io/)

| Issue | Change | Ticket | Priority |
|---|---|---|---|
| F10 ingress-nginx retired | `kubernetes-deployment.md`, new ADR | KAN-267 | Before Day 95 |
| "Kong / Custom Go" in the diagram | `system-overview.md:79`, `README.md:145,288` | None; already reported in `day-04-review.md` | With the next docs change |

## Missing tests
The plan didn't ask for tests. The table with 12 cases is in **KAN-268**. The three to write first:

| Test class | Test case | Why |
|---|---|---|
| `RedisFailureIT` | `transfer_whenRedisMemoryFull_then503` | F1 |
| `LoginLockIT` | `fiveWrongPasswords_thenLockedAndCommitted` | The rollback trap is easy to bring back |
| `IpRateLimitWebFilterIT` | `fakedForwardedFor_thenSameBucket` | F5 |

## What you have to correct
1. **F1**: any Redis error, the limiter's included, closes money movement.
2. **F2**: every change is closed by default when Redis is down; actions that stop harm stay open.
3. **F3**: `ip-auth` to 600 a minute, burst 120, in every doc.
4. **F4**: email limits per kind, lock email once a day, `user.locked` event.
5. **F5**: `server.forward-headers-strategy: none`, one place that resolves the IP.
6. **F6**: dummy hash for unknown emails.
7. **F7**: state the real cost of the lock.
8. **F8**: gateway row in the timeout table.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-266 | F9 | Device cookies, final stop after 100 failures |
| KAN-267 | F10 | Replace ingress-nginx |
| KAN-268 | F11 | Tests |

## What you did well
- **Limit per IP before authentication** (`rate-limiting.md:47-50`). Many teams put one limiter on the route and never notice that bad tokens pass it unlimited.
- **The same `401` for a locked user** (`:145-148`). It closes a leak that the earlier design had.
- **Same idempotency key after a `429`** (`:256-257`), with the reason. That is how retries stay safe with money.
- **Weak spots are written down**: the campus case says "No" (`:186`). Reviewers trust a doc more when it does that.
- **The test result is in the doc** (`:316-329`), including why call 10 left 1 token and not 0.

## DONE WHEN checklist
- [x] The algorithm is chosen and justified — `rate-limiting.md:54-88`
- [x] Per-IP, per-user and per-endpoint limits are tabulated — `:100-107` (F3 changes one number)
- [x] The `429` response includes `Retry-After` — `:198-216`, `:227`
- [x] Redis key design and TTLs are documented — `:279-311`, tried out in `:316-329`

## Production-readiness gaps
- Redis high availability and an alert threshold for "open without a check" (KAN-265)
- Edge protection against floods (KAN-265)
- Limits checked against real traffic; today's numbers are estimates

## Learning plan from this review
1. **Fail-open and fail-closed**, with partial failures: the cause of F1 and F2. Start with the Redis eviction page.
2. **Proxies and `X-Forwarded-For`**: every IP-based protection depends on it. Read Spring Boot's proxy section.
3. **Abuse of protections**: ask of each control "how would I use this *against* the customer?" OWASP's page on device cookies is a good example.
4. **Timing side channels**: OWASP Authentication Cheat Sheet.

## Questions to reflect on
1. Redis can read but not write. Which of our checks gives a wrong answer without an error?
2. Why may "freeze account" stay open when Redis is down, while "approve transfer" may not?
3. An attacker knows 150 customer emails and has one IP. What can they do, and what do the customers notice?
4. Why is a strict IP limit right for passwords and pointless for refresh tokens?
