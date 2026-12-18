## About Microsoft Retina Init

[Microsoft Retina](https://retina.sh) is an eBPF-based distributed network observability platform for Kubernetes. This
image contains only its init container, `initretina`, which the Retina agent DaemonSet runs once on each node before the
agent starts: it mounts the BPF filesystem, pins the BPF maps that the agent uses, and generates the node's `vmlinux.h`
from the kernel's BTF. Use it in place of `ghcr.io/microsoft/retina/retina-init` with the upstream Retina Helm chart.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Microsoft® is a trademark of the Microsoft group of companies. Kubernetes® is a registered trademark of The Linux
Foundation. All rights in those marks are reserved to their respective owners. Any use by Docker is for referential
purposes only and does not indicate sponsorship, endorsement, or affiliation.

This listing is prepared by Docker. Other third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
