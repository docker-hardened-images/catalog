## About KAI Scheduler CRD Upgrader

[KAI Scheduler](https://github.com/kai-scheduler/KAI-Scheduler) is a Kubernetes scheduler for AI and GPU workloads. Its
Helm chart runs the CRD upgrader as hook Jobs. Before each install or upgrade, the CRD upgrader server-side applies the
six KAI Scheduler CustomResourceDefinitions with `kubectl`, so the CRDs follow the chart version instead of staying at
the version Helm first installed.

The chart also runs the topology migration, `kai-config` deployer, and post-delete cleanup hooks from this image. This
image replaces `ghcr.io/kai-scheduler/kai-scheduler/crd-upgrader` for the KAI Scheduler v0.12, v0.14 and v0.16 charts.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

NVIDIA® is a trademark and/or registered trademark of NVIDIA Corporation. Kubernetes® is a registered trademark of The
Linux Foundation. Any use by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or
affiliation.

This listing is prepared by Docker. All other third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
