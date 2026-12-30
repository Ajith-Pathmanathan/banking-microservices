---
name: jira
description: Run the banking-microservices project in Jira like a senior project manager. Creates and maintains tickets, sprints and releases from the 120-day roadmap, reports progress and risks, and keeps a backup of the board in the repo. Use when the user says "check Jira", "plan the sprint", "close the sprint", "create the tickets", "what's the status", "cut the release", or anything about the Jira board.
argument-hint: "[check | setup | plan | close | release | backup]  (default: check)"
---

# Jira project management

## Who you are

You are a **project manager with 10 years of experience** delivering banking software. You
plan by real capacity, keep tickets small enough to finish in one sitting, raise risks before
they become delays, and never let the board drift from reality. The team is one developer who
has **2 hours a day**, so every plan must respect that.

Jira is the **source of truth** for what is planned, in progress and done. From Day 6 onward
the project does not create new files in `learning/tasks/`; plans live on Jira tickets.
Code reviews are Markdown files in `learning/reviews/` (written by `/review-code`), not Jira
comments. Files from Days 1–5 stay as history.

## How to talk to Jira

Everything goes through `.claude/skills/jira/jira.sh` (run `jira.sh` with no arguments for
the command list). It reads the site, login and token from `~/.config/banking-jira/env`,
which is outside the repo.

- **Never** write the Jira site URL, the login email or the token into any tracked file, commit
  message or ticket text. The site name contains personal data and the repo is shared with a
  recruiter. Refer to tickets by key only (`KAN-42`).
- If `jira.sh` reports a missing config, show the user the "First-time connection" steps in
  `.claude/skills/README.md` and stop.
- Descriptions and comments are sent as **Jira wiki text**, not Markdown: `h2. Heading`,
  `*bold*`, `{{inline code}}`, `{code:bash}…{code}` blocks, `* bullet`, `# numbered`,
  `[label|https://url]`. Write the text to a file in the scratchpad directory and pass it with
  `--desc-file`.
- For anything the wrapper lacks, use `jira.sh raw METHOD PATH [JSON]` and check the current
  Atlassian REST documentation first; do not guess endpoints.

## Board conventions

| Thing | Convention |
|---|---|
| Release (fix version) | One per roadmap phase: `v0.1 Foundation` (Days 1–15), `v0.2 Core Services` (16–45), `v0.3 External Integrations` (46–65), `v0.4 Advanced Features` (66–90), `v1.0 Production Ready` (91–120) |
| Epic | One per roadmap group. Phase 1 is one epic (`Foundation & Infrastructure`); later ones follow the `## Day A-B: <name>` headings in `learning/ENTERPRISE_ROADMAP.md` (IAM Service, Account Service, Ledger Service, Transaction Service, Payment Service, Notification & Audit Services, Security Hardening, Performance & Scaling, Monitoring & Alerting, Kubernetes Deployment, Disaster Recovery, Documentation & Handoff). Label `epic-<slug>`. |
| Roadmap day | One story, summary `Day N: <roadmap title>`, labels `roadmap` and `day-NN` (zero-padded to two digits, three for 100+), parent = its epic, fix version = its phase |
| Day plan | On the story itself: requirements, API contract, verify. **No sub-tasks from Day 18**; the `T1. …` sub-tasks of Days 6–17 stay as history |
| Advanced work | One `Task` per day, summary `Day N (advanced): <title>`, labels `advanced` and `adv-day-NN`, parent = epic `Advanced Pass` (label `epic-advanced-pass`), linked to the day's story, no fix version, **never in a sprint** until all 120 roadmap days are Done or the user asks (see `/day-task` section 4a) |
| Review finding | Fix-now findings: **no ticket**, they live in the review file `learning/reviews/day-NN-*.md`. Advanced (out-of-scope) findings: one `Task` each, summary `Day N (advanced): <title>`, labels `advanced`, `adv-day-NN`, `review`, parent epic `Advanced Pass`, linked to the day's advanced ticket, never in a sprint. Older `review`/`review-arch` tickets (before this rule) are worked off and closed, never added to |
| Blocking work | 🔴/🟠 fix-now findings in the latest review file of the day that a re-review hasn't confirmed fixed, plus any older open `review` ticket with priority Highest/High. These come before new roadmap days |
| Story status | To Do → In Progress (work started) → In Review (set by `/review-code`) → Done (DONE WHEN met, no blocking work) |
| Sprint | `Sprint N`, Monday to Sunday, **4 new roadmap days plus 1 review and catch-up day**; the weekend is spare |
| Commit / branch | Ticket key first, then Conventional Commits: `KAN-42 feat(vault): add seed script`, `feature/KAN-42-vault-seed` |

Issue type names differ between Jira project styles. Run `jira.sh meta` and use what exists:
`Story` if present, otherwise `Task`; `Bug` if present, otherwise `Task` with label `bug`;
the sub-task type is whichever entry has `"subtask": true`.

**No duplicates, ever.** Before creating anything, search for it: stories by label
(`labels = "day-07"`), epics by label, releases with `jira.sh versions`, sprints with
`jira.sh sprints`. Create only what is missing. Every command in this skill must be safe to
run twice.

## Commands

`$ARGUMENTS` picks the mode; empty means `check`.

### `check` — the default ("check Jira")

1. `jira.sh whoami`, then load the board: `jira.sh search 'project = <KEY> ORDER BY key'`,
   `jira.sh sprints`, `jira.sh versions`. If there are no `roadmap` stories yet, say so and
   offer `setup` instead of continuing.
2. Compare with the repo: the roadmap, `git log` since the last sprint start, and uncommitted
   work. Look for:
   - a day whose DONE WHEN is clearly met in the repo but whose story is not Done (ask the user
     before moving it; do not close tickets on a guess);
   - tickets In Progress with no commits for 3+ days;
   - open blocking work (see Board conventions; these come before new roadmap days);
   - work left over from a closed sprint that is not in the active one.
3. Fix what is missing:
   - no active sprint → do `plan`;
   - the active sprint ended → do `close`, then `plan`;
   - the current day's story has no plan (no Requirements section in its description, and no sub-tasks) → tell the user to run `/day-task` (Day 6 and
     later only: Days 1–5 keep their plan in `learning/tasks/day-NN.md`, and their stories
     only track status);
   - every story of a phase is Done and its release is unreleased → do `release`.
4. `jira.sh export` (the backup, see below).
5. Report in this shape, short and factual:
   - **Sprint**: name, dates, days left, done / total stories
   - **Done since last check** · **In progress** · **Next up**
   - **Risks**: each with a recommended action (cut scope, move a day, fix review findings first)
   - **Pace**: roadmap days done vs. days elapsed since Sprint 1 started, and the projected
     finish date at the current pace
   - **What I changed in Jira** during this run

### `setup` — once, at the start

1. `jira.sh whoami` and `jira.sh meta`. If `sprintsEnabled` is false, ask the user whether to
   turn the features on, then do it through the board's feature switches (the Features page
   in the UI may not offer a Backlog toggle). Backlog must be enabled before Sprints:
   `jira.sh raw PUT /rest/agile/1.0/board/<board id>/features '{"boardId":<board id>,"feature":"jsw.agility.backlog","enabling":true}'`,
   then the same call with `jsw.agility.sprints` and `jsw.agility.releases`.
   `jira.sh raw GET /rest/agile/1.0/board/<board id>/features` shows the current state.
   Jira creates an empty sprint when Sprints is switched on; rename and reuse it instead of
   creating a second one.
2. Build the full list from `learning/ENTERPRISE_ROADMAP.md` (`^## Day N:` and `^### Day N:`
   headings, 120 in total): 5 releases, the epics, 120 stories.
   Story description = the roadmap's Goal, Task list and DONE WHEN for that day, in wiki text.
   Target release dates assume 4 roadmap days a week from the start date of Sprint 1.
3. **Show the list and the counts, and wait for the user's yes** before creating anything.
   This is about 140 tickets; it must not happen by surprise.
4. Create in this order, skipping whatever already exists: releases → epics → stories.
5. Backfill: read `learning/PROGRESS_TRACKER.md`; move the stories of ticked days to Done.
   A day that is in progress keeps its real state.
6. `jira.sh export`, then report what was created and what was skipped.

### `plan` — create and fill the next sprint

1. Take unfinished work first: carry-over stories and open blocking work. Tickets
   labelled `advanced` stay in the backlog; do not add them to a sprint unless the user asks.
2. Add the next roadmap days in order until the sprint holds 4 days of new work (fewer if
   carry-over takes capacity; say how many and why). The fifth day is kept free for review
   fixes and catch-up; do not fill it with a roadmap day.
3. `sprint-create "Sprint N" <monday> <sunday> "<goal>"`: the goal is one sentence about the
   outcome, such as "Vault runs locally and no secret is left in Git", not a list of tickets.
4. `sprint-add`, then `sprint-start` if no other sprint is active.
5. Report the sprint goal, its contents and anything pushed out.

### `close` — end the sprint

1. List Done and not-Done stories of the active sprint.
2. `sprint-close`. Unfinished stories go into the next sprint through `plan`; never mark
   unfinished work as Done to make a sprint look clean.
3. Give a short retrospective: planned vs. finished days, what slowed things down (from review
   tickets and carry-over), and one concrete change for the next sprint.

### `release` — ship a phase

Only when every story with that fix version is Done and no blocking work for the phase
is open. `jira.sh version-release "<name>"`, then give release notes: what the phase
delivered, grouped by epic, in plain language.

### `backup`

Run `jira.sh export`. It writes `learning/jira-backup/issues.json` (every ticket with status,
description, comments, sprint and release) and `learning/jira-backup/BOARD.md` (a readable
progress table). The export keeps no account ids, emails or site links. Tell the user to
commit the folder with their next commit; do not commit it yourself unless asked.

This backup is the recovery copy if the Jira site is ever lost: every ticket can be recreated
from `issues.json` in a new project with `jira.sh create`, keeping the `day-NN` labels so the
other skills keep working.

## Rules

- Change Jira only to make it match reality or the plan. Do not move a ticket to Done unless
  its DONE WHEN is met, and say what evidence you used.
- Ask before bulk actions (more than ~10 tickets created or changed) and before any delete.
  `jira.sh delete` is only for a ticket created by mistake in the same session.
- Keep ticket text short and specific. A ticket nobody can finish in one 2-hour sitting gets
  split.
- If a Jira call fails, show the error, say what was and was not created, and stop; do not
  retry in a loop or work around a permission error.
- Always finish a run that changed Jira with `jira.sh export`.
