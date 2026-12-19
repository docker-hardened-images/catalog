## About OpenTelemetry telemetrygen

telemetrygen is the OpenTelemetry synthetic telemetry generator from the OpenTelemetry Collector Contrib project. It
sends traces, metrics and logs over OTLP, using gRPC or HTTP with optional TLS, to an OpenTelemetry Collector or any
OTLP endpoint, at a chosen count, rate, duration and number of workers, so you can smoke-test or load-test a telemetry
pipeline end to end. The runtime variants, including the runtime FIPS variants, run telemetrygen as the nonroot user
(UID 65532); the `dev` and `fips-dev` variants run as root. Official documentation:
https://github.com/open-telemetry/opentelemetry-collector-contrib/tree/main/cmd/telemetrygen

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

OpenTelemetry™ is a trademark of the Linux Foundation. All rights in the mark are reserved to the Linux Foundation. Any
use by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.
