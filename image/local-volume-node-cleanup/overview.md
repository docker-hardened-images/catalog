## About Local Volume Node Cleanup Controller

The Local Volume Node Cleanup Controller, from the Kubernetes SIG Storage local static provisioner project, cleans up
PersistentVolumeClaims and stale `local` PersistentVolumes that are bound to Nodes deleted from the cluster. Without it,
a Pod that uses such a volume stays stuck, because it can only be scheduled to the Node that no longer exists.

The controller talks only to the Kubernetes API and never touches the data on the disks. For the StorageClasses you opt
in, it deletes the claims on a deleted Node after a configurable delay, so that a StatefulSet can recreate them on
another Node. A separate loop deletes stale volumes pinned to a missing Node when they are `Available`, or `Released`
with a `Delete` reclaim policy. It leaves `Released` volumes with a `Retain` reclaim policy in place. For more details,
see https://github.com/kubernetes-sigs/sig-storage-local-static-provisioner.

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
