## About this Helm chart

This Docker Hardened Helm chart is based on the
[upstream SeaweedFS chart](https://github.com/seaweedfs/seaweedfs/tree/master/k8s/charts/seaweedfs). It deploys a
master, a volume server, and a filer with persistent volumes. The filer also serves the authenticated S3-compatible API.

The chart uses these Docker Hardened Images:

- `dhi/seaweedfs` for the master, volume server, and filer.
- `dhi/seaweedfs-cosi-driver` and `dhi/objectstorage-sidecar` for optional Kubernetes bucket provisioning with COSI.

### About SeaweedFS

SeaweedFS is a distributed file system for file and object storage. The master coordinates storage, volume servers store
object data, and the filer manages metadata and presents the S3-compatible gateway.

## About Docker Hardened Images

Docker Hardened Images provide a minimal, secure foundation for containerized workloads. They include signed provenance,
Software Bill of Materials (SBOM), and VEX metadata.

## Trademarks

This listing is prepared by Docker. All third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
