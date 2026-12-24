## About Cluster API Provider AWS Controller

Cluster API Provider AWS (CAPA) is the Cluster API infrastructure provider for Amazon Web Services. This image packages
the CAPA controller manager, which reconciles `AWSCluster`, `AWSMachine`, `AWSManagedControlPlane` (Amazon EKS), and
ROSA resources into AWS infrastructure such as VPCs, subnets, load balancers, and EC2 instances.

The controller runs inside a Cluster API management cluster, next to the core Cluster API controller, and is usually
installed with `clusterctl init`, with the provider version pinned and an image override that points clusterctl at this
image (see the guide). It serves admission webhooks (port 9443), health probes (port 9440), and a diagnostics and
metrics endpoint (port 8443). For more details, see https://cluster-api-aws.sigs.k8s.io/.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Amazon Web Services, AWS, and the AWS logo are trademarks or registered trademarks of Amazon.com, Inc. or its
affiliates. Kubernetes® is a registered trademark of The Linux Foundation. Cluster API is a Kubernetes sub-project, and
its name is made available under The Linux Foundation trademark usage guidelines. Any use by Docker is for referential
purposes only and does not indicate sponsorship, endorsement, or affiliation.
