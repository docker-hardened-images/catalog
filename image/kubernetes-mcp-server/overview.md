## About Kubernetes MCP Server

Kubernetes MCP Server is a Model Context Protocol (MCP) server that lets AI assistants and agents inspect and manage
Kubernetes and OpenShift clusters. It's a native Go implementation that talks to the Kubernetes API directly, so it
doesn't need `kubectl` or `helm`. It uses the credentials from a kubeconfig or the pod's ServiceAccount.

The server provides tools for pods, generic resources, events, namespaces, and Helm releases. Optional toolsets cover
projects such as KubeVirt, Tekton, and Kiali. Configuration is TOML. It runs over stdio for local MCP clients or serves
Streamable HTTP for shared deployments. Read-only mode and toolset selection narrow what a client is offered, and
Kubernetes RBAC on the server's identity sets what it can actually do. See the
[upstream documentation](https://github.com/containers/kubernetes-mcp-server) for details.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Kubernetes® is a registered trademark of The Linux Foundation. Red Hat® and OpenShift® are trademarks of Red Hat, LLC,
registered in the United States and other countries. All other third-party product names, logos, and trademarks are the
property of their respective owners and are used solely for identification. Any use by Docker is for referential
purposes only and does not indicate sponsorship, endorsement, or affiliation.
