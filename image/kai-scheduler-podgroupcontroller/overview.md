## About KAI Scheduler PodGroup Controller

KAI Scheduler is a Kubernetes scheduler for AI and GPU workloads that schedules the pods of a job together as a PodGroup
and shares cluster resources between hierarchical queues. The PodGroup controller is one of its services: it keeps each
PodGroup's `status.resourcesStatus` (requested, allocated, and non-preemptible allocated resources) in step with the
group's pods, which the queue controller adds up into each queue's usage, and it serves the validating admission webhook
that rejects invalid `scheduling.run.ai/v2alpha2` PodGroups, such as ones with duplicate subgroup names.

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
