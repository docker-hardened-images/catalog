## About KAI Scheduler Operator

KAI Scheduler is a Kubernetes scheduler for AI and GPU workloads, licensed under Apache-2.0. The operator is the KAI
Scheduler component that installs and manages the other components. It watches a cluster-wide `Config` resource named
`kai-config` and creates the Deployments, services, service accounts and RBAC for the scheduler, binder, admission
webhook, pod grouper, queue controller and the rest, then keeps them in line with that resource.

The KAI Scheduler Helm chart deploys the operator, which then deploys everything else. The upstream project is
documented at https://github.com/kai-scheduler/KAI-scheduler.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

KAI Scheduler was originally developed by NVIDIA Corporation and is a Cloud Native Computing Foundation sandbox project.
NVIDIA® is a trademark and/or registered trademark of NVIDIA Corporation. Kubernetes® is a registered trademark of The
Linux Foundation. All rights in these marks are reserved to their respective owners. Any use by Docker is for
referential purposes only and does not indicate sponsorship, endorsement, or affiliation.

This listing is prepared by Docker. All other third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
