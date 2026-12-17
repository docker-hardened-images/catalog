## About Knative Serving Queue Proxy

The queue-proxy is the sidecar container that Knative Serving injects into every Revision pod. It sits in front of the
user container, forwards incoming requests to it, enforces the Revision's container concurrency by queueing requests
above the limit, answers the pod's readiness probe, and reports request statistics that the autoscaler uses to scale the
Revision, including to and from zero.

Use this image when you need a hardened, minimal queue-proxy sidecar for a Knative Serving deployment, configured
through the `queue-sidecar-image` key of the `config-deployment` ConfigMap.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Knative™ is a trademark of the Linux Foundation. Kubernetes® is a registered trademark of the Linux Foundation. All
rights in these marks are reserved to the Linux Foundation. Any use by Docker is for referential purposes only and does
not indicate sponsorship, endorsement, or affiliation.
