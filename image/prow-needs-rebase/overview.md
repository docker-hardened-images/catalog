## About Prow needs-rebase

needs-rebase is an external plugin for Prow, the Kubernetes CI/CD system. It receives GitHub webhooks from Prow's `hook`
component and adds the `needs-rebase` label and a comment to pull requests that GitHub reports as unmergeable. Once the
pull request can be merged again, it removes the label and its standard `PR needs rebase.` comment; the `rebase` comment
that it posts on Dependabot pull requests stays. It also scans all open pull requests in the configured repositories on
a schedule, so it notices pull requests that stop merging cleanly after another pull request merges.

This Docker Hardened Image is the hardened stand-in for the upstream image
`us-docker.pkg.dev/k8s-infra-prow/images/needs-rebase`. The plugin is documented at
https://docs.prow.k8s.io/docs/components/plugins/.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Kubernetes® is a registered trademark of the Linux Foundation. All rights in the mark are reserved to the Linux
Foundation. GitHub® is a registered trademark of GitHub, Inc. Any use by Docker is for referential purposes only and
does not indicate sponsorship, endorsement, or affiliation.
