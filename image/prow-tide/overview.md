## About Prow Tide

Tide is the merge automation of Prow, the Kubernetes project's CI system. It searches GitHub for pull requests that
match its configured queries and merges them through the GitHub API once their required status contexts pass against the
current base branch. When none is ready to merge, it can test several eligible pull requests that still need results
together, by creating a batch ProwJob resource in Kubernetes for other Prow components to run.

This image runs the tide binary from upstream's entrypoint path, `/ko-app/tide`, together with the `git` it uses to
check out pull requests, on Debian 13 and Alpine 3.24 for `linux/amd64` and `linux/arm64`. Runtime variants run as UID
65532 and include the minimal `/bin/sh` that git needs; dev variants run as root and add Bash and a package manager.
With a read-only root filesystem, default batch operation needs writable `/var/tmp` and `/tmp`. Optional flags need more
mounts writable by UID 65532: `/home/nonroot` for `--cookiefile`, the parent directory of a local `--history-uri` or
`--status-path`, the directory given to `--cache-dir-base`, and `/tmp` for `--profile-memory-usage`. FIPS variants on
Debian 13 and Alpine 3.24 build tide with the Go Cryptographic Module (CMVP #5247), which handles tide's own
cryptography, and run git's HTTPS transport on OpenSSL with the OpenSSL FIPS Provider (CMVP #4985). On Debian, git's
libcurl can also answer HTTP Digest (MD5), NTLM and Kerberos authentication outside the provider, as in other Debian
FIPS images with git. Git's SHA-1 object hashing identifies content rather than protecting it, and is outside the FIPS
claim. The Go module's security policy lists Alpine 3.24 as a vendor-affirmed, not tested, environment. The OpenSSL
provider's certificate lists neither Debian 13 nor Alpine 3.24: its tested Linux environments are Ubuntu 22.04.1 and
Debian 11.5 on x86_64. For more information, see the [Prow repository](https://github.com/kubernetes-sigs/prow) and the
[tide documentation](https://docs.prow.k8s.io/docs/components/core/tide/).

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
