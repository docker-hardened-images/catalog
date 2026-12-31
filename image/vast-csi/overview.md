## About VAST CSI Driver

The VAST CSI driver is the Container Storage Interface implementation for the VAST Data Platform, registered under the
driver name `csi.vastdata.com`. It lets Kubernetes provision, mount, snapshot, clone and resize volumes on a VAST
cluster over NFS, and the same image also serves block volumes and the NFS client services sidecar that runs `rpcbind`,
`rpc.statd` and the other NFS client daemons on nodes that lack them.

FIPS variants route the driver's OpenSSL cryptography through the OpenSSL FIPS provider. The Alpine FIPS variants don't
include `tlshd`, the NFS-over-TLS handshake agent, so NFS over TLS on them relies on a `tlshd` that runs on the node,
outside the image's FIPS coverage.

For more details, see https://github.com/vast-data/vast-csi.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Kubernetes is a registered trademark of The Linux Foundation. All rights in the mark are reserved to The Linux
Foundation. Any use by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or
affiliation.

This listing is prepared by Docker. All third-party product names, logos, and trademarks, including VAST and VAST Data,
are the property of their respective owners and are used solely for identification. Docker claims no interest in those
marks, and no affiliation, sponsorship, or endorsement is implied.
