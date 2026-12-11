# Code Review: Day 12 — Authentication Design, JWT Strategy (KAN-28, T0–T6), re-review
**Date**: 2026-12-12 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 7
**Previous review**: [day-12-review.md](day-12-review.md)

Branch `feature/KAN-28-day-12-jwt-design`, commits `cfb706c` … `9613e24` (fixes in `4a66868`).
Files: `docs/security/jwt-design.md`, `DECISION.md`, `docs/patterns/idempotency.md`,
`docs/api/core-endpoints.md`, `docs/api/api-standards.md`, `docs/security/security-overview.md`,
`docs/services/iam/overview.md`.

## Summary
**Verdict**: 🟡 Ready after fixes (minor only: no 🔴 or 🟠 left)
**DONE WHEN**: 4/4 met · **Findings**: fix now 🔴 0 · 🟠 0 · 🟡 2 · advanced 0 new (KAN-241…244 unchanged)

All three major findings are fixed properly, not patched over. The reuse-detection race (F1) is
closed by a session row that every refresh and every revoke locks. I re-ran the race on
PostgreSQL 15 with the new rules: the thief's new token survives as a row, but its session is
revoked, so refresh step 4 rejects it. The enrolment rules (F2) and the logout by refresh token
(F3) are what a bank's security review would ask for. What's left is small: three commit
subjects still start with a space (F6, half done), and two loose ends from the F1 rewrite (N1).
The lesson of this round: **when you move state to a new place (token rows → session row), grep
every sentence that described the old place.** That is where N1 comes from.

## Re-check of the previous review
| Finding | Status | Evidence |
|---|---|---|
| F1 🟠 Reuse detection can miss a token minted during the revoke | ✅ Fixed | `jwt-design.md:205-250` (`auth_sessions`, the explanation of why), `:291-292` (step 3 `FOR UPDATE`), `:316-318` (revoke = one locked row). The `REQUIRES_NEW` self-deadlock is explained too (`:323-329`). Re-run on `postgres:15-alpine`: `RT3 \| session_revoked = t` |
| F2 🟠 Enrolment hole ("stolen password can't move money") | ✅ Fixed | `jwt-design.md:494-512`, four rules incl. contact-detail changes at `aal2` (rule 3, which closes the bypass of rule 1); claim qualified at `:518`; ADR-012 Decision and Consequences updated |
| F3 🟠 Logout with an expired access token leaves the session alive | ✅ Fixed | `jwt-design.md:449-456`: refresh token in body (RFC 7009 style), no `Authorization`, always `204`; logout-all says "refresh first" (`:457-459`); alignment list updated |
| F4 🟡 Contradictions and leftover `(Tn)` labels | ✅ Fixed | `POST /v1/accounts` fails open (`:431`), money calls only transfers/payments (`:436`); 30% (`:119`); no `(T3)`/`(T4)`/`(T5)` left (`grep -nE '\(T[0-9]' jwt-design.md` → no output); `core-endpoints.md:41` "these calls" |
| F5 🟡 Idempotency exceptions out of sync | ✅ Fixed | One list in `idempotency.md:395-407`; amendment lines in `DECISION.md:153` (ADR-004) and `:401` (ADR-011); ADR-012 bullet points to it; `core-endpoints.md:41` links to it |
| F6 🟡 Branch and commit hygiene | ⚠️ Partly fixed | ✅ Work moved to `feature/KAN-28-day-12-jwt-design`; the Day 11 branch is back at `origin` (`5b89e53`); T6 + fixes (`4a66868`) and the Jira backup + review (`9613e24`) are separate commits. ❌ `cfb706c`, `789c5b1`, `b1fd627` still have the subject `" KAN-23x …"`, so `git log --grep='^KAN-234'` still finds nothing. The branch has no upstream yet, so rewording is still free |
| F7 🟡 Advanced (KAN-241) revocation pipeline | Open, advanced | Not blocking |
| F8 🔵 Advanced (KAN-242) grace window | Open, advanced | Not blocking |
| F9 🔵 Advanced (KAN-243) JWKS / `iss` | Open, advanced | Not blocking |
| Missing tests (KAN-244) | Open, advanced | Not blocking; add `logout_whenAccessTokenExpired…` stays valid, and the race test now checks the session-lock design |

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | 5 | Money movement needs `aal2`, and `aal2` can no longer be reached with a password alone |
| Architecture & patterns | 5 | Session row as the serialisation point; state stored once (`acr`, absolute expiry) instead of copied per token |
| Code quality | n/a | Design day |
| Naming & structure | 5 | `auth_sessions` / `revoke_reason` values are clear and enumerable |
| Tests | n/a | Future tests in KAN-244 |
| Security | 4 | All three holes closed; the hardening items are tracked in KAN-241…243 |
| Infrastructure | 4 | Unchanged since v1 (T0 clean) |
| Observability & ops | 3 | Unchanged; `revoke_reason` helps auditing; pipeline monitoring in KAN-241 |
| Documentation & collaboration | 4 | One source per topic; F6 rewording and N1 left |
| System architecture | 4 | Unchanged; outbox still to document (KAN-241) |

## Findings

### N1. 🟡 Two loose ends from the F1 rewrite
**Where**: `docs/security/jwt-design.md:296-297` (refresh step 7); `docs/security/security-overview.md:77`; `docs/security/jwt-design.md:431-437` (line wrapping)
**Category**: Docs

**What's wrong**
1. Refresh **step 7** says "else revoke the session and `401`". That is the same "revoke, then
   fail" shape as reuse detection, but the warning about it ("the revoke must commit even
   though the request fails", `:323-329`) is written only under Reuse detection.
2. `security-overview.md:77` still says "**refresh tokens** revoked in IAM". After F1 the
   session row is what gets revoked (`jwt-design.md:397-399`, ADR-012).
3. `:431-437`: the two "If Redis is down" bullets were re-wrapped by hand. One line is about 150
   characters, another breaks after "The worst case". Cosmetic only.

**Why it matters (explained)**
A developer implements step 7 as `throw new AuthenticationRequiredException()` inside the
`@Transactional` refresh method. Spring rolls back on a runtime exception, so the session revoke
**and** its outbox event disappear. The user still can't refresh, because step 7 fails again
every time, so it isn't a hole. But the session is never marked revoked, `revoke_reason` is
missing from the audit trail, and the gateway never deny-lists the `sid`. A locked user's
existing access token keeps working until `exp` instead of seconds. The rule should be written
once and apply to every "revoke and fail" path. Point 2 is the kind of drift that made F5:
summaries must say the same thing as the source.

**How to fix**
- Move the "commit before the `401`" paragraph out of Reuse detection into the refresh steps
  (e.g. after step 10: "Steps 5 and 7 revoke the session and then fail: …"), and link to it from
  Reuse detection.
- `security-overview.md:77`: "**Revocation**: the session is revoked in IAM (`auth_sessions`);
  the gateway deny-lists its `sid` in Redis."
- Re-wrap `:431-437` like the rest of the file (~100 characters).

**Learn more**
- Spring `@Transactional` rollback rules (`rollbackFor` / `noRollbackFor`, runtime vs checked exceptions)

### F6 (still open). 🟡 Reword the three commit subjects
See [day-12-review.md, F6](day-12-review.md#f6--day-12-commits-are-on-the-day-11-branch-and-three-messages-start-with-a-space). Only the rewording is left:

```bash
git rebase -i 5b89e53          # the Day 11 tip; mark cfb706c, 789c5b1, b1fd627 as "reword"
git log --format=%s 5b89e53.. | grep -c '^ '   # expect 0
```

Do it before the first `git push -u`, while the branch has no upstream.

## Architecture review (whole application)
No change to the system picture since [v1](day-12-review.md#architecture-review-whole-application).
The F1 fix improves it: IAM now has one row per login (`auth_sessions`), which is also the
natural owner for the session list in the IAM overview (`user_sessions`, already on the
alignment list, `jwt-design.md:620-623`). No new architecture findings, so no new tickets.

| Issue | Files / docs / ADRs to change | Ticket | Priority |
|---|---|---|---|
| Revocation pipeline failure modes | `jwt-design.md`, outbox pattern doc, gateway overview | KAN-241 | before the gateway deny-list is built |
| Refresh grace window | `jwt-design.md` | KAN-242 | before go-live (mobile) |
| JWKS / `iss` hardening | `jwt-design.md`, gateway overview | KAN-243 | before the gateway is built |

## Missing tests
Unchanged: KAN-244. With the F1 design, `refresh_whenRevokeRacesRefresh_thenNoLiveTokenLeft`
should assert that the token inserted by the concurrent refresh is **rejected at its next use**
(session revoked), not that its row is revoked. Add
`refresh_whenUserLocked_thenSessionRevokedAndEventWritten` for N1.

## What you have to correct
1. **N1**: put the "commit the revoke before returning `401`" rule where it covers both refresh step 5 and step 7; fix `security-overview.md:77` to "session revoked"; re-wrap `jwt-design.md:431-437`.
2. **F6**: reword `cfb706c`, `789c5b1`, `b1fd627` without the leading space before the first push.

## Advanced (out of scope, not blocking)
| Ticket | Finding | Topic |
|---|---|---|
| KAN-241 | v1 F7 | Revocation pipeline: outbox, consumer lag guard, service-level status check |
| KAN-242 | v1 F8 | Refresh token reuse grace window |
| KAN-243 | v1 F9 | Gateway JWKS cache, unknown-`kid` limit, per-environment `iss` |
| KAN-244 | v1 Missing tests | Verification, rotation, MFA and revocation tests |

No new tickets in this round.

## What you did well
- **You explained why, not only what** (`jwt-design.md:241-250`): the doc says why a group `UPDATE` isn't a fence under READ COMMITTED, and ties it to Day 7's `FOR UPDATE`. The next developer won't "simplify" the lock away.
- **The fix also normalised the data** (`:210-232`): `acr` and the absolute expiry now live once on the session. One row to lock, one place to read, nothing to keep in sync.
- **You avoided the deadlock** (`:323-329`): you noticed that `REQUIRES_NEW` would self-deadlock against the session lock and named two safe options (a result type, or `noRollbackFor`).
- **Rule 3 of the enrolment rules** (`:506-507`): protecting the contact details that rule 1 depends on is the step most designs forget.
- **Logout that can't fail silently** (`:449-456`): no access token needed, always `204`, so it can't be used as a token-validity oracle.
- **One list of idempotency exceptions** (`idempotency.md:395-407`) with dated amendments in two ADRs. That's the right way to change a rule that several docs depend on.

## DONE WHEN checklist
- [x] An RS256 key pair exists and the private key is **not** in git: unchanged since v1 (`git ls-files` → none, `git log --all -p | grep -c 'PRIVATE KEY'` → 0, `seed-vault.sh:39-48`). Vault not checked live.
- [x] Claims are documented: `sub`, `iat`, `exp`, `jti`, `acr`, `scope` (`jwt-design.md:27-38`, example `:87-116`).
- [x] Access and refresh TTLs are chosen with a written justification (`jwt-design.md:149-178`).
- [x] You can explain in one paragraph why not HS256 (`jwt-design.md`, "Why RS256, not HS256"; ADR-012), now committed in `4a66868`.

## Production-readiness gaps
Unchanged from v1. Remaining: a revocation-pipeline runbook and lag alert (KAN-241); metrics for
refresh rate, reuse detections and `revoke_reason` counts; HSM/KMS key custody and
per-transaction step-up (KAN-240).

## Learning plan from this review
1. **Spring transaction rollback rules**: which exceptions roll back by default and how to commit a side effect before failing (N1). Spring Framework reference, "Rollback rules".
2. **Interactive rebase for clean history**: `reword`, `fixup`, and why to do it before pushing (F6). Pro Git, chapter 7.6 "Rewriting History".

## Questions to reflect on
1. With the session lock, what is the longest a refresh request can wait, and what happens to that wait if a revoke transaction hangs? Should IAM set a `lock_timeout`?
2. Logout accepts a **used** refresh token and revokes its session. Is that what you want? What would an attacker with an old copy gain from it, compared with simply replaying it?
3. A user is locked for 15 minutes after too many failed logins (`locked_until`). Should step 7 revoke their **sessions** too, or only block new logins? What would the customer experience in each case?
