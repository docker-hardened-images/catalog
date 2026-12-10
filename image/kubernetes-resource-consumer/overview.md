## About Kubernetes resource-consumer

Kubernetes resource-consumer is the load generator that the Kubernetes end-to-end (e2e) autoscaling tests use as the
scale target of a Horizontal Pod Autoscaler (HPA). It serves a small HTTP API that, on request, burns a given amount of
CPU, allocates a given amount of memory, or publishes a custom metric for a fixed duration, which makes it useful for
testing HPA behavior and for simple load tests in any cluster.

For more details, visit
[the upstream resource-consumer source tree](https://github.com/kubernetes/kubernetes/tree/master/test/images/resource-consumer).

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Kubernetes is a registered trademark of The Linux Foundation. All rights in the mark are reserved to The Linux
Foundation. Any use by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or
affiliation.
