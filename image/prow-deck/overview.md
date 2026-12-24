## About Prow Deck

Deck is the web front end of Prow, the Kubernetes CI/CD system. It shows ProwJobs and their status, pull request status,
Tide merge pools, job and pull request history, and plugin and command help, and its Spyglass viewer renders job
artifacts such as build logs, JUnit results and coverage reports. The image includes git, for in-repository
configuration, and the exec credential helpers for Amazon EKS, Google Kubernetes Engine and Azure Kubernetes Service
build clusters.

This Docker Hardened Image keeps the entrypoint, flags and credential helper paths of
`us-docker.pkg.dev/k8s-infra-prow/images/deck`. Runtime tags run as UID and GID 65532, so every file that Deck reads
must be readable by that user. With a read-only root filesystem and a GitHub token or GitHub App, Deck needs a writable
`/var/tmp` for its git cache. The component is documented at https://docs.prow.k8s.io/docs/components/core/deck/.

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
