## About this Helm chart

This Docker Hardened Helm chart is based on the upstream
[Cluster Manager Helm chart](https://github.com/open-cluster-management-io/ocm/tree/main/deploy/cluster-manager/chart/cluster-manager).
It installs the Open Cluster Management hub. The registration operator reconciles the hub's registration, work,
placement, and add-on management workloads. Managed-cluster agents are installed separately.

The chart uses the following Docker Hardened Images:

- `dhi/registration-operator`
- `dhi/open-cluster-management-registration`
- `dhi/open-cluster-management-work`
- `dhi/open-cluster-management-placement`
- `dhi/open-cluster-management-addon-manager`

### About Open Cluster Management

[Open Cluster Management](https://open-cluster-management.io/) coordinates Kubernetes clusters across data centers and
cloud providers. A central hub registers clusters, selects placement targets, distributes work, and manages add-ons.

## About Docker Hardened Images

Docker Hardened Images provide a foundation for containerized workloads with security best practices built in. They
include signed provenance, Software Bills of Materials (SBOMs), and Vulnerability Exploitability eXchange (VEX)
metadata.

## Trademarks

This listing is prepared by Docker. All third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
