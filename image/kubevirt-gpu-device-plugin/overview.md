## About NVIDIA kubevirt-gpu-device-plugin

NVIDIA kubevirt-gpu-device-plugin is a Kubernetes device plugin that makes NVIDIA GPUs available to KubeVirt virtual
machines. Running as a DaemonSet on each GPU node, it discovers GPUs bound to the `vfio-pci` driver for passthrough and
NVIDIA vGPU mediated devices, and advertises each GPU or vGPU type to the kubelet as an extended resource such as
`nvidia.com/GA100_A100_PCIE_80GB` or `nvidia.com/GRID_A100-4C`.

The Alpine variants discover and register both device types, but they cannot load the host's glibc-based NVIDIA
Management Library (NVML) and therefore do not report vGPU XID health events. If you rely on those events, use a Debian
variant and make the host's NVML library available inside the container.

For more details, visit https://github.com/NVIDIA/kubevirt-gpu-device-plugin.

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

Kubernetes® is a trademark of the Linux Foundation. All rights in the mark are reserved to the Linux Foundation. Any use
by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.

This listing is prepared by Docker. All third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
