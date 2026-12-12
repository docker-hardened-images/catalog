## About Kubeflow code-server Python

Kubeflow code-server Python is the example notebook server image from the
[Kubeflow Notebooks](https://github.com/kubeflow/notebooks) project. It runs
[code-server](https://github.com/coder/code-server), Visual Studio Code in the browser, on port 8888 with a Conda Python
environment, the Kubeflow Pipelines SDK (`kfp`), `kubectl`, and the Python and Jupyter extensions.

This Docker Hardened Image is a drop-in replacement for upstream
`ghcr.io/kubeflow/kubeflow/notebook-servers/codeserver-python:v1.11.1`. It keeps the image contract Kubeflow Notebooks
expects: the `jovyan` user with UID 1000 and home `/home/jovyan`, an HTTP server on port 8888, and startup with an empty
volume mounted on the home directory. It ships runtime, dev, and FIPS variants.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Kubeflow® is a registered trademark of The Linux Foundation. All rights in the mark are reserved to The Linux
Foundation. Jupyter and other Jupyter word marks are trademarks of LF Charities, of which Project Jupyter is a part. All
rights in those marks are reserved to LF Charities. Any use by Docker is for referential purposes only and does not
indicate sponsorship, endorsement, or affiliation.

This listing is prepared by Docker. Other third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
