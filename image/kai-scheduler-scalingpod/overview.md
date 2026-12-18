## About KAI Scheduler Scaling Pod

KAI Scheduler is a Kubernetes scheduler for AI and GPU workloads, licensed under Apache-2.0. The scaling pod image is
the placeholder that the KAI Scheduler node scale adjuster runs when a pod that requests a fraction of a GPU can't be
scheduled: the placeholder requests whole GPUs so a cluster autoscaler adds a GPU node, and the node scale adjuster
deletes it once it's no longer needed.

The program in the image exits immediately and does nothing else; KAI Scheduler is configured to use it. The upstream
project is documented at https://github.com/kai-scheduler/KAI-scheduler.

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
