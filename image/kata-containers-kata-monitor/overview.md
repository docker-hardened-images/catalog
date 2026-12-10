## About Kata Containers Monitor

[Kata Containers](https://github.com/kata-containers/kata-containers) runs each pod or container in its own lightweight
virtual machine, combining the isolation of a VM with the workflow of containers.

kata-monitor is the per-node daemon that exposes Kata's metrics to Prometheus. It discovers the local Kata sandboxes it
can read, scrapes runtime, agent, guest OS and hypervisor metrics from each sandbox's shim, labels them with the sandbox
ID and adds Kubernetes pod metadata when available, and serves the aggregate on one HTTP endpoint, optionally over TLS.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Kubernetes® is a registered trademark of The Linux Foundation. Any use by Docker is for referential purposes only and
does not indicate sponsorship, endorsement, or affiliation.

This listing is prepared by Docker. All other third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
