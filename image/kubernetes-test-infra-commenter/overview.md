## About Kubernetes test-infra commenter

commenter is a robot from the Kubernetes project's test-infra repository. It searches GitHub issues and pull requests
with a search query, adds a comment to the matches, and exits. The Kubernetes project runs it as Prow periodic jobs that
point pull requests at a review process and mark inactive issues and pull requests stale or rotten with Prow commands
such as `/lifecycle stale`. Flags cap the number of comments per run and skip recently updated issues.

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
