## About Kubeflow Tensorboards Web App

The Kubeflow Tensorboards Web App is the web UI and REST API that list, create, and delete `Tensorboard` custom
resources (`tensorboard.kubeflow.org`) in a user's Kubeflow profile namespace, so users can start TensorBoard servers
for their training logs. It runs behind the Kubeflow central dashboard and gateway, which supply the user's identity,
and checks each API request against Kubernetes RBAC. This image packages the web app from the upstream
[kubeflow/notebooks](https://github.com/kubeflow/notebooks) project, release v1.11.1, as a Docker Hardened Image. It
ships runtime, dev, and FIPS variants.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

KubeFlow® is a registered trademark of The Linux Foundation. Kubernetes® is a registered trademark of The Linux
Foundation. All rights in these marks are reserved to The Linux Foundation. TensorFlow, the TensorFlow logo and any
related marks are trademarks of Google Inc. All rights in those marks are reserved to Google Inc. Any use by Docker is
for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.
