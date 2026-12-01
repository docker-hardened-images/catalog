## About Kubeflow Tensorboard Controller

The Kubeflow Tensorboard Controller is a Kubernetes controller that reconciles `tensorboard.kubeflow.org/v1alpha1`
`Tensorboard` custom resources into a TensorBoard Deployment, a Service, and an Istio VirtualService for each resource.
TensorBoard reads training logs from a PersistentVolumeClaim or from an object store path. This image packages the
controller from the upstream [kubeflow/notebooks](https://github.com/kubeflow/notebooks) project, release v1.11.1, as a
Docker Hardened Image. It ships runtime, dev, and FIPS variants.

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
