## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kai-scheduler-binder:<tag>`
- Mirrored image: `<your-namespace>/dhi-kai-scheduler-binder:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start a kai-scheduler-binder image

Binder is the KAI Scheduler controller that binds pods to the nodes the scheduler selects. It isn't run on its own: the
KAI operator deploys it from the configuration that the
[KAI Scheduler Helm chart](https://github.com/kai-scheduler/KAI-scheduler) installs. Use a runtime tag in the cluster.

### Run binder directly

Binder needs a cluster to talk to, so outside Kubernetes it only prints its usage:

```bash
$ docker run --rm dhi.io/kai-scheduler-binder:<tag> --help
```

### Install KAI Scheduler with this image

The chart builds every KAI image, binder included, as `<global.registry>/<image name>:<tag>`. There is no per-component
registry setting, so `binder.image.name` and `binder.image.tag` alone can't point binder at `dhi.io`. Put this image in
a registry path of your own, next to copies of the other KAI images, and set `global.registry` to that path. Binder also
starts the `resourcereservation` image for fractional GPU workloads, from the same registry, so copy that one too.

Copy the images for the chart version you install. The Debian 13 runtime and FIPS variants publish `v`-prefixed tags,
such as `v0.19.1` and `v0.19.1-fips`, which match the tags the chart resolves by default:

```bash
$ docker buildx imagetools create \
  --tag <your-namespace>/dhi-kai-scheduler-binder:v0.19.1 \
  dhi.io/kai-scheduler-binder:v0.19.1
$ for image in operator admission podgrouper scheduler podgroupcontroller queuecontroller \
    resourcereservation nodescaleadjuster scalingpod numa-placement-exporter helm-hooks; do
    docker buildx imagetools create \
      --tag <your-namespace>/$image:v0.19.1 \
      ghcr.io/kai-scheduler/kai-scheduler/$image:v0.19.1
  done
```

For chart versions `v0.16.19`, `v0.14.14` and `v0.12.29`, replace `helm-hooks` with `crd-upgrader`. Chart versions
`v0.14.14` and `v0.12.29` have no `numa-placement-exporter` image.

Create a pull secret for your registry and install the chart. `global.imagePullSecrets` is passed to every KAI
component, `binder.image.name` selects this image in your registry path, and `global.securityContext` runs the
containers as the image's nonroot user:

```bash
$ kubectl create namespace kai-scheduler
$ kubectl -n kai-scheduler create secret docker-registry mirror-pull-secret \
  --docker-server=<your-registry> --docker-username=<username> --docker-password=<token>
$ helm install kai-scheduler oci://ghcr.io/kai-scheduler/kai-scheduler/kai-scheduler \
  --version v0.19.1 --namespace kai-scheduler \
  --set global.registry=<your-namespace> \
  --set 'global.imagePullSecrets[0].name=mirror-pull-secret' \
  --set binder.image.name=dhi-kai-scheduler-binder \
  --set global.securityContext.runAsUser=65532 \
  --set global.securityContext.runAsGroup=65532
```

Binder starts its resource reservation pods in the `kai-resource-reservation` namespace, which the chart creates, under
a service account that names the same pull secret. Create the secret there after the install, or those pods can't pull
the `resourcereservation` image from your registry:

```bash
$ kubectl -n kai-resource-reservation create secret docker-registry mirror-pull-secret \
  --docker-server=<your-registry> --docker-username=<username> --docker-password=<token>
```

Without `global.securityContext`, the operator runs every KAI container as user `10000`. User and group `65532` are this
image's nonroot user and the user of every upstream KAI image, and the setting applies to all of them and to the chart's
hook jobs. The operator keeps its other defaults: non-root, no privilege escalation, and all capabilities dropped.
Binder writes no files, so it needs no writable volume or `fsGroup`.

Alpine tags have no `v` prefix. To run the Alpine variant, copy a tag such as `0.19.1-alpine3.24` to your registry path
and add `--set binder.image.tag=0.19.1-alpine3.24`.

The operator reads the image from the `kai-config` Config resource that the chart applies. Editing that resource
directly changes the image only until the next `helm upgrade`, which applies the chart's values again.

### Select the FIPS images

The chart's FIPS setting appends `-fips` to every KAI image tag, so your registry path needs the `-fips` tag of every
image you copied. If you set `binder.image.tag`, keep it without the suffix.

| Chart version        | FIPS setting               |
| :------------------- | :------------------------- |
| `v0.19.1`, `v0.18.9` | `--set global.fipsMode=on` |
| `v0.16.19`           | `--set global.fips=true`   |
| `v0.14.14`           | None                       |
| `v0.12.29`           | None                       |

`global.fipsMode=only` also sets `GODEBUG=fips140=only,tlsmlkem=0` on every KAI container. The FIPS variant of this
image connects to the API server under that setting and refuses a non-approved TLS cipher suite under it.

Chart version `v0.16.19` ignores `global.fipsMode`. Chart versions `v0.14.14` and `v0.12.29` have no FIPS setting, and
upstream publishes no FIPS images for them. To run the FIPS variant of this image with one of them, add
`--set binder.image.tag=<chart version>-fips`, such as `v0.14.14-fips`.

## Common kai-scheduler-binder use cases

### Bind a scheduled pod

The scheduler decides where a pod runs and records the decision as a BindRequest. Binder carries it out. It sets the
pod's `received-resource-type` annotation, binds the pod to the selected node, and marks the BindRequest `Succeeded`.
This Job uses the `default-queue` queue that the chart creates and needs a pull secret for `dhi.io` in its namespace:

```bash
$ kubectl create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<token>
$ kubectl apply -f - <<'EOF'
apiVersion: batch/v1
kind: Job
metadata:
  name: bind-demo
  labels:
    kai.scheduler/queue: default-queue
spec:
  template:
    metadata:
      labels:
        kai.scheduler/queue: default-queue
    spec:
      schedulerName: kai-scheduler
      restartPolicy: Never
      imagePullSecrets:
        - name: dhi-pull-secret
      containers:
        - name: main
          image: dhi.io/busybox:1
          command: ["sleep", "30"]
EOF
$ kubectl get pods -l job-name=bind-demo -o wide
$ kubectl get pods -l job-name=bind-demo \
  -o custom-columns='NAME:.metadata.name,NODE:.spec.nodeName,TYPE:.metadata.annotations.received-resource-type'
$ kubectl -n kai-scheduler logs deployment/binder | grep "Binding pod"
```

The pod shows the node it was bound to and `Regular` as its resource type; a pod that requests a GPU fraction shows
`Fraction`. Binder's log names each pod it binds. The BindRequest the scheduler created for the pod carries the same
node in `spec.selectedNode`, and it is removed with the pod.

### Check binder's metrics

Binder serves Prometheus metrics on port `8080`. It registers no health checks: its probe port `8081` answers `404` on
`/healthz` and `/readyz`, so use the metrics endpoint to see whether the process is serving:

```bash
$ kubectl -n kai-scheduler port-forward deployment/binder 8080:8080
$ curl -s localhost:8080/metrics | grep controller_runtime_reconcile_total
```

## Non-hardened images vs. Docker Hardened Images

- The entry point `/workspace/app`, the working directory `/workspace` and the nonroot user `65532` are the same as in
  the upstream image. The KAI operator runs binder as user `10000` unless `global.securityContext` sets another user, so
  the installation above sets `65532`.
- Tags have no `v` prefix. The Debian 13 runtime and FIPS variants also publish `v<version>` and `v<version>-fips`.
- Upstream's 0.12 image is UBI-based and ships `bash`, so `kubectl exec` into a 0.12 binder pod works upstream. This
  image has no shell, so use an ephemeral container (`kubectl debug`) there.
- FIPS variants exist for every version, including 0.14 and 0.12, for which upstream publishes none. Their binary is
  built with the Go Cryptographic Module v1.0.0 and runs in FIPS 140-3 mode by default.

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
