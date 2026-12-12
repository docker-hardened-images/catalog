## About Azure Workload Identity Webhook

Azure Workload Identity lets Kubernetes workloads authenticate to Microsoft Entra ID and Azure services by federating
their Kubernetes service account tokens, without storing secrets in the cluster. Its mutating admission webhook watches
for pods labeled `azure.workload.identity/use: "true"` and injects the `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`,
`AZURE_FEDERATED_TOKEN_FILE` and `AZURE_AUTHORITY_HOST` environment variables, along with a projected service account
token volume, so Azure SDKs inside the pod can exchange that token for an Entra access token.

The webhook runs as a Deployment inside the cluster, usually installed with the project's `workload-identity-webhook`
Helm chart. The project is documented at https://azure.github.io/azure-workload-identity/docs/.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Microsoft®, Azure®, and Microsoft Entra are trademarks of the Microsoft group of companies. Kubernetes® is a registered
trademark of The Linux Foundation. All rights in those marks are reserved to their respective owners. Any use by Docker
is for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.
