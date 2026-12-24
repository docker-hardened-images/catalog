## About Eraser Manager

Eraser removes non-running and vulnerable images from the nodes of a Kubernetes cluster. The Eraser manager is its
controller: it watches `ImageList` resources and schedules the remover, collector, and scanner pods that find, check,
and delete images on eligible nodes, and those components are separate images that are not part of this image.

Eraser is a Cloud Native Computing Foundation (CNCF) sandbox project; see the
[Eraser documentation](https://eraser-dev.github.io/eraser/) and the
[Eraser repository](https://github.com/eraser-dev/eraser).

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Eraser™ is a trademark of The Linux Foundation. Kubernetes® is a registered trademark of The Linux Foundation. All
rights in the marks are reserved to The Linux Foundation. Any use by Docker is for referential purposes only and does
not indicate sponsorship, endorsement, or affiliation.

This listing is prepared by Docker. All other third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
