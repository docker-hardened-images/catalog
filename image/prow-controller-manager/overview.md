## About Prow Controller Manager

prow-controller-manager is the component of Prow, the Kubernetes CI/CD system, that runs ProwJobs. Its plank controller
turns each ProwJob into a Pod on a build cluster and follows the Pod to completion, and its scheduler controller assigns
ProwJobs to build clusters. The image includes the exec credential helpers for Amazon EKS, Google Kubernetes Engine and
Azure Kubernetes Service build clusters.

This Docker Hardened Image keeps the entrypoint, flags and credential helper paths of
`us-docker.pkg.dev/k8s-infra-prow/images/prow-controller-manager`. Runtime tags run as UID and GID 65532. If you mounted
AWS profiles at `/root/.aws`, mount them read-only at `/home/nonroot/.aws` with permissions that let UID 65532 read
them. The component is documented at https://docs.prow.k8s.io/docs/components/core/prow-controller-manager/.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Kubernetes® is a registered trademark of the Linux Foundation. All rights in the mark are reserved to the Linux
Foundation. Amazon EKS, Google Kubernetes Engine, Azure Kubernetes Service, Microsoft Entra ID and GitHub are trademarks
of their respective owners and are used solely for identification. Any use by Docker is for referential purposes only
and does not indicate sponsorship, endorsement, or affiliation.
