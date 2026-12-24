## About GitLab KAS

GitLab KAS (the GitLab agent server for Kubernetes) is the GitLab-side component of the GitLab agent for Kubernetes. The
agent (`agentk`) running in each Kubernetes cluster connects to KAS, which holds those connections and proxies
Kubernetes API access from GitLab users and CI/CD jobs to the clusters.

This is the Cloud Native GitLab (CNG) KAS component that the GitLab Helm chart deploys. It requires a running GitLab
instance and a Redis server, and its version must match the GitLab version.

For more information, visit the
[GitLab agent server for Kubernetes documentation](https://docs.gitlab.com/administration/clusters/kas/).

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
