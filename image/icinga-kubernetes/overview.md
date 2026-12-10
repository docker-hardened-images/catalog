## About Icinga for Kubernetes

Icinga for Kubernetes monitors Kubernetes clusters with Icinga. This image runs its daemon, which watches the Kubernetes
API and synchronizes the configuration and state of cluster resources, such as nodes, pods, deployments, and events,
into a MySQL or MariaDB database. The separate Icinga for Kubernetes Web module reads that database to display and work
with the data. The upstream project is [Icinga/icinga-kubernetes](https://github.com/Icinga/icinga-kubernetes), licensed
under AGPL-3.0-only.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Icinga is a trademark of Icinga GmbH. All rights in the mark are reserved to Icinga GmbH. Any use by Docker is for
referential purposes only and does not indicate sponsorship, endorsement, or affiliation with Icinga GmbH.

Kubernetes® is a registered trademark of The Linux Foundation. All rights in the mark are reserved to The Linux
Foundation. Any use by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or
affiliation.

This listing is prepared by Docker. All other third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
