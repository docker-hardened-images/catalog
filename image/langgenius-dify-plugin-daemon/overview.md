## About Dify Plugin Daemon

The Dify Plugin Daemon is the plugin runtime of the Dify LLM application platform. It installs, verifies and runs Dify
plugins, giving each Python plugin its own virtual environment, and serves the plugin management API that Dify's API
calls. It keeps its state in PostgreSQL and Redis.

This Docker Hardened Image replaces the upstream `langgenius/dify-plugin-daemon` `-local` image and includes the
`dify-plugin` command-line tool for database migration, plugin packaging and signing. The project is published at
https://github.com/langgenius/dify-plugin-daemon.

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
