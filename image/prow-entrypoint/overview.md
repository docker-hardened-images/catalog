## About Prow Entrypoint

Entrypoint is one of the pod utilities of Prow, the Kubernetes CI/CD system. Prow runs this image as the
`place-entrypoint` init container, which copies the entrypoint binary into a shared `/tools` volume; the job's test
container then runs `/tools/entrypoint`, which starts the test command, records its output and exit code, and stops it
when the job's timeout runs out.

This Docker Hardened Image is the hardened stand-in for the upstream image
`us-docker.pkg.dev/k8s-infra-prow/images/entrypoint`. The project is documented at
https://docs.prow.k8s.io/docs/components/pod-utilities/entrypoint/.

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
