## About Keycloak Config CLI

Keycloak Config CLI imports JSON and YAML files in Keycloak's realm export format into a running Keycloak server through
its admin API, so a realm's configuration can be stored in Git and applied again on every deployment without restarting
Keycloak. It covers realms, clients, roles, authentication flows, identity providers and more, and it can also normalize
a full realm export into a file that keeps what differs from the baseline realm the tool ships.

For more information, see the [official documentation](https://adorsys.github.io/keycloak-config-cli/) and
[GitHub repository](https://github.com/adorsys/keycloak-config-cli).

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Keycloak™ is a trademark of the Linux Foundation. All rights in the mark are reserved to the Linux Foundation. Any use
by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.

The Keycloak Config CLI project does not claim a trademark for its own name. This listing is prepared by Docker. All
third-party product names, logos, and trademarks are the property of their respective owners and are used solely for
identification. Docker claims no interest in those marks, and no affiliation, sponsorship, or endorsement is implied.
