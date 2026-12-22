## About Kubernetes Cloud Provider for vSphere

The Kubernetes Cloud Provider for vSphere (CPI) connects Kubernetes® clusters running on VMware vSphere to vCenter. Its
cloud controller manager, `vsphere-cloud-controller-manager`, initializes each node with its vSphere provider ID,
addresses and instance type, applies region and zone labels from vSphere tags, and removes nodes whose virtual machines
no longer exist. The same binary also registers the `vsphere-paravirtual` provider, which upstream uses for clusters
that run on a vSphere Supervisor.

This image contains the controller from
[`kubernetes/cloud-provider-vsphere`](https://github.com/kubernetes/cloud-provider-vsphere). See the
[upstream documentation](https://cloud-provider-vsphere.sigs.k8s.io/) for deployment requirements and configuration.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Kubernetes is a registered trademark of The Linux Foundation. VMware and vSphere are trademarks of Broadcom Inc. and/or
its subsidiaries. All rights in those marks are reserved to their respective owners. Any use by Docker is for
referential purposes only and does not indicate sponsorship, endorsement, or affiliation.
