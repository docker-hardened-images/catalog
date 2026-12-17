## About sbt

sbt is the interactive build tool for Scala and Java projects. It compiles, tests, runs, and packages code, resolves
dependencies from Maven repositories, and keeps builds incremental through its interactive shell and build server.

This image is named `scala-sbt` after the upstream `sbtscala/scala-sbt` repository, but it does not bundle Scala. It
ships the sbt 1 or sbt 2 launcher on an Eclipse Temurin JDK, and sbt downloads the Scala version and libraries that each
project declares the first time the project builds.

For more details, visit https://www.scala-sbt.org.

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
