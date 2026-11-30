## About Kubeflow Volumes Web App

The Kubeflow Volumes Web App is the web UI and API that Kubeflow users open from the central dashboard to manage
PersistentVolumeClaims in their profile namespaces. Users create, list, and delete claims, and open a file browser on a
claim through a `PVCViewer` resource that the Kubeflow PVCViewer Controller runs. It is upstream's Volumes Web App from
the
[Kubeflow Notebooks project](https://github.com/kubeflow/notebooks/tree/notebooks-v1/components/crud-web-apps/volumes),
a Flask backend served by gunicorn with an Angular frontend.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

KubeFlow® is a registered trademark of The Linux Foundation in the United States and/or other countries. Docker's use is
for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.

This listing is prepared by Docker. Other third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
