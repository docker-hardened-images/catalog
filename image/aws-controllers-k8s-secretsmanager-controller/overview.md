## About ACK Secrets Manager Controller

The ACK Secrets Manager controller is the AWS Controllers for Kubernetes (ACK) service controller for AWS Secrets
Manager. It runs in a Kubernetes cluster and manages Secrets Manager secrets, which are defined as
`secretsmanager.services.k8s.aws` `Secret` custom resources, by reconciling them through the Secrets Manager API. Use it
to create and update secrets in AWS from Kubernetes manifests and GitOps tooling, with the secret value read from a
Kubernetes Secret.

For more information, see the [ACK documentation](https://aws-controllers-k8s.github.io/community/) and the
[secretsmanager-controller repository](https://github.com/aws-controllers-k8s/secretsmanager-controller).

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Amazon Web Services, AWS, and AWS Secrets Manager are trademarks of Amazon.com, Inc. or its affiliates. Kubernetes® is a
registered trademark of The Linux Foundation. All rights in these marks are reserved to their respective owners. This
image packages the open-source AWS Controllers for Kubernetes (ACK) Secrets Manager controller. Any use by Docker is for
referential purposes only, to describe compatibility, and does not indicate sponsorship, endorsement, or affiliation.
