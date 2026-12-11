## About Prow Sidecar

Sidecar is one of the pod utilities of Prow, the Kubernetes CI/CD system. Prow runs this image as the `sidecar`
container of every decorated job pod: it waits for the job's test command to finish, then uploads the build log, the
result, the job's metadata and its artifacts to GCS or to S3-compatible storage. When secret censoring is configured,
the sidecar requires read access to the secrets and write access to the directories the job creates. If censoring fails,
it refuses to upload. The guide explains how to check a job before switching to this image.

This Docker Hardened Image is the hardened stand-in for the upstream image
`us-docker.pkg.dev/k8s-infra-prow/images/sidecar`. The project is documented at
https://docs.prow.k8s.io/docs/components/pod-utilities/sidecar/.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Kubernetes® is a registered trademark of the Linux Foundation. All rights in the mark are reserved to the Linux
Foundation. Any use by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or
affiliation.
