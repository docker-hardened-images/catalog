## About ACK S3 Controller

The AWS Controllers for Kubernetes (ACK) S3 controller is a Kubernetes operator that manages Amazon S3 buckets as
Kubernetes custom resources. It reconciles `Bucket` resources in the `s3.services.k8s.aws/v1alpha1` API group against
the Amazon S3 API, including versioning, encryption, public access blocks, lifecycle rules, replication, policies, and
tags. The upstream project and its documentation are at
[github.com/aws-controllers-k8s/s3-controller](https://github.com/aws-controllers-k8s/s3-controller).

The image contains the upstream controller binary, `/bin/controller`, on a minimal runtime base. It runs as a nonroot
user and is deployed into a cluster with the upstream Helm chart, which installs the custom resource definitions and the
controller Deployment.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Kubernetes® is a registered trademark of The Linux Foundation in the United States and other countries. Amazon Simple
Storage Service (Amazon S3) and Amazon Web Services (AWS) are trademarks of Amazon.com, Inc. or its affiliates. Docker's
use is for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.

This listing is prepared by Docker. Other third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
