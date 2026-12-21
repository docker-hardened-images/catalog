## About this Helm chart

This Docker Hardened Helm chart is built from the upstream Prometheus Community
[Yet Another CloudWatch Exporter chart](https://github.com/prometheus-community/helm-charts/tree/main/charts/prometheus-yet-another-cloudwatch-exporter).

The chart uses the following Docker Hardened Images:

- `dhi/yet-another-cloudwatch-exporter` runs the exporter.
- `dhi/busybox` runs the Helm connectivity test.

### About Yet Another CloudWatch Exporter

[Yet Another CloudWatch Exporter (YACE)](https://github.com/prometheus-community/yet-another-cloudwatch-exporter)
discovers AWS resources by tag, queries CloudWatch for configured metrics, and exposes the results for Prometheus to
scrape through a Kubernetes Service.

## About Docker Hardened Images

Docker Hardened Images provide a foundation for containerized workloads with security best practices built in.

### Why use Docker Hardened Images?

These images include signed provenance, a Software Bill of Materials (SBOM), and VEX metadata. They're designed to
secure your software supply chain while fitting into existing Docker workflows.

## Trademarks

Prometheus is a trademark of The Linux Foundation. This listing is prepared by Docker. All third-party product names,
logos, and trademarks are the property of their respective owners and are used solely for identification. Docker claims
no interest in those marks, and no affiliation, sponsorship, or endorsement is implied.
