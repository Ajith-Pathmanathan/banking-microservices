# Code Review: Day 15, re-review after fixes (KAN-31)
**Date**: 2026-12-20 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 7
**Previous review**: [day-15-review.md](day-15-review.md)

Scope: the uncommitted fixes for F1–F4, on top of `ab05381`.

> **Not an independent review.** The same assistant wrote T5 and T6, the first review and these fixes.

## Summary
**Verdict**: ✅ Ready to merge, as a design
**DONE WHEN**: 4/4 met · **Findings**: fix now 🔴 0 · 🟠 0 · 🟡 0 · advanced: 3 open tickets, none blocking

All four fix-now findings are fixed, and no new ones were found. Every internal link and both JSON examples were checked with a script.
The lock in F2 was reproduced in a real PostgreSQL, with and without the timeout. The rest is **design only**: nothing proves it until the
Audit Service exists. The tests for that are in KAN-278.

## Earlier findings
| # | Finding | Status | Evidence |
|---|---|---|---|
| F1 🟠 | A staff read of several customers can't be stored | ✅ Fixed | `audit-logging.md:238`; `authorization-design.md` uses `staff` |
| F2 🟠 | The retention job can stop new events | ✅ Fixed | `audit-logging.md:612`: 5 seconds, then again an hour later |
| F3 🟡 | TimescaleDB in other docs | ✅ Fixed | System overview, Audit tech stack and diagram, `docker-setup.md`. The old SQL in the Audit overview has the note and is on the Day 61 list |
| F4 🟡 | Review columns | ✅ Fixed | `authorization-design.md:715` |
| F5 🟡 | Forged audit events | Advanced | KAN-276 |
| F6 🟡 | Card example without outbox | Advanced | KAN-277 |
| F7 🟡 | Tests | Advanced | KAN-278 |

## What you have to correct
Nothing.

## Before you merge
Read "How long" and "How a month leaves the database" in `audit-logging.md`, and answer the four questions at the end of the first
review without looking. The retention times above the law's minimum are proposals: change them if you disagree.
