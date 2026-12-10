## About syslog-ng

syslog-ng Open Source Edition is a log management daemon that collects messages over syslog on UDP, TCP and TLS and from
files, then parses, filters, rewrites and routes them to files, databases, message queues and HTTP endpoints. This image
runs it as a central log server with a default configuration that receives syslog and writes it under `/var/log`, and it
includes the `syslog-ng-ctl`, `loggen`, `pdbtool` and `persist-tool` tools. The FIPS variants ship a reduced module set
without the `http()`, `sql()` and `python()` modules.

For the full configuration reference, see the [syslog-ng documentation](https://syslog-ng.github.io/).

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

syslog-ng® is a registered trademark of One Identity LLC. All rights in the mark are reserved to One Identity LLC. Any
use by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.
