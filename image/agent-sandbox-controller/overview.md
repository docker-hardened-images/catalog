## About Agent Sandbox Controller

Agent Sandbox is a Kubernetes SIG Apps project for running isolated, stateful, singleton workloads, such as AI agent
runtimes and reinforcement learning environments. It adds a `Sandbox` custom resource: a single pod with a stable
identity, optional persistent storage and a managed lifecycle. The controller reconciles `Sandbox` resources and, with
its extensions enabled, `SandboxTemplate`, `SandboxClaim` and `SandboxWarmPool` resources for reusable templates and
pools of pre-warmed sandboxes.

The controller is deployed with the project's Helm chart or release manifests. The project is documented at
https://agent-sandbox.sigs.k8s.io.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Kubernetes® is a trademark of the Linux Foundation. All rights in the mark are reserved to the Linux Foundation. Any use
by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.
