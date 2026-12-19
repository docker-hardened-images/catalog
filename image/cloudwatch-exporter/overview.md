## About Prometheus CloudWatch Exporter

The [Prometheus CloudWatch Exporter](https://github.com/prometheus/cloudwatch_exporter) exposes Amazon CloudWatch
metrics in the Prometheus format, so you can scrape metrics for AWS services such as Elastic Load Balancing, Amazon EC2,
Amazon RDS, and Amazon DynamoDB alongside the rest of your monitoring. You list the CloudWatch namespaces, metrics,
dimensions, and statistics to export in a YAML configuration file, and the exporter retrieves them through the
CloudWatch API when Prometheus scrapes it. The exporter is a Java application that authenticates with the standard AWS
SDK credential sources and can assume IAM roles for cross-account metrics.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Prometheus® is a registered trademark of The Linux Foundation. All rights in the mark are reserved to The Linux
Foundation. Amazon Web Services, AWS, Amazon CloudWatch, and the AWS logo are trademarks of Amazon.com, Inc. or its
affiliates. All rights in these marks are reserved to their respective owners. Any use by Docker is for referential
purposes only and does not indicate sponsorship, endorsement, or affiliation.
