## About ClickHouse Backup

ClickHouse Backup is an open-source tool from Altinity for backing up and restoring ClickHouse databases and tables. It
stores backups on local disk or in cloud object storage such as Amazon S3, and it can run as a REST API server.

This hardened image is built from the official
[Altinity/clickhouse-backup](https://github.com/Altinity/clickhouse-backup) source and runs as a non-root user. FIPS
variants are available for environments that require FIPS 140 validated cryptography.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

ClickHouse is a trademark of ClickHouse, Inc. All rights in the mark are reserved to ClickHouse, Inc. Any use by Docker
is for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.
