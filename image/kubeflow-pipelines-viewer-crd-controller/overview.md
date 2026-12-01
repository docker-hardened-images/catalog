## About Kubeflow Pipelines - Viewer CRD Controller

The Kubeflow Pipelines Viewer CRD controller is the Kubernetes controller that runs TensorBoard viewers for Kubeflow
Pipelines. For each `Viewer` resource, it creates a TensorBoard Deployment and Service that the Kubeflow Pipelines UI
uses to show training logs, and it deletes the oldest viewers when a namespace has too many. It is part of the
[Kubeflow Pipelines project](https://github.com/kubeflow/pipelines); see the
[Kubeflow Pipelines documentation](https://www.kubeflow.org/docs/components/pipelines/) for the full platform.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

KubeFlow® is a trademark of the Linux Foundation. All rights in the mark are reserved to the Linux Foundation. Any use
by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.
