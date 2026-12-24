## About Kubewatch

Kubewatch is a Kubernetes watcher that publishes notifications when cluster resources change. It watches the resources
you select, such as Pods, Deployments, Services, ConfigMaps, and custom resources, and sends a message for each create,
update, or delete event to a handler such as Slack, Microsoft Teams, Mattermost, Flock, Lark, SMTP email, CloudEvents,
or a generic webhook.

Kubewatch runs inside the cluster with a service account, or outside it with a kubeconfig, and exposes Prometheus
metrics about the events it observes. The project is documented at https://github.com/robusta-dev/kubewatch.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

This listing is prepared by Docker. All third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.

Kubernetes® is a trademark of the Linux Foundation. All rights in the mark are reserved to the Linux Foundation. Any use
by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.
