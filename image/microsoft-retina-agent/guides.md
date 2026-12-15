## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/microsoft-retina-agent:<tag>`
- Mirrored image: `<your-namespace>/dhi-microsoft-retina-agent:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start a Retina agent image

The Retina agent is the per-node component of [Retina](https://retina.sh/). It loads eBPF programs into the host kernel,
so it does its real work inside a Kubernetes cluster, where the upstream Helm chart deploys it as a DaemonSet. This
image replaces `ghcr.io/microsoft/retina/retina-agent`, both for the agent and for Retina's packet capture Jobs.
Configuration, metrics, and plugins are documented at [retina.sh](https://retina.sh/docs/Introduction/intro).

The entrypoint is `./retina/controller`, resolved from the working directory `/`, as upstream. Every variant, including
the runtime variants, runs as root (uid 0), as upstream does: Kubernetes only makes the capabilities that the chart adds
for eBPF effective for uid 0, and capture Jobs run as uid 0. Do not set `runAsNonRoot: true` or a non-zero `runAsUser`
for the agent or capture pods.

The Debian runtime and FIPS variants have no shell. The Alpine runtime and FIPS variants are an exception to the general
guidance below: they keep BusyBox and `/bin/sh`, because the `iproute2`, `iptables` and `coreutils` packages that Retina
runs depend on `/bin/sh`.

### Basic usage

Show the agent's flags:

```bash
docker run --rm dhi.io/microsoft-retina-agent:1 --help
```

Run the bundled Hubble CLI:

```bash
docker run --rm --entrypoint hubble dhi.io/microsoft-retina-agent:1 version
```

## Common Retina agent use cases

### Deploy with the upstream Helm chart

The upstream chart, `oci://ghcr.io/microsoft/retina/charts/retina`, builds the reference of the agent's `init-retina`
init container from `image.initRepository` and the same `image.tag` as the agent. That init image,
`ghcr.io/microsoft/retina/retina-init`, stays upstream and is only published under `v`-prefixed tags such as `v1.3.4`,
so setting `image.tag` to a tag of this image breaks the init container. Keep `image.tag` at the upstream release and
point the agent container at this image after installing.

Create a pull secret for `dhi.io` in `kube-system`, the namespace the chart deploys into:

```bash
kubectl create secret docker-registry dhi-pull --namespace kube-system \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<access-token>
```

Install the chart, then swap the image of the agent container, which the chart names `retina`. Use the same release for
the chart, `image.tag`, and this image's tag:

```bash
VERSION=1.3.4
helm upgrade --install retina oci://ghcr.io/microsoft/retina/charts/retina \
  --version v$VERSION \
  --namespace kube-system \
  --set image.tag=v$VERSION \
  --set operator.tag=v$VERSION \
  --set enableTelemetry=false \
  --set 'imagePullSecrets[0].name=dhi-pull' \
  --set logLevel=info
kubectl --namespace kube-system set image daemonset/retina-agent retina=dhi.io/microsoft-retina-agent:$VERSION
```

`kubectl set image` changes only the Linux DaemonSet, `retina-agent`. The chart's Windows DaemonSet, `retina-agent-win`,
keeps the upstream image, which this Linux-only image cannot replace. Helm does not track the `kubectl set image`
change, and a later `helm upgrade` can put the chart's image back, so run it again after each upgrade.

To keep the swap in Helm values instead, on a cluster without Windows nodes only, copy this image into a registry you
control under the upstream tag name, for example with
`docker buildx imagetools create --tag <registry>/retina-agent:v1.3.4 dhi.io/microsoft-retina-agent:1.3.4`. Then add
`--set os.windows=false --set image.repository=<registry>/retina-agent` to the `helm upgrade --install` command and skip
`kubectl set image`. The chart uses `image.repository` for the Windows DaemonSet as well, and `os.windows=false` stops
it from deploying that DaemonSet. On a cluster with Windows nodes, use `kubectl set image` instead.

If the mirror requires authentication, set `MIRROR_REGISTRY` to the host (and port, if used) in the mirrored image
reference, without the repository path. Set `MIRROR_USERNAME` and `MIRROR_TOKEN` to the mirror credentials, then create
a pull secret in `kube-system`:

```bash
kubectl --namespace kube-system create secret docker-registry retina-mirror-pull \
  --docker-server="$MIRROR_REGISTRY" --docker-username="$MIRROR_USERNAME" --docker-password="$MIRROR_TOKEN"
```

Alongside the `image.repository` override, replace `--set 'imagePullSecrets[0].name=dhi-pull'` with
`--set 'imagePullSecrets[0].name=retina-mirror-pull'`.

The chart runs the agent with `command: /retina/controller` and the arguments `--health-probe-bind-address=:18081`,
`--metrics-bind-address=:18080` and `--config /retina/config/config.yaml`, adds the `SYS_ADMIN`, `NET_ADMIN`, `IPC_LOCK`
and `SYS_RESOURCE` capabilities, and sets no `runAsUser`. `/retina/controller` exists in this image and the image runs
as uid 0, so the chart needs no `command` or `securityContext` override. The chart's readiness and liveness probes
request `/metrics` on port 10093. See the upstream [installation guide](https://retina.sh/docs/Installation/Setup) for
metric modes and the [configuration reference](https://retina.sh/docs/Installation/Config) for the other values.

### Keep telemetry disabled

Keep the chart's `enableTelemetry` value at its default, `false`. Retina's telemetry needs an Azure Application Insights
key compiled into the binary, and this image's binaries are built without one. With `enableTelemetry: true` the agent
panics at startup with `telemetry enabled, but ApplicationInsightsID is empty`.

### Run packet captures with this image

Retina's [captures](https://retina.sh/docs/Captures/overview) run as Kubernetes Jobs that start
`./retina/captureworkload` from the agent image as uid 0. By default the `kubectl retina` CLI and the Retina operator
use `ghcr.io/microsoft/retina/retina-agent`, tagged with their own version. Both read the `RETINA_AGENT_IMAGE`
environment variable to use a different image, but only in capture debug mode. Debug mode only changes which image the
capture Jobs use.

Capture Jobs run in the namespace of the capture, under that namespace's `default` ServiceAccount, and set no
`imagePullSecrets`. Kubernetes copies a ServiceAccount's pull secrets into a Pod only when the Pod is created, so
prepare the namespace before you create a capture through either path below. The chart does not create it. Kubernetes
creates the `default` ServiceAccount shortly after the namespace, so wait for it before patching it (`--for=create`
needs kubectl 1.31 or later). Make sure every command succeeds before you create a capture. For a namespace named
`capture`:

```bash
kubectl create namespace capture
kubectl --namespace capture wait --for=create serviceaccount/default --timeout=30s
kubectl create secret docker-registry dhi-pull --namespace capture \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<access-token>
kubectl --namespace capture patch serviceaccount default -p '{"imagePullSecrets":[{"name":"dhi-pull"}]}'
```

The CLI path needs the `kubectl retina` plugin at the chart's release. Install it with `kubectl krew install retina`, or
download `kubectl-retina` from the [v1.3.4 release](https://github.com/microsoft/retina/releases/tag/v1.3.4), and check
that `kubectl retina version` prints `v1.3.4`. Then set the variable, pass `--debug`, and name the prepared namespace:

```bash
RETINA_AGENT_IMAGE=dhi.io/microsoft-retina-agent:1.3.4 \
kubectl retina capture create \
  --name capture-test \
  --host-path test \
  --namespace capture \
  --node-selectors "kubernetes.io/os=linux" \
  --debug
```

For Capture resources handled by the operator (installed with `--set operator.enabled=true`), the chart's
`capture.debug` value already defaults to `true`. Set the variable on the operator Deployment, and create the Capture
resources in a namespace prepared as above, because the operator creates the Jobs in the Capture's namespace:

```bash
kubectl --namespace kube-system set env deployment/retina-operator \
  RETINA_AGENT_IMAGE=dhi.io/microsoft-retina-agent:1.3.4
```

See the upstream [capture CLI reference](https://retina.sh/docs/Captures/cli) for capture targets, filters, and output
locations.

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
