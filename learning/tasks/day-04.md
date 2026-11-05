# Day 4: Observability Basics — Prometheus, Grafana, Jaeger

**Goal**: Run Prometheus, Grafana and Jaeger in Docker, see targets in Prometheus, a dashboard in Grafana, and a test trace in Jaeger.
**Why a bank cares**: A bank must *notice* failures fast (regulators ask "how quickly did you detect it?"). You can't manage what you can't measure.
**Prerequisites**: Day 2 Postgres/Oracle ✅ · Day 3 Kafka ✅ (but on a different Docker network)
**Time**: ~2h (task estimates add up to 120 min)
**Advanced version** (exporters, alert tests, hardening, regulation, runbooks): [`learning/tasks/advanced/day-04-advanced.md`](advanced/day-04-advanced.md) — do it after the project is done.

---

## Part 1 — Learn (15 min read)

- **Metrics**: numbers over time (requests/sec, error count, latency). Cheap to store, good for alerts and dashboards.
- **Logs**: text events for debugging one request. (Not today.)
- **Traces**: one request's path across services, as a tree of **spans** sharing a **trace ID**. Shows *where the time went*.
- **Prometheus pulls** (scrapes) `/metrics` from each **target** every N seconds. `up{job="x"}` is `1` if the scrape worked, `0` if not.
- **Exporter**: a small helper that turns a system's stats (Postgres, Redis, Kafka) into Prometheus format. (Advanced day.)
- **Histogram & P99**: latency goes into buckets; P99 = 99% of requests were faster than this. Averages hide slow requests, P99 doesn't.
- **Four golden signals** (Google SRE): latency, traffic, errors, saturation.
- **SLI / SLO / SLA**: SLI = what you measure (e.g. % of requests under 100ms). SLO = your internal target (99.9%). SLA = the contract with customers (looser, with penalties).
- **Spring Boot** services will expose metrics at `/actuator/prometheus` (from Day 16). Until then their targets show **DOWN** — that's expected.

**Research questions** (answer in 2–3 lines each in your notes):
1. What are the four golden signals?
2. Difference between SLA, SLO and SLI?
3. Availability vs uptime — why can a service be "up" but unavailable?

**Resources**: [Prometheus getting started](https://prometheus.io/docs/prometheus/latest/getting_started/) · [Grafana provisioning](https://grafana.com/docs/grafana/latest/administration/provisioning/) · [Jaeger getting started](https://www.jaegertracing.io/docs/latest/getting-started/) · [Google SRE book ch. 4 & 6](https://sre.google/sre-book/table-of-contents/)

---

## Part 2 — Build

Folder for today's config: `infrastructure/monitoring/`

### T0. Clean up and connect Kafka  (~15 min)
- Old containers `bank_grafana`, `bank_jaeger`, `bank_prometheus` are left over from an earlier try. Remove them (`docker rm -f ...`). Leave the Postgres/Oracle volumes alone.
- Kafka is in `kafka-compose.yml` on a different network, so Prometheus can't see it later. Run both files as one project and add `networks: [bank-network]` to the Kafka services.
- **Hint**: `docker compose -f compose.yml -f kafka-compose.yml up -d` merges both files. Don't add a top-level `name:` — the volume names would change and Postgres would look empty.
- **Verify**:
  ```bash
  docker network inspect docker_bank-network --format '{{range .Containers}}{{.Name}} {{end}}'
  ```
  (you should see `broker-1` and `bank_db_pg`)

### T1. Prometheus  (~30 min)
- **Create**: `infrastructure/monitoring/prometheus/prometheus.yml` and a `prometheus` service in `compose.yml`.
- **Requirements**:
  - `global`: `scrape_interval: 15s`, `evaluation_interval: 15s`.
  - Job `prometheus` scraping itself (`localhost:9090`).
  - Compose: an exact image tag (e.g. `prom/prometheus:v3.x.y` — pick it from the GitHub releases page, never `latest`), config folder mounted `:ro`, a named volume for `/prometheus`, port `127.0.0.1:9090:9090`, `bank-network`.
- **Hint**: you mount the whole `prometheus/` folder to `/etc/prometheus` so later files (targets, rules) are picked up too.
- **Verify**: open http://localhost:9090/targets → `prometheus` is UP.

### T2. Declare the 8 services with file_sd  (~15 min)
- **Create**: `infrastructure/monitoring/prometheus/targets/banking-services.yml`
- **Requirements**: one entry per service (Gateway 8000 … Audit 8007) with labels `service: <name>` and `lifecycle: planned`. Add a `banking-services` job in `prometheus.yml` using `file_sd_configs` and `metrics_path: /actuator/prometheus`.
- **Hint**: services will run in your IDE on the host, not in Docker. From inside the Prometheus container use `host.docker.internal:8001` and add `extra_hosts: ["host.docker.internal:host-gateway"]` to the Prometheus service (needed on Linux).
- **Verify**: `/targets` shows 8 `banking-services` targets, all DOWN. Change a label in the file and watch it update without restarting Prometheus.

### T3. Jaeger + a test trace  (~20 min)
- **Add**: a `jaeger` service using the **v2** image `jaegertracing/jaeger:2.x.y` (not the old `all-in-one`, v1 is end-of-life).
- **Requirements**: ports `127.0.0.1:16686` (UI), `127.0.0.1:4317` (OTLP gRPC), `127.0.0.1:4318` (OTLP HTTP). Add a `jaeger` scrape job in Prometheus (check the v2 docs for the metrics port; it's not v1's `14269`).
- **Send a test span** with `curl -X POST localhost:4318/v1/traces -H 'Content-Type: application/json' -d @span.json`. The JSON needs: `resourceSpans → resource.attributes service.name=synthetic-probe → scopeSpans → spans` with a `traceId` (32 hex), `spanId` (16 hex), `name`, `kind`, `startTimeUnixNano`, `endTimeUnixNano`.
- **Hint**: `openssl rand -hex 16` for the trace ID, `date +%s%N` for nanosecond timestamps. If curl returns 200 but no trace shows up, your timestamps are probably in seconds instead of nanoseconds.
- **Verify**: Jaeger UI → service `synthetic-probe` → your trace is there. Prometheus `/targets` shows `jaeger` UP.

### T4. Grafana with provisioned datasource + dashboard  (~25 min)
- **Create**:
  - `infrastructure/monitoring/grafana/provisioning/datasources/datasources.yml` — Prometheus at `http://prometheus:9090`, `uid: prometheus`, `isDefault: true`.
  - `infrastructure/monitoring/grafana/provisioning/dashboards/providers.yml` — loads JSON files from a folder.
  - `infrastructure/monitoring/grafana/dashboards/banking-overview.json` — one or two panels: `up` by job/service, and `prometheus_tsdb_head_series`.
- **Compose**: exact Grafana tag, admin user/password from `${GRAFANA_ADMIN_USER:?}` / `${GRAFANA_ADMIN_PASSWORD:?}` (already in your `.env`), `GF_USERS_ALLOW_SIGN_UP=false`, port `127.0.0.1:3000:3000`, a data volume.
- **Hint**: easiest way to get the dashboard JSON — build the panel once in the UI, *Export → JSON*, save it to the file, remove the `"id"` field. Then delete the volume and restart to prove it loads on its own.
- **Verify**: log in at http://localhost:3000 → datasource and dashboard are already there, no clicking needed.

### T5. One alert rule: TargetDown  (~10 min)
- **Create**: `infrastructure/monitoring/prometheus/rules/basic-alerts.yml`, add `rule_files: [/etc/prometheus/rules/*.yml]` to `prometheus.yml`.
- **Requirements**: `TargetDown` = `up == 0` but **not** for `lifecycle="planned"` (otherwise it fires forever for the 8 services). `for: 1m`, labels `severity`, annotation `summary`.
- **Verify**: `docker compose ... stop jaeger`, wait ~90s, http://localhost:9090/alerts shows `TargetDown` firing. Start Jaeger again → it resolves.

### T6. Write the SLOs  (~5 min)
- **Create**: `docs/operations/slos.md` — a small table:

  | SLO | Target | Window |
  |---|---|---|
  | Balance check P99 latency | < 100 ms | 30 days |
  | Transfer P99 latency | < 500 ms | 30 days |
  | Availability | 99.99% (≈ 52 min downtime/year, 4.3 min/month) | 30 days |
  | Data loss | Zero (ledger postings never lost) | always |

- Add one line under it: services will be measured with Spring Boot's `http_server_requests_seconds` metric from Day 16.

---

## Part 3 — DONE WHEN

- [ ] http://localhost:9090/targets: `prometheus` and `jaeger` UP, 8 `banking-services` targets DOWN (expected)
- [ ] Grafana opens with the Prometheus datasource and dashboard already there
- [ ] Test span is visible in the Jaeger UI
- [ ] `TargetDown` fires when Jaeger is stopped, then resolves
- [ ] `docs/operations/slos.md` exists with the 4 targets

## Part 4 — Pitfalls

1. Using `localhost:8001` as a target inside the Prometheus container — that's the container itself. Use `host.docker.internal`.
2. `TargetDown` firing all the time for the planned services — exclude `lifecycle="planned"`.
3. Old `bank_grafana` volume kept the old password → your new password "doesn't work". Remove the old container/volume.
4. Floating image tags (`latest`) — a new major version can break your config overnight.
5. Jaeger port published but "connection refused" — the receiver is listening on localhost inside the container. Check the Jaeger v2 docs for the listen-host setting.

## Deferred to the advanced pass (after the project)

Postgres/Redis/Kafka exporters with least-privilege users · Redis in compose · Oracle exporter · Kafka JMX metrics · more alert rules + `promtool` unit tests · recording rules · SLI PromQL queries & error budgets · container hardening · runbook + ADR-011 · regulation (DORA, SOC 2, PCI) · verification script.
Full details: [`learning/tasks/advanced/day-04-advanced.md`](advanced/day-04-advanced.md)
