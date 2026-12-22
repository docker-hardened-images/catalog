## About this Helm chart

This Docker Hardened Helm chart is built from the
[upstream Atlantis Helm chart](https://github.com/runatlantis/helm-charts/tree/main/charts/atlantis). It runs Atlantis
in a non-root StatefulSet with a read-only root filesystem and persistent storage for working data.

The chart uses the following Docker Hardened Image:

- `dhi/atlantis`

### About Atlantis

Atlantis automates Terraform plans and applies from pull requests. Teams can review changes before applying them and
enforce approval requirements through server-side repository configuration. Learn more at
[runatlantis.io](https://www.runatlantis.io).

## About Docker Hardened Images

Docker Hardened Images incorporate security best practices from the start. They include signed provenance, a software
bill of materials (SBOM), and vulnerability exploitability exchange (VEX) metadata.

## Trademarks

This listing is prepared by Docker. All third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
