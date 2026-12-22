## About MongoDB Search

[MongoDB Search](https://github.com/mongodb/mongot) adds full-text search and vector search to MongoDB Community replica
sets. Its server, `mongot`, syncs data from mongod, builds Lucene-based search indexes, and runs the `$search`,
`$searchMeta`, and `$vectorSearch` aggregation stages that mongod forwards to it. This image runs mongot on a hardened
Java runtime and can replace the upstream `mongodb/mongodb-community-search` image, including in deployments managed by
the MongoDB Kubernetes operator. For more details, see the
[MongoDB Search documentation](https://www.mongodb.com/docs/search/self-managed/current/).

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

MongoDB®, Mongo®, and the leaf logo are registered trademarks of MongoDB, Inc. All rights in the mark are reserved to
MongoDB, Inc. Any use by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or
affiliation. See MongoDB's [trademark usage guidelines](https://www.mongodb.com/legal/trademark-usage-guidelines).
