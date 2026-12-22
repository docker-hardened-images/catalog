## About Ingress NGINX Controller

Ingress NGINX Controller is a Kubernetes ingress controller that uses NGINX, extended with Lua (via
`nginx-mod-http-lua`), as a reverse proxy and load balancer. It watches Kubernetes Ingress resources and dynamically
reconfigures NGINX to route external HTTP/HTTPS traffic to backend Services, using Lua-based dynamic reconfiguration to
apply most changes without reloading the NGINX master process.

This image tracks the `rancher/ingress-nginx` fork, a SUSE/Rancher-maintained fork of the original
`kubernetes/ingress-nginx` project (a Kubernetes SIG subproject). The canonical `kubernetes/ingress-nginx` project
posted a retirement notice: best-effort maintenance ended in March 2026, and no further releases, bugfixes, or security
fixes will be published. This image tracks the Rancher fork instead, which continues to receive CVE backports.

Upstream repository: https://github.com/rancher/ingress-nginx

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Kubernetes® is a trademark of the Linux Foundation. All rights in the mark are reserved to the Linux Foundation. Any use
by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.

NGINX® is a trademark of F5, Inc. All rights in the mark are reserved to F5, Inc. Any use by Docker is for referential
purposes only and does not indicate sponsorship, endorsement, or affiliation. For F5 trademark usage (including NGINX),
see: https://www.f5.com/company/policies/trademarks.
