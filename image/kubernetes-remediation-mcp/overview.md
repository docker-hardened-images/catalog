## About Kubernetes Remediation MCP

Kubernetes Remediation MCP is Robusta's Model Context Protocol (MCP) server for HolmesGPT. It runs as a pod in the
cluster and lets the HolmesGPT agent diagnose and fix problems with `kubectl`, using the pod's ServiceAccount: it reads
files and processes in containers, runs short-lived diagnostic pods, and applies changes such as restarts, scaling, and
node cordons.

Read-only and data-gathering tools, including the short-lived diagnostic pods, run without approval inside allowlists
the server enforces. Changes such as restarts, scaling, and cordons go through a single tool that HolmesGPT holds for
human approval. See the
[upstream documentation](https://github.com/robusta-dev/holmes-mcp-integrations/tree/master/servers/kubernetes-remediation)
for details.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Kubernetes® is a registered trademark of The Linux Foundation. All rights in the mark are reserved to The Linux
Foundation. All other third-party product names, logos, and trademarks are the property of their respective owners and
are used solely for identification. Any use by Docker is for referential purposes only and does not indicate
sponsorship, endorsement, or affiliation.
