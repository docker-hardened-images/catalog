## About Prow ghProxy

ghProxy is a reverse proxy HTTP cache for the GitHub API, built for Prow, the Kubernetes CI/CD system. Prow components
that call GitHub send their requests through one shared ghProxy instance, which answers repeated requests from its cache
and revalidates them with conditional requests, so the components use fewer API tokens and stay under GitHub's rate
limits.

This Docker Hardened Image is the hardened stand-in for the upstream image
`us-docker.pkg.dev/k8s-infra-prow/images/ghproxy`. The project is documented at https://docs.prow.k8s.io/docs/ghproxy/.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Kubernetes® is a registered trademark of the Linux Foundation. All rights in the mark are reserved to the Linux
Foundation. GitHub® is a registered trademark of GitHub, Inc. Any use by Docker is for referential purposes only and
does not indicate sponsorship, endorsement, or affiliation.
