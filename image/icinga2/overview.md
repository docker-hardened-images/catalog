## About Icinga 2

Icinga 2 is an open-source monitoring daemon. It schedules check plugins against hosts and services, sends
notifications, and serves a REST API and a TLS cluster protocol on port 5665 that connects masters, satellites and
agents.

This image runs the Icinga 2 daemon with the Monitoring Plugins and sets up a master or agent node from environment
variables on first start. It is the hardened stand-in for `docker.io/icinga/icinga2`. The documentation is at
https://icinga.com/docs/icinga-2/latest/, and the source is at https://github.com/Icinga/icinga2.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

This listing is prepared by Docker. All third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
