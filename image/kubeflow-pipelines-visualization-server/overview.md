## About Kubeflow Pipelines - Visualization Server

The Kubeflow Pipelines visualization server is the Python service that renders Python-based visualizations of pipeline
run outputs for the Kubeflow Pipelines UI. The Kubeflow Pipelines API server sends it a visualization type, a data
source, and arguments, and the server runs them as a notebook in an IPython kernel and returns the result as HTML. For
more information, see the [Kubeflow Pipelines documentation](https://www.kubeflow.org/docs/components/pipelines/).

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

KubeFlow® is a registered trademark of The Linux Foundation. All rights in the mark are reserved to The Linux
Foundation. Any use by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or
affiliation.
