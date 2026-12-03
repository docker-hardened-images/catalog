## About Flowable REST

Flowable REST runs the open source Flowable BPMN, CMMN and DMN engines, together with the identity, app, event registry
and external worker APIs, as a Spring Boot application behind a REST API. Applications use it to deploy process, case
and decision models and to start, query and complete their instances over HTTP, with the engine data stored in an
embedded H2 database for evaluation or in PostgreSQL for production. This image replaces the `flowable/flowable-rest`
image and keeps its entrypoint, port and configuration properties.

For more information, see the [Flowable project](https://www.flowable.org/) and the
[Flowable REST API documentation](https://www.flowable.com/open-source/docs/bpmn/ch14-REST).

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

Flowable® is a registered trademark of Flowable AG. All rights in the mark are reserved to Flowable AG. Any use by
Docker is for referential purposes only and does not indicate sponsorship, endorsement, or affiliation.
