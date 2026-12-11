## About KAI Resource Management Project Controller

KAI Resource Management is an open-source Kubernetes-native resource management layer for KAI Scheduler, adding
projects, departments, node pools, queues and workload placement at scale. KAI Scheduler is an open-source Kubernetes
scheduler for AI and GPU workloads.

The project controller is the KAI Resource Management component that turns `Project` and `Department` resources into KAI
Scheduler `Queue` resources, and creates the namespaces, RoleBindings and LimitRanges that belong to each project. It
also validates new and changed projects and departments with an admission webhook. For more information, see the
[KAI Resource Management repository](https://github.com/kai-scheduler/kai-resource-management).

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

KAI Scheduler is established as KAI Scheduler a Series of LF Projects, LLC. For its trademark policy, see
https://lfprojects.org/policies/. Kubernetes® is a registered trademark of The Linux Foundation. Any use by Docker is
for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.

This listing is prepared by Docker. All other third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
