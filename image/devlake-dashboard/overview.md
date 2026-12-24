## About Apache DevLake Dashboard

Apache DevLake collects engineering data from Git hosts, issue trackers and CI/CD tools and turns it into metrics such
as DORA. The DevLake Dashboard image is the Grafana front end of a DevLake deployment: at startup it connects Grafana to
DevLake's MySQL or PostgreSQL database and provisions DevLake's dashboards, served under the `/grafana` path.

For more details, visit https://devlake.apache.org/.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Apache®, Apache DevLake, and DevLake are either registered trademarks or trademarks of the Apache Software Foundation in
the United States and/or other countries. All rights in those marks are reserved to the Apache Software Foundation. Any
use by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.

Grafana® is a trademark of Raintank, Inc. dba Grafana Labs. All rights in the mark are reserved to Raintank, Inc. dba
Grafana Labs. Any use by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or
affiliation.
