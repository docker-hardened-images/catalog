## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/keda-http-add-on-scaler:<tag>`
- Mirrored image: `<your-namespace>/dhi-keda-http-add-on-scaler:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

The scaler is the external scaler component of the KEDA HTTP Add-on. KEDA calls it over gRPC, using KEDA's external
scaler protocol, to learn how many HTTP requests are pending for each route, and the scaler gets those counts by polling
the add-on's interceptors. It reads `InterceptorRoute` resources through the Kubernetes API to know each route's target
value. It runs beside the add-on's operator and interceptor. This image replaces `ghcr.io/kedacore/http-add-on-scaler`
on the 0.x line. Add-on concepts and configuration are documented at https://keda.sh/http-add-on/.

The Debian 13 runtime tag is `dhi.io/keda-http-add-on-scaler:0`. The Alpine 3.24 runtime tag is
`dhi.io/keda-http-add-on-scaler:0-alpine3.24`.

## Start a KEDA HTTP Add-on Scaler image

The entrypoint is `/ko-app/scaler`, the upstream image's path, and the image sets no command. Runtime tags run as user
65532 and contain no shell.

### Basic usage

The scaler reads its configuration from environment variables before it parses its flags, so it needs the four variables
below even for `--help`:

```bash
docker run --rm \
  -e KEDA_HTTP_SCALER_TARGET_ADMIN_NAMESPACE=keda \
  -e KEDA_HTTP_SCALER_TARGET_ADMIN_SERVICE=keda-add-ons-http-interceptor-admin \
  -e KEDA_HTTP_SCALER_TARGET_ADMIN_DEPLOYMENT=keda-add-ons-http-interceptor \
  -e KEDA_HTTP_SCALER_TARGET_ADMIN_PORT=9091 \
  dhi.io/keda-http-add-on-scaler:0 --help
```

`KEDA_HTTP_SCALER_TARGET_ADMIN_SERVICE` and `KEDA_HTTP_SCALER_TARGET_ADMIN_PORT` name the interceptor's admin Service
and port that the scaler polls for request counts. `KEDA_HTTP_SCALER_PORT` sets the gRPC port (default `8080`; the chart
uses `9090`). Outside a cluster, point the `KUBECONFIG` environment variable at a kubeconfig file.

The gRPC server answers the standard gRPC health protocol for the service names `liveness` and `readiness`, which the
chart's probes use.

### Install with the upstream Helm chart

Install KEDA first, because the add-on's resources depend on its CRDs. Then install the add-on chart and point its
scaler at this image. The chart applies `images.tag` to all three components and defaults it to the chart's app version,
which is also a tag of this image. Create the `dhi-pull-secret` image pull secret for `dhi.io` in the `keda` namespace
first:

```bash
kubectl create namespace keda
kubectl -n keda create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<access-token>
```

Then install, setting `images.tag` to the plain version, for example `0.16.0`, and not a variant tag such as
`0.16.0-debian13` or `0.16.0-fips`: the chart applies it to all three add-on images. A newer chart defaults `images.tag`
to its own app version, which this image may not have yet:

```bash
helm repo add kedacore https://kedacore.github.io/charts
helm install keda kedacore/keda --namespace keda --create-namespace
helm install http-add-on kedacore/keda-add-ons-http \
  --namespace keda \
  --set images.scaler=dhi.io/keda-http-add-on-scaler \
  --set images.tag=<version> \
  --set 'scaler.imagePullSecrets[0].name=dhi-pull-secret'
```

The chart runs the scaler with a read-only root filesystem and no capabilities. Its Deployment becomes available once
the scaler answers the gRPC `liveness` and `readiness` health checks:

```bash
kubectl -n keda rollout status deployment/keda-add-ons-http-external-scaler
```

In FIPS variants, the scaler's TLS connections, such as the one to the Kubernetes API, negotiate only cipher suites that
FIPS 140-3 approves.

The chart applies one `images.tag` to all three components, so it cannot select a FIPS tag for the scaler alone. To run
the FIPS scaler, set the image of the running Deployment after the install:

```bash
kubectl -n keda set image deployment/keda-add-ons-http-external-scaler \
  keda-add-ons-http-external-scaler=dhi.io/keda-http-add-on-scaler:0.16.0-fips
```

A later `helm upgrade` can undo or refuse this change, depending on the Helm version: with client-side apply (Helm 3, or
Helm 4 with `--server-side=false`) it sets the image back to the chart's tag, and with Helm 4's default server-side
apply it stops with a field conflict on the image and leaves the FIPS tag in place. Pass `--force-conflicts` to make
Helm 4 take the field back, then apply the `kubectl set image` command again after each upgrade. A Helm post-renderer
that sets the image makes the change permanent.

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
  cryptographic operations. For example, usage of MD5 fails in FIPS variants.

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
