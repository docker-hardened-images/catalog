## About Chaos Mesh

Chaos Mesh is a cloud-native chaos engineering platform for Kubernetes. You declare experiments such as pod kills,
network faults, and stress tests as `chaos-mesh.org` custom resources, and Chaos Mesh injects the faults and recovers
from them, once or on a schedule. The upstream project and its documentation are at
[chaos-mesh.org](https://chaos-mesh.org).

This image contains `chaos-controller-manager`, the Chaos Mesh controller and admission webhooks, on a minimal runtime
base. It runs as a nonroot user and is deployed into a cluster with the upstream Chaos Mesh Helm chart, which also
installs the custom resource definitions and the chaos-daemon, dashboard, and DNS server components.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Chaos Mesh® and Kubernetes® are registered trademarks of the Linux Foundation. All rights in the marks are reserved to
the Linux Foundation. Any use by Docker is for referential purposes only and does not indicate sponsorship, endorsement,
or affiliation.

This listing is prepared by Docker. Other third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
