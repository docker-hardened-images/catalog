## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kai-scheduler-admission:<tag>`
- Mirrored image: `<your-namespace>/dhi-kai-scheduler-admission:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start a kai-scheduler-admission image

The admission webhook runs inside a Kubernetes cluster. You don't deploy it yourself: the KAI operator, installed by the
upstream KAI Scheduler Helm chart, creates the `admission` Deployment from the `kai-config` resource, together with its
webhook configurations and serving certificate.

### Run the admission webhook directly

Outside a cluster, the webhook can only print its usage. Without a cluster to connect to, it exits with
`unable to load in-cluster configuration`.

```bash
$ docker run --rm dhi.io/kai-scheduler-admission:<tag> --help
```

In a cluster, the webhook serves HTTPS on port 9443 with the certificate in `/tmp/k8s-webhook-server/serving-certs`,
health checks (`/healthz`, `/readyz`) on port 8081, and metrics on port 8080. The operator mounts the certificate and
sets these flags.

### Deploy with the KAI Scheduler Helm chart

The chart builds the admission image reference from `global.registry`, `admission.image.name` and `admission.image.tag`.
`global.registry` is shared by every KAI component, so setting `admission.image.name` and `admission.image.tag` alone
doesn't point admission at this image. Instead, install the chart, then set the admission image in the `kai-config`
resource that the operator reconciles.

Use the chart version that matches the image line, for example chart `v0.19.1` with tag `0.19.1`. Tags don't carry the
`v` prefix that the upstream tags and the chart's default tag do.

1. Create the namespace and a pull secret for `dhi.io`, and install the chart. The chart passes
   `global.imagePullSecrets` to every KAI pod, including admission, and the user and group in `global.securityContext`
   to every container that the operator creates:

   ```bash
   $ kubectl create namespace kai-scheduler
   $ kubectl -n kai-scheduler create secret docker-registry dhi-pull-secret \
     --docker-server=dhi.io --docker-username=<username> --docker-password=<token>
   $ helm upgrade -i kai-scheduler oci://ghcr.io/kai-scheduler/kai-scheduler/kai-scheduler \
     --version v0.19.1 --namespace kai-scheduler \
     --set 'global.imagePullSecrets[0].name=dhi-pull-secret' \
     --set global.securityContext.runAsUser=65532 \
     --set global.securityContext.runAsGroup=65532
   ```

1. Point the admission service at this image. Replace `<tag>` with a runtime tag such as `0.19.1` or
   `0.19.1-alpine3.24`:

   ```bash
   $ kubectl patch configs.kai.scheduler kai-config --type merge -p \
     '{"spec":{"admission":{"service":{"image":{"repository":"dhi.io","name":"kai-scheduler-admission","tag":"<tag>"}}}}}'
   ```

1. Check the image that the operator rolled out:

   ```bash
   $ kubectl -n kai-scheduler get deployment admission \
     -o jsonpath='{.spec.template.spec.containers[0].image}'
   ```

The chart re-applies `kai-config` on every `helm upgrade`, which resets the admission image. Run the `kubectl patch`
command again after each upgrade.

Without `global.securityContext`, the operator runs every KAI container as user `10000` and group `0`, not as the user
`65532` that this image and every upstream KAI image declare. The two `global.securityContext` settings in the install
command run admission, and every other container the operator creates, as `65532:65532`. The operator still adds
`runAsNonRoot: true`, `allowPrivilegeEscalation: false` and drops all capabilities. Use a runtime tag in the cluster:
dev tags are meant for debugging and build stages.

### Chart settings that differ between lines

| Line                 | FIPS setting                                        | GPU sharing setting                                                                  |
| -------------------- | --------------------------------------------------- | ------------------------------------------------------------------------------------ |
| 0.12 and 0.14        | None                                                | `global.gpuSharing` (default `false`)                                                |
| 0.16                 | `global.fips` (default `false`)                     | `global.gpuSharing` (default `false`)                                                |
| 0.18, 0.19, and 0.22 | `global.fipsMode`: `off` (default), `on`, or `only` | `global.gpuSharingMode` (empty selects `NonMemoryEnforced`; `Disabled` turns it off) |

For the GPU sharing modes, see the
[KAI Scheduler GPU sharing documentation](https://github.com/kai-scheduler/KAI-scheduler/blob/main/docs/gpu-sharing/README.md).

### Use the FIPS variants

FIPS variants are available for every line, including 0.12 and 0.14, which have no upstream FIPS image. The webhook
binary is built with the Go Cryptographic Module v1.0.0 and runs in FIPS mode (`fips140=on`) by default.

The operator uses the tag in `kai-config` exactly as you set it, so include the suffix yourself, for example
`0.19.1-fips` or `0.19.1-alpine3.24-fips`. On 0.16 and later, the chart's FIPS setting appends `-fips` only to the tags
that the chart renders, which switches the other KAI components to their upstream FIPS images. It doesn't change the tag
you patch. On 0.18 and later, with `global.fipsMode=only`, the operator also sets `GODEBUG=fips140=only,tlsmlkem=0` on
every KAI container, including admission.

### Mirror every KAI image into one registry

If your registry holds all KAI images, you can set the admission image through the chart instead, and it persists across
upgrades. Mirror the other KAI images under their upstream names and tags, mirror this image as
`dhi-kai-scheduler-admission`, and pass these values:

```yaml
global:
  registry: <your-registry>/<your-namespace>
  imagePullSecrets:
    - name: <pull-secret>
  securityContext:
    runAsUser: 65532
    runAsGroup: 65532
admission:
  image:
    name: dhi-kai-scheduler-admission
    tag: <tag>
```

On 0.16 and later, when the chart's FIPS setting is on, it appends `-fips` to `admission.image.tag` too, so set the tag
without the suffix.

## Non-hardened images vs. Docker Hardened Images

- Tags have no `v` prefix, so the chart's default `v`-prefixed tag doesn't resolve for this image.
- The entrypoint is `/workspace/app`, the same as upstream. It links to `/usr/bin/kai-scheduler-admission`; copy that
  path if you need the binary in another image.
- The image is built on Debian 13 or Alpine 3.24 and includes CA certificates and time zone data. Like the upstream
  image, it runs as the nonroot user `65532` and has no shell.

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
