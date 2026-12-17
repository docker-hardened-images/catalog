## About K8s PVC Tagger

k8s-pvc-tagger is a Kubernetes controller that watches PersistentVolumeClaims and copies tags onto the cloud volume
behind each claim: AWS EBS, EFS, and FSx volumes, Google Cloud persistent disk labels, and Azure disk tags. Tags come
from a PVC annotation, from default tags set on the controller, or from selected PVC labels and annotations. This lets
teams track cost and ownership of dynamically provisioned storage without tagging volumes by hand.

Annotations, flags, and the cloud permissions the controller needs are documented at
https://github.com/mtougeron/k8s-pvc-tagger.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

This listing is prepared by Docker. All third-party product names, logos, and trademarks are the property of their
respective owners and are used solely for identification. Docker claims no interest in those marks, and no affiliation,
sponsorship, or endorsement is implied.
