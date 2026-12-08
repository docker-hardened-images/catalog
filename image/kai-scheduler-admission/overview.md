## About KAI Scheduler Admission

KAI Scheduler is a Kubernetes scheduler for AI and GPU workloads, with hierarchical queues, gang scheduling, and GPU
sharing. Admission is its admission webhook service: it validates and mutates pods that use KAI Scheduler, for example
rejecting GPU fraction requests when GPU sharing is disabled and setting the runtime class for GPU fraction pods. From
0.18 it also validates in-place pod resizes and topology resources.

The KAI operator deploys this image as the `admission` Deployment and manages its webhook configurations and serving
certificate. For installation and configuration, see the
[KAI Scheduler project](https://github.com/kai-scheduler/KAI-scheduler).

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
