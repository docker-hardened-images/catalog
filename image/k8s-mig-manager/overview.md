## About K8s MIG Manager

K8s MIG Manager is the Multi-Instance GPU (MIG) manager component of the NVIDIA GPU Operator. It runs as a privileged
DaemonSet on GPU nodes, watches its node's `nvidia.com/mig.config` label, and repartitions the node's GPUs into the
selected MIG layout with `nvidia-mig-parted`. Around each change it pauses the GPU Operator operands that use the GPUs,
such as the device plugin and GPU Feature Discovery, and it reports progress in the `nvidia.com/mig.config.state` label.

This image is available for Debian 13 only. For more details, visit https://github.com/NVIDIA/mig-parted.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

NVIDIA® is a registered trademark of NVIDIA Corporation. All rights in the mark are reserved to NVIDIA Corporation. Any
use by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.

This listing is prepared by Docker. All third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
