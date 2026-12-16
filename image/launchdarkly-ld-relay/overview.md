## About LaunchDarkly Relay Proxy

LaunchDarkly Relay Proxy keeps a single connection to LaunchDarkly for your environments and serves flag data to the
LaunchDarkly SDKs running in your network, so application instances don't each open their own connection to
LaunchDarkly.

This image provides upstream Relay Proxy in lines 9.3, 9.2, 9.1, 9.0 and 8.16 to 8.23, on Alpine and Debian, with
runtime, dev and FIPS variants. Diagnostic and usage events are not sent. For configuration reference and release notes,
see the [upstream project](https://github.com/launchdarkly/ld-relay).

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
