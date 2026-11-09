# Service Level Objectives

| SLO | Target | Window |
|---|---|---|
| Balance check P99 latency | < 100 ms | 30 days |
| Transfer P99 latency | < 500 ms | 30 days |
| Availability | 99.99% (≈ 52 min downtime/year, 4.3 min/month) | 30 days |
| Data loss | Zero (ledger postings never lost) | always |

Services will be measured with Spring Boot's `http_server_requests_seconds` metric from Day 16.
