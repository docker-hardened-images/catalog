## About Kubernetes Dynamic Reclaimable PVC Controllers

Kubernetes Dynamic Reclaimable PVC Controllers is a pair of Kubernetes controllers for volumes that should keep their
data from one consumer to the next, such as CI build caches. `reclaimable-pv-releaser` makes Released PersistentVolumes
in an annotated StorageClass Available again without deleting their data, and `dynamic-pvc-provisioner` creates
PersistentVolumeClaims for Pending pods from annotations on the pod.

Usage and design notes are at https://github.com/plumber-cd/kubernetes-dynamic-reclaimable-pvc-controllers, and the Helm
charts are at https://github.com/plumber-cd/helm.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

This listing is prepared by Docker. All third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.

Kubernetes® is a registered trademark of The Linux Foundation. All rights in the mark are reserved to The Linux
Foundation. Any use by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or
affiliation.
