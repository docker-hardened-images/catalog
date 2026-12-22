## About NVIDIA vGPU Device Manager

NVIDIA vGPU Device Manager is a component of the NVIDIA GPU Operator that configures NVIDIA vGPU devices on Kubernetes
GPU nodes that host virtual machines. It runs as a DaemonSet and applies the declarative vGPU device configuration
selected by the `nvidia.com/vgpu.config` node label, creating the requested vGPU device types on each GPU. It reports
progress on the `nvidia.com/vgpu.config.state` label and uses the bundled `nvidia-mig-parted` tool for MIG-backed vGPU
configurations.

For more details, visit https://github.com/NVIDIA/vgpu-device-manager.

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
