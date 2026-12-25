## About Prow Hook

hook is the GitHub webhook server of Prow, the Kubernetes CI/CD system. It validates the signature of every GitHub
webhook and dispatches the event to Prow's plugins, which create ProwJobs from pushes and `/test` comments, sync
repository files into ConfigMaps, and comment on, label and approve pull requests. The image includes the exec
credential helpers for Amazon EKS, Google Kubernetes Engine and Azure Kubernetes Service clusters.

This Docker Hardened Image keeps the entrypoint, flags and credential helper paths of
`us-docker.pkg.dev/k8s-infra-prow/images/hook`. Runtime tags run as UID and GID 65532, so mounted secrets and
configuration must be readable by that user. The component is documented at
https://docs.prow.k8s.io/docs/components/core/hook/.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Kubernetes® is a registered trademark of the Linux Foundation. All rights in the mark are reserved to the Linux
Foundation. GitHub® is a registered trademark of GitHub, Inc. Amazon EKS, Google Kubernetes Engine, Azure Kubernetes
Service and Microsoft Entra ID are trademarks of their respective owners and are used solely for identification. Any use
by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.
