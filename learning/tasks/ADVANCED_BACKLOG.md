# Advanced Backlog

Production-grade extras skipped in the 2-hour basic day plans. Come back to these after the
120-day project is complete. Generate a full plan for a day with `/day-task N advanced`.

| Day | Topic | Deferred items | Full plan |
|-----|-------|----------------|-----------|
| 4 | Observability | Postgres/Redis/Kafka exporters (least privilege), Redis in compose, Oracle exporter, Kafka JMX, more alerts + promtool tests, recording rules, SLI PromQL + error budgets, container hardening, runbook, ADR-011, regulation | [day-04-advanced.md](advanced/day-04-advanced.md) |
| 5 | Secrets management | Vault production mode (storage, unseal, TLS, audit log), per-service policies + AppRole, dynamic DB credentials, Vault transit engine, Docker secrets, gitleaks + pre-commit hook, automated rotation + JWT `kid` rollover, separate migration/runtime DB users, regulation, leaked-credential runbook | [day-05-advanced.md](advanced/day-05-advanced.md) |
