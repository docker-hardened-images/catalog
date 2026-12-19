## About prom-label-proxy

prom-label-proxy enforces a label value on requests to the Prometheus, Thanos and Alertmanager HTTP APIs. It injects the
label matcher into PromQL queries and series selectors, filters rules and alerts responses, and restricts the
Alertmanager silence and alert operations it supports. It is a building block for multi-tenant access to a shared
Prometheus, Thanos or Alertmanager.

The proxy does not authenticate or authorize callers; it enforces whatever label value a request carries. Tenant
isolation also needs a front end, such as kube-rbac-proxy, that authenticates each caller, authorizes or sets the tenant
value, and is the only path to the proxy's listener.

Flag reference, enforced API endpoints and deployment patterns are documented in the upstream project at
https://github.com/prometheus-community/prom-label-proxy.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Prometheus® is a registered trademark of The Linux Foundation. All rights in the mark are reserved to The Linux
Foundation. Any use by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or
affiliation.
