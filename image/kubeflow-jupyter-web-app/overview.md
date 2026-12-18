## About Kubeflow Jupyter Web App

The Kubeflow Jupyter Web App is the web UI and REST backend that Kubeflow users use to create, list, and delete Jupyter
notebook servers in their namespace. It turns the spawner form into `kubeflow.org` `Notebook` custom resources, which
the Kubeflow Notebook Controller reconciles into running servers. This image packages the app from the upstream
[kubeflow/notebooks](https://github.com/kubeflow/notebooks) project, release v1.11.1, and ships runtime, dev, and FIPS
variants. For configuration and deployment, see the
[Kubeflow Notebooks documentation](https://www.kubeflow.org/docs/components/notebooks/).

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

KubeFlow® is a registered trademark of The Linux Foundation. All rights in the mark are reserved to The Linux
Foundation. Jupyter and other Jupyter word marks are trademarks of LF Charities, of which Project Jupyter is a part. All
rights in those marks are reserved to LF Charities. Any use by Docker is for referential purposes only and does not
indicate sponsorship, endorsement, or affiliation.
