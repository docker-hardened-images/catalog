## About Gitaly

Gitaly is the Git RPC service for GitLab. It stores Git repositories and serves every Git read and write that GitLab
makes over gRPC, and it ships Praefect, the router that replicates repositories across a Gitaly Cluster for high
availability.

This is the Cloud Native GitLab (CNG) Gitaly component, designed for Kubernetes and Docker Compose deployments where
GitLab services run as separate containers. For more information, visit the
[Gitaly documentation](https://docs.gitlab.com/administration/gitaly/).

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
