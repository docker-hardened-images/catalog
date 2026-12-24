## About AWS Controllers for Kubernetes CloudWatch Logs Controller

The AWS Controllers for Kubernetes (ACK) CloudWatch Logs controller is the ACK service controller for Amazon CloudWatch
Logs. It runs in a Kubernetes cluster and reconciles CloudWatch Logs log groups, resource policies, and log deliveries,
which are defined as `cloudwatchlogs.services.k8s.aws` custom resources, with AWS. Use it to manage log groups,
retention, and log delivery declaratively from Kubernetes manifests and GitOps tooling.

For more information, see the [ACK documentation](https://aws-controllers-k8s.github.io/community/) and the
[cloudwatchlogs-controller repository](https://github.com/aws-controllers-k8s/cloudwatchlogs-controller).

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Amazon Web Services, AWS, Amazon CloudWatch, and CloudWatch are trademarks of Amazon.com, Inc. or its affiliates.
Kubernetes® is a registered trademark of The Linux Foundation. All rights in these marks are reserved to their
respective owners. This image packages the open-source AWS Controllers for Kubernetes (ACK) CloudWatch Logs controller,
an independent project. Any use by Docker is for referential purposes only, to describe compatibility, and does not
indicate sponsorship, endorsement, or affiliation.
