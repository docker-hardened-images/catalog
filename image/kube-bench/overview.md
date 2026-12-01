## About kube-bench

kube-bench is a tool from Aqua Security's [kube-bench](https://github.com/aquasecurity/kube-bench) project that checks
whether Kubernetes is deployed securely by running the checks documented in the
[CIS Kubernetes Benchmark](https://www.cisecurity.org/benchmark/kubernetes/). The checks are defined in YAML so they can
be extended and adapted as the benchmark evolves, and kube-bench ships benchmark definitions for upstream Kubernetes as
well as for distributions such as EKS, GKE, AKS, OpenShift, RKE, RKE2 and k3s.

kube-bench typically runs as a short-lived Kubernetes Job on each node. It inspects the node's Kubernetes configuration
files and processes and reports every check as PASS, FAIL, WARN or INFO in text, JSON or JUnit format.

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

kube-bench is developed by Aqua Security Software Ltd. Any use of the kube-bench name and logo by Docker is for
referential purposes only and does not indicate sponsorship, endorsement, or affiliation.

Kubernetes® is a registered trademark of The Linux Foundation. All rights in the mark are reserved to The Linux
Foundation. Any use by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or
affiliation.
