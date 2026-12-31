## About Tempo Operator

Tempo Operator is the Kubernetes operator for Grafana Tempo, the open source distributed tracing backend. You declare a
Tempo instance as a `TempoStack` resource, which runs each Tempo component as its own workload, or as a
`TempoMonolithic` resource, which runs all components in one pod. The operator creates and upgrades the Tempo workloads,
their configuration, and their networking, and can add the Jaeger UI, multitenancy, and mTLS between components.

The operator runs in the cluster and is typically installed from the upstream release manifest, which uses cert-manager
to provision the operator's webhook serving certificate. For more details, see
https://grafana.com/docs/tempo/latest/setup/operator/.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Grafana® Tempo® is a trademark of Raintank, Inc. dba Grafana Labs. All rights in the mark are reserved to Raintank, Inc.
dba Grafana Labs. Any use by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or
affiliation.
