## About KServe Models Web App

The KServe Models Web App is the web UI and API for managing KServe inference resources in Kubernetes namespaces. Users
create, inspect, edit, and delete `InferenceService` and `InferenceGraph` resources, and follow an InferenceService's
status, events, and logs. It is upstream's Models Web App from the
[kserve/models-web-app](https://github.com/kserve/models-web-app) project, a Flask backend served by gunicorn with an
Angular frontend, and it runs inside Kubeflow or next to a standalone KServe installation.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

KubeFlow® is a registered trademark of The Linux Foundation. Kubernetes® is a registered trademark of The Linux
Foundation. All rights in these marks are reserved to The Linux Foundation. Any use by Docker is for referential
purposes only and does not indicate sponsorship, endorsement, or affiliation.

This listing is prepared by Docker. Other third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
