## About Virt Template Controller

The Virt Template Controller is the controller of [virt-template](https://github.com/kubevirt/virt-template), a KubeVirt
add-on for virtual machine templates. It reconciles `VirtualMachineTemplate` and `VirtualMachineTemplateRequest`
resources in the `template.kubevirt.io` API group, and validates templates through an admission webhook, so that users
can create KubeVirt virtual machines from reusable, parameterized templates.

KubeVirt 1.8 and later deploy the controller through virt-operator when virt-template is enabled. This image ships the
0.1, 0.2, and 0.3 release lines, which match KubeVirt 1.8, 1.9, and 1.10, on Debian 13 and Alpine 3.24, with runtime,
dev, and FIPS variants.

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

This listing is prepared by Docker. Other third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
