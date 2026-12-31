## About OpenFeature Operator

OpenFeature Operator is a Kubernetes operator from the OpenFeature project that delivers feature flags to workloads
through flagd. It manages `FeatureFlag`, `FeatureFlagSource`, `Flagd`, and `InProcessConfiguration` custom resources,
injects a flagd sidecar into pods annotated with `openfeature.dev/enabled: "true"`, and validates feature flag
definitions against the flagd schema.

The operator is installed with the upstream Helm chart or release manifest, which use cert-manager for its webhook
certificates. Version 0.9.4 resolves flag sources across namespaces (GHSA-398h-7f66-3h4p), so read the multi-tenant
section of the guide before you run it on a cluster shared by tenants. For more details, see
https://openfeature.dev/docs/tutorials/ofo.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

OpenFeature® and Kubernetes® are registered trademarks of The Linux Foundation. All rights in the marks are reserved to
The Linux Foundation. Any use by Docker is for referential purposes only and does not indicate sponsorship, endorsement,
or affiliation.
