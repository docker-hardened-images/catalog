## About Local Volume Provisioner

The Local Volume Provisioner, from the Kubernetes SIG Storage local static provisioner project, turns disks attached to
cluster nodes into `local` PersistentVolumes. It runs as a DaemonSet that discovers the filesystems and block devices an
administrator prepares under a host directory on each node, and creates a PersistentVolume with node affinity for each
one.

When a claim is released, the provisioner cleans the volume, by deleting its files or by wiping the block device, and
publishes it again for reuse. For more details, see
https://github.com/kubernetes-sigs/sig-storage-local-static-provisioner.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Kubernetes® is a registered trademark of The Linux Foundation. All rights in the mark are reserved to The Linux
Foundation. Any use by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or
affiliation.
