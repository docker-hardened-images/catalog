## About Retina Agent

Retina is a cloud-agnostic, open-source Kubernetes network observability platform from Microsoft, built on eBPF. The
Retina agent runs on every Linux node as a DaemonSet: it collects network metrics and flows from the host kernel,
exposes them for Prometheus to scrape, and runs the on-demand packet captures requested through the Retina CLI or
Capture resources.

Installation, configuration, metrics, and capture documentation are at https://retina.sh/, and the source code is at
https://github.com/microsoft/retina.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Microsoft® is a registered trademark of Microsoft Corporation. Kubernetes® is a registered trademark of The Linux
Foundation. All rights in the marks are reserved to their respective owners. All other third-party product names, logos,
and trademarks are the property of their respective owners and are used solely for identification. Any use by Docker is
for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.
