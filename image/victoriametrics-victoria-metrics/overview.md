## About VictoriaMetrics

VictoriaMetrics is an open source time series database for monitoring. It ingests metrics over common protocols,
including Prometheus remote write, InfluxDB line protocol, Graphite, and OpenTSDB, stores them compactly on local disk,
and queries them with MetricsQL, a PromQL-compatible language, through a Prometheus-compatible HTTP API and the built-in
vmui web UI. This image runs the single-node server, which handles ingestion, storage, and querying in one binary. For
more information, see the [VictoriaMetrics documentation](https://docs.victoriametrics.com/victoriametrics/).

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

VictoriaMetrics® is a trademark of VictoriaMetrics Inc. All rights in the mark are reserved to VictoriaMetrics Inc. Any
use by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.
