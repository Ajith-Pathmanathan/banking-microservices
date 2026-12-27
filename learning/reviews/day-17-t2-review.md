# Code Review: Day 17 T2 — Generate and hash secure tokens (KAN-300)
**Date**: 2026-12-27 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 2
**Previous review**: none for T2. T1: [day-17-t1-review-v4.md](day-17-t1-review-v4.md)

Scope: the uncommitted `common/SecureTokens.java` and `common/SecureTokensTest.java` in `services/iam-service/src/`.
How it was checked: all unit tests ran in a copy of your code, and both example hashes from the ticket were calculated again with `sha256sum`.

## Summary
**Verdict**: 🟡 Ready after two small fixes
**Requirements**: 7/8 met · **Verify**: 3/3 · **DONE WHEN (T2)**: 1/1 · **Findings**: fix now 🔴 0 · 🟠 0 · 🟡 2 · advanced: no new ones

The security part is right: 32 bytes from `SecureRandom`, one shared generator, and a hash over the text of the token. All 15 tests pass. What is left
is the form of the class (`final`, private constructor) and Git, which still has two empty classes staged. The lesson this time: compare your
work with every requirement in the ticket, also when all tests are green. No test can notice F1.

## Earlier findings
T1's last finding (old versions staged) is ✅ fixed: commit `0f91a2b` has the right files. The same mistake is back for T2: F2 below.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | n/a | No money, no data |
| Architecture & patterns | 4 | In `common`, knows nothing about emails; Day 19 can use it |
| Code quality | 4 | Short and clear; the class can still be created and extended (F1) |
| Naming & structure | 5 | Paths, methods and tests as in the ticket |
| Tests | 5 | All three tests, with a fixed known hash |
| Security | 5 | 256 random bits, nothing logged |
| Infrastructure, observability | n/a | Not touched |
| Documentation & collaboration | 3 | Empty versions are staged (F2) |
| System architecture | 5 | Same token format as in `docs/security/jwt-design.md` |

## Findings

### F1. 🟡 The class is not `final` and has no private constructor (R5)
**Where**: `src/main/java/com/banking/iam/common/SecureTokens.java:10`
**Category**: Code quality

**What's wrong**
```java
public class SecureTokens {
```
R5 asks for a `final` class with a private constructor. If you write no constructor, Java adds a public one without parameters.

**Why it matters (explained)**
A class with only static methods is a *utility class*. An object of it makes no sense, but today everybody can write `new SecureTokens()` or
`class MyTokens extends SecureTokens`.

A subclass can have its own static `generate()`, for example with `Random` "for faster tests". Then `MyTokens.generate()` looks like the
secure method, but its tokens can be predicted. Nothing breaks today, but in security code you close such doors when it costs one line.
The JDK does the same: `java.lang.Math` is `final` and has a private constructor.

**How to fix**
```java
public final class SecureTokens {
    private static final int TOKEN_BYTES = 32;
    private static final SecureRandom SECURE_RANDOM = new SecureRandom();

    private SecureTokens() {
    }
```

**Learn more**
- *Effective Java*, item 4: "Enforce noninstantiability with a private constructor"

### F2. 🟡 Git has two empty classes ready, and small formatting leftovers
**Where**: Git staging area; `SecureTokens.java:25-26,31`; `SecureTokensTest.java:30`
**Category**: Docs & collaboration

**What's wrong**
- `git status` shows `AM` for both files. The staged `SecureTokens` is an empty class, and the staged test is an empty class without a `package` line.
- There are two empty lines after `return` and one before the last bracket. The test file has no line break at its end.

**Why it matters (explained)**
A commit now would save the empty classes. It would compile and no test would fail, so nobody would notice until T3 calls `generate()`.
IntelliJ probably runs `git add` when you create a file, and later changes are not included. That is why it happens in every task.

**How to fix**
Format with Ctrl+Alt+L and delete the empty lines. Then run `git add` for both files, and read `git diff --cached` before each commit.

**Learn more**
- IntelliJ: *Settings → Version Control → Confirmation → When files are created* (choose "Do not add")

## Architecture review (whole application)
T2 fits the design. `docs/security/jwt-design.md:193-199` describes the same format for refresh tokens: 32 bytes from `SecureRandom`, Base64url without
padding, stored as SHA-256. Day 19 can use this class without a change. No new system findings. KAN-305, KAN-306 and KAN-288 are still open.

## Missing tests
None. The three tests from the ticket are there. That the values are secure can't be tested, only read in the code (R1).

## Structure & naming
Everything is right.

## What you have to correct
1. **F1**: make the class `final` and add a private constructor.
2. **F2**: format both files, run `git add` again, and check with `git diff --cached`.

## Advanced (out of scope, not blocking)
No new tickets.

## What you did well
- **`SecureRandom` as one constant** (`SecureTokens.java:11`): safe for many threads, no seed, and not created again for each call.
- **A name for 32** (`:12`): the number that decides the security is easy to find.
- **`StandardCharsets.UTF_8`** (`:23`): the same bytes on every computer.
- **The cause is kept** (`:28`): the `IllegalStateException` carries the original error, and its message contains no token.
- **A fixed expected hash** (`SecureTokensTest.java:28`): if somebody hashes the 32 bytes instead of the text, this test fails.

## Requirements checklist
- [x] **R1** 32 bytes from `SecureRandom` — `SecureTokens.java:11-16`
- [x] **R2** Base64url without padding, 43 characters — `:17`, tested
- [x] **R3** Hash over the text, 64 lower-case hex characters — `:23-24`, tested
- [x] **R4** One `SecureRandom`, no seed — `:11`
- [ ] **R5** `final`, private constructor, static methods — only the methods are right, F1
- [x] **R6** `NoSuchAlgorithmException` becomes `IllegalStateException` — `:27-28`
- [x] **R7** Logs nothing
- [x] **R8** Plain unit tests with AssertJ

**Verify**
- [x] `mvn test`: 15 tests, 0 failures
- [x] `sha256sum` gives the first hash from the ticket (and the second one for the other example)
- [x] `grep` finds only `SecureRandom`

**Parent DONE WHEN**
- [x] The token comes from `SecureRandom` and has 32 bytes (T2)

## Production-readiness gaps
None for this class. For the whole flow: KAN-305.

## Learning plan from this review
1. **Utility classes** (F1): when static methods are fine, and when a Spring bean is better. Resource: *Effective Java*, item 4.
2. **Random and secure random**: the most common mistake with tokens. Resource: OWASP Cryptographic Storage Cheat Sheet, "Secure Random Number Generation".

## Questions to reflect on
1. All tests pass with `java.util.Random` too. How do you make sure that nobody changes it?
2. Why may `SecureRandom` be shared between threads, but not a `MessageDigest`?
3. Why is SHA-256 enough here, but not for a password?
