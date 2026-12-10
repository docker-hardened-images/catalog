## About Kubeflow Training Operator

Kubeflow Training Operator v1 is a Kubernetes controller that reconciles TFJob, PyTorchJob, XGBoostJob, PaddleJob,
JAXJob, and MPIJob (v1) custom resources into the Pods and Services that run distributed machine learning training jobs.
This image packages release v1.9.4 of the upstream
[kubeflow/trainer](https://github.com/kubeflow/trainer/tree/release-1.9) project (formerly kubeflow/training-operator),
documented in the [Training Operator V1 guides](https://trainer.kubeflow.org/en/latest/legacy-v1/index.html).

Upstream ends support for Training Operator V1 on June 4, 2027 (2027-06-04), after which it receives no further
releases, bug fixes, or security patches. Its successor, Kubeflow Trainer v2, is a separate product built on the
`TrainJob` API, and the upstream
[migration guide](https://trainer.kubeflow.org/en/latest/operator-guides/migration.html) describes how to move V1
workloads to it.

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
