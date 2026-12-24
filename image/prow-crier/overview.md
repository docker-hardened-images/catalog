## About Prow crier

Crier is the reporter controller of Prow, the Kubernetes project's CI system. It watches ProwJob custom resources and
reports each job's state to GitHub as commit statuses and pull request comments, and to blob storage, Gerrit, Slack,
Pub/Sub and ResultStore. The image also carries the kubeconfig exec credential plugins for GKE, EKS and Azure, and the
Google Cloud CLI, so crier can reach build clusters on those clouds.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Kubernetes® is a registered trademark of The Linux Foundation. Any use by Docker is for referential purposes only and
does not indicate sponsorship, endorsement, or affiliation.
