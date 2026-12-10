## About KAI Scheduler Scheduler

KAI Scheduler is a Kubernetes scheduler for AI and GPU workloads that schedules the pods of a job together as a PodGroup
and shares cluster resources between hierarchical queues. The scheduler is the service that makes the placement
decisions: on each cycle it reads the pending PodGroups, the queues and the nodes, applies each queue's quota,
over-quota weight and fair share, and picks a node for every pod it can place. It records each decision as a
`scheduling.run.ai` BindRequest, which the KAI binder then carries out.

The KAI operator deploys this image together with the other KAI Scheduler services. For more information, see the
[KAI Scheduler repository](https://github.com/kai-scheduler/KAI-scheduler).

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

NVIDIA® is a trademark and/or registered trademark of NVIDIA Corporation. Kubernetes® is a registered trademark of The
Linux Foundation. Any use by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or
affiliation.

This listing is prepared by Docker. All other third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
