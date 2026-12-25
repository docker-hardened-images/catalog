## About Cluster API Provider Azure

Cluster API Provider Azure (CAPZ) is the Cluster API infrastructure provider for Microsoft Azure. This image packages
its controller manager, which reconciles resources such as `AzureCluster`, `AzureMachine`, `AzureMachinePool`, and
`AzureManagedControlPlane` and creates the Azure infrastructure behind them, from virtual networks and load balancers to
virtual machines, scale sets, and AKS clusters.

The controller runs in a Cluster API management cluster alongside the core Cluster API controller, cert-manager, and
Azure Service Operator, and is usually installed with `clusterctl init --infrastructure azure`. For more details, see
https://capz.sigs.k8s.io/.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Kubernetes® is a registered trademark of The Linux Foundation. Cluster API is a Kubernetes sub-project, and its name and
artwork are made available under The Linux Foundation trademark usage guidelines. All rights in those marks are reserved
to The Linux Foundation. Microsoft® and Azure® are registered trademarks of Microsoft Corporation. All rights in the
marks are reserved to Microsoft Corporation. Any use by Docker is for referential purposes only and does not indicate
sponsorship, endorsement, or affiliation.
