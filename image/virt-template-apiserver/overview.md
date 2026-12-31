## About Virt Template API Server

The Virt Template API Server is a component of [virt-template](https://github.com/kubevirt/virt-template), a KubeVirt
add-on that adds reusable, parameterized VirtualMachineTemplates to Kubernetes. It is an aggregated API server that
serves the `process` and `create` subresources of VirtualMachineTemplates: `process` renders a template with your
parameters into a VirtualMachine, and `create` also creates that VirtualMachine in the cluster.

The API server runs next to the virt-template controller and is deployed by KubeVirt's virt-operator or by the
virt-template release manifest. For more details, see https://github.com/kubevirt/virt-template.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

KubeVirt™ is a trademark of the Linux Foundation. All rights in the mark are reserved to the Linux Foundation. Any use
by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.

Kubernetes® is a trademark of the Linux Foundation. All rights in the mark are reserved to the Linux Foundation. Any use
by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.
