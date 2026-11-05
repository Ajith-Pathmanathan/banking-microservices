# Day 4: Observability Stack — Monitoring Platform Setup

**Goal**: Stand up a provisioned-as-code metrics, tracing and alerting platform (Prometheus, Grafana, Jaeger + infra exporters) and define the bank's first SLOs, so every service built from Day 16 onwards is observable from its first commit.

**Why a bank cares**: Regulators now judge banks on how fast they *detect*, not only how fast they recover. DORA (EU) requires "mechanisms to promptly detect anomalous activities". The US Fed/OCC/FDIC rule requires notifying the regulator within 36 hours of a notification incident. The UK FCA/PRA regime requires staying within impact tolerances for important business services. You can't meet any of these without metrics, traces and alerts you can trust. Monitoring is also how a bank proves to auditors (SOC 2 CC7.2, PCI DSS Req 10) that it would notice a failure, not just that the failure didn't happen.

**Prerequisites**:
| Deliverable | State in repo |
|---|---|
| Day 1 repo structure, `.gitignore` ignores `.env` | ✅ |
| Day 2 PostgreSQL (`pg_db_primary`) + Oracle (`oracle_db_primary`) in `infrastructure/docker/compose.yml` | ✅ |
| Day 3 Kafka KRaft (`controller-1`, `broker-1`, `kafka-ui`) in `infrastructure/docker/kafka-compose.yml` | ✅ (but on the `docker_default` network, not `bank-network`, so Prometheus/exporters can't reach it yet) |
| Redis 7+ (CLAUDE.md stack; needed by the Gateway and for `redis-exporter` today) | ❌ not in any compose file |
| `.env.example` with fake values (HARDENING_CHECKLIST §1) | ❌ missing; `.env` already has `GRAFANA_ADMIN_USER/PASSWORD` |
| Clean container state | ⚠️ Orphans from an earlier experiment: `bank_grafana` (11.2.2) and `bank_jaeger` (1.62.0, **Jaeger v1 is EOL**) are running, `bank_prometheus` exited with code 127. None of them are in the current `compose.yml` |
| Oracle image vs docs | ⚠️ `compose.yml` runs `database/express:21.3.0-xe` (PDB `XEPDB1`), while CLAUDE.md/ADR-010 say Oracle 23ai Free / `FREEPDB1`. Not today's job, but it matters for the Oracle exporter DSN in T13 |

**Touches**:
- `infrastructure/docker/compose.yml` (modify: Redis, Prometheus, Grafana, Jaeger, exporters)
- `infrastructure/docker/kafka-compose.yml` (modify: join `bank-network`, localhost-only port)
- `infrastructure/docker/.env.example` (create)
- `infrastructure/monitoring/prometheus/prometheus.yml`
- `infrastructure/monitoring/prometheus/targets/banking-services.yml`
- `infrastructure/monitoring/prometheus/rules/platform-alerts.yml`, `rules/recording-rules.yml`
- `infrastructure/monitoring/prometheus/rules/tests/platform-alerts.test.yml`
- `infrastructure/monitoring/grafana/provisioning/{datasources,dashboards}/*.yml`
- `infrastructure/monitoring/grafana/dashboards/platform/*.json`
- `infrastructure/monitoring/jaeger/config.yaml`
- `infrastructure/monitoring/postgres/monitoring-user.sql`
- `infrastructure/monitoring/scripts/{send-test-span.sh,verify-observability.sh}`
- `docs/operations/slos.md`, `docs/operations/observability-deferred.md`, `docs/operations/runbooks/target-down.md`
- `DECISION.md` (ADR-011, proposed)

**Time**: Core path ~2.5h · Full production path ~7h (split it: Session A = T0–T8 core, Session B = T9–T17 hardening)

---

## Part 1 — Learn (enterprise depth)

### 1.1 Concepts from first principles

**Telemetry signals.** Each one answers a different question:
- **Metric**: a numeric time series identified by name + labels (`http_server_requests_seconds_count{application="ledger-service",status="500"}`). It's cheap, pre-aggregated and good for alerting and trends. It can't tell you *which* request failed.
- **Log**: a discrete, timestamped event record. It's rich in context and expensive at volume. It tells you *what happened* to one thing.
- **Trace**: a tree of **spans** that share one **trace ID**, showing one request's path and timing across services. It tells you *where the time went* and *where it broke*.
- **Event (audit)**: a business fact (e.g. "transfer T posted"). This is **not** telemetry. It's a system-of-record artifact with legal retention. Keep audit (Audit Service, Days 56–60) strictly separate from observability. You can sample and drop telemetry. You can never drop audit events.

**Prometheus model.**
- **Pull-based scraping.** Prometheus GETs `/metrics` from each **target** every `scrape_interval`. A **job** is a group of targets. Every scrape produces the synthetic series `up` (1 = scrape succeeded), `scrape_duration_seconds` and `scrape_samples_scraped`.
- **Metric types**:
  - *counter*: only goes up, resets on restart. Always wrap it in `rate()`/`increase()`.
  - *gauge*: goes up and down.
  - *histogram*: buckets `_bucket{le=...}` + `_sum` + `_count`. You can aggregate it across instances.
  - *summary*: client-side quantiles. You **can't** aggregate these across instances.
- **Cardinality**: the number of unique label combinations. It's the thing that kills Prometheus. Memory grows roughly linearly with active series.
- **Recording rules** precompute expensive queries. **Alerting rules** evaluate an expression and fire after it has been true for `for:`. Alert states are *inactive → pending → firing*.
- **Service discovery**: `static_configs`, `file_sd_configs` (Prometheus watches a file, so you can change targets without a restart), `docker_sd_configs`, `kubernetes_sd_configs`. **Relabeling** rewrites target labels before the scrape.
- **Exporter**: a sidecar process that translates a system's internal stats (Postgres `pg_stat_*`, Redis `INFO`, Kafka admin API) into Prometheus format. A key subtlety: *the exporter's own `up` can be 1 while the database it watches is down*. The exporter exposes `pg_up`/`redis_up` for that.

**Tracing model (OpenTelemetry + Jaeger).**
- **OTLP** is the OpenTelemetry wire protocol: gRPC on **4317**, HTTP/protobuf or JSON on **4318** (`/v1/traces`).
- **W3C Trace Context** is the `traceparent` header, `00-<32-hex trace-id>-<16-hex span-id>-<flags>`. It's what Spring Boot 3 propagates by default.
- **Resource attributes** describe the emitter, e.g. `service.name`, `deployment.environment`. **Span attributes** describe the operation.
- **Span kind**: SERVER, CLIENT, PRODUCER, CONSUMER, INTERNAL.
- **Sampling**: *head-based* (decided at the root: cheap, but you lose rare errors) or *tail-based* (decided after the trace completes: keeps all errors and slow traces, but needs a collector tier).
- **Jaeger v2** is built on the OpenTelemetry Collector. Configuration is one YAML of receivers → processors → exporters plus Jaeger extensions (storage, query UI). **Jaeger v1 reached end-of-life on 31 Dec 2025**, so the `all-in-one:1.62.0` container you have running is unsupported.

**Grafana.** A visualisation/query layer, not a datastore. **Provisioning** means datasources, dashboard providers and alert rules load from files at startup ("dashboards as code"). Each datasource has a stable **UID**, and dashboards should reference it by UID, never by display name.

**Reliability vocabulary.**
- **SLI** (indicator): a measured ratio, *good events / valid events* (e.g. balance requests served in <100ms ÷ all non-4xx balance requests).
- **SLO** (objective): a target for an SLI over a window (99% over 28 days).
- **SLA** (agreement): a contractual promise with penalties. It's always looser than the SLO.
- **Error budget**: `1 − SLO`. At 99.99% over 30 days that's 4.32 minutes. When the budget is spent, you stop feature releases and fix reliability.
- **Burn rate**: how fast you're consuming the budget relative to the window (burn rate 14.4 for 1h ≈ 2% of a 30-day budget). This is Day 87 material.
- **Availability vs uptime**: *uptime* is time-based ("the process was running"). *Availability* is what users experienced, usually request-based ("99.99% of valid requests succeeded"). A service can be "up" and 100% failing. Banks increasingly measure availability **per important business service** (e.g. "make a payment"), not per server. That's the UK operational-resilience framing.
- **MTTD / MTTR**: mean time to detect / to restore. Observability mostly attacks MTTD.

**Monitoring frameworks you're expected to know.**
- **Four golden signals** (Google SRE): latency, traffic, errors, saturation.
- **RED** (per request-driven service): Rate, Errors, Duration.
- **USE** (per resource: CPU, disk, connection pool, Kafka partition): Utilization, Saturation, Errors.
- **Black-box vs white-box**: probing from outside (synthetic transactions) vs instrumenting the inside. A bank needs both, because black-box catches the DNS/TLS/gateway failures that white-box misses.

**Banking-specific signals** (preview of Day 86; you design the dashboard slots for them today):
- `ledger_imbalance_amount`: must be exactly 0.
- Reconciliation breaks (unmatched amount by rail).
- Saga stuck-in-state count. Payment rail acceptance/return rates (e.g. ACH R01 rate).
- Idempotency-replay count. Outbox lag (age of the oldest unpublished event).
- Kafka consumer lag on `banking.*` topics. Authorization-hold expiry backlog.

### 1.2 How real banks and fintechs do it

- **Open-source metrics at scale.** Uber built Jaeger and the M3 metrics store. Monzo has spoken publicly about running Prometheus heavily on Kubernetes. Large estates add a long-term, horizontally scalable layer on top of Prometheus: **Thanos**, **Grafana Mimir** or **Cortex** (object-storage backed, global query view, multi-year retention). Stripe open-sourced **Veneur** for metric aggregation. The common pattern: Prometheus-compatible scraping at the edge, a remote-write/sidecar to a central store, and Grafana in front.
- **Build vs buy.** Many banks buy observability (Datadog, Dynatrace, Splunk Observability, New Relic, Elastic) for APM and log search, then keep Prometheus for infrastructure and Kubernetes. Buying has a cost in regulated firms: **data residency** (telemetry may contain personal data, so a US SaaS endpoint for EU customer data is a GDPR transfer), **vendor concentration risk** (DORA third-party ICT risk register), and cost that scales with cardinality and log volume. OpenTelemetry is the hedge: instrument once with OTel/Micrometer, and the backend becomes swappable. That's why the project standardises on OTLP.
- **Tiered dashboards** (Day 88). *Executive/business*: payments volume, success rate, money-correctness. *Service*: RED per service. *Infrastructure*: USE per resource. Top-tier banks put money-correctness panels **first**. A latency blip is an incident. A ledger imbalance is a regulatory event.
- **Mainframe and legacy cores.** Card processors and incumbents (e.g. a JPMorgan-style platform) often run a COBOL/mainframe core with its own monitoring (SMF records, Omegamon). The modern edge stitches it together via correlation IDs propagated into the core's message headers. The lesson for you: propagate one trace/correlation ID across *every* hop, including Kafka and the Oracle ledger (Day 59).
- **What changes at scale.**
  - At 10k+ TPS you can't keep 100% of traces. Tail sampling via an OTel Collector tier keeps errors and slow traces and samples the rest.
  - Prometheus federation/sharding: one Prometheus per cluster/region, global view via Thanos/Mimir.
  - Strict cardinality budgets enforced in CI.
  - Multi-region: alert on the *regional* SLI and the *global* one. Clock sync (PTP/NTP) matters for cross-region trace ordering.
  - Monitoring runs on an **independent failure domain**. If the monitoring stack shares a cluster with production, a cluster outage blinds you exactly when you need it. Banks host meta-monitoring (a "dead man's switch" watchdog alert routed to an external pager) outside the main platform.

### 1.3 Regulation, compliance & audit

| Rule | What it forces you to do (in code/ops) |
|---|---|
| **DORA** — EU Reg. 2022/2554, applies from 17 Jan 2025 (Art. 10 detection; Arts. 17–19 ICT incident management, classification, reporting) | Have automated detection with documented thresholds. Be able to classify an incident (clients affected, duration, data loss, criticality of services) from your telemetry. Major-incident reports have tight deadlines (initial notification within hours, per the RTS/ITS; check the exact deadlines in the current text). So SLO/availability data must be queryable and retained, and alerts must be documented and tested. |
| **US Computer-Security Incident Notification Rule** (Fed/OCC/FDIC, 2021) | Notify your primary regulator **within 36 hours** of determining a "notification incident". Bank service providers notify customers when a disruption lasts ≥4h. You need MTTD in minutes, not hours, and a timeline reconstructable from metrics/traces. |
| **UK FCA PS21/3 / PRA SS1/21 — Operational resilience** (full compliance by 31 Mar 2025) | Define *important business services* and *impact tolerances* (maximum tolerable disruption). SLOs should map to those services (balance check, make a payment), not to containers. |
| **PCI DSS v4.0.1 — Req. 10** | 10.2: audit logs of security-relevant events. **10.4.1.1**: automated log review (mandatory since 31 Mar 2025). **10.5.1**: retain audit logs ≥12 months, last 3 months immediately available. **10.6**: synchronised time (NTP) on all systems. **10.7.2**: detect, alert and respond promptly to failures of critical security controls. *A dead exporter or a stopped log shipper is a control failure: alert on it.* Req. 3: **no PAN in metrics labels, span attributes, or logs.** |
| **SOX (ITGC)** | Change management over monitoring itself: alert rules and dashboards live in git, change by reviewed PR (maker-checker), and are deployed by provisioning, not hand-edited in the UI. `allowUiUpdates: false` enforces this. |
| **SOC 2 — CC7.2 / CC7.3** | "The entity monitors system components for anomalies." Evidence = alert rules, alert history, runbooks, proof alerts were tested (your `TargetDown` fire/resolve test *is* audit evidence; record it). |
| **GDPR** — Art. 5(1)(c) minimisation, 5(1)(e) storage limitation, Art. 32 security, Ch. V transfers | `user_id`, IP addresses and emails in logs/traces are personal data. Keep them out of metrics entirely (cardinality *and* privacy). Set finite retention on Prometheus and Jaeger. Don't ship telemetry to a third country without a transfer basis. |
| **NIST SP 800-53 AU/SI families; NIST SP 800-92** | Log management, time stamps, audit-failure alerting (AU-5), system monitoring (SI-4). Common as the control vocabulary in US bank audits. |
| **Record retention** | Telemetry ≠ books and records. Metrics: weeks–months (capacity history up to ~1–2y via downsampling). Traces: days. Audit/ledger data: 5–7+ years (BSA 5y, SOX 7y), handled by the Audit/Ledger services, **never** by Prometheus. Write this distinction into `slos.md`. |

### 1.4 Failure modes — what goes wrong in production

| # | Trigger | Impact | Prevention | Detection |
|---|---|---|---|---|
| 1 | **Exporter up, database down.** `postgres-exporter` keeps answering `/metrics` while Postgres is unreachable | `up{job="postgres"}==1`, dashboards look green, transfers fail | Alert on `pg_up == 0` / `redis_up == 0`, not just `up` | `PostgresDown` rule; T11 test |
| 2 | **Target silently disappears.** A relabel/file_sd edit drops a job, so `up` doesn't exist and `up == 0` never fires | Blind spot, no alert for days | `absent(up{job="postgres-exporter"})` rules for every critical job | Absent-rules + promtool tests |
| 3 | **Cardinality explosion.** Someone tags `account_id` or the raw URI (`/v1/accounts/8f3...`) on a metric | Prometheus OOMs and *all* monitoring is lost during the incident. Also PII exposure | Bounded labels only. Micrometer templated `uri`. `sample_limit` per scrape job | `prometheus_tsdb_head_series` growth alert; `topk(10, count by (__name__)({__name__=~".+"}))` |
| 4 | **Monitoring shares the failure domain.** Same Docker host/cluster/network as prod | Host dies, alerts die with it, nobody is paged | Watchdog (always-firing) alert to an external dead-man service (Day 87); separate host/cluster in prod | External heartbeat missing |
| 5 | **Planned targets alert forever.** The 8 service targets declared today are DOWN by design | Alert fatigue. Engineers learn to ignore `TargetDown`, so the real one is missed | `lifecycle="planned"` label excluded from `TargetDown`; flip to `active` when a service ships | Review firing alerts: anything firing >24h is a bug |
| 6 | **Config reload fails silently.** A bad edit to `prometheus.yml` keeps the *old* config running | Your fix "doesn't work", or new rules never load | `promtool check config` before reload; `PrometheusConfigReloadFailed` alert | `prometheus_config_last_reload_successful == 0` |
| 7 | **Averaging percentiles / summaries.** `avg(p99)` across instances, or Micrometer client-side `percentiles` | SLO reports look healthy while users see 2s tails, so you misreport to the regulator | Histograms + `histogram_quantile` over `sum by (le)`; SLO as bucket ratio | Compare bucket-ratio SLI against the quantile panel |
| 8 | **PII/PAN in traces.** JDBC instrumentation records full SQL with bound values; `http.url` includes query strings | PCI scope expands to Jaeger and its storage; GDPR breach | Disable/obfuscate statement capture; never put PAN/account numbers in query strings; attribute allow-list in the collector | Periodic scan of trace attributes for 13–19-digit numbers |
| 9 | **Clock skew** between hosts/containers | Spans appear out of order, child before parent. `for:` windows misbehave. PCI 10.6 finding | NTP/chrony on hosts, UTC everywhere | `node_timex_offset_seconds` (node-exporter, later) |
| 10 | **Unbounded storage.** No retention limit on Prometheus TSDB / Jaeger memory store | Disk full, Prometheus crash-loops; on shared disk it can take Postgres down too | `--storage.tsdb.retention.time` **and** `.size`; Jaeger `max_traces`; volume quotas | Disk-usage alert (Day 86) |
| 11 | **Unauthenticated, exposed dashboards.** Prometheus/Jaeger have no auth by default; Grafana default `admin/admin` | Attacker reads topology, volumes and possibly PII; Grafana has had serious CVEs | Bind to `127.0.0.1`; Grafana admin from secret; disable sign-up/anonymous; patch Grafana promptly | Port scan in CI (Day 72); version pin review |
| 12 | **Image drift via floating tags.** `latest` or a moving minor tag pulls a new major version (e.g. Prometheus 2→3 changed UTF-8 names, flags and histogram scrape defaults) | Dashboards and rules break overnight | Pin exact versions now, by digest in prod (HARDENING §Medium 4) | Renovate/Dependabot PRs (Day 98) |
| 13 | **Grafana state lost.** Dashboards hand-built in the UI live only in Grafana's SQLite volume | `down -v` or a migration wipes them; no audit trail of who changed an alert threshold (SOX) | Provision from git, `allowUiUpdates: false` | Diff provisioned JSON in PR review |

### 1.5 Best practices & anti-patterns

**Best practices**
- Everything is provisioned from git (datasources, dashboards, rules, Jaeger config). That makes it reproducible and reviewable: SOX change control.
- Pin every image to an exact version (digest in prod). Upgrades become deliberate, tested events.
- Bind all UIs and exporters to `127.0.0.1` in dev and use internal networks in prod. Observability endpoints leak topology.
- Alert on symptoms (SLO/user-facing) for paging, causes for tickets. Paging on CPU wakes people for nothing.
- Every alert has `severity`, `team`, `runbook_url` and a `summary` that names the impact. Actionable at 3 a.m.
- Add an `absent()` companion to every critical `up` rule. A missing series never equals 0.
- Use histograms with SLO-aligned bucket boundaries (0.1s, 0.5s). The SLI becomes an exact bucket ratio, not an interpolated estimate.
- Keep labels low-cardinality and known in advance (`application`, `uri` template, `status`, `outcome`, `currency`, `rail`). This protects cost, performance and privacy.
- Use separate management ports for Actuator (planned per service). `/actuator/*` is never routed through the public gateway.
- Run `promtool check config` / `check rules` / `test rules` before every reload, and in CI. A broken rule file is a silent monitoring outage.
- Set retention by both time and size. Disk is the failure mode, not time.
- Document what's deliberately deferred (`observability-deferred.md`). Auditors accept known gaps with owners. They don't accept unknown ones.

**Anti-patterns**
- `ddl`-style "click it in the UI, export later". It never gets exported.
- Alerting on `up == 0` alone. Misses absent targets and exporter-up/db-down.
- `rate()` over a window shorter than 4× the scrape interval. That gives gaps and false zeros.
- `irate()` in alert rules. Too spiky. Use `rate()`.
- Metrics labelled with `user_id`, `account_id`, `transaction_id`, raw URLs or email. Cardinality bomb and PII leak. (`docs/infrastructure/monitoring/monitoring-setup.md` has an "Active Users" panel doing exactly this. Don't copy it.)
- Using Prometheus (or Jaeger) as an audit log. It's lossy by design, has no immutability and short retention.
- One giant "everything" dashboard. Nobody can find the signal during an incident.
- `GF_SECURITY_ADMIN_PASSWORD=admin` in compose. Hardcoded credential; PCI 2.2.2 / 8.3 finding.
- Running cAdvisor/exporters privileged without noting why. Unreviewed privilege is a container-escape path.
- 100% trace sampling in prod "because it's useful". Storage cost and latency overhead at volume. Sample, but keep errors (tail sampling).

### 1.6 Trade-offs & alternatives

| Decision | Options | When each wins | Recommendation here |
|---|---|---|---|
| Metrics collection | **Pull (Prometheus scrape)** vs **push (OTLP metrics / remote-write / StatsD)** | Pull: you know when a target is dead (`up`), simple service discovery. Push: short-lived jobs, firewalled networks, serverless | Pull for services and infra; Pushgateway or OTLP only for batch jobs (EOD reconciliation, later) |
| Trace backend | **Jaeger v2** vs Grafana Tempo vs vendor APM | Jaeger: CLAUDE.md choice, standalone UI, CNCF graduated. Tempo: cheap object-storage traces, deep Grafana integration. Vendor: APM features, cost | Jaeger v2, receiving **OTLP only**, so switching backend is a config change |
| Jaeger version | v1 all-in-one (what's running) vs v2 | v1 is EOL since 31 Dec 2025, so there's no reason to start on it | **v2**. Note the roadmap's `:14269` is the v1 admin port; v2's internal metrics use the OTel Collector telemetry port (8888 by default; verify against the Jaeger docs for your version) |
| Trace storage | memory vs Badger (single node) vs Elasticsearch/OpenSearch/Cassandra | memory: dev only, lost on restart. Badger: single-node persistence. ES/OpenSearch: prod, also searchable | memory with `max_traces` today, flagged dev-only; ES/OpenSearch when ELK arrives (Day 89) |
| Service discovery | static vs `file_sd` vs `docker_sd` vs k8s SD | `file_sd`: no restart, works for host-run and containerised services, mirrors how k8s SD feeds targets. `docker_sd`: needs the Docker socket mounted = root-equivalent | `file_sd` (roadmap). Avoid mounting `docker.sock` into Prometheus |
| Container metrics | cAdvisor vs none vs `docker stats` | cAdvisor gives per-container CPU/memory/throttling but needs broad host mounts | Optional. If added, keep it localhost-only and document the privilege in the threat model |
| Latency SLI | `histogram_quantile(0.99, …) < 0.1` vs **bucket ratio** `rate(bucket{le="0.1"})/rate(count) ≥ 0.99` | Quantile: good for dashboards, interpolated (inexact). Bucket ratio: exact if the bucket boundary equals the threshold, and composes into error budgets | Dashboards: quantile. SLO: bucket ratio. Configure `management.metrics.distribution.slo` buckets at 100ms and 500ms per service |
| Where to measure the SLI | Gateway vs each service vs synthetic probe | Gateway ≈ user experience (includes auth, rate limiting). Service = ownership/debugging. Synthetic = catches total outages with zero traffic | SLO measured at the **gateway** per route; service-level SLIs for diagnosis; synthetic probe later |
| One compose project vs several | Merge `compose.yml` + `kafka-compose.yml` (`-f`/`COMPOSE_FILE`) vs external shared network | Merge: one network, one `down`, consistent naming. External network: independent lifecycles | Your call. Either way document the start command. A one-project merge is simpler for a single developer |

**New ADR warranted: ADR-011 "Observability platform"**: OTLP as the only trace protocol, Jaeger v2, Prometheus pull + `file_sd`, provisioning-as-code with UI edits disabled, telemetry is not audit. It links to ADR-008 (secrets) for Grafana credentials and to ADR-010 because the Ledger (Oracle, JDBC) and Account (native Hibernate) services will need datasource/JDBC instrumentation that differs from Spring Data JPA services. Note this for Day 86.

### 1.7 Research questions

**Fundamentals**
1. What are the four golden signals, and how do RED and USE map onto them? *(Google SRE book ch. 6; Tom Wilkie's RED talk; Brendan Gregg's USE page)*
2. SLA vs SLO vs SLI: why must the SLO be stricter than the SLA, and who owns each? *(SRE book ch. 4)*
3. How do banks measure availability vs uptime? Why is request-based availability per *business service* the regulator-friendly definition? *(FCA PS21/3 "impact tolerance"; SRE workbook "Implementing SLOs")*
4. Why can you aggregate histograms across instances but not summaries? Work through the maths. *(Prometheus docs "Histograms and summaries")*

**Production**
5. If five services each have 99.99% availability and a transfer calls all five serially, what's the transfer's availability? What does that imply for the 99.99% target? *(multiply them; SRE book "Availability table")*
6. With a 15s scrape interval and `for: 1m`, what's your worst-case detection time? Is that compatible with a 4.32-minute monthly error budget? *(Prometheus alerting docs; reason it out)*
7. How do you monitor the monitoring system? What's a dead man's switch? *(Alertmanager Watchdog in kube-prometheus; Day 87)*
8. What did Prometheus 3.0 change from 2.x that would break a 2.x config or dashboards? *(Prometheus 3.0 migration guide)*

**Security / compliance**
9. Which PCI DSS v4.0.1 requirements apply to a Grafana/Prometheus/Jaeger stack, and does putting a PAN in a span attribute pull Jaeger into the cardholder-data environment? *(PCI DSS v4.0.1 Req. 3, 10; scoping guidance)*
10. Under DORA, which telemetry do you need to classify an incident as "major"? *(DORA Arts. 18–19 and the RTS on classification criteria)*
11. Which Postgres role gives an exporter what it needs without superuser? *(PostgreSQL docs "Predefined Roles": `pg_monitor`)*

**Scale**
12. When does a single Prometheus stop being enough, and how do Thanos and Mimir differ? *(Thanos and Mimir architecture docs)*
13. Head vs tail sampling: what does tail sampling need architecturally and what does it cost? *(OTel Collector `tailsamplingprocessor` docs)*
14. Native histograms: what problem do they solve, and what's their status in your Prometheus version? *(Prometheus docs "Native histograms")*

### 1.8 Resources

Primary sources first.
- Prometheus docs: configuration, `file_sd_configs`, alerting rules, `promtool` unit testing — <https://prometheus.io/docs/prometheus/latest/configuration/configuration/> · <https://prometheus.io/docs/prometheus/latest/configuration/unit_testing_rules/> · histograms vs summaries <https://prometheus.io/docs/practices/histograms/> · naming <https://prometheus.io/docs/practices/naming/>
- Prometheus 3.0 migration guide — <https://prometheus.io/docs/prometheus/latest/migration/>
- Prometheus release/LTS status — <https://endoflife.date/prometheus> · security release example: [Prometheus 3.5.2 LTS / 3.11.2 (CVE-2026-40179)](https://groups.google.com/g/prometheus-announce/c/Qr9Ke1U0xkI) · [3.5.3 LTS / 3.11.3](https://groups.google.com/g/prometheus-announce/c/-hQniqlpsfg)
- Grafana provisioning — <https://grafana.com/docs/grafana/latest/administration/provisioning/> · Grafana versions: <https://endoflife.date/grafana>
- Jaeger v2 docs and the v1→v2 migration guide — <https://www.jaegertracing.io/docs/latest/> · <https://www.jaegertracing.io/docs/latest/migration/> · v1 EOL tracking: <https://github.com/jaegertracing/jaeger/issues/6321> · <https://endoflife.date/jaeger>
- OTLP specification — <https://opentelemetry.io/docs/specs/otlp/> · OTel HTTP semantic conventions — <https://opentelemetry.io/docs/specs/semconv/http/>
- W3C Trace Context — <https://www.w3.org/TR/trace-context/>
- Spring Boot Actuator metrics and tracing — <https://docs.spring.io/spring-boot/reference/actuator/metrics.html> · <https://docs.spring.io/spring-boot/reference/actuator/tracing.html>
- Exporters: postgres_exporter <https://github.com/prometheus-community/postgres_exporter/releases> · redis_exporter <https://github.com/oliver006/redis_exporter> · kafka_exporter <https://github.com/danielqsj/kafka_exporter/releases> · Oracle's official exporter <https://github.com/oracle/oracle-db-appdev-monitoring>
- PostgreSQL predefined roles (`pg_monitor`) — <https://www.postgresql.org/docs/15/predefined-roles.html>
- Google SRE book — "Monitoring Distributed Systems" <https://sre.google/sre-book/monitoring-distributed-systems/>, "Service Level Objectives" <https://sre.google/sre-book/service-level-objectives/>; SRE Workbook "Alerting on SLOs" <https://sre.google/workbook/alerting-on-slos/>
- DORA, Regulation (EU) 2022/2554 — <https://eur-lex.europa.eu/eli/reg/2022/2554/oj>
- US Computer-Security Incident Notification Rule — <https://www.federalregister.gov/documents/2021/11/23/2021-25510/computer-security-incident-notification-requirements-for-banking-organizations-and-their-bank>
- FCA PS21/3 Building operational resilience — <https://www.fca.org.uk/publications/policy-statements/ps21-3-building-operational-resilience>
- PCI DSS v4.0.1 (document library) — <https://www.pcisecuritystandards.org/document_library/>
- NIST SP 800-92 Guide to Computer Security Log Management — <https://csrc.nist.gov/pubs/sp/800/92/final>
- Book: *Observability Engineering* (Majors, Fong-Jones, Miranda, O'Reilly 2022), chapters on SLOs and sampling. Book: *Prometheus: Up & Running*, 2nd ed. (Pivotto & Brazil).

> Version facts (Prometheus 3.13 LTS, Grafana 13.x, Jaeger v2.x, postgres_exporter 0.19.x) come from third-party trackers and need confirming on the official GitHub release pages before you pin. See T1.

### 1.9 Check your understanding

Answer these without notes before coding:
1. Your `postgres-exporter` target shows UP, but transfers fail with connection errors. How is that possible, and which metric and alert would have caught it?
2. Why is `avg by (service) (p99_latency)` wrong, and what's the correct PromQL for a fleet-wide P99 from Micrometer histograms?
3. You have a 99.99% 30-day availability SLO on transfers. How many minutes of budget do you have? With a 15s scrape and `for: 2m`, how much budget can an outage burn before anyone is paged?
4. Why should you never label a metric with `account_id`? Give the operational reason *and* the compliance reason.
5. An auditor asks: "How do you know your monitoring would have detected the outage?" What evidence do you show them?
6. Explain head vs tail sampling. Which one guarantees you keep the trace of a failed €1M payment?
7. Why are metrics and traces not acceptable as the audit trail for a transfer, even if they contain all the data?
8. Prometheus reloads a broken config. What does it run with afterwards, and how do you find out?

---

## Part 2 — Design (before coding)

### 2.1 Component diagram

```mermaid
flowchart LR
  subgraph bank-network
    PG[(pg_db_primary :5432)] --- PGX[postgres-exporter :9187]
    RD[(redis :6379)] --- RDX[redis-exporter :9121]
    BK[broker-1 :19092] --- KX[kafka-exporter :9308]
    OR[(oracle-ledger :1521)] -.T13.- ORX[oracle exporter :9161]
    PROM[Prometheus :9090] -->|scrape| PGX & RDX & KX & JG
    PROM -->|scrape file_sd, DOWN until built| SVC[8 services /actuator/prometheus]
    PROM -->|self| PROM
    GRAF[Grafana :3000] -->|PromQL| PROM
    GRAF -->|trace queries| JG[Jaeger v2 :16686 UI, 4317/4318 OTLP]
  end
  DEV[curl synthetic OTLP span] -->|POST /v1/traces| JG
  SVC -.Day 16+ OTLP.-> JG
```

Draw the sequence too: *alert lifecycle*. Exporter stops → `up=0` → rule *pending* → after `for` *firing* (visible at `/alerts` and as the `ALERTS` series) → exporter restarts → *resolved*. Alertmanager routing is Day 87.

### 2.2 Data model (telemetry schema)

No relational tables today. The "schema" is labels and retention. Define it explicitly:

| Element | Decision |
|---|---|
| Target labels (file_sd) | `service` (e.g. `ledger-service`), `team`, `tier` (`edge`/`core`/`support`), `criticality` (`tier0` = money-moving: ledger, transaction, payment, account; `tier1` = iam, gateway; `tier2` = notification, audit*), `lifecycle` (`planned`/`active`), `data_store` |
| External labels | `environment="local"`, `cluster="docker-dev"`, `region` (placeholder). Never `production` in a dev config (the existing doc example says `banking-prod`; don't copy it) |
| Allowed metric label values | bounded enums only: `application`, `uri` (template), `method`, `status`, `outcome`, `exception` (class name), `currency` (ISO 4217), `rail`. **Forbidden**: user/account/transaction ids, emails, IPs, PAN, raw URLs |
| Money in metrics | Counts and latencies are fine. *Amounts* exported as metrics are floats (lossy). Use them only for trend panels, never for reconciliation. `ledger_imbalance_amount` is a **detector**; the authoritative check is a SQL `SUM` in `NUMBER(19,4)` (Day 8) |
| Retention | Prometheus local: `15d` **and** `5GB` (dev). Jaeger memory: `max_traces` ~100k (dev). Prod targets go in `slos.md`: metrics 13 months via downsampling (year-on-year capacity), traces 7–14 days, logs per PCI 10.5.1 |
| Recording-rule naming | `level:metric:operations`, e.g. `job:up:ratio`, `application_uri:http_server_requests:rate5m` |

\* Audit is tier-2 for *latency* but tier-0 for *durability*. Write that nuance into `slos.md`.

### 2.3 Contracts

- **Service metrics endpoint contract** (applies from Day 16): `GET /actuator/prometheus` on a **dedicated management port**, never routed by the gateway. Required common tags: `application`, `environment`. Required histograms: `http.server.requests` with SLO buckets `100ms, 500ms`. The Gateway is WebFlux. Actuator + Micrometer work the same way there, but its HTTP metrics come from the reactive server instrumentation, so check the metric name when you build it.
- **Proposed management ports**: pick a scheme now and record it in `targets/banking-services.yml` comments. Example: main port + 1000 (`9000`–`9007`). Check it doesn't collide with Prometheus `9090` and existing host bindings. This is an ADR-011 decision.
- **Trace ingest contract**: OTLP only. HTTP `:4318/v1/traces`, gRPC `:4317`. Required resource attributes: `service.name`, `service.version`, `deployment.environment`. Propagation: W3C `traceparent`. Kafka header propagation is Day 59.
- **Alert contract** (every rule): labels `severity ∈ {page, ticket, info}`, `team`, `service`; annotations `summary`, `description`, `runbook_url`. `page` is reserved for user-impacting symptoms.
- **REST/RFC 7807/`X-Idempotency-Key`/Kafka events**: N/A today. No business endpoints or events are created. The dashboards *reserve panels* for idempotency replays and Kafka lag on `banking.*` topics.

### 2.4 Non-functional requirements

| NFR | Target (local) | Target (prod, documented) |
|---|---|---|
| Scrape interval | 15s | 15s (30s for low-value jobs) |
| Detection time for a dead target | ≤ 2 min | ≤ 2 min for tier-0 |
| Prometheus availability | best effort | HA pair + external watchdog |
| Telemetry RPO | none (dev) | metrics: loss of minutes acceptable; **traces/metrics are not records** |
| Monitoring stack RTO | `docker compose up` | ≤ 15 min, fully reprovisioned from git |
| Retention | 15d / 5GB | see 2.2 |
| Overhead on services | n/a | instrumentation < 5% CPU, < 1ms p99 added |

### 2.5 Threat model (STRIDE-lite)

| Asset | Entry point | Threat | Mitigation (today) |
|---|---|---|---|
| Grafana (dashboards, datasource creds) | `:3000` | **S**poofing via default creds; **E**levation via known CVEs | Admin creds from `.env` via `${VAR:?}`; `GF_USERS_ALLOW_SIGN_UP=false`; anonymous off; pinned patched version; `127.0.0.1` bind |
| Prometheus API | `:9090` | **I**nformation disclosure (topology, volumes); **T**ampering via `/-/reload` and admin APIs | `127.0.0.1` bind; don't enable `--web.enable-admin-api`; `--web.enable-lifecycle` is dev-only (flag it); prod uses `--web.config.file` with TLS + basic auth |
| Jaeger UI/OTLP | `:16686`, `:4317/4318` | **I** (PII in spans); **D**oS (span flood fills memory) | Localhost bind; `max_traces`; attribute policy (no PII); prod: auth proxy in front of the UI, OTLP over TLS |
| Exporter DB credentials | env / files | **I** credential leak; **E** exporter with superuser | Dedicated `pg_monitor`-only user; password from env/file, never in git |
| Docker socket / host mounts | cAdvisor | **E** container escape | Don't mount `docker.sock` in Prometheus; cAdvisor optional and documented |
| Alert rules | git | **T** someone weakens a threshold to hide an incident; **R**epudiation | PR review (maker-checker), provisioning only, git history = audit trail |

---

## Part 3 — Build (production-grade tasks)

### Core path (≈2.5h, meets DONE WHEN)

### T0. Fix the prerequisite gaps and clean the orphans  (~25 min) [Core]
- **Create/modify**: `infrastructure/docker/compose.yml` (add `redis`), `infrastructure/docker/.env.example`, `infrastructure/docker/kafka-compose.yml`
- **Requirements**:
  1. Inspect the orphans (`bank_grafana`, `bank_jaeger`, `bank_prometheus`) and their volumes. Decide deliberately whether any volume holds something you want, then remove them. Don't `down -v` the Postgres/Oracle volumes by accident.
  2. Add Redis 7.x pinned to an exact patch tag. Require a password (`--requirepass` from `${REDIS_PASSWORD:?}`), enable AOF persistence, set a memory limit and an eviction policy, add a healthcheck that authenticates, bind to `127.0.0.1`, join `bank-network`.
  3. Attach Kafka to `bank-network`. Either run both files as one project (`-f compose.yml -f kafka-compose.yml`, or `COMPOSE_FILE`) or declare the network as external in `kafka-compose.yml`. Bind `29092` to `127.0.0.1` (right now it's on all interfaces). Add `restart: unless-stopped` to controller/broker for consistency.
  4. Create `.env.example` with every variable name and obviously-fake values. Add the new ones: `REDIS_PASSWORD`, `PG_MONITOR_PASSWORD`, `GRAFANA_ADMIN_USER`, `GRAFANA_ADMIN_PASSWORD`.
- **Production bar**: no service starts with an empty secret (`${VAR:?msg}`); every port is localhost-only; one documented start command.
- **Hints**:
  - Redis's eviction policy matters for the Gateway. `allkeys-lru` (used in `docker-setup.md`) can evict **rate-limit and idempotency keys** under memory pressure, which silently disables double-charge protection. Consider `noeviction` for the idempotency store or a separate DB/instance. Note the decision.
  - Redis licensing changed from 7.4 (RSAL/SSPL; Redis 8 added AGPLv3). Valkey is the BSD fork. Banks care about this in build-vs-buy. Mention it in ADR-011's alternatives.
  - The current Compose project name is `docker` (from the directory). If you add a top-level `name:`, the volume names change and your existing `pgData` looks empty. Don't rename casually.
- **Verify**:
  ```bash
  docker compose -f infrastructure/docker/compose.yml -f infrastructure/docker/kafka-compose.yml config --quiet && echo OK
  ```
  ```bash
  docker network inspect docker_bank-network --format '{{range .Containers}}{{.Name}} {{end}}'
  ```
  (expect `bank_db_pg oracle-ledger broker-1 controller-1 kafka-ui <redis>`)

### T1. Pick and pin the observability images  (~15 min) [Core]
- **Create/modify**: notes in `infrastructure/monitoring/README.md` (versions table + upgrade policy)
- **Requirements**: choose exact versions from the **official release pages**. Prometheus (an **LTS** line; trackers show 3.13 LTS supported to mid-2027), Grafana (current 13.x patch), Jaeger **v2** (`jaegertracing/jaeger:2.x.y`, not `all-in-one`), postgres_exporter, redis_exporter, kafka_exporter. Record each version, why you picked it, and its support end date.
- **Production bar**: LTS where one exists; no `latest`; an upgrade policy (patch monthly, minor after a staging soak, read the CVE advisories).
- **Hints**: `danielqsj/kafka_exporter`'s latest release found is v1.9.0 (Feb 2025). Judge its maintenance activity before trusting it, and note the risk. Kafka JMX metrics via the JMX exporter are the complement (T14).
- **Verify**:
  ```bash
  grep -E "image:" infrastructure/docker/*.yml | grep -v -E ":[0-9]+\.[0-9]+(\.[0-9]+)?" || echo "all images pinned"
  ```

### T2. Prometheus core config  (~25 min) [Core]
- **Create/modify**: `infrastructure/monitoring/prometheus/prometheus.yml`, compose service `prometheus`
- **Requirements**:
  - `global`: `scrape_interval: 15s`, `evaluation_interval: 15s`, `scrape_timeout` below the interval, `external_labels` (`environment: local`, `cluster: docker-dev`).
  - `rule_files: [/etc/prometheus/rules/*.yml]`.
  - Jobs: `prometheus` (self), `jaeger`, `postgres-exporter`, `redis-exporter`, `kafka-exporter`, and `banking-services` via `file_sd_configs` (`/etc/prometheus/targets/*.yml`, `refresh_interval`). Set `metrics_path: /actuator/prometheus` for the services job.
  - Compose: config dir mounted **read-only**, named volume for `/prometheus`, retention flags (time **and** size), `127.0.0.1:9090`, healthcheck on `/-/ready`, resource limits, `bank-network`.
- **Production bar**: `sample_limit` and `label_limit` on the services job (a guard against a cardinality bomb from a buggy service). `honor_labels: false`. No admin API. `--web.enable-lifecycle` commented as dev-only.
- **Hints**:
  - Today the services will run on your **host** (IDE), not in Docker. From inside a container on Linux, use `host.docker.internal` plus `extra_hosts: ["host.docker.internal:host-gateway"]` on the Prometheus service.
  - A no-shell (distroless/busybox) image affects how you write the healthcheck. Check the image.
- **Verify**:
  ```bash
  docker run --rm -v "$PWD/infrastructure/monitoring/prometheus:/etc/prometheus:ro" --entrypoint promtool prom/prometheus:<pinned> check config /etc/prometheus/prometheus.yml
  ```

### T3. Declare the 8 service targets with file_sd  (~15 min) [Core]
- **Create/modify**: `infrastructure/monitoring/prometheus/targets/banking-services.yml`
- **Requirements**: one entry per service (Gateway 8000 … Audit 8007, or the management ports you chose in 2.3) with labels `service`, `team`, `tier`, `criticality`, `lifecycle: planned`, `data_store` (`redis`, `iam_db`, `accounts_db`, `oracle:LEDGER`, …). A header comment documents the metrics path, the host-vs-container address rule, and that the Gateway is WebFlux but still exposes `/actuator/prometheus`.
- **Production bar**: label values exactly match `spring.application.name` conventions you'll use from Day 16, so dashboards don't need rewriting.
- **Hints**: Prometheus reloads `file_sd` files on change without a config reload. Prove that by editing a label and watching `/targets`.
- **Verify**:
  ```bash
  curl -s localhost:9090/api/v1/targets | jq -r '.data.activeTargets[] | "\(.labels.job) \(.labels.service // "-") \(.health)"' | sort
  ```

### T4. Infra exporters with least privilege  (~25 min) [Core]
- **Create/modify**: compose services `postgres-exporter`, `redis-exporter`, `kafka-exporter`; `infrastructure/monitoring/postgres/monitoring-user.sql`
- **Requirements**:
  - **Postgres**: a dedicated login role granted **`pg_monitor`** only, never `POSTGRES_USER` (superuser). Password from `${PG_MONITOR_PASSWORD:?}`. Pass the DSN via the exporter's `DATA_SOURCE_URI`/`DATA_SOURCE_USER`/`DATA_SOURCE_PASS` (or the `_FILE` variants), not one connection string containing the password.
  - **Redis**: `REDIS_ADDR` + `REDIS_PASSWORD` from env.
  - **Kafka**: point at `broker-1:19092` (internal listener).
  - All exporters: `depends_on: condition: service_healthy`, ports not published to the host (Prometheus reaches them on the network), resource limits.
- **Production bar**: the monitoring role can't read application tables. Prove it with a failing `SELECT`.
- **Hints**:
  - **Init scripts only run on an empty data volume.** Your `pgData` volume already exists, so adding `02-monitoring-user.sql` to `init-scripts/` won't run. Apply it once with `psql` (idempotently: `DO $$ ... IF NOT EXISTS ...`), *and* keep it in init-scripts for fresh environments.
  - Don't copy the Day 2 pattern of literal passwords in SQL. Pass the password with `psql -v` from the environment.
  - Lag metric for later dashboards: `kafka_consumergroup_lag`. Postgres connections: `pg_stat_activity_count` vs `pg_settings_max_connections`.
- **Verify**:
  ```bash
  docker exec bank_db_pg psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "select rolname from pg_roles r join pg_auth_members m on m.member=r.oid join pg_roles g on g.oid=m.roleid where g.rolname='pg_monitor';"
  ```
  ```bash
  curl -s 'localhost:9090/api/v1/query?query=pg_up' | jq '.data.result[].value[1]'
  ```
  (expect `"1"`; same for `redis_up`; check `kafka_brokers` = 1)

### T5. Jaeger v2 with OTLP  (~20 min) [Core]
- **Create/modify**: `infrastructure/monitoring/jaeger/config.yaml`, compose service `jaeger`
- **Requirements**:
  - OTLP receivers on 4317 (gRPC) and 4318 (HTTP), UI on 16686, memory storage with a `max_traces` cap (marked **dev-only**), and internal telemetry exposed for Prometheus to scrape (find the port in the v2 docs; the roadmap's `14269` is v1).
  - Bind all ports to `127.0.0.1`.
  - Add a `jaeger` scrape job.
- **Production bar**: config mounted read-only; a comment naming the prod storage (OpenSearch/Elasticsearch) and the sampling strategy; no PII attribute capture.
- **Hints**: Start from the Jaeger repo's documented v2 all-in-one config and trim it. Don't hand-invent the extension names. Collector-based v2 binds receivers to `localhost` inside the container unless you set `0.0.0.0` endpoints. That's the classic "port published but connection refused" trap.
- **Verify**:
  ```bash
  curl -s -o /dev/null -w "%{http_code}\n" localhost:16686/
  ```
  (expect 200; `up{job="jaeger"}` = 1 in Prometheus)

### T6. Send a synthetic OTLP span and find it  (~15 min) [Core]
- **Create/modify**: `infrastructure/monitoring/scripts/send-test-span.sh`
- **Requirements**: POST an OTLP/JSON `ExportTraceServiceRequest` to `localhost:4318/v1/traces`. Use resource `service.name=synthetic-probe`, a random 32-hex `traceId` and 16-hex `spanId`, `kind` SERVER, start/end times in **nanoseconds** as strings, plus one bounded attribute (`probe.kind=smoke`). Print the trace ID. Then query the Jaeger API for it.
- **Production bar**: the script exits non-zero if the POST fails or the trace isn't found within N seconds, so it can become a CI smoke test and later a synthetic monitor.
- **Hints**: generate IDs with `openssl rand -hex 16` / `-hex 8`. Get timestamps from `date +%s%N`. The read-back path is `/api/traces/<traceId>` on the query port. A 200 from the POST with no trace in the UI usually means wrong timestamp units (seconds vs nanos).
- **Verify**:
  ```bash
  ./infrastructure/monitoring/scripts/send-test-span.sh && echo "span searchable"
  ```

### T7. Baseline alert rules  (~20 min) [Core]
- **Create/modify**: `infrastructure/monitoring/prometheus/rules/platform-alerts.yml`
- **Requirements**:
  - `TargetDown`: `up == 0` **excluding `lifecycle="planned"`**, `for: 1m` in dev (state the prod value).
  - `PrometheusConfigReloadFailed`: `prometheus_config_last_reload_successful == 0`.
  - Plus the two that close the failure modes in §1.4: `PostgresDown` (`pg_up == 0`), `RedisDown` (`redis_up == 0`), and an `absent(up{job="…"})` rule per critical job.
  - Every rule has `severity`, `team`, `summary`, `description`, `runbook_url`.
- **Production bar**: no rule fires in a healthy steady state. Check `/alerts` after startup: zero firing.
- **Hints**:
  - Prometheus shows alert state at `/alerts` and as the `ALERTS{alertstate="firing"}` series, even without Alertmanager (deferred to Day 87). Leave the `alerting:` block out or commented, so Prometheus doesn't log errors trying to reach a non-existent Alertmanager.
  - For the planned/active split, think about which label selector stays correct once a service flips to `active`.
- **Verify**:
  ```bash
  docker compose -f infrastructure/docker/compose.yml stop redis-exporter
  ```
  Wait ~75s, then:
  ```bash
  curl -s localhost:9090/api/v1/alerts | jq '.data.alerts[] | {name:.labels.alertname, job:.labels.job, state}'
  ```
  ```bash
  docker compose -f infrastructure/docker/compose.yml start redis-exporter
  ```
  Re-run the query: the alert is gone. Record timestamps for `slos.md` (detection time).

### T8. Grafana provisioned as code  (~30 min) [Core]
- **Create/modify**: `grafana/provisioning/datasources/datasources.yml`, `grafana/provisioning/dashboards/providers.yml`, `grafana/dashboards/platform/banking-overview.json`, compose service `grafana`
- **Requirements**:
  - **Datasources**: Prometheus (default, fixed `uid: prometheus`) and Jaeger (fixed `uid: jaeger`), both with `editable: false`.
  - **Provider**: folder "Banking Platform", `allowUiUpdates: false`, `disableDeletion: true`.
  - **Dashboard rows** (panels may show "No data" today):
    1. *Scrape health*: `up` by job/service, planned vs active.
    2. *Money correctness* (placeholders): ledger imbalance, recon breaks, stuck sagas. Placed **first** on purpose.
    3. *SLOs*: P99 balance and transfer latency, availability ratio, from the SLI queries in T9.
    4. *Infra*: Postgres connections vs max, Redis memory/evictions, Kafka consumer lag by group/topic.
    5. *Platform*: Prometheus head series, rule evaluation failures.
  - Grafana creds from `${GRAFANA_ADMIN_USER:?}` / `${GRAFANA_ADMIN_PASSWORD:?}`; sign-up and anonymous access disabled; analytics/reporting off; data volume; `127.0.0.1:3000`; healthcheck on `/api/health`.
- **Production bar**: a fresh `down -v && up` of Grafana only reproduces an identical dashboard with zero clicks. Dashboard JSON references datasources by UID.
- **Hints**:
  - Build the dashboard once in the UI to get the JSON, then export it (strip `id`, keep `uid`), commit it, and switch to provisioning.
  - Use `$__rate_interval` in rate queries.
  - Grafana caches the admin password in its DB on first start. Changing the env var later doesn't change it, which matters for the old `bank_grafana` volume.
- **Verify**:
  ```bash
  curl -s -u "$GRAFANA_ADMIN_USER:$GRAFANA_ADMIN_PASSWORD" localhost:3000/api/datasources | jq -r '.[].uid'
  ```
  ```bash
  curl -s -u "$GRAFANA_ADMIN_USER:$GRAFANA_ADMIN_PASSWORD" "localhost:3000/api/search?query=Banking" | jq -r '.[].title'
  ```

### T9. Write the SLOs  (~25 min) [Core]
- **Create/modify**: `docs/operations/slos.md`
- **Requirements**: one table row per SLO with: business service, SLI definition (good/valid events, what's *excluded*, e.g. 4xx client errors and 429), **PromQL**, target, window (rolling 28 or 30 days), error budget in minutes/requests, owner, measurement point (gateway route).
  - Balance check: P99 < 100ms.
  - Transfer: P99 < 500ms.
  - Availability 99.99% (state the math: 52.6 min/year, 4.32 min/30d, and that dependency multiplication makes this a *very* ambitious per-service target).
  - "Zero data loss": state it as **RPO = 0 for ledger postings**. That's a durability/correctness objective measured by reconciliation and `ledger_imbalance_amount == 0`, not by a latency SLI.
- **Production bar**: resolve the contradiction with `docs/FINTECH_ARCHITECT_REVIEW.md` §5.5 (p99 < 2s for transfers) explicitly, and pick one with a reason. Separate *SLO* (internal) from *SLA* (looser, contractual). Include the telemetry retention vs records retention table.
- **Hints**: Use Micrometer metric names (`http_server_requests_seconds_bucket{application=…, uri="/v1/accounts/{accountId}/balance", le="0.1"}`), not the `http_requests_total` names from `monitoring-setup.md`, which no Spring Boot service will emit. The `le="0.1"` bucket only exists if each service configures `management.metrics.distribution.slo.http.server.requests=100ms,500ms`. Write that requirement into the doc for Day 16.
- **Verify**: every SLI query parses:
  ```bash
  curl -s --data-urlencode 'query=<your SLI query>' localhost:9090/api/v1/query | jq .status
  ```
  (`"success"` with an empty result is fine today)

### T10. Record what's deferred  (~10 min) [Core]
- **Create/modify**: `docs/operations/observability-deferred.md`
- **Requirements**: one row per deferred item with owner day: service instrumentation (Micrometer/OTel, Day 16+, 86), Kafka trace propagation (Day 59), ELK/Loki logging (Day 89), Alertmanager + paging + watchdog (Day 87), burn-rate alerts (Day 87), tiered dashboards (Day 88), Oracle exporter (T13 or later), synthetic transfers. For each: risk while deferred and compensating control.
- **Production bar**: this is the "known gaps" register an auditor expects.
- **Verify**:
  ```bash
  grep -c "Day" docs/operations/observability-deferred.md
  ```

### Production hardening

### T11. One-shot verification script  (~20 min) [Hardening — Testing]
- **Create/modify**: `infrastructure/monitoring/scripts/verify-observability.sh`
- **Requirements**: assert, with `jq`:
  - every non-planned target is `up`;
  - exactly 8 `planned` targets exist;
  - `pg_up`/`redis_up` = 1 and `kafka_brokers` ≥ 1;
  - zero firing alerts;
  - the Grafana datasource UIDs exist;
  - the synthetic span round-trips.

  Exit codes per check.
- **Production bar**: idempotent and CI-ready (Day 97); prints what failed, not just "FAIL".
- **Verify**:
  ```bash
  ./infrastructure/monitoring/scripts/verify-observability.sh; echo "exit=$?"
  ```

### T12. Unit-test the alert rules with promtool  (~25 min) [Hardening — Testing]
- **Create/modify**: `infrastructure/monitoring/prometheus/rules/tests/platform-alerts.test.yml`
- **Requirements**: `promtool test rules` cases:
  - `TargetDown` fires after `for` and not before;
  - doesn't fire for `lifecycle="planned"`;
  - the `absent()` rule fires when the series vanishes;
  - `PostgresDown` fires when `up=1, pg_up=0`.
- **Production bar**: rules are code. Untested rules are the #1 reason alerts don't fire in real incidents.
- **Hints**: `input_series` uses expanding notation like `'1x5 0x10'`; `alert_rule_test` checks at `eval_time`.
- **Verify**:
  ```bash
  docker run --rm -v "$PWD/infrastructure/monitoring/prometheus:/etc/prometheus:ro" --entrypoint promtool prom/prometheus:<pinned> test rules /etc/prometheus/rules/tests/platform-alerts.test.yml
  ```

### T13. Ledger (Oracle) database monitoring  (~25 min) [Hardening — Observability]
- **Create/modify**: compose service for Oracle's official exporter (`oracle-db-appdev-monitoring`), a least-privilege Oracle monitoring user script under `infrastructure/monitoring/oracle/`
- **Requirements**:
  - The monitoring user has `CREATE SESSION` + `SELECT_CATALOG_ROLE` (or the minimal grants the exporter docs list), not `SYSTEM`.
  - DSN targets the PDB your image actually has (`XEPDB1` on XE 21, `FREEPDB1` on 23ai Free; see the prereq mismatch).
  - `oracledb_up` alert.
- **Production bar**: the ledger is tier-0. Monitoring Postgres but not the ledger store is backwards.
- **Hints**: the exporter supports custom metric queries in TOML. Later (Day 8+) that's how you'd export a *reconciliation detector* from SQL. Keep those queries cheap and indexed.
- **Verify**:
  ```bash
  curl -s 'localhost:9090/api/v1/query?query=oracledb_up' | jq '.data.result[].value[1]'
  ```

### T14. Kafka broker JMX metrics  (~20 min) [Hardening — Observability]
- **Create/modify**: `kafka-compose.yml` (JMX exporter Java agent on `broker-1`), `infrastructure/monitoring/kafka/jmx-exporter.yml`
- **Requirements**: export under-replicated partitions, offline partitions count, active controller count, request latency, ISR shrinks. Add an alert for `OfflinePartitionsCount > 0`.
- **Production bar**: consumer lag (kafka_exporter) shows symptoms; broker JMX shows causes. You need both to debug a stuck `banking.ledger.events` consumer.
- **Hints**: the agent JAR comes from the Prometheus JMX exporter releases. Mount it read-only and pin its version and checksum. Use an allow-list of MBean patterns to keep cardinality bounded.
- **Verify**:
  ```bash
  curl -s 'localhost:9090/api/v1/query?query=up{job="kafka-jmx"}' | jq '.data.result[].value[1]'
  ```

### T15. Recording rules for SLIs  (~20 min) [Hardening — Observability]
- **Create/modify**: `infrastructure/monitoring/prometheus/rules/recording-rules.yml`
- **Requirements**: record the T9 SLIs as `sli:…:ratio_rate5m`/`ratio_rate30d`-style series. Point the dashboard SLO panels at them.
- **Production bar**: Day 87 burn-rate alerts build directly on these, and the names follow the `level:metric:operations` convention.
- **Verify**:
  ```bash
  docker run --rm -v "$PWD/infrastructure/monitoring/prometheus:/etc/prometheus:ro" --entrypoint promtool prom/prometheus:<pinned> check rules /etc/prometheus/rules/recording-rules.yml
  ```

### T16. Container and network hardening for the stack  (~20 min) [Hardening — Security/Ops]
- **Create/modify**: `compose.yml` observability services
- **Requirements**:
  - `security_opt: [no-new-privileges:true]`; `read_only: true` where the image allows (with `tmpfs` for scratch); run as each image's non-root user.
  - Log rotation (`json-file`, `max-size: 10m`, `max-file: 3`); `stop_grace_period` for Prometheus so the TSDB closes cleanly.
  - Optionally a separate `observability` network where exporters bridge to `bank-network` and Grafana/Jaeger aren't on the data network.
- **Production bar**: this applies HARDENING_CHECKLIST Medium 1–3 to the new services now rather than adding to the backlog.
- **Hints**: Prometheus and Grafana images already run as non-root UIDs. Mixing a bind mount with a non-root UID causes permission errors on `/prometheus`, which is why you use a named volume.
- **Verify**:
  ```bash
  docker inspect -f '{{.Name}} user={{.Config.User}} ro={{.HostConfig.ReadonlyRootfs}} nnp={{.HostConfig.SecurityOpt}}' $(docker ps -q)
  ```

### T17. Runbook, ADR and docs  (~25 min) [Hardening — Docs/Ops]
- **Create/modify**: `docs/operations/runbooks/target-down.md`, `DECISION.md` (ADR-011, status *Proposed*), `infrastructure/monitoring/README.md`, `docs/infrastructure/monitoring/monitoring-setup.md` (errata note)
- **Requirements**:
  - **Runbook**: symptom, impact by `criticality`, exact diagnostic commands (verified by running them), resolution, escalation. Every rule's `runbook_url` points here.
  - **ADR-011**: per §1.6, with Alternatives Considered and the costs accepted.
  - **README**: start/stop commands, ports, versions, upgrade policy, how to add a target.
  - **Errata** in `monitoring-setup.md`: wrong metric names, the `user_id` panel, outdated Loki `boltdb-shipper` config, `banking-prod` external label, the Jaeger v1 image in `docker-setup.md`.
- **Production bar**: a teammate can bring the stack up and respond to `TargetDown` using only these docs.
- **Backup/restore check**: Prometheus data is rebuildable telemetry. Write down *why* you don't back it up in dev, and what you'd back up in prod (Grafana DB if not fully provisioned, rule files are already in git).
- **Verify**:
  ```bash
  grep -n "runbook_url" infrastructure/monitoring/prometheus/rules/*.yml
  ```
  (every URL resolves to an existing file)

> **Testcontainers / concurrency / contract tests**: N/A today. There's no Java code and no money path. The promtool rule tests (T12) and the verification script (T11) are today's equivalent. From Day 16, each service gets an integration test asserting `/actuator/prometheus` exposes the required histogram with SLO buckets and the `application` tag.

---

## Part 4 — Banking rules that apply today

| Rule | How it applies today | Task |
|---|---|---|
| Secrets never hardcoded (ADR-008) | Grafana admin, Redis, Postgres monitor password via `${VAR:?}` from git-ignored `.env`; `.env.example` committed with fakes | T0, T4, T8 |
| Least privilege | `pg_monitor` role, Oracle catalog-only role; no superuser exporter | T4, T13 |
| BigDecimal / `NUMBER(19,4)` money | Metrics are floats, so they're never the source of truth for amounts; `ledger_imbalance_amount` is a detector, SQL is authoritative | T8, T9 |
| Double-entry balance | Dashboard reserves the money-correctness row first; SLO doc defines imbalance ≠ 0 as an incident | T8, T9 |
| Four balance types | Future panels track hold backlog vs available; reserve the slot | T8 |
| Idempotency | Redis eviction policy must not evict idempotency keys; reserve an idempotency-replay panel | T0, T8 |
| `banking.` topics keyed by `user_id` | Consumer-lag panels per `banking.*` topic; `user_id` **never** a metric label even though it's the Kafka key | T4, T8 |
| Audit events / soft delete | Telemetry is explicitly not the audit trail; retention table separates them | T9, T10 |
| RFC 7807 / `X-Idempotency-Key` | N/A today (no endpoints); SLIs exclude 4xx such as 400 missing key and 422 | T9 |
| ADR-010 data access | Ledger (Spring JDBC/Oracle) and Account (native Hibernate) need different DB instrumentation later; noted in ADR-011 | T17 |

---

## Part 5 — Production readiness checklist

**Security**
- [ ] No credentials in any committed file; `.env.example` has fakes only
- [ ] All UIs/ports bound to `127.0.0.1`; exporters not published to the host
- [ ] Grafana: sign-up off, anonymous off, admin from env, version patched
- [ ] Exporters use least-privilege DB roles (proved by a failing SELECT)
- [ ] No `docker.sock` mounted into Prometheus; any privileged container documented
- [ ] Every image pinned to an exact version

**Observability**
- [ ] All existing targets UP; 8 planned targets declared, DOWN, and not alerting
- [ ] `pg_up`, `redis_up`, `kafka_brokers` (and `oracledb_up` if T13) present
- [ ] Dashboard provisioned with money-correctness row first
- [ ] Jaeger v2 receives OTLP; synthetic span searchable

**Testing**
- [ ] `promtool check config` and `check rules` pass
- [ ] `promtool test rules` passes, including the planned-exclusion and absent cases
- [ ] `verify-observability.sh` exits 0

**Resilience**
- [ ] Retention set by time and size; Jaeger `max_traces` set
- [ ] Healthchecks on every new service; `depends_on: service_healthy`
- [ ] Zero alerts firing at steady state

**Operations**
- [ ] One documented start command brings up DB + Kafka + Redis + observability
- [ ] Runbook for `TargetDown` exists and its commands were executed
- [ ] Log rotation and `stop_grace_period` on new services
- [ ] Fresh `down` (no `-v` on DB volumes) → `up` reproduces Grafana with zero clicks

**Compliance**
- [ ] `TargetDown` fire/resolve test recorded with timestamps (SOC 2 CC7.2 / PCI 10.7 evidence)
- [ ] SLOs with SLI queries, windows and error budgets in `slos.md`
- [ ] Telemetry vs records retention documented
- [ ] Deferred-items register with owners
- [ ] ADR-011 proposed

---

## Part 6 — DONE WHEN

Roadmap checklist (verbatim) with verification:

- [ ] Prometheus `/targets` shows every target that exists today (Prometheus, Jaeger, infra exporters) as UP; the 8 service targets are declared and expected DOWN
  ```bash
  curl -s localhost:9090/api/v1/targets | jq -r '.data.activeTargets[] | "\(.labels.lifecycle // "infra")\t\(.labels.job)\t\(.health)"' | sort | uniq -c
  ```
- [ ] Grafana starts with the Prometheus datasource and a dashboard already provisioned — no manual clicking
  ```bash
  docker compose -f infrastructure/docker/compose.yml rm -sf grafana && docker volume rm <grafana-volume> && docker compose -f infrastructure/docker/compose.yml up -d grafana
  ```
  Then:
  ```bash
  curl -s -u "$GRAFANA_ADMIN_USER:$GRAFANA_ADMIN_PASSWORD" "localhost:3000/api/search?type=dash-db" | jq -r '.[].title'
  ```
- [ ] Jaeger UI loads at :16686 and a synthetic OTLP span is searchable
  ```bash
  ./infrastructure/monitoring/scripts/send-test-span.sh
  ```
- [ ] `TargetDown` alert fires when you stop an exporter, then resolves
  ```bash
  docker compose -f infrastructure/docker/compose.yml stop redis-exporter
  ```
  Wait ~75s, then:
  ```bash
  curl -s localhost:9090/api/v1/alerts | jq -r '.data.alerts[] | "\(.labels.alertname) \(.state)"'
  ```
  Then `start redis-exporter` and re-check.
- [ ] `docs/operations/slos.md` states numeric latency and availability targets with SLI queries
  ```bash
  grep -E "100 ?ms|500 ?ms|99\.99" docs/operations/slos.md && grep -c "http_server_requests_seconds" docs/operations/slos.md
  ```

**Extra production criteria**
- [ ] `promtool test rules` passes (T12)
- [ ] `PostgresDown` fires when Postgres stops while its exporter stays UP:
  ```bash
  docker compose -f infrastructure/docker/compose.yml stop pg_db_primary
  ```
- [ ] Zero firing alerts at steady state; no planned target alerts
- [ ] No image without an exact version; no secret in git:
  ```bash
  git grep -nE "PASSWORD=.+" -- ':!*.example'
  ```
  (expect nothing)
- [ ] Kafka and Redis are on `bank-network` and bound to localhost

---

## Part 7 — Pitfalls

1. **Copying `monitoring-setup.md` metric names.** `http_requests_total`/`http_request_duration_seconds` will never exist. Spring Boot emits `http_server_requests_seconds_*`. Your SLO panels will stay empty forever and you won't notice.
2. **`TargetDown` firing permanently for the 8 planned services.** This trains you to ignore the alert on day one. Exclude by label, and test the exclusion.
3. **Adding the monitoring user to `init-scripts/postgres/`** and wondering why it doesn't exist. Init scripts only run on an empty volume.
4. **Jaeger "connection refused" on 4318 despite the published port.** The v2/Collector receiver listening on `localhost` inside the container.
5. **Using `localhost:8001` as a service target from inside the Prometheus container.** That's the container's own loopback. Use `host.docker.internal` + `host-gateway` while services run in the IDE.
6. **Leaving the old `bank_grafana` volume around.** Grafana keeps the password it was first initialised with and any hand-made dashboards. Your provisioning "works" only because of leftover state, and fails on a clean machine.
7. **`for:` longer than your error budget allows.** `for: 5m` on a tier-0 target means you're past the whole 4.32-minute monthly 99.99% budget before anyone knows.
8. **`rate(x[30s])` with a 15s scrape.** Fewer than two samples per window gives gaps and false "no traffic". Use `$__rate_interval` in Grafana and ≥ 4× scrape interval in rules.
9. **Treating Redis `allkeys-lru` as harmless.** It can silently evict idempotency keys. That's a double-charge bug introduced by an infra setting.
10. **Renaming the Compose project or switching files carelessly.** New project name means new volume names and an "empty" Postgres. Keep `docker` as the project name or migrate volumes on purpose.

---

## Part 8 — Stretch

- **OTel Collector tier** between services and Jaeger: tail sampling (keep 100% errors and >500ms, 10% of the rest), attribute redaction processor (strip 13–19-digit numbers), batching. This is the production topology.
- **Exemplars**: link a latency histogram bucket to the trace ID that produced it (Prometheus exemplar storage + Grafana). Click from a P99 spike straight into Jaeger.
- **Native histograms** in Prometheus 3: compare accuracy and storage against classic buckets.
- **Long-term storage**: Thanos sidecar or Grafana Mimir with MinIO, 13-month retention with downsampling; query a 1-year capacity trend.
- **Blackbox exporter** probing Kafka UI, Grafana and later the Gateway `/actuator/health` over HTTP/TLS. That's your first black-box SLI.
- **Chaos**: `docker pause broker-1` and measure detection time per signal (exporter up, `kafka_brokers`, consumer lag). Fill the Prometheus volume and observe how it fails.
- **Cardinality budget in CI**: a script that fails the build if any job exceeds N series or a forbidden label (`user_id`, `account_id`) appears.
- **Grafana dashboards-as-code** with Jsonnet/Grafonnet or the Grafana Foundation SDK, generated and diffed in PRs.

---

## Part 9 — Reflection & log

- **What did I learn?** The difference between "the exporter is up" and "the database is up", and SLI-as-ratio vs percentile.
- **What would break at 10× load?** Series count from per-URI histograms × instances. Jaeger memory storage (a crash loses everything). Single Prometheus as a SPOF. Scrape duration on slow exporters (`pg_stat_statements`).
- **What would an auditor ask?**
  - "Show me an alert you tested."
  - "Who can change alert thresholds, and where's the approval?"
  - "Does any telemetry store contain PAN or personal data, and what's its retention?"
  - "How would you know if monitoring itself was down?"
- **Log**: add a Day 4 entry to `PROGRESS_TRACKER.md` notes with the detection time you measured in T7, the versions pinned, and open items from `observability-deferred.md`.
