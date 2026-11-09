# Code Review: Day 4 — Observability Stack (basic plan)
**Date**: 2026-11-09 · **Reviewer**: Fintech Architect / Java Tech Lead · **Files reviewed**: 7 (plus init scripts and architecture docs for context)

## Summary
**Verdict**: 🟡 Ready after fixes. Day 4 is not finished yet, so don't tick it in `PROGRESS_TRACKER.md`.
**DONE WHEN**: 2/5 met, 1 can't verify, 2 not met · **Findings**: 🔴 1 · 🟠 10 · 🟡 10 · 🔵 1

The platform you built works. Prometheus, Grafana and Jaeger are all healthy, Grafana provisions its datasource and dashboard with no clicking, and you found the correct Jaeger v2 metrics port even though the roadmap names the old one. What's missing is the part that makes monitoring useful to a bank: nothing alerts when something breaks (T5), and no targets are written down (T6). The biggest risk in the repo is older than today: database passwords are committed in the init scripts. The main lesson is that **a dashboard nobody is watching detects nothing**. Detection comes from alerts, and alerts need targets.

**How this was checked**: the live stack was queried read-only (Prometheus API, Grafana logs and metrics, Jaeger API, a Postgres privilege query). No span was sent and no container was stopped, so those two DONE WHEN checks are yours to run. Core architecture docs, `DECISION.md` and the monitoring doc were read in full. The eight service overviews and the longer architecture docs were **searched for specific topics, not read line by line**, so the end-to-end money-flow review is partial. No CVE scan was run on the images.

## Scorecard
| Area | Rating (1–5) | Note |
|---|---|---|
| Banking correctness | N/A | No money code exists yet |
| Architecture & patterns | 4 | Metrics-as-config and dashboards-as-code are done well |
| Code quality | N/A | No application code |
| Naming & structure | 3 | Folder layout is good; labels, volumes and file names are inconsistent |
| Tests | 2 | Runtime checks only; no `promtool` or repeatable probe |
| Security | 2 | Passwords in Git, Kafka on all interfaces; monitoring ports are correctly local |
| Infrastructure | 3 | Pinned, healthy, read-only mounts; no limits, 15-day retention |
| Observability & ops | 2 | Collection works, but there are no alerts or SLOs yet |
| Documentation & collaboration | 2 | Monitoring doc and roadmap contradict what's built; work is uncommitted |
| System architecture | 3 | Strong design intent; docs have drifted apart |

## Findings
Severity: 🔴 Critical · 🟠 Major · 🟡 Minor · 🔵 Suggestion

### F1. 🔴 Database passwords are committed to Git
**Where**: `infrastructure/docker/init-scripts/postgres/01-create-databases.sql:2,6,10,14,18,22,26` · `infrastructure/docker/init-scripts/oracle/01-create-databases.sql:8`
**Category**: Security

**What's wrong**
The init scripts contain literal passwords, such as `create user accounts_user with password 'accounts_user_password'` and `IDENTIFIED BY "ledger_password"`. They've been tracked since commit `db6ffb2`.

**Why it matters (explained)**
Git never forgets. Deleting a secret from the latest version leaves it in every earlier commit, and anyone with a clone can read it. Your own ADR-008 calls this "non-negotiable". Today the real exposure is small: these are dev values and the databases listen on localhost only. It's rated Critical because of the habit it builds and because this repo is meant to be shown publicly. A reviewer who finds `ledger_password` for the bank's ledger will stop reading. In a real bank this is a reportable control failure under PCI-DSS requirement 8, and the response is to rotate every affected credential.

**How to fix**
Do this as part of Day 5, which is already about secrets:
1. Rename the script to `.sh`. Postgres runs `*.sh` files from `docker-entrypoint-initdb.d`, and the Oracle startup folder accepts them too.
2. Read each password from an environment variable set in `.env` and passed through `compose.yml`.
3. Use new passwords. Don't bother rewriting history for dev values, but treat the old ones as burned.

```bash
psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres <<SQL
create user accounts_user with password '${ACCOUNTS_DB_PASSWORD}';
SQL
```

**Learn more**
- Secret scanning (gitleaks, TruffleHog) · ADR-008 · `HARDENING_CHECKLIST.md` · OWASP Secrets Management Cheat Sheet

### F2. 🟠 No alert rules exist (T5)
**Where**: `infrastructure/monitoring/prometheus/prometheus.yml` (no `rule_files`), `infrastructure/monitoring/prometheus/rules/` (missing)
**Category**: Observability

**What's wrong**
The rules API returns `{"groups":[]}`, the running config has no `rule_files`, and the `rules/` folder doesn't exist.

**Why it matters (explained)**
An **alert rule** is a query Prometheus evaluates on a schedule. If the condition holds for a set time, the alert fires. Without one, Prometheus records that a system died but tells nobody. Suppose the Ledger stops at 02:00: `up` goes to 0, the dashboard turns red with no one looking, and customers discover it at 08:00. Regulators ask exactly how quickly you detected an incident, and "six hours, from customer complaints" is a bad answer.

**How to fix**
Create `infrastructure/monitoring/prometheus/rules/basic-alerts.yml`:
```yaml
groups:
  - name: platform
    rules:
      - alert: TargetDown
        expr: up{lifecycle!="planned"} == 0
        for: 1m
        labels:
          severity: critical
        annotations:
          summary: "{{ $labels.job }} target {{ $labels.instance }} is down"
```
Add `rule_files: [/etc/prometheus/rules/*.yml]` to `prometheus.yml` and restart Prometheus. Then stop Jaeger, wait about 90 seconds, confirm the alert fires at `/alerts`, start Jaeger and confirm it resolves. The `lifecycle!="planned"` filter also matches series with no such label, which is what you want here.

**Learn more**
- Prometheus alerting rules docs · the `for` clause and flapping · Google SRE Book ch. 6

### F3. 🟠 SLO document is missing (T6)
**Where**: `docs/operations/` (folder exists but is empty)
**Category**: Docs

**What's wrong**
`docs/operations/slos.md` doesn't exist.

**Why it matters (explained)**
A **Service Level Objective (SLO)** is the target you commit to internally, such as "transfers finish in under 500 ms at P99". Without a written number, "is the system healthy?" has no answer, and alert thresholds become guesses. Two engineers will argue about whether 800 ms is a problem, and neither can be proven right.

**How to fix**
Create the file with the four-row table from `learning/tasks/day-04.md` T6, plus the line saying services will be measured with `http_server_requests_seconds` from Day 16. This is about 5 minutes of work.

**Learn more**
- Google SRE Book ch. 4 · error budgets · F20 below, on whether 99.99% is achievable

### F4. 🟠 Service targets point to addresses that will never work (T2)
**Where**: `infrastructure/monitoring/prometheus/targets/banking-services.yml:2,9,16,24,31,38,44,51` · `infrastructure/docker/compose.yml:138-154`
**Category**: Infra

**What's wrong**
- Every target uses port `8080`, but the services use 8000–8007 (`docs/architecture/system-overview.md:39-46`).
- Line 24 is `"-service:8080"`, which is a typo. Prometheus reports `lookup -service: no such host`.
- The hostnames assume the services run in Docker, while T2 says they'll run in your IDE, so they need `host.docker.internal`.
- The Prometheus service has no `extra_hosts`, which Linux requires for that name.

**Why it matters (explained)**
All 8 targets show DOWN, which looks like the expected result but is DOWN for the wrong reason. "Expected DOWN" means nothing is listening *yet*; yours fail DNS lookup and would stay DOWN after the services are built. On Day 16 you'd start the service, see it DOWN, and spend an hour debugging Spring Actuator when the real problem is this file. A monitoring system that can't see a healthy service also produces false alarms, and teams learn to ignore those.

**How to fix**
Add this to the Prometheus service:
```yaml
extra_hosts:
  - "host.docker.internal:host-gateway"
```
Then use one entry per service, with labels matching the folder names in `services/`:
```yaml
- targets: ["host.docker.internal:8000"]
  labels: { service: api-gateway, lifecycle: planned }
- targets: ["host.docker.internal:8001"]
  labels: { service: iam-service, lifecycle: planned }
# account-service 8002, ledger-service 8003, transaction-service 8004,
# payment-service 8005, notification-service 8006, audit-service 8007
```
The target's error should change from "no such host" to "connection refused". That change proves the address is right.

**Learn more**
- Docker networking: `localhost` inside a container · Prometheus `file_sd_configs`

### F5. 🟠 Kafka and Kafka UI are exposed on every network interface
**Where**: `infrastructure/docker/compose.yml:92,124`
**Category**: Security

**What's wrong**
`- 29092:9092` and `- 8090:8080` have no `127.0.0.1:` prefix. `docker ps` confirms `0.0.0.0:29092` and `0.0.0.0:8090`. Your new Prometheus, Grafana and Jaeger ports are all correctly local.

**Why it matters (explained)**
`0.0.0.0` means "accept connections from anywhere that can reach this machine". The broker has no authentication and no encryption. Anyone on the same Wi-Fi could read or write topics, and in this system those topics carry payment and transaction events. Docker's published ports also bypass `ufw` on Linux, so a firewall won't protect you. Real banks require TLS and SASL or mTLS on Kafka, plus per-topic ACLs.

**How to fix**
Use `"127.0.0.1:29092:9092"` and `"127.0.0.1:8090:8080"`. Also change `${KAFKA_UI_USER}` and `${KAFKA_UI_PASSWORD}` (lines 129-130) to the `:?` form so a missing value fails at startup.

**Learn more**
- Kafka SASL/SCRAM, mTLS and ACLs · Docker and iptables interaction

### F6. 🟠 Prometheus keeps 15 days of data, but your SLO window is 30
**Where**: `infrastructure/docker/compose.yml:138-154` (no `command`)
**Category**: Observability

**What's wrong**
The flags API reports `storage.tsdb.retention.time: 15d`, which is the default. T6 defines every SLO over 30 days.

**Why it matters (explained)**
**Retention** is how long Prometheus keeps data before deleting it. A 30-day query over 15 days of data doesn't error; it quietly answers using half a month. Your report would say "99.99% for the month" while ignoring an outage from 20 days ago. A wrong number presented confidently is worse than no number, especially in an audit.

**How to fix**
Setting `command:` replaces the image's defaults, so restate them:
```yaml
command:
  - --config.file=/etc/prometheus/prometheus.yml
  - --storage.tsdb.path=/prometheus
  - --storage.tsdb.retention.time=35d
```
Long-term storage in production normally uses Thanos or Mimir.

**Learn more**
- Prometheus storage docs · Thanos/Mimir long-term storage

### F7. 🟡 The test span isn't in Jaeger, and the proof isn't repeatable
**Where**: `infrastructure/docker/compose.yml:155-170`
**Category**: Observability

**What's wrong**
`/api/services` returns an empty list and there's no `span.json` in the repo. You may well have sent one: Jaeger's default storage is in memory and the container restarted about 30 minutes before this check, which wipes everything. That's why this item is "can't verify" and not "not met".

**Why it matters (explained)**
A check that only exists in your shell history can't be rerun after the next change. In-memory storage is fine for local development, but in production a restart would erase the traces you need to explain the incident that caused the restart.

**How to fix**
Run this, then search for service `synthetic-probe` in the Jaeger UI:
```bash
T=$(openssl rand -hex 16); S=$(openssl rand -hex 8); N=$(date +%s%N)
curl -sS -X POST localhost:4318/v1/traces -H 'Content-Type: application/json' -d "{\"resourceSpans\":[{\"resource\":{\"attributes\":[{\"key\":\"service.name\",\"value\":{\"stringValue\":\"synthetic-probe\"}}]},\"scopeSpans\":[{\"spans\":[{\"traceId\":\"$T\",\"spanId\":\"$S\",\"name\":\"probe\",\"kind\":1,\"startTimeUnixNano\":\"$N\",\"endTimeUnixNano\":\"$((N+1000000))\"}]}]}]}"
```
Save it as `infrastructure/scripts/send-test-span.sh`.

**Learn more**
- OTLP/HTTP specification · Jaeger v2 storage backends

### F8. 🟡 `kafka-compose.yml` is an invalid leftover
**Where**: `infrastructure/docker/kafka-compose.yml`
**Category**: Infra

**What's wrong**
You moved Kafka into `compose.yml`, which is a good simplification and does put `broker-1` on `bank-network`. But the old file remains with an empty `services:` key, so `docker compose -f compose.yml -f kafka-compose.yml config` fails with `services must be a mapping`.

**Why it matters (explained)**
`learning/tasks/day-04.md:39` and the advanced plan still document that command, so anyone following them gets a confusing error. Dead files are also where the next person edits the wrong thing.

**How to fix**
`git rm infrastructure/docker/kafka-compose.yml`, then update those references to say Kafka lives in `compose.yml`.

**Learn more**
- Compose file merging rules

### F9. 🟡 Missing limits, startup ordering and restart policy
**Where**: `infrastructure/docker/compose.yml:64-118` (Kafka), `:138-194` (monitoring), `:186-187`
**Category**: Infra

**What's wrong**
Postgres and Oracle have `deploy.resources` limits, but Prometheus, Grafana, Jaeger and Kafka don't (`docker inspect` shows `mem=0`, meaning unlimited). Grafana uses a plain `depends_on`, and the controller and broker have no `restart` policy.

**Why it matters (explained)**
Jaeger holds traces in memory and Prometheus memory grows with the number of series. Without a limit, a runaway container can push the Linux out-of-memory killer to terminate another process, possibly your database. Monitoring must never be what takes the bank down.

**How to fix**
Add limits, as you did for Postgres (start around 1G for Prometheus and Jaeger, 512M for Grafana). Use `condition: service_healthy` for Grafana's dependency, and add `restart: unless-stopped` to both Kafka services.

**Learn more**
- cgroups and the OOM killer · Prometheus cardinality and memory

### F10. 🟡 Kafka will create topics automatically
**Where**: `infrastructure/docker/compose.yml:88-118`
**Category**: Infra

**What's wrong**
`KAFKA_AUTO_CREATE_TOPICS_ENABLE` isn't set, and Kafka defaults it to true.

**Why it matters (explained)**
With auto-create on, a typo like `banking.tranaction.events` silently creates a new topic with default settings. The producer succeeds, the consumer listens on the real topic, and the events vanish from every downstream flow with no error. In a bank that can mean transfers that never reach audit.

**How to fix**
Set `KAFKA_AUTO_CREATE_TOPICS_ENABLE: "false"` and create topics with explicit partition counts in a script. Replication factor 1 is fine locally; production needs 3 with `min.insync.replicas=2`.

**Learn more**
- Kafka topic configuration · `acks=all` and ISR

### F11. 🟡 "Targets up" panel can't tell services apart
**Where**: `infrastructure/monitoring/grafana/dashboards/dashboards.json:13`
**Category**: Observability

**What's wrong**
`"legendFormat": "{{job}}"` gives all 8 service targets the same name, `banking-services`.

**Why it matters (explained)**
The panel's purpose is answering "what's down?". Eight identical tiles reading 0 make you go and look it up elsewhere, in the moment you can least afford it.

**How to fix**
Use `"{{job}} {{service}}"` and add `"refresh": "30s"` at the top level of the dashboard.

**Learn more**
- Grafana legend formatting · PromQL `sum by`

### F12. 🟡 Inconsistent names and leftover comments
**Where**: `compose.yml:172,197-202` · `banking-services.yml:4,11` · `provisioning/datasources/datasource.yml` · `dashboards/dashboards.json`
**Category**: Naming

**What's wrong**
- Volumes use three styles: `pgData`, `controller-1-data`, `grafana_data`.
- Service labels mix `account` and `gateway` with `audit-service` and so on. Folder names are `account-service` and `api-gateway`.
- Files are `datasource.yml` and `dashboards.json`, where T4 asked for `datasources.yml` and `banking-overview.json`.
- `compose.yml:172` still has the "confirm the tag" reminder, and the tag is confirmed. Other comments have typos ("crassess", "veriable").

**Why it matters (explained)**
Labels become part of queries. If the label is `account` here and `account-service` in Spring's metrics, joins and alert routing quietly match nothing. This repo is also your portfolio, and small things like these are what a reviewer reads first.

**How to fix**
Fix the labels (see F4), rename the two files and clean up the comments. Rename `grafana_data` freely, since it's provisioned from files. **Don't rename `pgData` or `oracleData`**: a new name means a new empty volume and your databases will appear blank.

**Learn more**
- Prometheus label naming conventions · Compose volume naming

### F13. 🟡 Grafana logs errors on each start, and old volumes remain
**Where**: `infrastructure/monitoring/grafana/provisioning/` · Docker volumes
**Category**: Infra

**What's wrong**
Grafana logs `level=error` because `provisioning/plugins` and `provisioning/alerting` don't exist. Volumes `docker_grafanaData` and `docker_prometheusData` remain from an earlier attempt.

**Why it matters (explained)**
These errors are harmless, but normal errors train people to ignore the log. That's how a real provisioning failure gets missed. Unused volumes also hold an old Grafana database and are the source of Pitfall 3 in your task file.

**How to fix**
Add both folders with a `.gitkeep` file. Once you've confirmed nothing uses the old volumes, remove them with `docker volume rm`.

**Learn more**
- Grafana provisioning directory layout

### F14. 🟡 Work is uncommitted and half-staged; no `.env.example`
**Where**: `git status` · `infrastructure/docker/`
**Category**: Docs

**What's wrong**
`compose.yml` is unstaged, the new files are staged, and two are staged with further unstaged edits (`AM`). There's no `.env.example`, so a fresh clone fails on the `:?` checks without saying which values are needed.

**Why it matters (explained)**
`AM` means the next commit would contain an older version of those files than the one you tested. A partially staged commit can be broken even though your machine works. `.env.example` is how a teammate finds out what to configure.

**How to fix**
After the fixes above, `git add` the Day 4 files and commit with a message like `feat(monitoring): add Prometheus, Grafana and Jaeger stack`. Add `.env.example` with placeholder values.

**Learn more**
- Conventional Commits · The Twelve-Factor App, config section

### F15. 🔵 Small hardening options for later
**Where**: `infrastructure/docker/compose.yml:138-194`
**Category**: Infra

**What's wrong**
Nothing is broken. These are optional improvements: `GF_ANALYTICS_REPORTING_ENABLED: "false"` stops Grafana sending usage statistics; `--web.enable-lifecycle` allows config reloads without a restart; image digests give stronger pinning than tags.

**Why it matters (explained)**
A tag can be re-pushed to point at different content, but a digest can't. Banks care about knowing exactly what is running, and about software not contacting outside services unasked.

**How to fix**
Add these in the post-project hardening pass; `HARDENING_CHECKLIST.md` already lists digests.

**Learn more**
- Software supply chain security (SLSA)

## Architecture review (whole application)
Day 4 fits the system well: every service will expose the same Actuator endpoint, so one `file_sd` file covers all of them. The design intent across the ADRs is strong, particularly the Ledger as the single source of truth for balances (`docs/services/ledger/overview.md:5`). The main weakness is drift: the docs disagree with each other and with what's actually running. Several gaps were already raised in `docs/FINTECH_ARCHITECT_REVIEW.md` (fraud, KYC, limits, reconciliation service) and aren't repeated here.

### F16. 🟠 Service database users can't create tables
**Where**: `infrastructure/docker/init-scripts/postgres/01-create-databases.sql:1-27`
**Category**: Architecture (system)

**What's wrong**
Each database is created by the admin user, then `grant all privileges on database` is given to the service user. Verified on the running database: `has_schema_privilege('accounts_user','public','CREATE')` returns **false** for the two databases checked (`accounts_db`, `iam_db`), and their owner is `admin`.

**Why it matters (explained)**
Since PostgreSQL 15, ordinary users can't create objects in the `public` schema unless they're given that right, and "all privileges on the *database*" doesn't include rights on a *schema* inside it. On the first day Flyway runs for a service, the migration will fail with `permission denied for schema public`, and the grant line will look like it should have worked.

**How to fix**
Make each service user the database owner. The owner automatically controls `public`:
```sql
create user accounts_user with password '...';
create database accounts_db owner accounts_user;
```
Init scripts only run on an empty volume, so for your existing databases run `alter database accounts_db owner to accounts_user;` (and the same for each). For least privilege later, use a separate migration user from the runtime user.

**Learn more**
- PostgreSQL 15 release notes (public schema change) · ADR-009 · `pg_database_owner`

### F17. 🟠 The Ledger runs on a different Oracle than every document says
**Where**: `infrastructure/docker/compose.yml:35` · `init-scripts/oracle/01-create-databases.sql:1` · `DECISION.md:72,322` · `CLAUDE.md` · `docs/services/ledger/overview.md:42` · `docs/testing/testing-strategy.md:199,443`
**Category**: Architecture (system)

**What's wrong**
The running container is Oracle XE 21.3 with PDB `XEPDB1`. ADR-010 and the docs specify Oracle 23ai Free with `FREEPDB1` and the `gvenzl/oracle-free:23-slim` image. Testcontainers is also documented on 23.

**Why it matters (explained)**
If you test on 23 and run on 21, your tests are verifying a different database from the one you deploy. SQL that works on 23 can fail on 21, and that gap shows up in the Ledger, the most correctness-critical service. Every documented connection string (`...@FREEPDB1`) also fails against the current container.

**How to fix**
Recommended: move to `gvenzl/oracle-free` at a pinned 23 tag before Day 26, so development and tests match ADR-010. It uses different init-script folders and environment variables, so check its README, use a new volume, and change `XEPDB1` to `FREEPDB1`. The alternative is to stay on XE 21, which means amending ADR-010 and all the docs and test images. If the choice was deliberate, write that down in an ADR.

**Learn more**
- ADR-010 · Oracle multitenant (CDB/PDB) · dev/prod parity

### F18. 🟠 The transfer flow doc has the server generate the idempotency key
**Where**: `docs/architecture/system-overview.md:239-244`
**Category**: Architecture (system)

**What's wrong**
Step 2 says "Transaction Service generates idempotency key". ADR-004 requires the *client* to send `X-Idempotency-Key`. The flow also omits the Hold step required by ADR-006.

**Why it matters (explained)**
An **idempotency key** lets the server recognise a retry of the same request. It only works if the client picks it before the first attempt. If the server generates one, the sequence becomes: customer taps Pay, the network drops the response, the app retries, the server sees a new request and generates a new key, and the customer is charged twice. This is the exact failure the pattern exists to prevent. Someone implementing from this diagram would build the bug.

**How to fix**
Rewrite the flow as: Gateway requires `X-Idempotency-Key` → Transaction Service stores it atomically with the saga → Validate → Hold → Debit → Credit → Release → publish event.

**Learn more**
- `docs/patterns/idempotency.md` · `docs/patterns/saga-pattern.md` · Stripe's idempotency design notes

### F19. 🟠 The monitoring doc won't work with Spring Boot
**Where**: `docs/infrastructure/monitoring/monitoring-setup.md:240-254,635-683,700-727,766-774`
**Category**: Architecture (system)

**What's wrong**
- Queries use `http_requests_total` and `http_request_duration_seconds_bucket`. Spring Boot's Micrometer metric is `http_server_requests_seconds_count` and `_bucket`.
- SLOs say 99.9% availability and P95 latency, which contradicts the 99.99% and P99 in your roadmap.
- Line 683 is invalid PromQL (`sum` over a `[1h]` range) and groups by `user_id`, breaking the doc's own cardinality warning at line 191.
- The retention table describes downsampling (1m, 5m, 1h), which Prometheus alone doesn't do.

**Why it matters (explained)**
A query for a metric that doesn't exist returns nothing, and an alert on nothing **never fires**. If you copy these rules on Day 16, the dashboards stay empty, and `HighErrorRate` could stay silent through a real outage while looking correctly configured.

**How to fix**
Replace the metric names with Micrometer's. Make `docs/operations/slos.md` the single SLO source and link to it. Remove the `user_id` panel, or feed active users from a bounded business metric. State that downsampling requires Thanos or Mimir.

**Learn more**
- Micrometer Prometheus naming · Prometheus cardinality · testing rules with `promtool`

### F20. 🟠 99.99% and zero data loss aren't supported by the documented design
**Where**: `docs/architecture/communication-patterns.md:417-422` · `docs/FINTECH_ARCHITECT_REVIEW.md:1007-1012` · `README.md:127` · `learning/tasks/day-04.md:89-90`
**Category**: Architecture (system)

**What's wrong**
- The first hop alone has a 99.9% SLA. Availabilities in a chain multiply: Gateway 99.95% × service 99.99% × database 99.99% is about 99.93% before the first hop is counted, or roughly 6 hours of downtime a year against a target of 52 minutes.
- The architect review proposes "last-write-wins" as an option for balances across regions.
- It also accepts an RPO of "~seconds", while the SLO says zero data loss.

**Why it matters (explained)**
**RPO** (Recovery Point Objective) is how much data you can lose in a failure. Asynchronous replication means the last few seconds of commits can vanish in a failover. For a ledger those are real postings, so "zero loss" needs synchronous replication to a standby. **Last-write-wins** is worse for money: two regions each process a debit, one overwrites the other, and one debit is lost. That's a double-spend by design. Balances need one authoritative writer per account.

**How to fix**
Write an ADR. Context: the availability and durability targets. Decision: active-passive with synchronous replication for the Ledger, one write region per account, and no LWW on money. Consequences: higher write latency and a defined failover time. Then correct the SLA table so its numbers can add up to the target. Keep 99.99% as an aspiration in `slos.md` if you like, but label it honestly.

**Learn more**
- Serial availability calculations · RPO/RTO · synchronous replication (Oracle Data Guard, Postgres `synchronous_commit`) · CAP theorem applied to ledgers

### F21. 🟡 Docs that no longer match the decisions
**Where**: see table
**Category**: Architecture (system)

| Topic | Stale text | Current decision |
|---|---|---|
| Gateway | `system-overview.md:79` "Kong / Custom Go", `README.md:145,288` | Spring Cloud Gateway |
| Kafka mode | `system-overview.md:58`, `PROGRESS_TRACKER.md:304`, `event-driven-architecture.md`, `docker-setup.md`, roadmap | KRaft (no Zookeeper) |
| Topics | `system-overview.md:147-157` `user.created`, `dlq.user.events` | `banking.*.events`, `banking.dlq.*` |
| Topic list | `event-driven-architecture.md:79-96` has `banking.metrics.events`, no ledger topic | `CLAUDE.md` has `banking.ledger.events` |
| Jaeger metrics | `ENTERPRISE_ROADMAP.md:168` `:14269` | `:8888` on v2 (you proved this) |
| Gateway DB | `postgres init:5-7` creates `api_gateway_db` | ADR-002: Gateway uses Redis only |
| Logging | Docs mix ELK and Loki | Pick one |

**Why it matters (explained)**
When docs disagree, people pick whichever they read first. You've already been caught by one of these (`:14269`). Your CLAUDE.md tells tools to read these docs before implementing, so stale text turns directly into wrong code.

**How to fix**
Make one pass through this table. Decide ELK versus Loki in an ADR.

**Learn more**
- Docs-as-code · ADR supersession

### F22. 🟡 Outbox is missing from the event architecture doc
**Where**: `docs/architecture/event-driven-architecture.md`
**Category**: Architecture (system)

**What's wrong**
The Ledger, Account, IAM and Transaction overviews mention the outbox, but the document that defines the event architecture doesn't.

**Why it matters (explained)**
The **transactional outbox** writes an event to a database table in the same transaction as the business change, and a separate process publishes it. Without it, the transfer can commit and the Kafka send can fail, so audit and notifications never hear about money that moved.

**How to fix**
Add a section making the outbox mandatory for every money-affecting event, and link it from each service doc.

**Learn more**
- Transactional outbox (microservices.io) · Debezium CDC

| Issue | Files/docs/ADRs to change | Priority |
|---|---|---|
| F16 DB ownership | postgres init script, existing DBs | Before Account (Day 21) |
| F17 Oracle version | compose, oracle init, or ADR-010 | Before Ledger (Day 26) |
| F18 Idempotency flow | `system-overview.md` | Before Transaction service |
| F19 Monitoring doc | `monitoring-setup.md` | Before Day 16 |
| F20 Availability/RPO | New ADR, `communication-patterns.md` | Before go-live (ADR soon) |
| F21 Stale docs | See table | Fix now, in one pass |
| F22 Outbox | `event-driven-architecture.md` | Before first event publisher |

## Missing tests
No Java exists yet, so these are infrastructure checks.

| Test | Case name | Scenario | Why it's needed |
|---|---|---|---|
| `promtool check config` | `prometheus_config_valid` | Validate `prometheus.yml` | Catches errors before restart |
| `promtool check rules` | `alert_rules_valid` | Validate `rules/*.yml` | A bad rule file stops Prometheus loading |
| `promtool test rules` | `targetDown_whenPlannedService_thenNoAlert` | `up=0` with `lifecycle=planned` | Protects the planned-service exclusion |
| `promtool test rules` | `targetDown_whenDownOverOneMinute_thenFires` | `up=0` for 2m | Proves detection works |
| `docker compose config --quiet` | `compose_valid` | Run before every `up` | This would have caught the `grafana_data` error |
| Script | `syntheticSpan_whenPosted_thenSearchable` | Post a span, query `/api/services` | Repeatable proof of tracing |
| Script | `grafana_whenFreshVolume_thenProvisioned` | Empty volume, check `grafana_stat_totals_dashboard` is 1 | Proves "no clicking" |

## What you did well
- **Correct Jaeger v2 metrics port** (`prometheus.yml:16`). The roadmap says `:14269`, and you used `:8888`, which is UP. Checking the current docs over a stale plan is what senior engineers do.
- **`file_sd` for services** (`prometheus.yml:11-13`). Targets can change without touching the main config or restarting.
- **Dashboards as code** (`providers.yml:6-7`, `datasource.yml:5`, `dashboards.json:11`). UI edits are blocked and the stable `uid` ties the dashboard to its datasource, so a rebuilt Grafana comes up identical. That's the auditable approach banks want.
- **Monitoring ports local, credentials required** (`compose.yml:142,159-161,175-176,179`). `${VAR:?}` makes a missing password stop the startup, where a silent default would be dangerous.
- **Scraping Grafana itself** (`prometheus.yml:17-19`). It wasn't requested, and it's how this review confirmed provisioning without logging in.
- **Fixed bugs quickly and correctly** (`compose.yml:182-183,202`, `provisioning/datasources/`). All three Grafana blockers were resolved, and you matched the working Prometheus mount style.

## DONE WHEN checklist
Measured against `learning/tasks/day-04.md`, the basic plan.

- [x] `prometheus` and `jaeger` UP, 8 `banking-services` DOWN — confirmed through `/api/v1/targets`. Met as written, but see F4: they're DOWN for the wrong reason. `grafana` is UP too.
- [x] Grafana opens with datasource and dashboard — `inserting datasource ... uid=prometheus` in the logs, `grafana_stat_totals_datasource{plugin_id="prometheus"} = 1`, `grafana_stat_totals_dashboard = 1`, container healthy. The UI itself wasn't opened.
- [ ] Test span visible in Jaeger — **can't verify**. `/api/services` is empty and in-memory data was reset by the last restart (F7). OTLP is correctly listening on `[::]:4318` and the UI returns 200.
- [ ] `TargetDown` fires then resolves — **not met** (F2).
- [ ] `docs/operations/slos.md` exists with the 4 targets — **not met** (F3).

T0 is also done: `broker-1` and `bank_db_pg` share `docker_bank-network`. The extra roadmap items (exporters, more panels, SLI queries) are deferred to the advanced pass by the basic plan.

## Production-readiness gaps
- Alertmanager and on-call routing (planned for Day 87); today alerts have nowhere to go
- No exporters for Postgres, Kafka, Oracle or Redis, so "database is slow" is invisible
- Redis isn't in Compose yet, though the Gateway and Notification services depend on it
- Business metrics, especially `ledger_imbalance_amount`, which should page someone at any non-zero value
- HA for Prometheus and Grafana, durable Jaeger storage, and runbooks for each alert
- TLS and authentication on Kafka and every database; backups with tested restores

## Learning plan from this review
1. **Prometheus alerting** — it turns data into detection. Resource: Prometheus "Alerting rules" docs.
2. **SLI, SLO and error budgets** — how targets drive decisions. Resource: Google SRE Book ch. 4.
3. **Docker networking** — you'll need it for every service connection. Resource: Docker "Networking overview" docs.
4. **PostgreSQL roles and privileges** — needed before your first migration. Resource: PostgreSQL docs, "Privileges" chapter.
5. **Availability maths, RPO and RTO** — how to tell whether a target is possible. Resource: Google SRE Book ch. 3.
6. **Transactional outbox** — central to all your event flows. Resource: microservices.io outbox pattern.

## Questions to reflect on
1. Prometheus itself goes down at 02:00. Which alert tells you, and who sends it?
2. A service's `up` is 1 but every transfer returns 500. Is it available according to your SLO?
3. Why does `TargetDown` use `for: 1m`? What happens with no `for`, or with `for: 30m`?
4. A retry arrives 5 ms after the original, before the first has finished. What must the idempotency check do?
5. Your payment path has five dependencies at 99.99% each. What's the best availability you can promise?
