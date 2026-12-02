## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kgateway:<tag>`
- Mirrored image: `<your-namespace>/dhi-kgateway:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

This image replaces the kgateway **controller** image (`cr.kgateway.dev/kgateway-dev/kgateway`, also published as
`ghcr.io/kgateway-dev/kgateway`). The controller watches Kubernetes Gateway API resources and programs the Envoy proxies
that kgateway deploys for each `Gateway`. Those proxies use the separate upstream `envoy-wrapper` and `sds` images,
which this image does not replace. For full configuration and API documentation, see https://kgateway.dev/docs/.

## Start a kgateway image

The controller only runs inside a Kubernetes cluster. Started with plain `docker run`, it logs
`unable to load in-cluster config` and exits. Use `docker run` to check the version, and deploy the controller with the
upstream Helm chart.

### Check the version

```bash
docker run --rm dhi.io/kgateway:<tag> --version
```

The command prints the build information as JSON, for example `{"version":"v2.5.2",...}`.

## Deploy kgateway with the upstream Helm chart

Install the upstream charts and point only the controller image at this repository. Pick the chart version and image tag
from the same kgateway release line:

| Chart version | Image tag (runtime) | Image tag (FIPS) |
| ------------- | ------------------- | ---------------- |
| `v2.5.x`      | `2.5`               | `2.5-fips`       |
| `v2.4.x`      | `2.4`               | `2.4-fips`       |
| `v2.3.x`      | `2.3`               | `2.3-fips`       |

The following example installs kgateway 2.5. The Kubernetes Gateway API CRDs must already be installed in the cluster,
as described in the [kgateway quick start](https://kgateway.dev/docs/envoy/latest/quickstart/).

```bash
kubectl create namespace kgateway-system

kubectl create secret docker-registry dhi-pull-secret \
  --namespace kgateway-system \
  --docker-server=dhi.io \
  --docker-username=<your-docker-username> \
  --docker-password=<your-access-token>

helm install kgateway-crds oci://cr.kgateway.dev/kgateway-dev/charts/kgateway-crds \
  --version v2.5.2 \
  --namespace kgateway-system

helm install kgateway oci://cr.kgateway.dev/kgateway-dev/charts/kgateway \
  --version v2.5.2 \
  --namespace kgateway-system \
  --set controller.image.registry=dhi.io \
  --set controller.image.repository=kgateway \
  --set-string controller.image.tag=2.5 \
  --set 'imagePullSecrets[0].name=dhi-pull-secret'
```

The controller Deployment then runs `dhi.io/kgateway:2.5`. The chart's `imagePullSecrets` value applies only to the
controller Deployment, which is the only workload that pulls from `dhi.io`.

Set the image with these three `controller.image.*` keys only, and keep these rules in mind:

- **Use a minor tag such as `2.5` or `2.5-debian13`.** The chart adds a `v` prefix to any tag that looks like a full
  version (`<major>.<minor>.<anything>`), so a tag such as `2.5.2` or `2.5.2-debian13` renders as
  `dhi.io/kgateway:v2.5.2` or `dhi.io/kgateway:v2.5.2-debian13`, which don't exist. Minor tags and the major tag `2` are
  left unchanged, but `2` follows the newest minor line, so use it only with the newest chart version.
- **Pass the tag with `--set-string`, or quote it in a values file.** With plain `--set`, Helm reads the tag `2` as a
  number and the chart fails to render.
- **Don't set the global `image.registry` or `image.tag` values.** Besides the controller, they set the default registry
  and tag for the Envoy proxies that kgateway deploys (`KGW_DEFAULT_IMAGE_REGISTRY` and `KGW_DEFAULT_IMAGE_TAG`).
  Pointing them at `dhi.io` makes the proxies pull a `dhi.io/envoy-wrapper` image that this repository doesn't provide.
  With only the `controller.image.*` keys set, the proxies keep using `cr.kgateway.dev/kgateway-dev/envoy-wrapper` at
  the chart's version.

The same settings in a values file:

```yaml
controller:
  image:
    registry: dhi.io
    repository: kgateway
    tag: "2.5"
imagePullSecrets:
  - name: dhi-pull-secret
```

### Strict validation

The image includes the Envoy binary at `/usr/local/bin/envoy`, as the upstream controller image does. The controller
runs it to check generated configuration when you set the chart value `validation.level=strict`, so strict validation
works with this image without extra configuration.

## Non-hardened images vs. Docker Hardened Images

### Runtime user

The upstream controller image runs as UID `10101`. This image's runtime and FIPS variants run as the `nonroot` user, UID
`65532`. The upstream chart doesn't set `runAsUser` by default, so the controller runs as `65532` unless your values
override it.

The controller doesn't write to any path in the image. If your values already pin `runAsUser: 10101`, the controller
still starts. To match the image's default user, set the container security context to `65532`:

```yaml
securityContext:
  runAsNonRoot: true
  runAsUser: 65532
  runAsGroup: 65532
  allowPrivilegeEscalation: false
  capabilities:
    drop:
      - ALL
```

### FIPS variant

The FIPS variants (tags ending in `-fips`, for example `2.5-fips`) run as UID `65532`, like the runtime variants. In
these variants, the kgateway controller is built with the Go Cryptographic Module in FIPS 140-3 mode, which is enabled
by default. The bundled Envoy binary used for strict validation is built with BoringSSL in FIPS mode, and the image also
includes OpenSSL with its FIPS provider. To deploy a FIPS variant, set `controller.image.tag` to the matching `-fips`
tag:

```bash
helm install kgateway oci://cr.kgateway.dev/kgateway-dev/charts/kgateway \
  --version v2.5.2 \
  --namespace kgateway-system \
  --set controller.image.registry=dhi.io \
  --set controller.image.repository=kgateway \
  --set-string controller.image.tag=2.5-fips \
  --set 'imagePullSecrets[0].name=dhi-pull-secret'
```

The FIPS variant replaces only the controller. The Envoy proxies that kgateway deploys still use the upstream
`envoy-wrapper` image.

### Dev variant

The dev variants (tags ending in `-dev`, for example `2.5-dev`) run as `root` and add `bash`, core utilities, and `apt`,
so you can inspect the image or install extra tools. They keep the same entrypoint, so override it to start a shell:

```bash
docker run --rm -it --entrypoint bash dhi.io/kgateway:<tag>-dev
```

Use the runtime variant for production deployments.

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
