## About Icinga Web 2

Icinga Web 2 is the web interface of the Icinga monitoring stack: it shows the hosts and services that Icinga 2
monitors, and its modules add configuration management with Icinga Director, certificate monitoring, reporting, and
more. The upstream project is [Icinga/icingaweb2](https://github.com/Icinga/icingaweb2), licensed under
GPL-3.0-or-later.

This image serves Icinga Web 2 with nginx and PHP-FPM on port 8080, ships the module set of the official
`icinga/icingaweb2` image, and configures itself from environment variables. It stores its configuration under `/data`
and needs a separate MySQL, MariaDB, or PostgreSQL database.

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

This listing is prepared by Docker. All other third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
