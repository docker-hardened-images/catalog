## About Kubeflow Pipelines - Cache Server

The Kubeflow Pipelines cache server is a Kubernetes mutating admission webhook that lets Kubeflow Pipelines v1 steps
reuse the results of identical steps that already succeeded. It records completed steps in MySQL or PostgreSQL and
rewrites matching new step pods to return the stored outputs instead of running again.

This Docker Hardened Image is the hardened replacement for the upstream image `ghcr.io/kubeflow/kfp-cache-server` and
follows the upstream 2.x release line. The project is published at https://github.com/kubeflow/pipelines and documented
at https://www.kubeflow.org/docs/components/pipelines/.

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
