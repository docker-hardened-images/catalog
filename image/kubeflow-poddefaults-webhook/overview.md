## About Kubeflow PodDefaults Webhook

The Kubeflow PodDefaults webhook is a Kubernetes mutating admission webhook. When a Pod is created in a Kubeflow profile
namespace, it finds the `PodDefault` resources whose label selector matches the Pod and adds their environment
variables, volumes, volume mounts, annotations and other settings to the Pod. It is part of the Kubeflow dashboard
project. This image packages the webhook as a Docker Hardened Image for production use.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

KubeFlow® is a registered trademark of The Linux Foundation. Kubernetes® is a registered trademark of The Linux
Foundation. All rights in these marks are reserved to The Linux Foundation. Any use by Docker is for referential
purposes only and does not indicate sponsorship, endorsement, or affiliation.
