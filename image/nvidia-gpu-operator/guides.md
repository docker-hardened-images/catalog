## How to use this image

The standalone example uses the standard image. If you've mirrored the repository for your own use (for example, to your
Docker Hub namespace), update the command to reference the mirrored image.

For example:

- Public image: `dhi.io/<repository>:<tag>`
- Mirrored image: `<your-namespace>/dhi-<repository>:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

This image runs the `gpu-operator` controller as its entry point. The GPU Operator is designed to run inside a
Kubernetes cluster: it reconciles a `ClusterPolicy` custom resource and manages the NVIDIA driver, container toolkit,
device plugin, feature discovery, DCGM monitoring, and validation components. It requires an in-cluster
`OPERATOR_NAMESPACE` and a reachable Kubernetes API server, so it is normally deployed via the GPU Operator Helm chart
rather than run standalone.

For the following examples, replace `<tag>` with the image variant you want to run. To confirm the correct namespace and
repository name of the mirrored repository, select **View in repository**.

The bundled `nvidia-validator` reports its version without a cluster:

```
$ docker run --rm --entrypoint nvidia-validator dhi.io/nvidia-gpu-operator:<tag> --version
```

The image also ships `kubectl` and the `vectorAdd` CUDA validation sample (at `/usr/bin/vectorAdd`); the sample requires
a GPU-enabled node to run.

## What's included

This image bundles the following tools on `PATH` at `/usr/bin`:

- `gpu-operator` - the operator controller (the image entry point)
- `nvidia-validator` - validates driver, container toolkit, device plugin, and CUDA workload readiness on GPU nodes
- `vectorAdd` - the CUDA validation sample the validator runs on a GPU node
- `kubectl` - Kubernetes CLI the operator uses to apply operand manifests

## FIPS workload scope

The FIPS variants use the Go Cryptographic Module for `gpu-operator`, `nvidia-validator`, `manage-crds`,
`cleanup-gpuclusters`, `kubectl`, and `kubectl-convert`. They also configure the OpenSSL FIPS Provider for tools that
use OpenSSL.

Use a Kubernetes API endpoint that offers an approved TLS configuration. For example, the operator's default FIPS
configuration accepts TLS 1.2 with AES-GCM but cannot connect to an endpoint that offers only ChaCha20-Poly1305.

The `vectorAdd` CUDA sample does not perform cryptographic operations. This integration does not certify the GPU
Operator application or cover the separate NVIDIA operand images it deploys.

### Deploy the FIPS runtime with Helm

FIPS images require a Docker Hardened Images entitlement and must be mirrored to a registry your cluster can pull from.
Mirror `26.7.3-debian13-fips` for deployment. Use `26.7.3-debian13-fips-dev` only for build or development work. Create
an image pull secret named `dhi-mirror` with credentials for the mirror in the `gpu-operator` namespace before
installing.

Save the following as `values.yaml`, replacing the registry, namespace, and image name with the location of your mirror:

```yaml
operator:
  repository: registry.example.com/my-namespace
  image: dhi-nvidia-gpu-operator
  version: 26.7.3-debian13-fips
  imagePullSecrets:
    - dhi-mirror
validator:
  repository: registry.example.com/my-namespace
  image: dhi-nvidia-gpu-operator
  version: 26.7.3-debian13-fips
  imagePullSecrets:
    - dhi-mirror
```

Install or upgrade with the version-matched upstream chart:

```console
helm upgrade --install gpu-operator gpu-operator \
  --repo https://helm.ngc.nvidia.com/nvidia --version v26.7.3 \
  --namespace gpu-operator -f values.yaml
```

The `operator` settings also cover the chart's lifecycle hooks; the `validator` settings configure the validator
DaemonSet and validation workloads. Leave separate operands such as the driver, container toolkit, device plugin, and
DCGM on their existing NVIDIA images.

## Migrate and troubleshoot GPU Operator deployments

Replace `nvcr.io/nvidia/gpu-operator` with `dhi.io/nvidia-gpu-operator` or your mirror in your Helm values or Kubernetes
manifests. When using Helm, set `repository`, `image`, `version`, and, for a private mirror, `imagePullSecrets` under
both `operator` and `validator`.

### Controller UID and mounts

The upstream runtime defaults to `1000:1000`; the DHI runtime defaults to UID `65532`. The stock Helm chart leaves the
controller UID to the image. Review any `runAsUser: 1000` override and adjust mounts accessible only to UID `1000` so
the controller can access them. For example, UID `1000` cannot write to `/home/nonroot` in the DHI runtime.

### Validator shell and troubleshooting

The runtime includes a minimal `sh` (dash) because the validator runs commands via `sh -c`. It includes `sleep`, `rm`,
`stat`, and `chroot` for the validator, and `grep` for the `toolkit-validation` init containers that check NVIDIA driver
readiness. The runtime has no Bash or package manager. Use the `dev` variant for build stages or
[Docker Debug](https://docs.docker.com/reference/cli/docker/debug/) for interactive debugging.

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
following table of migration notes.

| Item               | Migration note                                                                                                                                                                                                                                                                                                               |
| :----------------- | :--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Base image         | Replace your base images in your Dockerfile with a Docker Hardened Image.                                                                                                                                                                                                                                                    |
| Package management | Non-dev images, intended for runtime, don't contain package managers. Use package managers only in images with a `dev` tag.                                                                                                                                                                                                  |
| Non-root user      | By default, non-dev images, intended for runtime, run as the nonroot user. Ensure that necessary files and directories are accessible to the nonroot user.                                                                                                                                                                   |
| Multi-stage build  | Utilize images with a `dev` tag for build stages and non-dev images for runtime. For binary executables, use a `static` image for runtime.                                                                                                                                                                                   |
| TLS certificates   | Docker Hardened Images contain standard TLS certificates by default. There is no need to install TLS certificates.                                                                                                                                                                                                           |
| Ports              | Non-dev hardened images run as a nonroot user by default. As a result, applications in these images can't bind to privileged ports (below 1024) when running in Kubernetes or in Docker Engine versions older than 20.10. To avoid issues, configure your application to listen on port 1025 or higher inside the container. |
| Entry point        | Docker Hardened Images may have different entry points than images such as Docker Official Images. Inspect entry points for Docker Hardened Images and update your Dockerfile if necessary.                                                                                                                                  |
| No shell           | By default, non-dev images, intended for runtime, don't contain a shell. Use dev images in build stages to run shell commands and then copy artifacts to the runtime stage.                                                                                                                                                  |

The following steps outline the general migration process.

1. Find hardened images for your app.

   A hardened image may have several variants. Inspect the image tags and find the image variant that meets your needs.

1. Update the base image in your Dockerfile.

   Update the base image in your application's Dockerfile to the hardened image you found in the previous step. For
   framework images, this is typically going to be an image tagged as `dev` because it has the tools needed to install
   packages and dependencies.

1. For multi-stage Dockerfiles, update the runtime image in your Dockerfile.

   To ensure that your final image is as minimal as possible, you should use a multi-stage build. All stages in your
   Dockerfile should use a hardened image. While intermediary stages will typically use images tagged as `dev`, your
   final runtime stage should use a non-dev image variant.

1. Install additional packages

   Docker Hardened Images contain minimal packages in order to reduce the potential attack surface. You may need to
   install additional packages in your Dockerfile. Inspect the image variants to identify which packages are already
   installed.

   Only images tagged as `dev` typically have package managers. You should use a multi-stage Dockerfile to install the
   packages. Install the packages in the build stage that uses a `dev` image. Then, if needed, copy any necessary
   artifacts to the runtime stage that uses a non-dev image.

   For Alpine-based images, you can use `apk` to install packages. For Debian-based images, you can use `apt-get` to
   install packages.

## Troubleshooting migration

The following are common issues that you may encounter during migration.

### General debugging

The hardened images intended for runtime don't contain a shell nor any tools for debugging. The recommended method for
debugging applications built with Docker Hardened Images is to use
[Docker Debug](https://docs.docker.com/reference/cli/docker/debug/) to attach to these containers. Docker Debug provides
a shell, common debugging tools, and lets you install other tools in an ephemeral, writable layer that only exists
during the debugging session.

### Permissions

By default image variants intended for runtime, run as the nonroot user. Ensure that necessary files and directories are
accessible to the nonroot user. You may need to copy files to different directories or change permissions so your
application running as the nonroot user can access them.

### Privileged ports

Non-dev hardened images run as a nonroot user by default. As a result, applications in these images can't bind to
privileged ports (below 1024) when running in Kubernetes or in Docker Engine versions older than 20.10. To avoid issues,
configure your application to listen on port 1025 or higher inside the container, even if you map it to a lower port on
the host. For example, `docker run -p 80:8080 my-image` will work because the port inside the container is 8080, and
`docker run -p 80:81 my-image` won't work because the port inside the container is 81.

### No shell

By default, image variants intended for runtime don't contain a shell. Use `dev` images in build stages to run shell
commands and then copy any necessary artifacts into the runtime stage. In addition, use Docker Debug to debug containers
with no shell.

### Entry point

Docker Hardened Images may have different entry points than images such as Docker Official Images. Use `docker inspect`
to inspect entry points for Docker Hardened Images and update your Dockerfile if necessary.
