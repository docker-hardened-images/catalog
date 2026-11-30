## About NGINX S3 Gateway

NGINX S3 Gateway is a working configuration of NGINX that acts as an authenticating and caching gateway for Amazon S3
and S3-compatible object storage. It lets clients read objects from a private bucket without holding S3 credentials: the
gateway signs each request with AWS Signature Version 4 or 2, caches responses on local disk, and can list a bucket's
contents, serve static sites, and answer CORS preflight requests.

The gateway is configured through environment variables and runs on NGINX with the njs module.

For more details, visit https://github.com/nginx/nginx-s3-gateway.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

NGINX® is a registered trademark of F5, Inc. All rights in the mark are reserved to F5, Inc. Any use by Docker is for
referential purposes only and does not indicate sponsorship, endorsement, or affiliation.

For F5 trademark usage (including NGINX), see: https://www.f5.com/company/policies/trademarks
