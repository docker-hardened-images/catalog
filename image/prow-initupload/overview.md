## About Prow Initupload

Initupload is one of the pod utilities of Prow, the Kubernetes CI/CD system. Prow runs this image as the `initupload`
init container of every decorated job pod, after `clonerefs` has cloned the job's repositories: it records the start of
the job and the clone results by uploading `started.json`, the clone log and the clone records to GCS or to
S3-compatible storage. When a clone failed, it uploads a failed result and exits with an error, so the job's test
containers never start.

This Docker Hardened Image is the hardened stand-in for the upstream image
`us-docker.pkg.dev/k8s-infra-prow/images/initupload`. The project is documented at
https://docs.prow.k8s.io/docs/components/pod-utilities/initupload/.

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
