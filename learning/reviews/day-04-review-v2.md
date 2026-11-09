# Code Review: Day 4 — Observability Stack (basic plan), re-check
**Date**: 2026-11-10 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 10 · **Previous review**: [`day-04-review.md`](day-04-review.md)

## Summary
**Verdict**: 🟡 Ready after fixes. Day 4 is close but not finished, so don't tick it in `PROGRESS_TRACKER.md` yet.
**DONE WHEN**: 3/5 met, 1 half met, 1 can't verify · **Findings**: 🔴 1 · 🟠 9 · 🟡 12 · 🔵 1

Since the last review, the two biggest gaps have closed: an alert rule now exists and the SLO table is written. `TargetDown` really did fire when Jaeger stopped, which is the first time this stack has detected a failure on its own. Three things remain: start Jaeger and watch the alert resolve, send a test span, and fix the service target addresses. The biggest risk to your work right now is Git: the staged copies of `prometheus.yml`, `banking-services.yml` and `slos.md` are **empty**, so a plain `git commit` would save blank files. The main lesson is that **monitoring config needs testing like code**: one wrongly indented line stopped Prometheus completely, and while it was down nothing could alert.

**How this was checked**: the live stack was queried read-only (Prometheus API including 2 hours of history, Grafana logs, `docker inspect`, `docker compose config`, Git index). Nothing was started or stopped and no span was sent, so the two remaining checks are yours to run. The Grafana UI wasn't opened; provisioning was confirmed from its metrics.

**Scope limits**: this is a re-check, not a repeat of the full review. Findings that haven't changed are listed in a compact table, and their full explanations remain in the previous review. No file in `docs/` other than `slos.md` has changed, and neither have the init scripts, so F16–F22 are carried forward. Those architecture findings still rest on the previous review's depth: the service overviews were searched by topic, not read line by line. No CVE scan was run.

**Earlier fixes in this session**: `rule_files` was moved to the top level of `prometheus.yml`, and `labels: critical` became `severity: critical` in `basic-alerts.yml`. Both were needed before Prometheus would start. See F23.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | N/A | No money code exists yet |
| Architecture & patterns | 4 | Metrics-as-config and dashboards-as-code are done well |
| Code quality | N/A | No application code |
| Naming & structure | 3 | Unchanged: labels, volumes and file names are inconsistent |
| Tests | 2 | The alert was tested by hand, which is good; nothing is automated |
| Security | 2 | Passwords in Git and Kafka on all interfaces remain open |
| Infrastructure | 3 | Pinned and read-only; no limits, 15-day retention, dead Kafka file |
| Observability & ops | 3 | Up from 2: alerting and SLOs now exist and the alert fires |
| Documentation & collaboration | 2 | Staged files are empty; docs still contradict what's built |
| System architecture | 3 | Unchanged |

## Progress since the last review
| Finding | Status | Evidence |
|---|---|---|
| F2 No alert rules | ✅ Closed | `/api/v1/rules`: `TargetDown` health `ok`, state `firing` |
| F3 SLO doc missing | ✅ Closed (one small gap, F25) | `docs/operations/slos.md:1-6` |
| F14 Staging problem | ⬆️ Worse, raised to 🟠 | Git index sizes below |
| All others | Still open | Table under "Still open" |

## New or changed findings
Severity: 🔴 Critical · 🟠 Major · 🟡 Minor · 🔵 Suggestion

### F14. 🟠 A commit right now would save empty files
**Where**: Git index for `infrastructure/monitoring/prometheus/prometheus.yml`, `targets/banking-services.yml`, `rules/basic-alerts.yml`, `docs/operations/slos.md`
**Category**: Docs

**What's wrong**
The staged copies don't match your working files:

| File | Staged size | Real size |
|---|---|---|
| `prometheus.yml` | 0 bytes | 507 |
| `banking-services.yml` | 0 bytes | 800 |
| `slos.md` | 0 bytes | 273 |
| `basic-alerts.yml` | 15 bytes (`groups:\n  -name`) | 273 |

`compose.yml` isn't staged at all, and there's still no `.env.example`.

**Why it matters (explained)**
Git keeps three versions of a file: the last commit, the **index** (what you staged), and your working copy. `git commit` saves the index, not what's on your disk. The `AM` in `git status` means "added to the index, then modified again". You staged these files when they were empty or just started.

If you commit now, the repo holds a blank `prometheus.yml`. Your machine keeps working because it uses the working copy, so you wouldn't notice. A teammate or recruiter who clones the repo gets a stack that can't start. In a bank, what's in Git is what gets deployed, so this would be an outage that looks fine on the author's laptop.

**How to fix**
After the fixes below, stage everything again and read what you're about to commit:
```bash
git add infrastructure/docker/compose.yml infrastructure/monitoring docs/operations/slos.md
git diff --cached --stat
```
Every file should show its real line count, with no `AM` left in `git status`. Then commit with a message such as `feat(monitoring): add Prometheus, Grafana and Jaeger stack`. Decide separately whether to add `learning/reviews/` in that commit. Add `.env.example` with placeholder values so a fresh clone knows what to configure.

**Learn more**
- Pro Git, ch. 2.2 "Recording Changes" · Conventional Commits · The Twelve-Factor App, config section

### F23. 🟡 Nothing validates monitoring config before it's used
**Where**: `infrastructure/scripts/` (empty) · `infrastructure/monitoring/prometheus/prometheus.yml:4-5` · `rules/basic-alerts.yml:7-8`
**Category**: Tests

**What's wrong**
`rule_files` was nested under `global:`, so Prometheus refused to start and restarted in a loop. Behind it was a second bug, `labels: critical`, which would have failed next. Both are now fixed, but nothing would catch the next one.

**Why it matters (explained)**
The monitoring system is the thing that tells you other systems are broken, so when it's down, every failure becomes invisible. A YAML typo pushed to production would stop Prometheus at its next restart. An outage during that window goes undetected, and `docker ps` only shows one restarting container that nobody is watching. Real platforms run `promtool` in CI, so a bad rule can't be merged.

**How to fix**
Save this as `infrastructure/scripts/validate-monitoring.sh` and run it before every restart. It would have caught both bugs:
```bash
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../monitoring/prometheus"
docker run --rm --entrypoint promtool -v "$PWD:/etc/prometheus:ro" \
  prom/prometheus:v3.13.5 check config /etc/prometheus/prometheus.yml
```

**Learn more**
- `promtool check` and `promtool test rules` · Prometheus "Unit testing for rules" docs

### F24. 🟡 Grafana mounts Prometheus's rule folder for no reason
**Where**: `infrastructure/docker/compose.yml:184`
**Category**: Infra

**What's wrong**
`- ../monitoring/prometheus/rules:/etc/prometheus/rules:ro` is on the Grafana service. Grafana doesn't read Prometheus rule files. Prometheus evaluates them, and Grafana only displays the results.

**Why it matters (explained)**
It's harmless at runtime but misleading. Someone reading the file would assume Grafana evaluates these alerts, and could spend time debugging a rule in the wrong tool during an incident. Every mount should have a reason, because containers should only see the files they need (the least-privilege principle).

**How to fix**
Delete line 184. If you later want alert rules managed by Grafana, those use Grafana's own provisioning format under `provisioning/alerting/`.

**Learn more**
- Prometheus alerting rules vs Grafana-managed alerts

### F25. 🟡 SLO doc is missing its measurement note and a title
**Where**: `docs/operations/slos.md:1-6`
**Category**: Docs

**What's wrong**
The four targets are right, and they satisfy DONE WHEN. T6 also asked for one line saying services will be measured with `http_server_requests_seconds` from Day 16. The file also starts directly with a table, with no heading.

**Why it matters (explained)**
An SLO has two halves: the target (the SLO) and how it's measured (the SLI, or Service Level Indicator). "P99 under 100 ms" means nothing until you say which metric, at which point. Measured at the gateway or inside the service, the same request gives different numbers, so two teams can both be "right" while a customer sees slow transfers.

**How to fix**
Add `# Service Level Objectives` at the top and the T6 line underneath the table.

**Learn more**
- Google SRE Book ch. 4 · Micrometer `http.server.requests`

## Still open from the previous review
Full explanations are in [`day-04-review.md`](day-04-review.md) under the same numbers.

| # | Sev | Where | What goes wrong | Fix | Re-verified |
|---|---|---|---|---|---|
| F1 | 🔴 | `init-scripts/postgres/01-create-databases.sql:2,6,10,14,18,22,26` · `init-scripts/oracle/01-create-databases.sql:8` | Passwords stay readable in Git history by anyone with a clone | Read from env vars and use new passwords (Day 5) | Yes, still present |
| F4 | 🟠 | `targets/banking-services.yml:2,9,16,24,31,38,44,51` · `compose.yml:138-154` | Services stay DOWN after they're built, because of wrong host and port | `host.docker.internal:8000-8007`, add `extra_hosts`, fix `"-service"` on line 24 | Yes, `no such host` in `/targets` |
| F5 | 🟠 | `compose.yml:92,124` | Anyone on your network can read or write unauthenticated Kafka topics | Prefix ports with `127.0.0.1:` | Yes, `docker port` shows `0.0.0.0` |
| F6 | 🟠 | `compose.yml:138-154` | A 30-day SLO query silently uses only 15 days of data | `--storage.tsdb.retention.time=35d` | Yes, flag is `15d` |
| F7 | 🟡 | `compose.yml:155-170` · `infrastructure/scripts/` | The test span can't be repeated, and Jaeger loses traces on restart | Save the probe as `send-test-span.sh` | Yes, no script or `span.json` |
| F8 | 🟡 | `infrastructure/docker/kafka-compose.yml` | The documented two-file command fails | `git rm` the file and update the references | Yes, `services must be a mapping` |
| F9 | 🟡 | `compose.yml:64-118,138-194,187-188` | An unbounded container can trigger the OOM killer and take a database with it | Add limits, `service_healthy`, Kafka restart policy | Yes |
| F10 | 🟡 | `compose.yml:88-118` | A topic-name typo silently creates a new topic and events are lost | `KAFKA_AUTO_CREATE_TOPICS_ENABLE: "false"` | Yes |
| F11 | 🟡 | `grafana/dashboards/dashboards.json:13` | Eight identical tiles can't tell you which service is down | `"{{job}} {{service}}"` | Yes |
| F12 | 🟡 | `compose.yml:172,197-203` · `banking-services.yml:4,11` | Label mismatches make later queries match nothing | Align names with `services/` folders (don't rename `pgData`/`oracleData`) | Yes |
| F13 | 🟡 | `grafana/provisioning/` · Docker volumes | Routine errors train people to ignore the log | Add `plugins/` and `alerting/` folders; remove old volumes once confirmed unused | Yes, in logs; `docker_grafanaData`, `docker_prometheusData` remain |
| F15 | 🔵 | `compose.yml:138-194` | A tag can be re-pushed to different content | Digests and reload flag, in the later hardening pass | Yes |

## Architecture review (whole application)
Day 4 still fits the system well: all services expose the same Actuator endpoint, so one `file_sd` file covers them. Nothing at system level has changed since the last review. These remain open, with full detail in the previous report.

| # | Sev | Issue | Files/docs/ADRs to change | Priority |
|---|---|---|---|---|
| F16 | 🟠 | Service DB users can't create tables, so Flyway will fail | `init-scripts/postgres/01-create-databases.sql`, existing DBs | Before Account (Day 21) |
| F17 | 🟠 | Ledger runs Oracle XE 21 / `XEPDB1`; docs say 23ai / `FREEPDB1` | `compose.yml:35`, Oracle init, or ADR-010 | Before Ledger (Day 26) |
| F18 | 🟠 | Flow doc has the server generate the idempotency key, which causes double charges on retry | `docs/architecture/system-overview.md:239-244` | Before Transaction service |
| F19 | 🟠 | Monitoring doc queries metrics Spring Boot doesn't produce, so alerts never fire | `docs/infrastructure/monitoring/monitoring-setup.md` | Before Day 16 |
| F20 | 🟠 | 99.99% and zero loss aren't supported by the documented design | New ADR, `communication-patterns.md` | ADR soon, before go-live |
| F21 | 🟡 | Stale docs: Gateway, Kafka mode, topics, Jaeger port, logging | See previous report's table | Fix now, in one pass |
| F22 | 🟡 | Outbox missing from the event architecture doc | `docs/architecture/event-driven-architecture.md` | Before first event publisher |

## Missing tests
No Java exists yet, so these are infrastructure checks.

| Test | Case name | Scenario | Why it's needed |
|---|---|---|---|
| `promtool check config` | `prometheus_config_valid` | Validate before restart | Would have caught today's crash loop (F23) |
| `promtool test rules` | `targetDown_whenPlannedService_thenNoAlert` | `up=0` with `lifecycle=planned` | Protects the planned-service exclusion |
| `promtool test rules` | `targetDown_whenDownOverOneMinute_thenFires` | `up=0` for 2m | Makes today's manual test repeatable |
| `docker compose config --quiet` | `compose_valid` | Run before every `up` | Catches compose errors early |
| Script | `syntheticSpan_whenPosted_thenSearchable` | Post a span, query `/api/services` | Repeatable proof of tracing (F7) |
| Script | `grafana_whenFreshVolume_thenProvisioned` | Empty volume, dashboard count is 1 | Proves "no clicking" |

## What you did well
- **You tested the alert for real.** Stopping Jaeger at 19:36:32 moved `TargetDown` to `pending` at 19:37:01 and `firing` at 19:38:01. A rule that has never fired is only a hope. A tested one is evidence.
- **The exclusion works** (`rules/basic-alerts.yml:5`). Eight planned services are DOWN and only Jaeger alerts, so there's no false noise. Noisy alerts are how real on-call teams end up ignoring real ones.
- **The `for: 1m`** (`rules/basic-alerts.yml:6`) stops a single missed scrape from paging someone.
- **Correct Jaeger v2 metrics port** (`prometheus.yml`, job `jaeger`). `:8888` was UP from 19:31 until you stopped it, even though the roadmap names the old port.
- **Dashboards and datasource as code** (`providers.yml:6-7`, `datasource.yml:5-9`). A rebuilt Grafana comes up identical, which is the auditable approach banks want.

## DONE WHEN checklist
Measured against `learning/tasks/day-04.md`, the basic plan. The roadmap's exporters, extra panels and SLI queries are deferred by that plan.

- [x] `prometheus` and `jaeger` UP, 8 `banking-services` DOWN — 8 of 8 are DOWN and `prometheus` is UP. `jaeger` is DOWN right now only because it's stopped; history shows it UP before that. **Caveat**: met as written, but the targets ignore T2's requirement for ports 8000–8007 (F4), so fix that before ticking the day.
- [x] Grafana opens with datasource and dashboard — `grafana_stat_totals_datasource{plugin_id="prometheus"} = 1` and `grafana_stat_totals_dashboard = 1`; the UI itself wasn't opened.
- [ ] Test span visible in Jaeger — **can't verify**. Jaeger is stopped, its storage is in memory, and it was last restarted at 19:32, so any earlier span is gone (F7).
- [ ] `TargetDown` fires when Jaeger is stopped, then resolves — **half met**. Firing is confirmed; Jaeger hasn't been started again, so resolving is not yet shown.
- [x] `docs/operations/slos.md` exists with the 4 targets — `docs/operations/slos.md:3-6`.

### To finish Day 4
```bash
cd infrastructure/docker
docker compose -f compose.yml start jaeger
```
1. Wait about 30 seconds, then confirm http://localhost:9090/alerts no longer shows `TargetDown`.
2. Send the span using the script in F7 of the previous review, and find `synthetic-probe` at http://localhost:16686.
3. Fix `banking-services.yml` (F4), then stage and commit properly (F14).

## Production-readiness gaps
- Alertmanager and on-call routing (Day 87): today `TargetDown` fires but reaches nobody
- Nothing watches Prometheus itself, so its crash loop raised no alarm
- No exporters for Postgres, Kafka, Oracle or Redis; Redis isn't in Compose yet
- Business metrics, especially a ledger imbalance metric that pages at any non-zero value
- HA for Prometheus and Grafana, durable Jaeger storage, runbooks for each alert
- TLS and authentication on Kafka and every database; backups with tested restores

## Learning plan from this review
1. **The Git index and staging** — it's why your next commit would be blank. Resource: Pro Git ch. 2.2.
2. **Prometheus config structure and `promtool`** — catches errors before they stop monitoring. Resource: Prometheus "Configuration" docs.
3. **Docker networking** — needed for every service connection. Resource: Docker "Networking overview" docs.
4. **SLIs and error budgets** — turns your four targets into measurable numbers. Resource: Google SRE Book ch. 4.
5. **PostgreSQL roles and privileges** — needed before your first migration. Resource: PostgreSQL docs, "Privileges" chapter.

## Questions to reflect on
1. Prometheus crash-looped for several minutes. What would have told you, if you hadn't looked?
2. `TargetDown` went `firing` about 90 seconds after Jaeger stopped. Where did each part of that delay come from?
3. Why does `up{lifecycle!="planned"}` still match Jaeger, which has no `lifecycle` label at all?
4. If `TargetDown` resolves the moment Jaeger comes back, how would an auditor know the outage ever happened?
5. On Day 16, you remove `lifecycle: planned` from one service. What should happen to the alert, and how would you test it?
