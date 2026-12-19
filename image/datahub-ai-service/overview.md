## About DataHub AI Service

The DataHub AI service is the open-source, Apache-2.0 licensed DataHub component that serves DataHub's MCP tools over
streamable HTTP, so AI agents and IDEs can search and manage metadata in a DataHub instance. When DataHub authentication
is on, it acts as each caller with their own personal access token. The image also includes `datahub-mcp-stdio`, which
serves the same tools to one user over stdio, and the `datahub` CLI, and the service exposes Prometheus metrics at
`/metrics`. This image comes in runtime and dev variants on Debian and Alpine. Project documentation is at
<https://docs.datahub.com/>.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

DataHub™ is a trademark of the DataHub Project (https://github.com/datahub-project), maintained by Acryl Data, Inc. All
rights in the mark are reserved to their respective owners. Any use by Docker is for referential purposes only and does
not indicate sponsorship, endorsement, or affiliation.
