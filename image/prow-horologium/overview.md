## About Prow Horologium

Horologium is the periodic job scheduler of Prow, the Kubernetes project's CI system. On every tick it reads Prow's
configuration and job configuration, and for each periodic job whose interval has elapsed or whose cron schedule has
fired, and whose previous run has finished, it creates a ProwJob resource in Kubernetes for other Prow components to
run.

This image runs the horologium binary from upstream's entrypoint path, `/ko-app/horologium`, on Debian 13 and Alpine
3.24 for `linux/amd64` and `linux/arm64`. Dev variants add a shell and a package manager, and FIPS variants build
horologium with the Go Cryptographic Module (CMVP #5247) and add the OpenSSL FIPS Provider (CMVP #4985). The Go module's
security policy lists Alpine 3.24 and Debian 13 as vendor-affirmed, not tested, environments. The OpenSSL provider's
certificate lists neither: its tested Linux environments are Ubuntu 22.04.1 and Debian 11.5 on x86_64. Horologium itself
does not use OpenSSL. For more information, see the [Prow repository](https://github.com/kubernetes-sigs/prow) and the
[horologium documentation](https://docs.prow.k8s.io/docs/components/core/horologium/).

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Kubernetes® is a registered trademark of The Linux Foundation. Any use by Docker is for referential purposes only and
does not indicate sponsorship, endorsement, or affiliation.

This listing is prepared by Docker. All other third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
