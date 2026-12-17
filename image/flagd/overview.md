## About flagd

flagd is a feature flag evaluation daemon for the [OpenFeature®](https://openfeature.dev) standard. It loads flag
definitions from files, URLs, Kubernetes resources, and cloud storage, and serves evaluations to OpenFeature SDKs over
gRPC, Connect, HTTP/JSON, and OFREP. Running flagd as a separate service keeps flag rules out of your application code.

This hardened image is built from the official [open-feature/flagd](https://github.com/open-feature/flagd) source. Full
configuration and advanced topics are documented at [flagd.dev](https://flagd.dev).

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

OpenFeature® is a registered trademark of The Linux Foundation. All rights in the mark are reserved to The Linux
Foundation. Any use by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or
affiliation.
