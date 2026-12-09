## Prerequisites

All examples in this guide use the public image. If you’ve mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/<repository>:<tag>`
- Mirrored image: `<your-namespace>/dhi-<repository>:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start a Kubeflow Pipelines Metadata Writer instance

The Kubeflow Pipelines Metadata Writer is a component that records execution metadata for machine learning pipeline
runs. For standalone testing, you can run the metadata writer with the following command.

```
docker run --rm -it \
  -e METADATA_GRPC_SERVICE_HOST="localhost" \
  -e METADATA_GRPC_SERVICE_PORT="8080" \
  dhi.io/kubeflow-pipelines-metadata-writer:<tag>
```

The metadata writer requires `METADATA_GRPC_SERVICE_HOST` and `METADATA_GRPC_SERVICE_PORT` environment variables to
connect to the metadata gRPC service.

## Common Kubeflow Pipelines Metadata Writer use cases

### Deploy in Kubernetes with Kubeflow Pipelines

The metadata writer is typically deployed as part of a Kubeflow Pipelines installation in Kubernetes. First, follow the
[authentication instructions for DHI in Kubernetes](https://docs.docker.com/dhi/how-to/k8s/#authentication).

To deploy Kubeflow Pipelines with the hardened metadata writer image, install the default Kubeflow Pipelines deployment:

```
export PIPELINE_VERSION=2.5.0
kubectl apply -k "github.com/kubeflow/pipelines/manifests/kustomize/cluster-scoped-resources?ref=$PIPELINE_VERSION"
kubectl wait --for condition=established --timeout=60s crd/applications.app.k8s.io
kubectl apply -k "github.com/kubeflow/pipelines/manifests/kustomize/env/dev?ref=$PIPELINE_VERSION"
```

Then patch the deployment to use the Docker Hardened Image and configure authentication:

```
kubectl patch -n kubeflow serviceaccount kubeflow-pipelines-metadata-writer -p '{"imagePullSecrets": [{"name": "<secret name>"}]}'
kubectl patch -n kubeflow deployment.apps/metadata-writer --type=json -p '[{"op":"replace","path": "/spec/template/spec/containers/0/image","value":"dhi.io/kubeflow-pipelines-metadata-writer:'$PIPELINE_VERSION'"}]'
```

### Use in pipeline components

The metadata writer is typically referenced within Kubeflow Pipeline component specifications to record execution
metadata. Example usage in a pipeline component:

```python
from metadata_writer import metadata_writer

# Write execution metadata
metadata_writer.write_execution_metadata(
    execution_id="your-execution-id",
    artifacts={"output": "path/to/artifact"},
    parameters={"param1": "value1"}
)
```

### Use TLS for the metadata store connection

The metadata writer connects to the Kubernetes API over TLS. It connects to the metadata gRPC service without TLS unless
`METADATA_TLS_ENABLED` is set to `true`, `1` or `yes`. With TLS enabled, `CA_CERT_PATH` names the file that holds the CA
certificate of the metadata gRPC service. In FIPS variants, both TLS connections use the OpenSSL FIPS provider and only
the P-256, P-384 and P-521 key exchange groups, and a TLS 1.2 connection also needs the Extended Master Secret
extension. For example, the metadata writer refuses a metadata gRPC service that offers only the ChaCha20-Poly1305
cipher suite, only the X25519 key exchange, or TLS 1.2 without Extended Master Secret.

## Non-hardened images vs Docker Hardened Images

### Key differences

| Feature         | Docker Official Kubeflow Pipelines Metadata Writer | Docker Hardened Kubeflow Pipelines Metadata Writer  |
| --------------- | -------------------------------------------------- | --------------------------------------------------- |
| Security        | Standard base with common utilities                | Minimal, hardened base with security patches        |
| Shell access    | Full shell (bash/sh) available                     | No shell in runtime variants                        |
| Package manager | apt/apk available                                  | No package manager in runtime variants              |
| User            | Runs as root by default                            | Runs as nonroot user                                |
| Attack surface  | Larger due to additional utilities                 | Minimal, only essential components                  |
| Debugging       | Traditional shell debugging                        | Use Docker Debug or Image Mount for troubleshooting |

This image does not include the native extension of the `ml-metadata` Python package, so the direct database API
(`ConnectionConfig`) and the `mlmd_types` system types of `ml-metadata` are not available. The metadata writer uses
neither.

### Why no shell or package manager?

Docker Hardened Images prioritize security through minimalism:

- Reduced attack surface: Fewer binaries mean fewer potential vulnerabilities
- Immutable infrastructure: Runtime containers shouldn't be modified after deployment
- Compliance ready: Meets strict security requirements for regulated environments

The hardened images intended for runtime don't contain a shell nor any tools for debugging. Common debugging methods for
applications built with Docker Hardened Images include:

- [Docker Debug](https://docs.docker.com/reference/cli/docker/debug/) to attach to containers
- Docker's Image Mount feature to mount debugging tools
- Ecosystem-specific debugging approaches

Docker Debug provides a shell, common debugging tools, and lets you install other tools in an ephemeral, writable layer
that only exists during the debugging session.

For example, you can use Docker Debug:

```
docker debug <image-name>
```

or mount debugging tools with the Image Mount feature:

```
docker run --rm -it --pid container:my-image \
  --mount=type=image,source=dhi.io/busybox,destination=/dbg,ro \
  dhi.io/kubeflow-pipelines-metadata-writer:<tag> /dbg/bin/sh
```

## Image variants

Docker Hardened Images come in different variants depending on their intended use. Image variants are identified by
their tag.

- Runtime variants are designed to run your application in production. These images are intended to be used either
  directly or as the FROM image in the final stage of a multi-stage build. These images typically:

  - Run as a nonroot user
  - Do not include a shell or a package manager
  - Contain only the minimal set of libraries needed to run the app

- Build-time variants typically include `dev` in the tag name and are intended for use in the first stage of a
  multi-stage Dockerfile. These images typically:

  - Run as the root user
  - Include a shell and package manager
  - Are used to build or compile applications

- FIPS variants include `fips` in the variant name and tag. They come in both runtime and build-time variants. These
  variants use cryptographic modules that have been validated under FIPS 140, a U.S. government standard for secure
  cryptographic operations.

To view the image variants and get more information about them, select the Tags tab for this repository, and then select
a tag.

## Migrate to a Docker Hardened Image

To migrate your application to a Docker Hardened Image, you must update your Dockerfile. At minimum, you must update the
base image in your existing Dockerfile to a Docker Hardened Image. This and a few other common changes are listed in the
following table of migration notes:

| Item               | Migration note                                                                                                                                                                                                                                                                                                               |
| ------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Base image         | Replace your base images in your Dockerfile with a Docker Hardened Image.                                                                                                                                                                                                                                                    |
| Package management | Non-dev images, intended for runtime, don't contain package managers. Use package managers only in images with a dev tag.                                                                                                                                                                                                    |
| Non-root user      | By default, non-dev images, intended for runtime, run as the nonroot user. Ensure that necessary files and directories are accessible to the nonroot user.                                                                                                                                                                   |
| Multi-stage build  | Utilize images with a dev tag for build stages and non-dev images for runtime. For binary executables, use a static image for runtime.                                                                                                                                                                                       |
| TLS certificates   | Docker Hardened Images contain standard TLS certificates by default. There is no need to install TLS certificates.                                                                                                                                                                                                           |
| Ports              | Non-dev hardened images run as a nonroot user by default. As a result, applications in these images can't bind to privileged ports (below 1024) when running in Kubernetes or in Docker Engine versions older than 20.10. To avoid issues, configure your application to listen on port 1025 or higher inside the container. |
| Entry point        | Docker Hardened Images may have different entry points than images such as Docker Official Images. Inspect entry points for Docker Hardened Images and update your Dockerfile if necessary.                                                                                                                                  |
| No shell           | By default, non-dev images, intended for runtime, don't contain a shell. Use dev images in build stages to run shell commands and then copy artifacts to the runtime stage.                                                                                                                                                  |

The following steps outline the general migration process.

1. **Find hardened images for your app.**

   A hardened image may have several variants. Inspect the image tags and find the image variant that meets your needs.

1. **Update the base image in your Dockerfile.**

   Update the base image in your application's Dockerfile to the hardened image you found in the previous step. For
   framework images, this is typically going to be an image tagged as dev because it has the tools needed to install
   packages and dependencies.

1. **For multi-stage Dockerfiles, update the runtime image in your Dockerfile.**

   To ensure that your final image is as minimal as possible, you should use a multi-stage build. All stages in your
   Dockerfile should use a hardened image. While intermediary stages will typically use images tagged as dev, your final
   runtime stage should use a non-dev image variant.

1. **Install additional packages**

   Docker Hardened Images contain minimal packages in order to reduce the potential attack surface. You may need to
   install additional packages in your Dockerfile. Inspect the image variants to identify which packages are already
   installed.

   Only images tagged as dev typically have package managers. You should use a multi-stage Dockerfile to install the
   packages. Install the packages in the build stage that uses a dev image. Then, if needed, copy any necessary
   artifacts to the runtime stage that uses a non-dev image.

   For Alpine-based images, you can use apk to install packages. For Debian-based images, you can use apt-get to install
   packages.

## Troubleshoot migration

### General debugging

The hardened images intended for runtime don't contain a shell nor any tools for debugging. The recommended method for
debugging applications built with Docker Hardened Images is to use
[Docker Debug](https://docs.docker.com/engine/reference/commandline/debug/) to attach to these containers. Docker Debug
provides a shell, common debugging tools, and lets you install other tools in an ephemeral, writable layer that only
exists during the debugging session.

### Permissions

By default image variants intended for runtime, run as the nonroot user. Ensure that necessary files and directories are
accessible to the nonroot user. You may need to copy files to different directories or change permissions so your
application running as the nonroot user can access them.

### Privileged ports

Non-dev hardened images run as a nonroot user by default. As a result, applications in these images can't bind to
privileged ports (below 1024) when running in Kubernetes or in Docker Engine versions older than 20.10.

### No shell

By default, image variants intended for runtime don't contain a shell. Use dev images in build stages to run shell
commands and then copy any necessary artifacts into the runtime stage. In addition, use Docker Debug to debug containers
with no shell.

### Entry point

Docker Hardened Images may have different entry points than images such as Docker Official Images. Use `docker inspect`
to inspect entry points for Docker Hardened Images and update your Dockerfile if necessary.
