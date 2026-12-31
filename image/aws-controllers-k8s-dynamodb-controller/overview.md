## About AWS Controllers for Kubernetes DynamoDB Controller

The AWS Controllers for Kubernetes (ACK) DynamoDB controller is the ACK service controller for Amazon DynamoDB. It runs
in a Kubernetes cluster and reconciles DynamoDB tables, global tables, and backups, which are defined as
`dynamodb.services.k8s.aws` custom resources, with AWS. Use it to manage DynamoDB tables declaratively from Kubernetes
manifests and GitOps tooling.

For more information, see the [ACK documentation](https://aws-controllers-k8s.github.io/community/) and the
[dynamodb-controller repository](https://github.com/aws-controllers-k8s/dynamodb-controller).

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Amazon Web Services, AWS, Amazon DynamoDB, and DynamoDB are trademarks of Amazon.com, Inc. or its affiliates.
Kubernetes® is a registered trademark of The Linux Foundation. All rights in these marks are reserved to their
respective owners. This image packages the open-source AWS Controllers for Kubernetes (ACK) DynamoDB controller, an
independent project. Any use by Docker is for referential purposes only, to describe compatibility, and does not
indicate sponsorship, endorsement, or affiliation.
