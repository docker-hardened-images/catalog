## About GitLab Certificates

GitLab Certificates builds the CA trust store for Cloud Native GitLab (CNG) pods. The GitLab Helm chart runs it as an
init container that combines the system CA certificates with your custom CAs, removes distrusted certificates, and
writes the result to a shared `/etc/ssl/certs` volume for the application containers.

It runs once and exits; it is not a long-running service. For more information, see the
[GitLab Helm chart documentation](https://docs.gitlab.com/charts/).

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

GitLab is a trademark of GitLab Inc. in the United States and other countries and regions. All rights in the mark are
reserved to GitLab Inc. Any use by Docker is for referential purposes only and does not indicate sponsorship,
endorsement, or affiliation.
