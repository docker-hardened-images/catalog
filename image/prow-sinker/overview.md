## About Prow Sinker

Sinker is the garbage collector of Prow, the Kubernetes project's CI system. It deletes completed ProwJobs once they
pass a configurable age, keeping the newest run of each periodic job in the loaded job configuration, and deletes the
finished and orphaned test Pods that Prow leaves on its build clusters. The image includes the exec credential helpers
for Amazon EKS, Google Kubernetes Engine and Azure Kubernetes Service build clusters, and gcloud for the GKE helper.

This Docker Hardened Image keeps the entrypoint, flags and credential helper paths of
`us-docker.pkg.dev/k8s-infra-prow/images/sinker`, on Debian 13 and Alpine 3.24 for `linux/amd64` and `linux/arm64`.
Runtime tags run as UID and GID 65532, and FIPS variants build sinker and the helpers with the Go Cryptographic Module
and add the OpenSSL FIPS Provider. The component is documented at https://docs.prow.k8s.io/docs/components/core/sinker/.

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
