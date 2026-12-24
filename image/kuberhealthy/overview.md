## About Kuberhealthy

Kuberhealthy is a Kubernetes operator for synthetic monitoring. You describe each check as a `HealthCheck` custom
resource, either a built-in HTTP or TCP probe or a checker pod that runs your own validation logic, and Kuberhealthy
runs it on a schedule. It serves the results as JSON, as Prometheus metrics, and in a status web UI. For more details,
visit https://github.com/kuberhealthy/kuberhealthy.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Kuberhealthy™ is a trademark of The Linux Foundation, and Kubernetes® is a registered trademark of The Linux Foundation.
All rights in the marks are reserved to The Linux Foundation. Any use by Docker is for referential purposes only and
does not indicate sponsorship, endorsement, or affiliation.
