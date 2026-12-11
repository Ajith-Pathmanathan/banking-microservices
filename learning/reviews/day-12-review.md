# Code Review: Day 12 — Authentication Design, JWT Strategy (KAN-28, T0–T6)
**Date**: 2026-12-12 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 7

Files: `docs/security/jwt-design.md` (new), `DECISION.md` (ADR-012), `docs/api/core-endpoints.md`,
`docs/api/api-standards.md`, `docs/security/security-overview.md`, `docs/services/iam/overview.md`,
`infrastructure/scripts/seed-vault.sh` (T0, read only). Commits `cfb706c`, `71a60fe`, `a01c437`,
`789c5b1`, `b1fd627` plus the uncommitted T6 changes.

## Summary
**Verdict**: 🟡 Ready after fixes
**DONE WHEN**: 4/4 met (the Vault part checked from the seed script, not live) · **Findings**: fix now 🔴 0 · 🟠 3 · 🟡 3 · advanced 🟡 1 · 🔵 2 (+1 tests ticket)

This is a strong design day. The token follows the standards (RFC 9068 `at+jwt`, RFC 8725 pinned
`alg`, RFC 9700 refresh rotation, NIST AAL levels). Every claim, lifetime and trade-off is
explained in banking terms, and the old docs now point to one source. The biggest risk is a
**race in reuse detection** (F1): I reproduced it on PostgreSQL 15. A refresh that runs at the
same time as the session revoke leaves the thief a live refresh token in a session marked
"revoked". The lesson to take away: **revoking a group of rows with one `UPDATE … WHERE
session_id = ?` doesn't stop rows inserted while it runs.** If you need "nothing new after the
revoke", lock one parent row that both paths must go through.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 4 | `aal2` for money movement, the `403` kept out of the idempotency cache, limits named; enrolment hole in F2 |
| Architecture & patterns | 4 | Gateway verifies locally, IAM owns state, revocation over events instead of shared Redis. Race in F1 |
| Code quality | n/a | Design day, no code |
| Naming & structure | 5 | Standard claim names, `/problems/…` types follow the catalogue, `revoked:sid:<sid>` key scheme |
| Tests | n/a | No tests asked for; the future test list is KAN-244 |
| Security | 3 | Very good defaults (no PII, pinned `alg`, hashed opaque refresh tokens); F1, F2, F3 are real holes |
| Infrastructure | 4 | T0 clean: 2048-bit key generated into Vault, nothing in git or history |
| Observability & ops | 3 | Events for Audit and Notification are named; no lag guard or runbook for the revocation pipeline (KAN-241) |
| Documentation & collaboration | 3 | Excellent doc and ADR; contradictions (F4), idempotency exceptions out of sync (F5), commit and branch hygiene (F6) |
| System architecture | 4 | Fits the gateway → services model; outbox not documented yet (KAN-241) |

## Findings
Severity: 🔴 Critical (money loss, data corruption, security breach, compliance breach) ·
🟠 Major (production incident likely, rule/ADR violation, missing tests on money paths) ·
🟡 Minor (maintainability, naming, docs) · 🔵 Suggestion (polish, alternatives).

### F1. 🟠 Reuse detection can miss a token minted during the revoke
**Where**: `docs/security/jwt-design.md:265-284` (refresh steps 2 and 6–7), `:291-292` (revoke), `:217-218` (session data copied per token)
**Category**: Security

**What's wrong**
Reuse detection revokes the family with one statement:

```sql
UPDATE refresh_tokens SET revoked_at = now() WHERE session_id = :sid AND revoked_at IS NULL
```

A legitimate refresh of the same session (step 6 claims `RT2`, step 7 inserts `RT3`) can run
at the same time. Nothing makes the two wait for each other at the **session** level, only at
the level of the single row `RT2`.

**Why it matters (explained)**
In PostgreSQL's default isolation level (READ COMMITTED), an `UPDATE` finds its rows from a
snapshot taken when the statement starts. If it hits a row locked by another transaction, it
waits and re-checks **that row**. It never finds rows that were **inserted** by a transaction
that commits later. So the revoke waits for `RT2`, marks it revoked, and never sees `RT3`.

I ran it on `postgres:15-alpine` in a throwaway container. Transaction A, the thief's refresh:
claim `RT2`, insert `RT3`, commit 3 s later. Transaction B, the user's replay of `RT1`, starts
the session revoke 1 s after A:

```
 id  | used | revoked
 RT1 | t    | t
 RT2 | t    | t
 RT3 | f    | f      ← live refresh token in a "revoked" session
```

**Failure scenario:** the thief refreshed first ("Attacker refreshes first", `:351-355`) and keeps
refreshing every few seconds. The user opens the app, and their `RT1` replay triggers reuse
detection while one of the thief's refreshes is in flight. The thief's new token survives. The
user is logged out and told "we signed you out", but the thief keeps a working session for up
to 30 days and can still move money if the session is `aal2`. The thief can make this race
more likely just by refreshing in a tight loop.

**How to fix**
Give the session its own row, and make every refresh and every revoke lock it first:

```text
auth_sessions(id = sid PK, user_id, acr, created_at, session_expires_at, revoked_at)

refresh, step 2:  SELECT … FROM auth_sessions WHERE id = :sid FOR UPDATE   -- serialises the session
                  revoked_at IS NOT NULL → 401
revoke:           UPDATE auth_sessions SET revoked_at = now() WHERE id = :sid   -- one row, takes the same lock
                  (optionally also revoke its refresh_tokens rows, for the audit trail)
```

Now a revoke either waits for the in-flight refresh and then kills its new token too, because
every refresh checks `auth_sessions.revoked_at`, or it runs first and the refresh sees
`revoked_at`. The change also removes duplicated data: `acr` and `session_expires_at` move from
every token row (`:217-218`) to the session row. It's the natural home for the IAM overview's
`user_sessions` table (`docs/services/iam/overview.md:123`) and for "log out everywhere"
(`UPDATE auth_sessions … WHERE user_id = ?`). Update the storage sketch, steps 2/4/6, the
reuse-detection step 1, the "Docs still to align" list and ADR-012's refresh bullet.

**Learn more**
- PostgreSQL docs, "Transaction Isolation", 13.2.1 Read Committed (how `UPDATE` re-checks only the rows it found)
- Phantom rows, and locking a parent row as a serialisation point (the same idea as Day 7's `SELECT … FOR UPDATE` on the account)
- RFC 9700 §4.14.2, refresh token rotation and replay detection

### F2. 🟠 "A stolen password alone can't move money" isn't true until enrolling a second factor is protected
**Where**: `docs/security/jwt-design.md:458`, `:463-464`, `:492`, `:451-452`
**Category**: Security

**What's wrong**
The design states that reads need only `aal1` because "a stolen password alone can't move
money" (`:458`). A user without 2FA who tries to transfer gets a `403`, and the app sends them
"to set it up" (`:492`). Enrolment is "designed with the IAM service" (`:451-452`). Nothing says
**what proof enrolling the first factor needs**. The only session that user has is `aal1`, which
is exactly what someone with the stolen password gets.

**Why it matters (explained)**
A second factor only helps if the attacker can't register their **own** second factor. This is
one of the most common account-takeover paths in online banking. The attacker phishes the
password, logs in (`aal1`), enrols a TOTP app on their own phone, logs in again with password +
their code (`aal2`), and transfers the money. Every check in the design passes: the token
really is `aal2`. Regulators (PSD2 SCA RTS, Art. 24) require that issuing or binding a new
authentication factor be done securely and is itself a sensitive operation.

**How to fix**
You don't need to design the enrolment flow today (it's deferred to KAN-240), but write the
constraints so nobody builds the hole:
1. Binding the **first** second factor needs proof outside the `aal1` session: a one-time code
   sent to the email/phone already verified at onboarding, or the KYC step.
2. Adding or replacing a factor when one already exists needs `aal2` (that one is already in the
   rule of thumb at `:463-464`).
3. A newly bound factor gets a cool-down (e.g. 24 h) before it can authorise payments to new
   beneficiaries, and the customer is notified on every enrolment through the old channel.

Then reword `:458` to "a stolen password alone can't move money, provided factor enrolment
follows the rules below".

**Learn more**
- NIST SP 800-63B §6.1 (authenticator binding)
- PSD2 RTS on SCA, Art. 22–24 (personalised security credentials, association with the user)
- OWASP Multifactor Authentication Cheat Sheet, "Resetting / changing MFA"

### F3. 🟠 Logout with an expired access token silently leaves the session alive
**Where**: `docs/security/jwt-design.md:418-422`; follow-up `:584` ("logout takes no `refresh_token` body")
**Category**: Security

**What's wrong**
Logout needs `Authorization: Bearer <access_token>`, with no body, and takes the `sid` from the
token. Access tokens live 15 min, so a user who opens the app after an hour and taps "Log out"
sends an **expired** token. The gateway answers `401`. The doc says the client "treats that as
logged out too" (`:421`) and deletes its tokens. The server-side session is never revoked: the
refresh token stays valid for up to 7 days idle / 30 days absolute.

**Why it matters (explained)**
Logout is often the customer's reaction to "I think someone has my phone or my session". If a
copy of the refresh token exists (backup, malware, shared device), that copy keeps working
after a logout the customer believed succeeded. The UI says "logged out", the bank has no
record of a logout, and the audit trail can't show the customer tried. This is why OAuth
revocation (RFC 7009) authenticates the request with the **refresh token** itself.

**How to fix**
Recommended: `POST /v1/auth/logout` takes `{ "refresh_token": "…" }` in the body. IAM hashes it,
finds the session (`sid`), and revokes it (with F1's lock), whether the access token is
expired or missing. Return `204` even for an unknown token, so it can't be used as a probe. Keep
`Bearer` optional. The alternative, "client refreshes first, then logs out", fails when the
refresh token is already expired or revoked, and adds a round trip. Update `:418-422` and drop
the follow-up line at `:584` that removes the body from the IAM overview (that body was right).

**Learn more**
- RFC 7009, OAuth 2.0 Token Revocation
- "Fail-safe logout": what the client shows versus what the server knows

### F4. 🟡 Contradictions and leftover ticket labels in the design doc
**Where**: `docs/security/jwt-design.md:404` vs `:459`; `:118-120`; `:35, :36, :77, :79, :151, :152, :156, :160, :178, :305`; `docs/api/core-endpoints.md:41`
**Category**: Docs

**What's wrong**
- `:404` lists `POST /v1/accounts` among the "money-moving calls" that fail closed. `:459` says
  the same endpoint is `aal1` because "no money moves". A reader can't tell which rule governs it.
- `:119` says `scope` is "about 40% of the payload". The example's `scope` is 119 of 396 JSON
  characters, about 30%. The total of about 940 bytes is right (596 + 1 + 342 = 939).
- References to "(T3)", "(T4)", "T5" stay in the final doc (e.g. `:35` "the optional deny-list
  (T4)", `:79` "Considered again in T5", `:178` "The schema is designed in T3"). The sub-task
  numbers mean nothing to a reader who isn't looking at Jira, and the sections now exist.
- `core-endpoints.md:41` lists three endpoints and then says "these two calls".

**Why it matters (explained)**
A design doc is a contract that the gateway and IAM developers will implement literally. Two
rules for one endpoint means two different implementations.

**How to fix**
Pick one for `POST /v1/accounts`. I'd keep it **fail open**, consistent with `aal1` and "no
money moves", and change `:404` to "money-moving calls (`POST /v1/transfers`,
`POST /v1/payments`)". Correct 40% → 30%. Replace each `(Tn)` with a section link such as
`[Logout and revocation](#logout-and-revocation)`. Fix "these two calls" → "these calls".

**Learn more**
- Docs-as-code: one source, link instead of repeat (you already did this well in T6)

### F5. 🟡 The idempotency exceptions for the new auth endpoints are out of sync
**Where**: `DECISION.md:437` (ADR-012) vs `DECISION.md:397` (ADR-011) and `:151` (ADR-004 amendment); `docs/patterns/idempotency.md:393`; `docs/security/jwt-design.md:418-425`
**Category**: Docs / Banking correctness

**What's wrong**
ADR-012 says refresh and mfa-verifications take no `X-Idempotency-Key`, "ADR-011 amended".
ADR-011 (`:397`) and the ADR-004 amendment (`:151`) still list only register and login, and
`idempotency.md:393` only "Login". Logout and logout-all are authenticated `POST`s. ADR-011
requires the key on every `POST`, but the design never says whether they take it or are
exceptions.

**Why it matters (explained)**
Idempotency is enforced by a generic filter (`idempotency.md`). Whoever builds that filter reads
ADR-011 and the pattern doc, not ADR-012. Then either refresh starts demanding a key (every
client breaks), or the filter gets a hard-coded exception list that drifts again. In a bank,
"which endpoints are exempt from idempotency" must be listed in one place.

**How to fix**
1. Decide on logout and logout-all. They're naturally idempotent (revoking twice is a no-op), so
   I'd make them exceptions too.
2. Put the complete list in one place, `docs/patterns/idempotency.md` (table near `:393`).
3. Add a dated amendment line under ADR-011 and ADR-004 that points to it, as you did for Day 11.

**Learn more**
- `docs/patterns/idempotency.md`, ADR-004, ADR-011
- Naturally idempotent vs key-based idempotent operations

### F6. 🟡 Day 12 commits are on the Day 11 branch, and three messages start with a space
**Where**: branch `KAN-27-day-11-api-design-restful-standards` (ahead of origin by 5); commits `cfb706c`, `789c5b1`, `b1fd627`
**Category**: Collaboration

**What's wrong**
- All five Day 12 commits sit on the Day 11 branch. The convention (`CLAUDE.md`) is one branch
  per ticket, e.g. `feature/KAN-28-day-12-jwt-design`.
- `cfb706c`, `789c5b1` and `b1fd627` have the subject `" KAN-23x …"`, with a leading space. So
  `git log --grep='^KAN-234'` finds nothing, and Jira's smart-commit matching and any changelog
  script keyed on `^KAN-` miss them.
- The T6 changes are uncommitted next to the `learning/jira-backup/` changes.

**Why it matters (explained)**
In a team, the branch name is how a reviewer, CI and Jira link the work to the ticket. A PR
"Day 11" that silently contains Day 12's security design gets merged without the security
review it needs. Commit subjects are parsed by tools, so one stray space breaks the link to the
ticket.

**How to fix**
Nothing is pushed yet, so it's cheap:
1. `git switch -c feature/KAN-28-day-12-jwt-design`, which takes the 5 commits with it. Then
   reset the Day 11 branch to `origin/KAN-27-…` (or simply don't push it again).
2. Reword the three subjects: `git rebase -i origin/KAN-27-day-11-api-design-restful-standards`
   and mark `cfb706c`, `789c5b1`, `b1fd627` as `reword`. Check your commit template or editor
   for what adds the space.
3. Commit T6 on its own, and the Jira backup in a separate `chore(jira)` commit.

**Learn more**
- Conventional Commits 1.0; Jira smart commits
- `git rebase -i` (reword), and why you only rewrite unpushed history

## Architecture review (whole application)

Day 12 fits the system well. The gateway becomes the single verifier for every request with no
call to IAM. IAM keeps all session state in its own database. Revocation reaches the gateway
through `banking.user.events` instead of IAM writing into the gateway's Redis, which respects
ADR-002 (database per service). The `acr` check sits in the services that own the money
movement, before the idempotency claim (`core-endpoints.md:55`), which is exactly right.

```mermaid
flowchart LR
    IAM[(IAM DB)] -- outbox, not yet documented --> K[[banking.user.events]]
    K -- consumer, no lag guard --> GW[Gateway]
    GW --> R[(Gateway Redis<br/>revoked:sid:*)]
    GW -- "Redis down: GET open, money POST closed" --> S[Transaction / Payment]
    K -. "consumer down: everything open (KAN-241)" .-> GW
```

### F7. 🟡 Advanced (KAN-241): The revocation pipeline has only one designed failure mode
**Where**: `docs/security/jwt-design.md:383-406`; `DECISION.md:435`
**Category**: Architecture (system)

**What's wrong**
The "≤ 5 s" promise depends on IAM outbox → Kafka → gateway consumer → Redis. Only "Redis
down" is designed. The outbox isn't defined anywhere in `docs/`. If the consumer is down or
lagging while Redis is healthy, the gateway finds no deny-list entries and lets everything
through, money included, for up to 16 min. Transaction and Payment trust the gateway alone.

**Why it matters (explained)**
Fraud lock is the case that justified the deny-list (`:379`). A Kafka rebalance or a stuck
consumer at the wrong moment brings back exactly the 16-minute window the design set out to
close, and nothing alerts on it.

**How to fix**
Document the outbox pattern. The consumer writes a heartbeat and the gateway treats a stale one
like "Redis down" (money routes fail closed). Alert on consumer lag. Optionally, Transaction and
Payment check user status (gRPC to IAM, cached ≤ 5 s) before starting a saga. Details in KAN-241.

**Learn more**
- Transactional outbox (microservices.io); Kafka consumer lag monitoring

### F8. 🔵 Advanced (KAN-242): Reuse-detection false alarms on lost responses
**Where**: `docs/security/jwt-design.md:308-312`
**Category**: Security / UX

A lost refresh response on a mobile network leads to a retry with the used token, which
revokes the session and sends a "suspicious activity" message. Single-flight refresh doesn't
help here. The industry answer is a short grace window (Auth0 calls it the "reuse interval",
Okta a "grace period"): for about 30 s the immediate predecessor may be replayed once and gets
the same successor. Details in KAN-242.

### F9. 🔵 Advanced (KAN-243): JWKS fetching and `iss` hardening in the gateway
**Where**: `docs/security/jwt-design.md:133-134`, `:29`
**Category**: Security

"Unknown `kid` → refresh the JWKS once" has no rate limit, so tokens with random `kid`s make the
gateway fetch IAM's JWKS on every request. The JWKS cache lifetime and the behaviour when IAM is
down aren't stated. `iss` is one fixed `https://iam.banking.local` (`.local` is the mDNS
special-use domain, RFC 6762); it should be a per-environment URL from config. Nimbus
`JWKSourceBuilder` provides caching, rate limiting and outage tolerance. Details in KAN-243.

| Issue | Files / docs / ADRs to change | Ticket | Priority |
|---|---|---|---|
| F1 reuse-revoke race | `jwt-design.md` refresh flow + storage sketch, ADR-012, IAM overview `user_sessions` | fix now | before IAM refresh is built |
| F7 revocation pipeline failure modes | `jwt-design.md`, new `docs/patterns/transactional-outbox.md`, gateway overview, ADR-012 | KAN-241 | before the gateway deny-list is built |
| F8 grace window | `jwt-design.md` refresh flow | KAN-242 | before go-live (mobile) |
| F9 JWKS / `iss` hardening | `jwt-design.md` verifier rules, gateway overview | KAN-243 | before the gateway is built |

## Missing tests
Day 12 is a design day and the plan asked for no tests. The test list for when IAM and the
gateway are built is in **KAN-244**. The most important cases:

| Test class | Test case | Scenario | Why |
|---|---|---|---|
| `AccessTokenVerifierTest` | `verify_whenAlgNone_thenRejected`, `verify_whenHs256SignedWithPublicKey_thenRejected` | algorithm confusion | RFC 8725 |
| `AccessTokenVerifierTest` | `verify_whenTypIsJwt_thenRejected` | valid signature, `typ: JWT` | only `at+jwt` is an access token |
| `RefreshTokenServiceIT` | `refresh_whenRevokeRacesRefresh_thenNoLiveTokenLeft` | reuse revoke concurrent with a valid refresh | F1 |
| `RefreshTokenServiceIT` | `refresh_whenTwoParallelRequests_thenOnlyOneSucceeds` | same token, two threads | row-count claim |
| `RefreshTokenServiceIT` | `reuseRevoke_whenRequestFails_thenRevokeCommitted` | revoke followed by `401` | the `REQUIRES_NEW` pitfall (`:297-299`) |
| `TransferAcrIT` | `createTransfer_whenAal1_then403AndKeyNotStored` | `aal1`, then retry with `aal2` and the same key | the `acr` check runs before the idempotency claim |
| `RevocationFilterIT` | `request_whenRedisDown_thenGetAllowedAndTransfer503` | Redis stopped | fail open / fail closed rule |
| `LogoutIT` | `logout_whenAccessTokenExpired_thenSessionStillRevoked` | expired access token | F3 |

## What you have to correct
1. **F1**: add a session row (`auth_sessions`, aligned with the IAM overview's `user_sessions`) that every refresh locks with `SELECT … FOR UPDATE` and checks for `revoked_at`. Revoke by updating that row, and move `acr` and `session_expires_at` onto it. Update the storage sketch, refresh steps, reuse detection and ADR-012.
2. **F2**: write the constraints on factor enrolment (out-of-band proof for the first factor, `aal2` to change one, cool-down and notification) and qualify the claim at `jwt-design.md:458`.
3. **F3**: make logout authenticate with the refresh token in the body (RFC 7009 style), work with an expired access token, and always return `204`. Remove the "logout takes no `refresh_token` body" follow-up.
4. **F4**: settle `POST /v1/accounts` (fail open, not money-moving), correct 40% → 30%, replace the `(Tn)` labels with section links, and fix "these two calls" in `core-endpoints.md:41`.
5. **F5**: decide logout and logout-all idempotency, list every auth exception in `docs/patterns/idempotency.md`, and add amendment lines under ADR-011 and ADR-004.
6. **F6**: move the Day 12 commits to `feature/KAN-28-day-12-jwt-design`, reword the three subjects without the leading space, and commit T6 and the Jira backup separately.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-241 | F7 | Revocation pipeline: outbox, consumer lag guard, service-level status check |
| KAN-242 | F8 | Refresh token reuse grace window for lost responses |
| KAN-243 | F9 | Gateway JWKS cache, unknown-`kid` refetch limit, per-environment `iss` |
| KAN-244 | Missing tests | Tests for verification, rotation, MFA, revocation |

All four are linked to KAN-240 (Day 12 advanced) and sit under the Advanced Pass epic (KAN-145).

## What you did well
- **No PII and no `roles` in the token, with a reason for every claim left out** (`jwt-design.md:66-80`). The test "does a service need it to decide *this* request?" is the right one, and moving `kyc_level` to a live gRPC check (`:74`) shows you thought about stale claims, not just size.
- **Verifier rules in order, `alg` pinned, `typ: at+jwt` required** (`:128-139`), including the Nimbus default you'd otherwise trip over (`:131-132`). Most teams learn about algorithm confusion from an incident.
- **Opaque, hashed refresh tokens with a row-count claim** (`:191-199`, `:272-276`). That's Day 7's optimistic locking applied to a new problem. The `REQUIRES_NEW` warning (`:297-299`) is exactly the bug a Spring developer would write.
- **The `acr` check runs before the idempotency claim** (`:466-469`, `core-endpoints.md:55`), so a `403` never poisons the key. It's subtle, and it shows you understand how the idempotency filter and authorisation interact.
- **"7 days vs 30 days" settled as two different limits** (`:167-178`), not by picking a number. Real systems need both.
- **One source of truth**: `security-overview.md:71` and the IAM overview now summarise and link instead of repeating claims (T6), the same move as Day 11.

## DONE WHEN checklist
- [x] An RS256 key pair exists and the private key is **not** in git. `git ls-files | grep -Ei '\.(pem|key|p12|jks)$'` → no output; `git log --all -p | grep -c 'PRIVATE KEY'` → `0`; `.gitignore:69-70`; `seed-vault.sh:39-48` generates a 2048-bit RSA key into `secret/jwt/private-key` and derives `secret/jwt/public-key`. *Vault content not checked live: the container wasn't running.*
- [x] Claims are documented: `sub`, `iat`, `exp`, `jti`, `acr`, `scope`. `jwt-design.md:27-38`, full example `:87-116` (decodes to exactly the table; no `email|first_name|usr_` in the payload).
- [x] Access and refresh TTLs are chosen with a written justification. `jwt-design.md:149-154`; `expires_in: 900` in `core-endpoints.md` matches.
- [x] You can explain in one paragraph why not HS256. `jwt-design.md:550-564` (uncommitted), and ADR-012 `DECISION.md:418`.
- [x] Also covered: refresh flow (`:182`), revocation (`:363`), 2FA (`:436`). F1–F3 are corrections to these, not missing items.

## Production-readiness gaps
- A runbook for "signing key leaked" exists (`secret-rotation.md`); one for "revocation pipeline degraded" and "IAM down" does not (KAN-241).
- Metrics to define on the IAM day: refresh rate, reuse detections per hour (a spike means stolen tokens or a client bug), `mfa_token` failures, deny-list size, consumer lag.
- Key custody: the private key sits in Vault KV and IAM signs in-process. An HSM/KMS is on the deferred list (KAN-240).
- PSD2 dynamic linking (per-transaction step-up) and `auth_time` are deferred (KAN-240). Until then, an `aal2` session authorises transfers for 30 days, bounded by transfer limits.

## Learning plan from this review
1. **Isolation levels and phantoms**: why one `UPDATE … WHERE group_id = ?` doesn't fence off concurrent inserts (F1). PostgreSQL docs, chapter 13 "Concurrency Control".
2. **Authenticator lifecycle**: binding, recovery and replacement of second factors (F2). NIST SP 800-63B §6.
3. **OAuth token revocation**: RFC 7009, and how it differs from session logout (F3).
4. **Transactional outbox and consumer lag** (F7). microservices.io "Transactional outbox"; Confluent docs on consumer lag.
5. **Refresh token rotation in practice**: Auth0 / Okta reuse interval (F8).

## Questions to reflect on
1. In F1's race, what would change under `SERIALIZABLE` isolation? Which transaction would fail, and is a retry safe?
2. A customer reports their phone stolen and calls the bank. Which of the three revocation cases applies, and what exactly stops the thief, at which second?
3. If the thief has the password **and** the customer's email inbox, which of F2's enrolment rules still hold?
4. Why is it safe that `/v1/auth/refresh` has no `X-Idempotency-Key`, while `/v1/transfers` must have one? What would a cached refresh response leak?
5. The deny-list TTL is 960 s. What breaks if someone later raises the access TTL to 30 min and forgets this number? Where else is "15 min" hard-coded (`secret-rotation.md`)?
