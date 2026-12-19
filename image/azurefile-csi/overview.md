## About Azure File CSI Driver

The Azure File CSI driver is the Container Storage Interface implementation for Azure Files, maintained by the
Kubernetes SIG community under the driver name `file.csi.azure.com`. It lets Kubernetes provision, mount, snapshot,
clone and resize Azure file shares over SMB and NFS for workloads running on AKS or self-managed clusters on Azure. The
same image runs the CSI controller plugin, the CSI node plugin, the node init container that installs `azurefile-proxy`,
and the `azfilesrefresh` sidecar that renews Kerberos tickets for managed-identity SMB mounts.

For more details, see https://github.com/kubernetes-sigs/azurefile-csi-driver.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Kubernetes is a registered trademark of The Linux Foundation. Microsoft and Azure are trademarks of the Microsoft group
of companies. All rights in those marks are reserved to their respective owners. Any use by Docker is for referential
purposes only and does not indicate sponsorship, endorsement, or affiliation.
