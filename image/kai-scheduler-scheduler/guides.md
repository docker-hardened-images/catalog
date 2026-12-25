## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kai-scheduler-scheduler:<tag>`
- Mirrored image: `<your-namespace>/dhi-kai-scheduler-scheduler:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

### Image tags

| Tag                    | Base        | Variant                |
| ---------------------- | ----------- | ---------------------- |
| `0.22`                 | Debian 13   | Runtime                |
| `0.22-dev`             | Debian 13   | Build-time (dev)       |
| `0.22-fips`            | Debian 13   | Runtime, FIPS          |
| `0.22-fips-dev`        | Debian 13   | Build-time (dev), FIPS |
| `0.22-alpine`          | Alpine 3.24 | Runtime                |
| `0.22-alpine-dev`      | Alpine 3.24 | Build-time (dev)       |
| `0.22-alpine-fips`     | Alpine 3.24 | Runtime, FIPS          |
| `0.22-alpine-fips-dev` | Alpine 3.24 | Build-time (dev), FIPS |
| `0.19`                 | Debian 13   | Runtime                |
| `0.19-dev`             | Debian 13   | Build-time (dev)       |
| `0.19-fips`            | Debian 13   | Runtime, FIPS          |
| `0.19-fips-dev`        | Debian 13   | Build-time (dev), FIPS |
| `0.19-alpine`          | Alpine 3.24 | Runtime                |
| `0.19-alpine-dev`      | Alpine 3.24 | Build-time (dev)       |
| `0.19-alpine-fips`     | Alpine 3.24 | Runtime, FIPS          |
| `0.19-alpine-fips-dev` | Alpine 3.24 | Build-time (dev), FIPS |

The `0.19`, `0.18`, `0.16`, `0.14`, and `0.12` release lines use the same tag pattern, for example `0.14-alpine-fips`.
Full versions such as `0.22.0` are also published, and `0` points to the same Debian 13 runtime image as `0.22`.

## Start a kai-scheduler-scheduler image

The scheduler is a Kubernetes controller. It needs a cluster with the KAI Scheduler Queue, PodGroup, BindRequest, and
Topology custom resource definitions (CRDs), and the KAI operator normally deploys it. It serves Prometheus metrics at
`/metrics` on port `8080` (`--listen-address`). Its plugin server on port `8081` (`--plugin-server-port`) listens on
`127.0.0.1` only, so it is not reachable from outside the container.

The scheduler only decides where each pod goes. It writes a BindRequest for each pod it places, and the KAI binder, a
separate service, binds the pod to the node.

### Deploy with KAI Scheduler

Install KAI Scheduler with the upstream Helm chart, and set its security context to the image's user and group,
`65532:65532`. Replace `<version>` with the KAI release that matches your image tag, for example `v0.19.1` for `0.19`:

```bash
helm upgrade -i kai-scheduler oci://ghcr.io/kai-scheduler/kai-scheduler/kai-scheduler \
  -n kai-scheduler --create-namespace --version <version> \
  --set global.securityContext.runAsUser=65532 --set global.securityContext.runAsGroup=65532
```

Without these values the operator runs every KAI container as UID 10000. `global.securityContext` applies to all KAI
services, and the upstream KAI images also declare `65532:65532`. The operator keeps its other defaults: non-root, all
capabilities dropped, and privilege escalation disabled. The scheduler writes no files, so it also runs with
`readOnlyRootFilesystem: true`. It reads its configuration from the ConfigMap the operator mounts at
`/etc/config/config.yaml`.

The chart builds every KAI service image from one registry, so it can't point the scheduler alone at this image. Set the
image in the operator's `kai-config` resource instead, with a tag from the same release line as the chart, such as
`0.19` for chart `v0.19.1`. If your cluster pulls from `dhi.io` with credentials, create a pull secret and list it under
`additionalImagePullSecrets`, which the operator adds to every KAI deployment:

```bash
kubectl -n kai-scheduler create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<token>
kubectl patch config kai-config --type merge -p '{"spec":{"global":{"additionalImagePullSecrets":["dhi-pull-secret"]},"scheduler":{"service":{"image":{"repository":"dhi.io","name":"kai-scheduler-scheduler","tag":"<tag>"}}}}}'
kubectl -n kai-scheduler rollout status deploy
```

Adding the pull secret restarts every KAI deployment, so the last command waits for all of them. `helm upgrade`
re-applies `kai-config` with the chart's image, so run the `kubectl patch` command again after every upgrade.

Use a runtime tag; dev variants are for debugging.

To check the scheduler, submit a pod to KAI Scheduler:

```bash
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata:
  name: cpu-only-pod
  labels:
    kai.scheduler/queue: default-queue
spec:
  schedulerName: kai-scheduler
  containers:
    - name: main
      image: registry.k8s.io/pause:3.10
      resources:
        requests:
          cpu: 100m
          memory: 64Mi
EOF
kubectl wait --for=condition=Ready pod/cpu-only-pod --timeout=120s
kubectl get events --field-selector involvedObject.name=cpu-only-pod,reason=Scheduled
kubectl get bindrequests -o custom-columns=POD:.spec.podName,NODE:.spec.selectedNode
```

Scheduling takes a few seconds, so the first command waits up to two minutes for the pod to run. The `Scheduled` event
comes from `kai-scheduler`, and the BindRequest names the node it picked.

## Common kai-scheduler-scheduler use cases

### Run the FIPS images

FIPS variants enable the Go FIPS 140-3 module by default on every line. From chart 0.18, the `global.fipsMode=only`
setting also makes the operator set `GODEBUG=fips140=only,tlsmlkem=0` on every KAI container, and the FIPS image runs
with it. The 0.12, 0.14 and 0.16 charts have no `global.fipsMode` key, so Helm ignores the setting there and no
`GODEBUG` is set. On 0.18 and 0.19, install the chart with that setting and the same security context, then use a FIPS
tag, such as `0.19-fips`, as `<tag>` in the `kubectl patch` command above:

```bash
helm upgrade -i kai-scheduler oci://ghcr.io/kai-scheduler/kai-scheduler/kai-scheduler \
  -n kai-scheduler --create-namespace --version <version> \
  --set global.securityContext.runAsUser=65532 --set global.securityContext.runAsGroup=65532 \
  --set global.fipsMode=only
```

On 0.12, 0.14 and 0.16, install the chart as in the deploy steps above and use a FIPS tag, such as `0.16-fips`, as
`<tag>` in the same `kubectl patch` command.

The FIPS variants refuse a TLS connection to the Kubernetes API server that offers only cipher suites FIPS 140-3 does
not approve.

### Run the scheduler outside the cluster

To try the scheduler against a cluster that you reach with `kubectl` and that doesn't run KAI Scheduler, first apply the
four CRDs from the KAI release that matches your tag. Replace `<version>` with that release, for example `v0.19.1`:

```bash
for crd in kai.scheduler_topologies scheduling.run.ai_bindrequests scheduling.run.ai_podgroups scheduling.run.ai_queues; do
  kubectl apply --server-side -f "https://raw.githubusercontent.com/kai-scheduler/KAI-scheduler/<version>/deployments/kai-scheduler/crds/$crd.yaml"
done
```

Create a parent queue and a child queue for the pods, as in the upstream quick start:

```bash
kubectl apply -f - <<'EOF'
apiVersion: scheduling.run.ai/v2
kind: Queue
metadata:
  name: default-parent-queue
spec:
  resources:
    cpu: {quota: 0, limit: -1, overQuotaWeight: 1}
    gpu: {quota: 0, limit: -1, overQuotaWeight: 1}
    memory: {quota: 0, limit: -1, overQuotaWeight: 1}
---
apiVersion: scheduling.run.ai/v2
kind: Queue
metadata:
  name: default-queue
spec:
  parentQueue: default-parent-queue
  resources:
    cpu: {quota: 0, limit: -1, overQuotaWeight: 1}
    gpu: {quota: 0, limit: -1, overQuotaWeight: 1}
    memory: {quota: 0, limit: -1, overQuotaWeight: 1}
EOF
```

Use a kubeconfig context with credentials the container can use directly, such as a client certificate and key.
`--minify --flatten` keeps the current context and embeds its certificates and keys. If your context uses a host-side
`exec` credential helper, switch to a context with container-usable credentials before continuing. Flattening keeps the
`exec` command and its arguments.

Write the config to a private temporary file and start the scheduler:

```bash
kai_kubeconfig=$(mktemp "$PWD/kai-kubeconfig.XXXXXX")
kubectl config view --minify --flatten > "$kai_kubeconfig"
docker run -d --name kai-scheduler --network host --user "$(id -u):$(id -g)" \
  -v "$kai_kubeconfig:/kubeconfig:ro" -e KUBECONFIG=/kubeconfig \
  dhi.io/kai-scheduler-scheduler:<tag> --scheduler-name=kai-scheduler
sleep 10
docker logs kai-scheduler 2>&1 | grep -m 1 'Start scheduling'
```

- The API server address in the kubeconfig must be reachable from the container. `--network host` lets the scheduler
  reach an API server on the host's loopback address, such as a local kind or k3d cluster, and serves the metrics port
  on the host. Host networking works on Linux, and on Docker Desktop only after you turn it on in its settings; see
  [Docker host networking](https://docs.docker.com/engine/network/drivers/host/#platform-support). If port `8080` or
  `8081` is taken, move them with `--listen-address` and `--plugin-server-port`.
- With no kubeconfig and no in-cluster service account, the scheduler exits with code 1.
- `--user` lets the scheduler read a kubeconfig that only your user can read.

The scheduler places pods that use its scheduler name (`--scheduler-name`, `kai-scheduler` by default) and carry a
`pod-group-name` annotation for a PodGroup on a queue. Use `kubectl` 1.31 or later for the `--for=create` wait:

```bash
kubectl apply -f - <<'EOF'
apiVersion: scheduling.run.ai/v2alpha2
kind: PodGroup
metadata:
  name: demo
spec:
  minMember: 1
  queue: default-queue
---
apiVersion: v1
kind: Pod
metadata:
  name: demo-0
  annotations:
    pod-group-name: demo
  labels:
    kai.scheduler/queue: default-queue
spec:
  schedulerName: kai-scheduler
  containers:
    - name: main
      image: registry.k8s.io/pause:3.10
      resources:
        requests:
          cpu: 250m
          memory: 64Mi
EOF
kubectl wait --for=create bindrequest/demo-0 --timeout=40s
kubectl get bindrequest demo-0 -o custom-columns=POD:.spec.podName,NODE:.spec.selectedNode
```

The output lists `demo-0` with the node the scheduler picked. Without the KAI binder the pod stays `Pending`. Check the
scheduling metric:

```bash
curl -s http://localhost:8080/metrics | grep 'kai_podgroups_scheduled_by_action{action="allocate"}'
```

When you're done, remove the scheduler container and the temporary kubeconfig file.

### Debug with a dev variant

The dev variants run as root and include `bash`, coreutils, findutils, and the package manager (`apk` on Alpine, `apt`
on Debian). Use them to inspect the image, not to run the scheduler:

```bash
docker run --rm --entrypoint bash dhi.io/kai-scheduler-scheduler:<tag>-dev -c 'id -u; readlink /workspace/app'
```

## Non-hardened images vs. Docker Hardened Images

- **Image and tags.** The image is `dhi.io/kai-scheduler-scheduler` rather than
  `ghcr.io/kai-scheduler/kai-scheduler/scheduler`, and its tags have no `v` prefix: use `0.22.0`, not `v0.22.0`. Set it
  through `kai-config`, as shown in [Deploy with KAI Scheduler](#deploy-with-kai-scheduler).
- **Entrypoint and user.** The entrypoint (`/workspace/app`), working directory, and the arguments the operator passes
  are unchanged. Runtime variants run as UID 65532, as upstream does.
- **License files.** The license and notice files are in `/usr/share/licenses/kai-scheduler-scheduler-<minor>/`, for
  example `kai-scheduler-scheduler-0.19`, rather than `/workspace/NOTICE` and `/workspace/COPYRIGHT`.
- **Static binary on every line.** Upstream builds 0.12 on Red Hat UBI and 0.14 and 0.16 on a glibc-based NVIDIA
  distroless image as dynamically linked binaries. Here every line ships a statically linked binary that uses Go's
  built-in DNS resolver, as upstream 0.18 and later do. The 0.12 runtime variants also omit upstream's shell and
  `microdnf`; use a dev variant when you need a shell or package manager.
- **FIPS on 0.12 and 0.14.** Upstream publishes `-fips` images for 0.16 and later. This repository also has FIPS
  variants of 0.12 and 0.14.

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
