## About NVIDIA Sandbox Device Plugin

The NVIDIA Sandbox Device Plugin is a Kubernetes device plugin that finds NVIDIA GPUs and NVSwitches bound to the
`vfio-pci` driver and advertises them to the kubelet (as `nvidia.com/pgpu` and `nvidia.com/nvswitch` by default) for
passthrough into Kata Containers VM sandboxes. It also writes Container Device Interface (CDI) specs so the Kata runtime
can attach those devices to the sandbox VM.

It runs as a DaemonSet that the NVIDIA GPU Operator deploys on `vm-passthrough` nodes when Kata sandbox mode is enabled,
and it can launch a one-shot GPU Feature Discovery pod inside a Kata sandbox to label the node. For full documentation,
see the [upstream project](https://github.com/NVIDIA/sandbox-device-plugin).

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
