## About KAI Scheduler Binder

[KAI Scheduler](https://github.com/kai-scheduler/KAI-scheduler), developed by NVIDIA, is a Kubernetes scheduler for AI
and machine learning workloads that allocates GPU and CPU resources through hierarchical queues and schedules related
pods together.

Binder is the KAI Scheduler controller that carries out the scheduler's placement decisions. The scheduler records each
decision as a BindRequest that names a pod and a node. Binder watches those requests, binds the pod to the selected
node, and reports the outcome on the BindRequest. For fractional GPU workloads it also creates and manages the resource
reservation pods that hold the shared GPUs. The KAI operator deploys it as part of a KAI Scheduler installation.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

KAI Scheduler is established as KAI Scheduler a Series of LF Projects, LLC, and is a Cloud Native Computing Foundation
Sandbox project. For its trademark policy, see https://lfprojects.org/policies/. NVIDIA® is a trademark and/or
registered trademark of NVIDIA Corporation. Kubernetes® is a registered trademark of The Linux Foundation. Any use by
Docker is for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.

This listing is prepared by Docker. All other third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
