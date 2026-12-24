## About Security Profiles Operator

The Kubernetes Security Profiles Operator (SPO) manages seccomp, SELinux and AppArmor profiles as Kubernetes resources
and installs them on cluster nodes, so that workloads can reference them by name. It can also record a profile from a
running workload with its log enricher or BPF recorder, and it ships `spoc`, a CLI that records, runs, converts, merges,
pushes and pulls profiles.

One image runs every operator role: the manager, the webhook and the `spod` node daemon. This image is available for
Debian 13 only. For more details, visit https://github.com/kubernetes-sigs/security-profiles-operator.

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

This listing is prepared by Docker. All third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
