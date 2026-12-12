## About ACK KMS Controller

The ACK KMS controller is the AWS Controllers for Kubernetes (ACK) service controller for AWS Key Management Service
(AWS KMS). It runs in a Kubernetes cluster and manages KMS keys, aliases, and grants, which are defined as
`kms.services.k8s.aws` custom resources, by reconciling them through the KMS API. Use it to create and manage encryption
keys declaratively from Kubernetes manifests and GitOps tooling.

For more information, see the [ACK documentation](https://aws-controllers-k8s.github.io/community/) and the
[kms-controller repository](https://github.com/aws-controllers-k8s/kms-controller).

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Amazon Web Services, AWS, AWS Key Management Service, and AWS KMS are trademarks of Amazon.com, Inc. or its affiliates.
Kubernetes® is a registered trademark of The Linux Foundation. All rights in these marks are reserved to their
respective owners. This image packages the open-source AWS Controllers for Kubernetes (ACK) KMS controller. Any use by
Docker is for referential purposes only, to describe compatibility, and does not indicate sponsorship, endorsement, or
affiliation.
