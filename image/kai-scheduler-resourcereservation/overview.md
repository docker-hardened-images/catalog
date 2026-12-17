## About KAI Scheduler Resource Reservation

[KAI Scheduler](https://github.com/kai-scheduler/KAI-scheduler), developed by NVIDIA, is a Kubernetes scheduler for AI
and machine learning workloads that allocates GPU and CPU resources through hierarchical queues and schedules related
pods together.

The resource reservation pod holds a GPU that fractional GPU workloads share. KAI Scheduler's binder creates one on each
shared GPU. The pod requests the whole GPU, reads its device UUID through the NVIDIA Management Library that the NVIDIA
container runtime injects, records it on its own pod for binder to use, and keeps running so the GPU stays reserved.

This image is available for Debian 13 only. There is no Alpine variant, because the NVIDIA Management Library Go
bindings require glibc.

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
