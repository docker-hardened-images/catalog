## About VictoriaMetrics Operator

VictoriaMetrics Operator is a Kubernetes operator, licensed under Apache-2.0, that deploys and manages VictoriaMetrics
components from custom resources. It watches resources such as `VMSingle`, `VMCluster`, `VMAgent`, `VMAlert` and
`VMAlertmanager` and creates the workloads, services and configuration for them. It can also convert Prometheus Operator
objects such as `ServiceMonitor` and `PrometheusRule` into their VictoriaMetrics equivalents.

You normally deploy the operator with the VictoriaMetrics Helm chart or the upstream manifests. The upstream project is
documented at https://docs.victoriametrics.com/operator/.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

VictoriaMetrics® is a trademark of VictoriaMetrics Inc. Kubernetes® is a registered trademark of The Linux Foundation.
All rights in these marks are reserved to their respective owners. Any use by Docker is for referential purposes only
and does not indicate sponsorship, endorsement, or affiliation.

This listing is prepared by Docker. All other third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
