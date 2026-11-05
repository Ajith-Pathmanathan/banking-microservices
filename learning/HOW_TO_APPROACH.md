# 📖 How to Approach Each Day

This guide helps you maximize learning from each 2-hour daily session.

---

## The Learning Philosophy

### You Are NOT Building to Finish Quickly

You are building to **understand deeply**. Speed comes naturally after understanding.

### Struggle is the Teacher

When you're stuck for 20 minutes, you're not wasting time - you're **learning**. Your brain is forming new connections. Embrace the struggle.

### Code is a Byproduct

The real deliverable is understanding. Code is just proof you understood.

---

## The 2-Hour Session Structure

### ⏰ Time Allocation

```
┌─────────────────────────────────────────────────┐
│ 00:00 - 00:10 (10 min)  Review & Planning       │
│ 00:10 - 00:40 (30 min)  Research & Learning     │
│ 00:40 - 01:00 (20 min)  Design on Paper         │
│ 01:00 - 01:50 (50 min)  Implementation          │
│ 01:50 - 02:00 (10 min)  Reflection & Logging    │
└─────────────────────────────────────────────────┘
```

---

## Phase 1: Review & Planning (10 minutes)

**What to do:**

1. Open `learning/ENTERPRISE_ROADMAP.md`
2. Read today's Goal + Theory + Task (5 min)
3. Skim the Research Questions (2 min)
4. Check if you need any prerequisites from previous days (3 min)

**Questions to ask yourself:**

- What am I building today?
- Why would a real bank need this?
- What's the riskiest/hardest part?

**Output:** Mental model of what you'll accomplish

---

## Phase 2: Research & Learning (30 minutes)

**This is the most important phase. Don't skip it!**

### What to Research

Start with the "Research Questions" from the roadmap. For each question:

1. **Google it** (5 min per question)
   - Read 2-3 different sources
   - Focus on WHY, not just HOW
2. **Read official documentation** (10 min)
   - If it's about PostgreSQL, read PostgreSQL docs
   - If it's about JWT, read JWT.io
   - Primary sources > blog posts
3. **Watch a video** (10 min) - Optional but helpful
   - YouTube: Search "[concept] explained"
   - Look for conference talks, not just tutorials
4. **Read real-world examples** (5 min)
   - Stripe blog, Uber engineering, Netflix tech blog
   - How do they solve this problem?

### How to Take Notes

Create a file: `notes/day-XX-research.md`

```markdown
# Day XX Research Notes

## Question 1: Why do banks use double-entry bookkeeping?

**Answer:**

- Invented in 14th century by Italian merchants
- Self-balancing system (if debits != credits, you have a bug)
- Provides audit trail
- Fundamental equation: Assets = Liabilities + Equity

**Real banks:**

- Every transaction must balance
- Use T-accounts for visualization
- Example: Transfer $100
  - Debit: Source account (-$100)
  - Credit: Destination account (+$100)

**What I didn't understand:**

- How do banks handle partial transactions?
- → Need to research saga pattern more

**Sources:**

- https://...
```

**Why this matters:** Writing solidifies understanding. You'll reference these notes later.

---

## Phase 3: Design on Paper (20 minutes)

**Do NOT open your editor yet!**

### Design on Paper/Whiteboard

1. **Draw the flow** (10 min)

   ```
   User Request → Validation → Database → Response
   ```

   - What are the steps?
   - Where could it fail?
   - What needs to be atomic?

2. **Design the data** (5 min)

   ```
   Table: transactions
   - id (UUID)
   - amount (DECIMAL)
   - status (VARCHAR)
   - ...
   ```

   - What fields?
   - What constraints?
   - What indexes?

3. **Write pseudo-code** (5 min)
   ```
   function createTransfer(from, to, amount):
       validate(from, to, amount)
       beginTransaction()
       debit(from, amount)
       credit(to, amount)
       commit()
   ```

   - Core logic only
   - Language-agnostic
   - Don't worry about syntax

**Why this matters:**

- Catches design flaws early (cheap to fix on paper)
- Clarifies thinking before writing code
- Forces you to understand the problem fully

### Take a Photo

Take a photo of your paper design. Store in `notes/day-XX-design.jpg`. You'll reference this during implementation and in code reviews.

---

## The Blank File Problem

**Read this the moment you open an empty file and feel nothing happen.**

Not knowing how to start is not a sign that you are a weak engineer. It is the normal
state of every engineer facing an unfamiliar problem. The difference between people who
freeze and people who move is not talent — it is that the second group has a *procedure*
they run when they don't know the answer. Here is the procedure.

### Step 1: Turn the DONE WHEN list into empty tests

Every day in `ENTERPRISE_ROADMAP.md` ends with a `DONE WHEN` checklist. Do not read it as
a summary. Read it as your test method names, and type them first:

```java
class LedgerPostingTest {

    @Test void creditKeepsLedgerBalanced() { }

    @Test void concurrentCreditsDoNotLoseAnUpdate() { }

    @Test void negativeAmountIsRejected() { }
}
```

That is legal Java. It compiles. It passes (they're empty). And you are no longer staring
at an empty file — you now have three named problems instead of one vague one.

### Step 2: Write the code you *wish* existed

Do not ask "how do I build this?" Ask "if this were already built, what would I call?"
Then write that call, even though nothing behind it exists yet:

```java
@Test
void creditKeepsLedgerBalanced() {
    LedgerAccount cash = ledger.open("CASH", USD);
    ledger.postCredit(cash, money("100.00"), "ref-1");

    assertThat(ledger.totalDebits()).isEqualTo(ledger.totalCredits());
}
```

This will not compile. **That is the goal.** Your IDE is now showing you a precise,
finite list of things that do not exist yet: `LedgerAccount`, `open`, `postCredit`,
`totalDebits`. You converted "I don't know how to start" into a to-do list, without
knowing anything more than you did a minute ago.

This is called *wishful thinking* or programming by intention, and it is the single most
useful technique in this document.

### Step 3: Make it compile, not work

Create the missing types. Give every method a body of exactly one line:

```java
public void postCredit(LedgerAccount account, Money amount, String reference) {
    throw new UnsupportedOperationException("not yet");
}
```

Now the project compiles and one test fails for a real reason. You have a red bar. A red
bar is progress — it is a machine telling you precisely what is wrong, on demand, in
under a second. You did not have that a minute ago.

### Step 4: Make the smallest assertion pass

Not the test. One assertion inside it. If `postCredit` needs validation, persistence, a
paired debit entry, and a balance update — do validation only. Run the test. Watch it fail
*further along* than it did before. That movement is the whole game.

### Step 5: Never write a line no failing test asked for

If you cannot name the test that would fail without the line you are about to write, you
do not yet know why you are writing it. Stop and find the test.

### Why this works

You are not "solving the problem" in your head and then typing the answer. Nobody does
that, and believing that other engineers do is what makes people feel slow. You are
*narrowing* the problem — each step converts a large vague unknown into a smaller precise
one, until the remaining unknown is small enough to just answer.

---

## Phase 4: Implementation (50 minutes)

**Now you can open your editor!**

### Sub-phase 4.1: Set Up (10 min)

1. Create necessary files/directories
2. Set up database migrations
3. Add dependencies
4. Run existing tests (make sure nothing is broken)

### Sub-phase 4.2: Red-Green-Refactor (40 min)

#### Write Test First (10 min)

Yes, even when learning! Start with a simple test:

```java
@Test
void shouldRejectTransferWithInsufficientFunds() {
    // Given
    Account account = createAccountWithBalance(50.00);

    // When / Then
    assertThrows(InsufficientFundsException.class, () -> {
        transferService.transfer(account, 100.00);
    });
}
```

**Why test first?**

- Clarifies requirements
- Provides immediate feedback
- Prevents regression
- Acts as documentation

#### Implement Simplest Solution (20 min)

Make the test pass. Don't worry about:

- Perfect code structure
- All edge cases
- Performance optimization

Just make it work!

#### Refactor & Handle Edge Cases (10 min)

Now improve:

- Extract methods
- Handle error cases
- Add validation
- Improve naming

**Example edge cases:**

- What if amount is negative?
- What if account is frozen?
- What if account doesn't exist?
- What if database fails midway?

### Common Pitfalls to Avoid

❌ **Don't**: Try to build everything at once
✅ **Do**: Build incrementally, test each piece

❌ **Don't**: Copy-paste code you don't understand
✅ **Do**: Type it yourself, add comments explaining WHY

❌ **Don't**: Skip error handling ("I'll add it later")
✅ **Do**: Handle errors early (they're not secondary)

❌ **Don't**: Hardcode values
✅ **Do**: Use constants, configuration, or database

---

## Phase 5: Reflection & Logging (10 minutes)

**This is where learning crystallizes!**

### Update Progress Tracker

Open `PROGRESS_TRACKER.md`:

```markdown
### Day XX: [Title]

**Date**: March 28, 2026
**Time Spent**: 2 hours
**Status**: ✅ Completed

**What I Built:**

- Implemented user registration with email validation
- Created email verification token system
- Added rate limiting (5 attempts per 15 min)

**Key Learnings:**

- bcrypt is intentionally slow to prevent brute force
- Work factor of 12 means 2^12 iterations
- Time-constant comparison prevents timing attacks

**Challenges Faced:**

- Struggled with understanding why to hash tokens before storing
- Realized: If DB is breached, hashed tokens are useless to attacker
- Unhashed tokens = attacker can verify any email

**Questions/Blockers:**

- How often should tokens be rotated in production?
- Need to research key management services (AWS KMS?)

**Tomorrow's Focus:**

- Implement login with JWT generation
```

### Commit Your Code

```bash
git add .
git commit -m "Day XX: [Feature name]

Implemented:
- Feature A
- Feature B

Key decisions:
- Used bcrypt with work factor 12
- Chose RS256 over HS256 for JWT signing

References:
- OWASP password guidelines
- RFC 7519 (JWT)"

git push
```

**Why good commit messages matter:**

- Future you will thank present you
- Portfolio reviewers read commits
- Shows professional habits

### Update Decision Log

If you made an architectural decision, log it:

**Format: ADR (Architecture Decision Record)**

Create `docs/decisions/ADR-XXX-[title].md`:

```markdown
# ADR 003: Use bcrypt for Password Hashing

## Status

Accepted

## Context

Need to securely store user passwords. Options:

- Plain text (obviously no)
- SHA-256 (too fast, no salt)
- bcrypt (slow, auto-salted)
- argon2 (newer, more secure but less battle-tested)

## Decision

Use bcrypt with work factor 12.

## Consequences

**Positive:**

- Industry standard
- Adjustable work factor (future-proof)
- Well-tested libraries available

**Negative:**

- Slower than alternatives (intentional, not a real negative)
- Can't parallelize (also intentional)

## References

- OWASP Password Storage Cheat Sheet
- Why bcrypt? https://...
```

---

## Debugging by Hypothesis

**Guessing is changing things until the symptom disappears. Debugging is deciding what
you believe, then designing the cheapest test of that belief.** The difference is whether
you can explain the fix afterwards.

### The loop

**1. State one falsifiable belief.**

Not "something's wrong with the balance." Write a sentence that could be proven false:

> "The balance is wrong because the hold is released before the debit commits."

If you cannot write that sentence, you are not ready to change code yet. Go read more.

**2. Predict what you would see if it were true.**

> "If that's it, then the audit log will show `hold.released` with a timestamp *before*
> `ledger.debited` for the same trace ID."

**3. Design the cheapest observation that separates true from false.**

One log line at the midpoint. One query. One breakpoint. Not a rewrite — a *measurement*.
If your next action is to change logic, you are guessing again.

**4. Run it. The belief was true or false. Both are wins.**

A disproven hypothesis eliminates a whole region of the code. That is real progress, and
it is why you write the belief down: so you remember what you have already ruled out.

### Binary search everything

When you have no hypothesis at all, stop trying to have one and start halving instead:

- **Halve the code path** — does the value look right at the midpoint of the flow? Now you
  only care about one half.
- **Halve the history** — `git bisect` between a commit that worked and one that doesn't.
  This is the reason to commit small and often.
- **Halve the data** — 1,000 rows fail, 1 row works. Try 500.
- **Halve the system** — does it fail with the real database, or also with an in-memory
  fake? Does it fail through the gateway, or also service-to-service?

Ten halvings isolate one line out of a thousand. You will almost always find it faster
this way than by reasoning, and it requires no cleverness at all — which is exactly why
it is reliable when you are tired or lost.

### Two rules that are not negotiable

**Change one thing at a time.** Change two, and a pass tells you nothing about which one
mattered — and you have possibly introduced a second bug that the first one is now hiding.

**If you can't explain why the fix worked, you haven't fixed it — you've moved it.** In a
banking system this matters more than anywhere else. Code that accidentally works will
accidentally stop working, and when it does it will be in the ledger, at scale, with real
balances. Before you commit, say the sentence out loud: "It was broken because ___, and
this fixes it because ___." If either blank stays empty, keep going.

### Keep a bug journal

In `LEARNINGS.md`, one entry per bug that cost you more than 30 minutes:

```markdown
### Balance drifted by 0.01 on multi-currency transfers

- **Symptom**: totals reconciled in USD, off by a cent in EUR
- **Believed**: rounding in the FX conversion
- **Actually**: `double` used in one helper instead of `BigDecimal`
- **Found by**: bisecting the transfer path, printing scale at each step
- **Lesson**: grep the whole codebase for `double`/`float` near money, not just the
  file I suspected
```

After twenty of these you will notice you keep making the same three mistakes. That
realisation is worth more than any tutorial.

---

## How to Read an Error Message

Most people glance at an error, feel bad, and start searching the web. The error usually
already contains the answer.

**1. Read the bottom first.** In a Java stack trace, the real cause is at the bottom,
after the last `Caused by:`. The top is the symptom — the outermost wrapper. Start at the
deepest `Caused by:` and read upward.

**2. Find the first frame that is *your* code.** Ignore the forty frames of Spring,
Hibernate, and Tomcat. Scan for your own package name:

```
Caused by: org.postgresql.util.PSQLException: duplicate key value
    at org.postgresql.core.v3.QueryExecutorImpl.receiveErrorResponse(...)   <- not yours
    at org.hibernate.engine.jdbc.internal.ResultSetReturnImpl.executeUpdate(...) <- not yours
    at com.yourbank.ledger.JournalRepository.save(JournalRepository.java:47) <- START HERE
```

Line 47 of your own file is where your investigation begins.

**3. Read the message literally.** "duplicate key value violates unique constraint
`uq_journal_idempotency_key`" is not a generic failure — it names the exact constraint.
That constraint is your idempotency guard, so the real question is not "why did the insert
fail" but "why did the same key arrive twice?" The error told you what happened; your job
is only to explain *why*.

**4. Search the concept, not the string.** Pasting `PSQLException: duplicate key value
"uq_journal_idempotency_key"` finds nothing — it contains your table name. Searching
`postgres unique constraint violation on retry idempotency` finds the actual discussion.

---

## When You Get Stuck

### The 15-Minute Rule

**If stuck for 15 minutes:**

1. **Step back**: Go for a walk, grab water
2. **Verbalize**: Explain problem out loud (rubber duck debugging)
3. **Simplify**: What's the SIMPLEST version that could work?

### The 30-Minute Rule

**If still stuck after 30 minutes:**

1. **Document what you tried** (in `PROGRESS_TRACKER.md`)
2. **Mark as blocker** (revisit tomorrow with fresh perspective)
3. **Move to a different part** (don't burn 2 hours on one issue)

### How to Research Effectively

**Good searches:**

- "Why do banks use double-entry bookkeeping"
- "PostgreSQL optimistic locking pattern"
- "Idempotency key best practices stripe"

**Bad searches:**

- "accounting code" (too vague)
- "banking system github" (looking for copy-paste code)

**Resources priority:**

1. Official documentation
2. Engineering blogs (Stripe, Uber, Netflix)
3. Stack Overflow (read explanations, don't copy code)
4. GitHub (read code to understand patterns)

---

## The Stuck Ladder

The 15- and 30-minute rules above tell you *when* to escalate. This tells you *what to do*
at each rung. Climb one rung at a time. Do not jump to the bottom.

**Rung 1 — Read it again, out loud (2 min).** Actually out loud. You skimmed it the first
time. A surprising share of "impossible" bugs die here.

**Rung 2 — Shrink it (10 min).** Delete everything not needed to reproduce the failure.
Hardcode inputs. Drop the framework. Get to the smallest program that still fails. You
will usually find the bug while shrinking — and if not, you now have something you can
reason about in one screen.

**Rung 3 — Check what you assumed (10 min).** You believe something that isn't true. Make
it explicit and assert it:

```java
System.out.println("balance before = " + account.getBalance());
assert account.getVersion() == expectedVersion;
```

The classics: it's null; it's a different object than you think; the transaction hasn't
committed; the config didn't reload; you're running old compiled code.

**Rung 4 — Explain it in writing (10 min).** Write the problem as if for a colleague —
what you expected, what happened, what you tried. Rubber-duck debugging works because
writing forces the gaps in your reasoning to become visible sentences. Keep the write-up;
if you escalate, it is already done.

**Rung 5 — Search the concept, not the error (15 min).**

- Good: `spring boot optimistic locking version not incrementing`
- Good: `postgres serializable isolation retry pattern`
- Bad: `banking transfer code not working`
- Bad: any search whose goal is a repo to copy

Resource order: official docs → engineering blogs (Stripe, Monzo, Netflix) → Stack
Overflow *explanations* → GitHub code, read to understand the pattern only.

**Rung 6 — Park it deliberately.** Log it as a blocker in `PROGRESS_TRACKER.md` with what
you tried and what you ruled out, then move to another part of the day's task. Sleeping on
it is a legitimate engineering technique with a real success rate, not giving up. Come
back tomorrow and start again at Rung 2.

### What not to do while stuck

- Do not rewrite from scratch. You will reproduce the same bug with less understanding.
- Do not paste it into an AI and copy the answer without reading it. You may get working
  code and zero skill, which is the one outcome this whole project exists to avoid. Ask
  it to *explain the concept*, then write the code yourself.
- Do not stay stuck silently for two hours. That is not persistence, it is just cost.

---

## Weekend Reviews

### Every Saturday (30 minutes)

**Review the week:**

1. What did I build? (Demo it to yourself)
2. What patterns did I learn?
3. What would I do differently?
4. What confused me initially but now makes sense?

**Update:**

- `LEARNINGS.md`
- Architecture diagram
- API documentation

### Every Second Saturday: The Re-Solve Drill (45 minutes)

**This is the single highest-value habit in this document for building problem-solving
skill.**

Pick a day you completed at least two weeks ago. Create a scratch branch. Delete that
day's code. Rebuild it from the `DONE WHEN` checklist alone — without looking at what you
wrote the first time.

```bash
git checkout -b drill/day-28-resolve
# delete the ledger posting code, keep the tests
# rebuild until DONE WHEN passes
# then: git diff main -- <path>   and compare the two designs
git checkout main && git branch -D drill/day-28-resolve
```

**What you are measuring is not whether you can do it. It is how long it takes, and where
you hesitate.**

- Fast and confident → that concept is genuinely yours now.
- Slow, or you reach for your old code → you copied a shape you never understood. That is
  a signal, not a failure. Re-read the theory for that day.
- Your second design is *better* than the first → this is the normal outcome, and it is
  the clearest evidence you are improving. Note what changed and why in `LEARNINGS.md`.

The first solve teaches you the domain. The second solve is where problem-solving skill
actually forms, because this time nothing is new except the thinking.

### Every Month (2 hours)

**Deep dive:**

1. **Code review your own code**
   - Pretend you're reviewing someone else's PR
   - What would you critique?
   - Refactor one thing

2. **Performance test**
   - How fast is it?
   - Where are the bottlenecks?
   - Can it handle 100 concurrent requests?

3. **Security audit**
   - OWASP Top 10 checklist
   - Are secrets hardcoded?
   - Is input validated?

4. **Write a blog post** (for your portfolio)
   - "How I implemented double-entry bookkeeping"
   - "Lessons learned building a payment system"
   - Even if you don't publish, the act of writing clarifies thinking

---

## Measuring Progress

### It's NOT About Lines of Code

Don't measure: Lines written, features completed, days ahead

DO measure:

- ✅ Can I explain WHY I made this decision?
- ✅ Can I defend this design in an interview?
- ✅ Would I trust this code with real money?
- ✅ Can I debug this when it breaks?

### You're Learning If...

- You're asking "Why?" more than "How?"
- You're reading more than you're writing
- You catch your own bugs before running code
- You can explain concepts to someone else
- You're comfortable saying "I don't know, but I'll research it"

---

## The Portfolio Mindset

**Every day, ask:**
"If I showed this to a hiring manager, would they be impressed?"

**Impressive means:**

- ✅ Well-documented code (comments explain WHY, not WHAT)
- ✅ Tests (shows you think about correctness)
- ✅ Error handling (shows you think about failure modes)
- ✅ Security considerations (shows you think about risks)
- ✅ Performance awareness (shows you think about scale)

**Not impressive:**

- ❌ "It works on my machine" (can't deploy/run easily)
- ❌ Magic numbers (100, "active", true - what do these mean?)
- ❌ No error handling (happy path only)
- ❌ Copy-pasted code (inconsistent style, mismatched patterns)

---

## Sample Daily Log (Full Example)

```markdown
# Day 8: Ledger Schema Design (Double-Entry Bookkeeping)

**Date**: March 28, 2026
**Time Spent**: 2 hours 10 minutes (went over, but wanted to finish test)
**Status**: ✅ Completed

---

## Research Phase (35 min)

**Question 1: What is double-entry bookkeeping?**

Key insights:

- Every transaction has at least 2 entries: debit and credit
- Sum of debits must equal sum of credits (self-balancing)
- Dates back to 14th century (Luca Pacioli documented it)
- Fundamental to all modern accounting

Resources:

- [Double Entry Bookkeeping Explained](https://...)
- [How Stripe Built Their Ledger](https://...)

**Question 2: What's a journal entry vs journal line?**

- Journal Entry: Header record (grouping related lines)
  - Example: "Transfer $100 from Alice to Bob"
- Journal Lines: Individual debits/credits
  - Line 1: Debit Alice's account $100
  - Line 2: Credit Bob's account $100

**Confusion resolved:**
Initially thought a "transaction" and "journal entry" were the same.
Realized:

- Transaction = business operation (initiated by user)
- Journal Entry = accounting record (may be multiple per transaction)

---

## Design Phase (25 min)

**Schema Design:**
```

ledger_accounts

- id (PK)
- account_id (FK to accounts service)
- available_balance
- pending_balance
- hold_balance
- total_balance (computed: available + pending + hold)
- version (for optimistic locking)

journal_entries

- id (PK)
- entry_type (transfer, deposit, fee, etc)
- idempotency_key (unique)
- transaction_id (FK to transaction service)
- created_at

journal_lines

- id (PK)
- journal_entry_id (FK)
- ledger_account_id (FK)
- line_type (debit or credit)
- amount (always positive)
- CHECK: amount > 0

Constraint: For each journal_entry, SUM(debits) = SUM(credits)

````

**Flow diagram:** (see notes/day-08-design.jpg)

1. User initiates transfer
2. Transaction service creates journal entry
3. Ledger service adds two lines:
   - Debit source
   - Credit destination
4. Update ledger_accounts balances
5. Verify entry balances

---

## Implementation Phase (60 min)

**What I built:**

1. ✅ Migration: `V001__create_ledger_schema.sql`
   - Created 3 tables
   - Added constraints
   - Added indexes on foreign keys

2. ✅ Domain models: `LedgerAccount`, `JournalEntry`, `JournalLine`
   - Used `BigDecimal` for amounts (learned float is dangerous!)
   - Added validation: amount must be positive

3. ✅ Repository layer with JDBC
   - INSERT journal entry
   - INSERT journal lines (batch)
   - UPDATE ledger_account balance

4. ✅ Balance verification logic
   ```java
   void verifyBalanced(JournalEntry entry) {
       BigDecimal debits = sumDebits(entry.id);
       BigDecimal credits = sumCredits(entry.id);
       if (!debits.equals(credits)) {
           throw new UnbalancedEntryException();
       }
   }
````

5. ✅ Basic test: Create transfer, verify balances

**Code sample:**

```java
// LedgerService.java
@Transactional
public JournalEntry recordTransfer(UUID fromAccount, UUID toAccount, BigDecimal amount) {
    // Create journal entry
    JournalEntry entry = new JournalEntry(
        UUID.randomUUID(),
        "transfer",
        generateIdempotencyKey(),
        Instant.now()
    );
    repository.save(entry);

    // Create journal lines
    JournalLine debitLine = new JournalLine(entry.id, fromAccount, "debit", amount);
    JournalLine creditLine = new JournalLine(entry.id, toAccount, "credit", amount);

    repository.saveLines(List.of(debitLine, creditLine));

    // Verify balanced
    verifyBalanced(entry);

    // Update balances
    updateBalance(fromAccount, amount.negate());  // Subtract
    updateBalance(toAccount, amount);              // Add

    return entry;
}
```

---

## Challenges Faced

**Challenge 1:** Should balances be computed or stored?

- Initial thought: Compute from journal lines (source of truth)
- Problem: Query would be slow (SUM aggregation on every request)
- **Decision:** Store balances, use journal lines for reconciliation
- Tradeoff: Slight data duplication, but 1000x faster reads

**Challenge 2:** Handling concurrent balance updates

- Two transfers from same account simultaneously
- Both check balance > amount → both pass
- Account might go negative!
- **Solution:** SELECT FOR UPDATE (row-level locking)
  ```sql
  SELECT * FROM ledger_accounts WHERE id = ? FOR UPDATE;
  ```
- This blocks second transaction until first commits

**Challenge 3:** Understanding optimistic vs pessimistic locking

- Spent 20 minutes researching this
- Optimistic: Assume no conflict, check version on commit
- Pessimistic: Lock row immediately (what I used)
- **Decision:** Pessimistic for now (simpler, good enough for POC)
- May revisit if contention becomes issue

---

## Key Learnings

1. **Double-entry is self-auditing**
   - If totals don't match, you have a bug
   - This is how banks detect errors for centuries
   - Every transfer should balance

2. **Decimal arithmetic is hard**
   - `float` and `double` are WRONG for money
   - 0.1 + 0.2 != 0.3 in floating point
   - Always use `BigDecimal` (Java) or `decimal` (Python)
   - Store in DB as DECIMAL(19, 4) - 19 digits, 4 after decimal

3. **Database transactions ≠ Business transactions**
   - Database transaction: ACID unit of work
   - Business transaction: "Transfer $100"
   - Business transaction may span multiple services (saga pattern)

4. **Concurrency is hard**
   - Must think about race conditions
   - Two requests reading same balance simultaneously
   - Locking mechanisms exist for a reason

5. **Constraints catch bugs**
   - CHECK constraint: amount > 0 (prevented negative amounts)
   - UNIQUE constraint on idempotency_key
   - Balance verification (self-auditing)

---

## Testing

```bash
# Created test database
createdb ledger_test_db

# Ran migration
flyway migrate

# Ran tests
./gradlew test

# All green! ✅
```

**Test coverage:** 85% (missing some edge cases, will add tomorrow)

---

## Questions / Blockers

1. ✅ Resolved: Why hash idempotency keys before storing?
   - So DB breach doesn't expose valid keys

2. ❓ Unresolved: How to handle partial months for interest calculation?
   - If account opened on March 15, how to calculate interest for March?
   - Marked for research on Day 32 (Interest Calculation)

3. ❓ Unresolved: What if journal entry partially fails?
   - Debit succeeds, credit fails (network error)
   - Database transaction rollback should handle this, but need to test

---

## Tomorrow's Focus

Day 9: Idempotency Pattern

- Implement idempotency key storage (Redis)
- Add middleware to check keys
- Handle concurrent requests with same key
- Test retry scenarios

**Prep needed:**

- Install Redis locally
- Read Stripe's idempotency docs
- Review request lifecycle

---

## Reflection

**What went well:**

- Design phase clarified thinking (didn't rush into code)
- Paper sketches were invaluable
- Tests caught a bug (amount was nullable, should be required)

**What I'd do differently:**

- Should have researched locking strategies BEFORE implementing
- Spent 15 minutes debugging a typo (should've used IDE autocomplete)
- Went 10 minutes over time (got absorbed, but need discipline)

**Confidence level:** 8/10

- Understand double-entry
- Comfortable with schema design
- Still fuzzy on advanced concurrency (will learn more)

**Would I trust this with real money?** Not yet.

- Need more testing (edge cases)
- Need load testing (concurrency issues?)
- Need code review (probably missed something)
- But foundation is solid!

---

**Time Log:**

- 00:00-00:10: Review roadmap, previous day's code
- 00:10-00:45: Research (double-entry, journal structures)
- 00:45-01:10: Design schema on paper, diagram flow
- 01:10-02:00: Implementation (migrations, models, repo)
- 02:00-02:10: Write this log

**Energy level:** High! This was fun, felt like real engineering.

---

**Commit:**

```bash
git add .
git commit -m "Day 8: Implement double-entry ledger schema

- Created ledger_accounts, journal_entries, journal_lines tables
- Added balance verification (debits = credits)
- Used BigDecimal for precise arithmetic
- Implemented pessimistic locking for concurrent balance updates

Key decisions:
- Store balances for performance, use journal for reconciliation
- SELECT FOR UPDATE for row-level locking
- Positive amount constraint (sign indicated by debit/credit)

Tests: 85% coverage

References:
- Double-entry bookkeeping (Luca Pacioli)
- Stripe ledger architecture"
git push
```

```

---

## Remember

**This is a marathon, not a sprint.**

- Some days will feel easy (coasting)
- Some days will feel hard (struggling)
- Both are progress

**The struggle is not a bug, it's the feature.**

When you emerge on the other side of 120 days, you won't just have a project. You'll have:
- Deep understanding of financial systems
- Production-grade engineering habits
- Confidence to build complex systems
- Stories to tell in interviews

**Every professional engineer struggles. The difference is: they push through.**

You've got this! 🚀

---

## Quick Checklist for Each Day

Print this out, check off each session:

```

□ Reviewed today's goal & theory
□ Researched all questions (didn't skip!)
□ Designed on paper before coding
□ Wrote test first
□ Implemented simplest solution
□ Refactored and handled edge cases
□ Ran all tests (✅ green)
□ Committed code with good message
□ Updated progress tracker
□ Reflected on learnings
□ Identified questions for tomorrow

```

If you checked all boxes: You're doing it right! 💪

If you didn't: That's okay! Be honest with yourself. Tomorrow is a new day.

---

**Now, let's build something extraordinary.**
```
