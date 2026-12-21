## About this Helm chart

This Docker Hardened Helm chart is built from the upstream
[Logging Operator Helm chart](https://github.com/kube-logging/logging-operator/tree/master/charts/logging-operator). It
installs the hardened controller and the upstream Logging API definitions. The controller creates log collection,
aggregation, and forwarding workloads when you apply pipeline custom resources; the Helm release does not create those
resources by default.

The following Docker Hardened Image is used in this Helm chart:

- `dhi/logging-operator`

### About Logging Operator

Logging Operator is a Kubernetes controller from the Kube Logging project. It uses custom resources to describe logging
configuration for a cluster and its namespaces. See the [upstream documentation](https://kube-logging.dev/) for the API.

## About Docker Hardened Images

Docker Hardened Images provide a trusted foundation for containerized workloads. They include signed provenance, a
Software Bill of Materials (SBOM), and VEX metadata.

## Trademarks

This listing is prepared by Docker. All third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
