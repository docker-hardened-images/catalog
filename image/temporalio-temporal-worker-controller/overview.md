## About Temporal Worker Controller

Temporal Worker Controller is a Kubernetes operator that deploys Temporal workers safely with Temporal Worker
Versioning. You describe a worker in a `WorkerDeployment` custom resource, and when you change its pod template, the
controller starts a new versioned Deployment next to the old one, registers the version with Temporal, and shifts new
and auto-upgrading workflows to it with a `Manual`, `AllAtOnce`, or `Progressive` rollout, while pinned workflows finish
on the version they started on. It connects to Temporal Cloud or a self-hosted Temporal server through a `Connection`
resource that uses mutual TLS or an API key, scales down and deletes drained versions, and runs a validating admission
webhook for `WorkerResourceTemplate` resources, which attach objects such as HorizontalPodAutoscalers to each version.
For more information, see the
[Temporal Worker Controller repository](https://github.com/temporalio/temporal-worker-controller).

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Temporal™ is a trademark of Temporal Technologies, Inc. All rights in the mark are reserved to Temporal Technologies,
Inc. Any use by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.

Kubernetes® is a registered trademark of The Linux Foundation. Any use by Docker is for referential purposes only and
does not indicate sponsorship, endorsement, or affiliation.

This listing is prepared by Docker. All other third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
