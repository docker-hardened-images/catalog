## About Playwright MCP Server

The Playwright MCP server is a [Model Context Protocol](https://modelcontextprotocol.io/) server for
[Playwright](https://playwright.dev), published by Microsoft. It lets MCP clients such as Claude Desktop, Cursor, and VS
Code drive a real browser through structured accessibility snapshots instead of screenshots, so the model can navigate
pages, click, type, fill forms, and read page content without a vision model.

The server speaks the stdio transport used by desktop MCP clients and, when started with `--port`, a streamable HTTP
transport for long-lived or remote deployments. This image runs Chromium in headless mode.

For more details, visit https://github.com/microsoft/playwright-mcp.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Microsoft® is a registered trademark of Microsoft Corporation. All rights in that mark are reserved to Microsoft
Corporation, and all other product names are the property of their respective owners. Any use by Docker is for
referential purposes only and does not indicate sponsorship, endorsement, or affiliation.
