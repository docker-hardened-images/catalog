## About Cluster Proportional Autoscaler

Cluster Proportional Autoscaler is a Kubernetes controller from Kubernetes SIG Autoscaling that resizes a Deployment,
ReplicaSet, or ReplicationController in proportion to the size of the cluster. It counts the cluster's nodes and CPU
cores, by default only the schedulable ones, and turns them into a replica count with `linear` or `ladder` parameters
that it reads from a ConfigMap, so you can retune it without a restart. Its most common use is scaling cluster DNS, such
as CoreDNS, as nodes are added and removed. For more information, see the
[Cluster Proportional Autoscaler repository](https://github.com/kubernetes-sigs/cluster-proportional-autoscaler).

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
