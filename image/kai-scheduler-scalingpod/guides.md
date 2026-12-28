## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kai-scheduler-scalingpod:<tag>`
- Mirrored image: `<your-namespace>/dhi-kai-scheduler-scalingpod:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

The scaling pod is a placeholder that the KAI Scheduler node scale adjuster creates for a pending pod that requests a
fraction of a GPU. The scaling pod requests whole `nvidia.com/gpu` devices so that the cluster autoscaler adds a GPU
node, and the node scale adjuster deletes it when it's no longer needed. You don't run this image yourself: you point
KAI Scheduler at it. Upstream documentation is at https://github.com/kai-scheduler/KAI-scheduler.

Use the image line that matches your KAI Scheduler release: `0.22`, `0.19`, `0.18`, `0.16`, `0.14`, or `0.12`. For
example, use `0.22.0` with chart `v0.22.0`. The tags `0.22.0`, `0.22`, and `0` are the Debian 13 runtime image. Alpine
3.24 tags carry `-alpine3.24`, for example `0.22.0-alpine3.24`.

## Start a kai-scheduler-scalingpod image

The program reads no flags, environment variables, files, or network, prints nothing, and exits with status `0`. The
entrypoint is `/workspace/app`, the same as upstream, and the image sets no command.

```bash
docker run --rm dhi.io/kai-scheduler-scalingpod:0.22.0
echo $?
```

The second command prints `0`.

Runtime tags run as user `65532` and write nothing, so scaling pods start under `runAsNonRoot` and read-only root
filesystem policies. The `-dev` tags run as root. Use a runtime tag for scaling pods.

## Common kai-scheduler-scalingpod use cases

### Use this image in a KAI Scheduler installation

The KAI Scheduler operator reads the scaling pod image from the `kai-config` Config resource (`configs.kai.scheduler`),
in `spec.nodeScaleAdjuster.args.scalingPodImage`. The chart renders that image's `repository` from `global.registry`,
the registry of every KAI component, so chart values alone can't point only the scaling pod at `dhi.io`. Patch
`kai-config` after you install. These steps use chart `v0.22.0`.

1. Create the scaling pod namespace and a pull secret for `dhi.io` in it. Scaling pods have no pull secret of their own.
   The operator adds the secrets named in `global.imagePullSecrets` to the `kai-scale-adjust` service account that the
   scaling pods use. If the namespace already exists when you install, the chart doesn't create it, so Helm doesn't
   delete it on a later upgrade. Set `DHI_USERNAME` and `DHI_TOKEN` to your Docker username and an access token for
   `dhi.io` first.

   ```bash
   kubectl create namespace kai-scale-adjust
   kubectl -n kai-scale-adjust create secret docker-registry dhi-pull-secret \
     --docker-server=dhi.io --docker-username="$DHI_USERNAME" --docker-password="$DHI_TOKEN"
   ```

1. Install KAI Scheduler with cluster autoscaling enabled, which deploys the node scale adjuster.

   ```bash
   helm upgrade -i kai-scheduler oci://ghcr.io/kai-scheduler/kai-scheduler/kai-scheduler \
     --version v0.22.0 --namespace kai-scheduler --create-namespace \
     --set global.clusterAutoscaling=true \
     --set 'global.imagePullSecrets[0].name=dhi-pull-secret'
   ```

1. Point the scaling pods at this image.

   ```bash
   kubectl patch configs.kai.scheduler kai-config --type merge \
     -p '{"spec":{"nodeScaleAdjuster":{"args":{"scalingPodImage":{"repository":"dhi.io","name":"kai-scheduler-scalingpod","tag":"0.22.0"}}}}}'
   ```

1. Check that the operator passes the image to the node scale adjuster:

   ```bash
   kubectl -n kai-scheduler get deployment node-scale-adjuster \
     -o jsonpath='{.spec.template.spec.containers[0].args}'
   ```

   The output includes `"--scaling-pod-image","dhi.io/kai-scheduler-scalingpod:0.22.0"`. Scaling pods created after this
   use the new image.

Every `helm upgrade` re-applies the chart's settings to `kai-config` and switches the scaling pods back to the upstream
image, so run the patch again after each upgrade.

If you mirror every KAI Scheduler image into one registry and set `global.registry` to it, you can set
`nodescaleadjuster.scalingPodImage.name` (for example `dhi-kai-scheduler-scalingpod`) and
`nodescaleadjuster.scalingPodImage.tag` in the chart values instead. These values persist across upgrades, and the chart
adds the `-fips` suffix itself.

### Run with a standalone node scale adjuster

If you run the node scale adjuster yourself, pass this image with `--scaling-pod-image`. The flag's built-in default is
not a pullable image, so always set it:

```yaml
args:
  - --scaling-pod-image
  - dhi.io/kai-scheduler-scalingpod:0.22.0
```

Scaling pods use the service account named by `--scaling-pod-service-account` (default `scaling-pod`) in the
`--scale-adjust-namespace` namespace (default `kai-scale-adjust`). Add your `dhi.io` pull secret to that service
account:

```bash
kubectl -n kai-scale-adjust patch serviceaccount scaling-pod \
  -p '{"imagePullSecrets":[{"name":"dhi-pull-secret"}]}'
```

### Match the FIPS mode

Patching `kai-config` sets the tag exactly as written, and `--scaling-pod-image` takes a full image reference. When KAI
Scheduler runs with FIPS images, use the `-fips` tag, for example `0.22.0-fips` or `0.22.0-alpine3.24-fips`. FIPS images
are selected by `global.fipsMode` set to `on` or `only` on charts `0.18`, `0.19`, and `0.22`, and by `global.fips=true`
on chart `0.16`.

With `global.fipsMode=only`, the operator runs the node scale adjuster with `--fips-only`, which sets
`GODEBUG=fips140=only,tlsmlkem=0` on each scaling pod. The program performs no cryptography and exits with status `0` in
that mode too.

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
