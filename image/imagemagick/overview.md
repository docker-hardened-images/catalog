## About ImageMagick

ImageMagick is a software suite for creating, converting and editing raster images. This image runs its `magick`
command-line tool to convert between formats such as PNG, JPEG, WebP, TIFF, HEIC, AVIF and JPEG XL, to resize, crop,
compose and annotate images, and, in the non-FIPS variants, to rasterize PDF and PostScript documents.

The image is built for batch and pipeline image processing: arguments go straight to `magick`, and files are read from
and written to the working directory `/imgs`. The runtime variants, including FIPS runtime, run as a nonroot user, and
every variant enforces a restrictive security policy, so check the guide before migrating existing workflows. The
command-line reference is at https://imagemagick.org/script/command-line-processing.php, and the project is published at
https://imagemagick.org and https://github.com/ImageMagick/ImageMagick.

## About Docker Hardened Images

Docker Hardened Images are built to meet the highest security and compliance standards. They provide a trusted
foundation for containerized workloads by incorporating security best practices from the start.

### Why use Docker Hardened Images?

These images are published with near-zero known CVEs, include signed provenance, and come with a complete Software Bill
of Materials (SBOM) and VEX metadata. They're designed to secure your software supply chain while fitting seamlessly
into existing Docker workflows.

## Trademarks

ImageMagick® is a registered trademark of ImageMagick Studio LLC. All rights in the mark are reserved to ImageMagick
Studio LLC. Any use by Docker is for referential purposes only and does not indicate sponsorship, endorsement, or
affiliation.
