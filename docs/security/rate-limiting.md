# Rate Limiting

How often a caller may call, and what happens above that. `docs/security/jwt-design.md` answers "who is
calling?" and `docs/security/authorization-design.md` "may they do this?"; this doc answers "may they do it
**this often**?".

Sections: [Layers](#layers) · [Algorithm](#algorithm)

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
