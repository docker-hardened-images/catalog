## About OpenBao Snapshot Agent

OpenBao Snapshot Agent is a job that backs up an OpenBao server that uses integrated (raft) storage. Each run logs in to
OpenBao with a JWT, saves a raft snapshot, uploads it to S3-compatible object storage with s3cmd, and can delete
snapshots older than a set number of days. It is typically scheduled as a Kubernetes CronJob. For more details, visit
https://github.com/openbao/openbao-snapshot-agent.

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
