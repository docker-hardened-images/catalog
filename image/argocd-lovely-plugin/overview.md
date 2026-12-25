## About Argo CD Lovely Plugin

Argo CD Lovely Plugin, known as lovely, is an Argo CD config management plugin that renders an application directory
with any mix of Helm, Kustomize, helmfile, plain YAML and your own pre-processors and plugins. It runs as a sidecar of
the Argo CD repo-server, which supplies the `argocd-cmp-server` binary that serves the plugin to Argo CD.

This image replaces `ghcr.io/crumbhole/lovely` and registers the plugin as `lovely`. In FIPS variants the bundled tools
use FIPS-validated cryptography, while the `argocd-cmp-server` mounted from your Argo CD image is outside this image's
FIPS claim. For more details, visit https://github.com/crumbhole/argocd-lovely-plugin.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Argo® is a trademark of the Linux Foundation. All rights in the mark are reserved to the Linux Foundation. Any use by
Docker is for referential purposes only and does not indicate sponsorship, endorsement, or affiliation. Helm® is a
trademark of the Linux Foundation. All rights in the mark are reserved to the Linux Foundation. Any use by Docker is for
referential purposes only and does not indicate sponsorship, endorsement, or affiliation.

This listing is prepared by Docker. All third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
