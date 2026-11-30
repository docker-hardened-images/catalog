## About KEDA HTTP Add-on Operator

The KEDA HTTP Add-on lets Kubernetes users scale their HTTP servers up and down, including to and from zero, based on
incoming HTTP traffic. The operator is the add-on's controller: it watches the `InterceptorRoute` and `HTTPScaledObject`
resources that describe each routed workload, reports whether a route is ready, and creates the KEDA `ScaledObject` that
points KEDA at the add-on's scaler.

The operator runs alongside the add-on's interceptor and scaler, which the add-on's Helm chart deploys together. The
project is documented at https://keda.sh/http-add-on/.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

KEDA is a trademark of the Linux Foundation. All rights in the mark are reserved to the Linux Foundation. Any use by
Docker is for referential purposes only and does not indicate sponsorship, endorsement, or affiliation. Kubernetes is a
trademark of the Linux Foundation. All rights in the mark are reserved to the Linux Foundation. Any use by Docker is for
referential purposes only and does not indicate sponsorship, endorsement, or affiliation.
