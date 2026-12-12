## About Cluster API Operator

Cluster API Operator is a Kubernetes operator from the Cluster API project (SIG Cluster Lifecycle) that installs,
upgrades, and deletes Cluster API providers declaratively. Instead of running `clusterctl init`, you declare core,
bootstrap, control-plane, infrastructure, add-on, IPAM, and runtime extension providers as custom resources, and the
operator fetches and applies each provider's components and keeps them at the requested version.

The operator runs inside a management cluster and is typically installed with the upstream Helm chart, which uses
cert-manager to provision the operator's webhook serving certificate. For more details, see
https://cluster-api-operator.sigs.k8s.io/.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Kubernetes® is a registered trademark of The Linux Foundation. Cluster API is a Kubernetes sub-project, and its name and
artwork are made available under The Linux Foundation trademark usage guidelines. All rights in those marks are reserved
to The Linux Foundation. Any use by Docker is for referential purposes only and does not indicate sponsorship,
endorsement, or affiliation.
