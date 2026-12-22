## About Nessie GC

Nessie GC is the command-line garbage collector for Project Nessie, a transactional catalog for data lakes with Git-like
semantics. It identifies the content that is still live across the commits of every Nessie reference, then deletes the
files in your Apache Iceberg tables' object storage that no live content references. It keeps its live-content sets in a
JDBC database such as PostgreSQL, or in memory for single runs, and works with S3, Google Cloud Storage and Azure Data
Lake Storage.

For more information, see the [official documentation](https://projectnessie.org/nessie-latest/gc/) and
[GitHub repository](https://github.com/projectnessie/nessie).

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Apache® and Apache Iceberg™ are either registered trademarks or trademarks of The Apache Software Foundation in the
United States and/or other countries. Any use by Docker is for referential purposes only and does not indicate
sponsorship, endorsement, or affiliation.

This listing is prepared by Docker. All third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
