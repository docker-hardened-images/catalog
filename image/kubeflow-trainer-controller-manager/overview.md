## About Kubeflow Trainer Controller Manager

Kubeflow Trainer is a Kubernetes-native project for distributed AI model training and LLM fine-tuning. The controller
manager is its control plane: it reconciles `TrainJob` custom resources, together with the `TrainingRuntime` and
`ClusterTrainingRuntime` blueprints they refer to, into [JobSet](https://jobset.sigs.k8s.io/) workloads that run
PyTorch, JAX, XGBoost, MPI-based, and other training jobs. It also serves the admission webhooks that validate and
default those resources. This image packages release v2.4.0 of the upstream
[kubeflow/trainer](https://github.com/kubeflow/trainer) project, documented in the
[Kubeflow Trainer documentation](https://trainer.kubeflow.org/). Kubeflow Trainer v2 is the successor of Kubeflow
Training Operator v1, which is published as a separate image.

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
