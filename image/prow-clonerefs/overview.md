## About Prow Clonerefs

Clonerefs is one of the pod utilities of Prow, the Kubernetes CI/CD system. Prow runs this image as the `clonerefs` init
container of every decorated job pod that has refs to clone: it checks out the job's repositories, base branches and
pull requests into the shared code volume, and writes a record of every git command it ran, which Prow uploads with the
job's results. The test container then starts in a ready checkout.

This Docker Hardened Image is the hardened stand-in for the upstream image
`us-docker.pkg.dev/k8s-infra-prow/images/clonerefs`. Runtime tags run as a nonroot user, and FIPS tags clone over HTTPS
only. The guide explains how to check a job before switching to this image. The project is documented at
https://docs.prow.k8s.io/docs/components/pod-utilities/clonerefs/.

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
