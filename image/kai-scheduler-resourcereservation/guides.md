## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kai-scheduler-resourcereservation:<tag>`
- Mirrored image: `<your-namespace>/dhi-kai-scheduler-resourcereservation:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

### What's included in this KAI Scheduler Resource Reservation image

This Docker Hardened KAI Scheduler Resource Reservation image includes:

- The resource reservation binary at `/usr/bin/kai-scheduler-resourcereservation`, started through the upstream entry
  point `/workspace/app`.
- The license and notice texts under `/usr/share/licenses/kai-scheduler-resourcereservation/`: `LICENSE`, `NOTICE`,
  `COPYRIGHT` on 0.19 and 0.22 only, and `third_party/` with the notices of every compiled-in Go module, `MODULES.txt`,
  and the Go `LICENSE` and `PATENTS`. `/workspace/NOTICE`, and `/workspace/COPYRIGHT` on 0.19 and 0.22, point to these
  files.
- CA certificates and time zone data.

The image does not include the NVIDIA Management Library (NVML). On GPU nodes the NVIDIA container runtime injects
`libnvidia-ml.so.1` from the host driver. The image is built on Debian 13 only: the NVML Go bindings need glibc, so
there is no Alpine variant.

## Start a kai-scheduler-resourcereservation image

KAI Scheduler's binder creates one resource reservation pod for each GPU that fractional GPU workloads share. The pod
requests the whole GPU, reads the GPU's UUID through NVML, writes it to its own `run.ai/reserve_for_gpu_index`
annotation, and keeps running so the GPU stays reserved. You don't start it by hand: point the
[KAI Scheduler Helm chart](https://github.com/kai-scheduler/KAI-scheduler) at this image. Use a runtime tag in the
cluster.

### Run resource reservation directly

The binary needs its pod in a cluster. Without one, it exits with `unable to get kubeconfig`. Pass `-help` to print its
flags without a cluster:

```bash
$ docker run --rm dhi.io/kai-scheduler-resourcereservation:<tag> -help
```

### Install KAI Scheduler with this image

The chart builds every KAI image as `<global.registry>/<image name>:<tag>`, and binder passes the reservation image to
the pods it creates. There is no per-component registry setting, so put this image in a registry path of your own, next
to copies of the other KAI images, set `global.registry` to that path, and select this image with
`binder.resourceReservationImage.name`.

Copy the images for the chart version you install. The Debian 13 runtime and FIPS variants publish `v`-prefixed tags,
such as `v0.19.2` and `v0.19.2-fips`, which match the tags the chart resolves by default:

```bash
$ docker buildx imagetools create \
  --tag <your-namespace>/dhi-kai-scheduler-resourcereservation:v0.19.2 \
  dhi.io/kai-scheduler-resourcereservation:v0.19.2
$ for image in operator admission binder podgrouper scheduler podgroupcontroller queuecontroller \
    nodescaleadjuster scalingpod numa-placement-exporter helm-hooks; do
    docker buildx imagetools create \
      --tag <your-namespace>/$image:v0.19.2 \
      ghcr.io/kai-scheduler/kai-scheduler/$image:v0.19.2
  done
```

For chart versions `v0.16.20`, `v0.14.15` and `v0.12.30`, replace `helm-hooks` with `crd-upgrader`. Chart versions
`v0.14.15` and `v0.12.30` have no `numa-placement-exporter` image.

Create a pull secret for your registry and install the chart. `global.imagePullSecrets` is passed to every KAI component
and `global.securityContext` runs the containers as the image's nonroot user:

```bash
$ kubectl create namespace kai-scheduler
$ kubectl -n kai-scheduler create secret docker-registry mirror-pull-secret \
  --docker-server=<your-registry> --docker-username=<username> --docker-password=<token>
$ helm install kai-scheduler oci://ghcr.io/kai-scheduler/kai-scheduler/kai-scheduler \
  --version v0.19.2 --namespace kai-scheduler \
  --set global.registry=<your-namespace> \
  --set 'global.imagePullSecrets[0].name=mirror-pull-secret' \
  --set binder.resourceReservationImage.name=dhi-kai-scheduler-resourcereservation \
  --set global.securityContext.runAsUser=65532 \
  --set global.securityContext.runAsGroup=65532
```

Binder starts the reservation pods in the `kai-resource-reservation` namespace, which the chart creates, under a service
account that names the same pull secret. Create the secret there after the install, or those pods can't pull this image
from your registry:

```bash
$ kubectl -n kai-resource-reservation create secret docker-registry mirror-pull-secret \
  --docker-server=<your-registry> --docker-username=<username> --docker-password=<token>
```

Without `global.securityContext`, the operator runs KAI containers as user `10000`. On chart `v0.16.20` and later,
binder applies the same security context to the reservation pods; on `v0.14.15` and `v0.12.30` they run as the image's
user `65532`. The reservation pod writes no files, so it needs no writable volume or `fsGroup`.

Chart `v0.12.30` reads `binder.resourceReservationImage.name` but not `binder.resourceReservationImage.tag`. The
reservation image tag is the operator's tag, `v0.12.30` by default, which this image publishes.

### Select the FIPS images

The chart's FIPS setting appends `-fips` to every KAI image tag, so your registry path needs the `-fips` tag of every
image you copied. If you set `binder.resourceReservationImage.tag`, keep it without the suffix.

| Chart version         | FIPS setting               |
| :-------------------- | :------------------------- |
| `v0.19.2`, `v0.18.10` | `--set global.fipsMode=on` |
| `v0.16.20`            | `--set global.fips=true`   |
| `v0.14.15`            | None                       |
| `v0.12.30`            | None                       |

`global.fipsMode=only` also sets `GODEBUG=fips140=only,tlsmlkem=0` on every KAI container, the reservation pods
included.

Chart versions `v0.14.15` and `v0.12.30` have no FIPS setting, and upstream publishes no FIPS images for them. To run
the FIPS variant of this image with `v0.14.15`, add `--set binder.resourceReservationImage.tag=v0.14.15-fips`. With
`v0.12.30`, copy `dhi.io/kai-scheduler-resourcereservation:v0.12.30-fips` to
`<your-namespace>/dhi-kai-scheduler-resourcereservation:v0.12.30` in place of the runtime image.

The FIPS variants cover the Go cryptography linked into the binary, built with the Go Cryptographic Module v1.0.0 and
running in FIPS 140-3 mode by default. They also include the OpenSSL FIPS provider and set
`OPENSSL_CONF=/usr/lib/ssl/openssl.cnf`. The NVML library that the NVIDIA container runtime injects from the host is
outside the image and is not part of the FIPS claim.

## Common kai-scheduler-resourcereservation use cases

### Check the reservation pods

Each reservation pod records the UUID of the GPU it holds. List them with their nodes and GPUs:

```bash
$ kubectl -n kai-resource-reservation get pods \
  -o custom-columns='NAME:.metadata.name,NODE:.spec.nodeName,GPU:.metadata.annotations.run\.ai/reserve_for_gpu_index'
```

The process serves controller-runtime metrics on port `8080`:

```bash
$ kubectl -n kai-resource-reservation port-forward pod/<pod-name> 8080:8080
$ curl -s localhost:8080/metrics
```

A pod on a node without the NVIDIA container runtime exits with `unable to initialize NVML: ERROR_LIBRARY_NOT_FOUND`.

### Reserve a GPU with a standalone pod

To check the image on a GPU node without binder, run a pod like the ones binder creates. It needs `POD_NAME` and
`POD_NAMESPACE` from the downward API, exactly one GPU, and a service account that may get, list, patch, update and
watch pods. The pod also needs a pull secret for `dhi.io` named `dhi-pull-secret`.

If you installed the KAI Scheduler chart, keep `roleRef.kind: ClusterRole` in the manifest below to use the chart's
`kai-resource-reservation` ClusterRole.

Without the chart, change `roleRef.kind` to `Role` in the RoleBinding and create the Role in the pod's namespace before
applying the manifest.

```bash
$ kubectl create role kai-resource-reservation --verb=get,list,patch,update,watch --resource=pods
```

Save the manifest as `gpu-reservation-demo.yaml`.

```yaml
apiVersion: v1
kind: ServiceAccount
metadata:
  name: gpu-reservation-demo
imagePullSecrets:
  - name: dhi-pull-secret
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: gpu-reservation-demo
subjects:
  - kind: ServiceAccount
    name: gpu-reservation-demo
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: kai-resource-reservation
---
apiVersion: v1
kind: Pod
metadata:
  name: gpu-reservation-demo
spec:
  serviceAccountName: gpu-reservation-demo
  securityContext:
    runAsNonRoot: true
    runAsUser: 65532
    runAsGroup: 65532
  containers:
    - name: resource-reservation
      image: dhi.io/kai-scheduler-resourcereservation:<tag>
      env:
        - name: POD_NAME
          valueFrom:
            fieldRef:
              fieldPath: metadata.name
        - name: POD_NAMESPACE
          valueFrom:
            fieldRef:
              fieldPath: metadata.namespace
      resources:
        limits:
          nvidia.com/gpu: 1
      securityContext:
        allowPrivilegeEscalation: false
        capabilities:
          drop: ["ALL"]
```

```bash
$ kubectl create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<token>
$ kubectl apply -f gpu-reservation-demo.yaml
$ kubectl wait pod/gpu-reservation-demo --timeout=180s \
  --for=jsonpath='{.metadata.annotations.run\.ai/reserve_for_gpu_index}'
$ kubectl get pod gpu-reservation-demo -o jsonpath='{.metadata.annotations.run\.ai/reserve_for_gpu_index}'
```

The pod schedules only on a node where the NVIDIA device plugin advertises `nvidia.com/gpu` and whose container runtime
injects NVML, such as the NVIDIA container runtime. `kubectl apply` returns before the pod starts, so `kubectl wait`
blocks until the pod writes the annotation. The last command then prints the UUID of the GPU, such as `GPU-` followed by
a UUID. If the wait times out, check `kubectl describe pod gpu-reservation-demo` for scheduling events and
`kubectl logs gpu-reservation-demo` for NVML errors.

The pod keeps running and holds the GPU until you delete it. Delete it to release the GPU:

```bash
$ kubectl delete -f gpu-reservation-demo.yaml
```

If you created the Role for this demo, remove it from the same namespace.

```bash
$ kubectl delete role kai-resource-reservation
```

## Non-hardened images vs. Docker Hardened Images

- The entry point `/workspace/app`, the working directory `/workspace` and the nonroot user `65532` are the same as in
  the upstream image.
- Tags have no `v` prefix. The Debian 13 runtime and FIPS variants also publish `v<version>` and `v<version>-fips`.
- Upstream sets `LD_LIBRARY_PATH=/lib/distroless/`. This image doesn't set it: the binary loads the injected NVML
  library from the default library path.
- FIPS variants exist for every version, including 0.14 and 0.12, for which upstream publishes none.

## Third-party notices

The NVML API header compiled into the NVML Go bindings requires its Disclaimer and U.S. Government End Users Notice in
user documentation. The image ships the notice at
`/usr/share/licenses/kai-scheduler-resourcereservation/third_party/github.com/NVIDIA/go-nvml/NVML-HEADER-NOTICE`:

```text
Copyright 1993-2025 NVIDIA Corporation.  All rights reserved.

NOTICE TO USER:

This source code is subject to NVIDIA ownership rights under U.S. and
international Copyright laws.  Users and possessors of this source code
are hereby granted a nonexclusive, royalty-free license to use this code
in individual and commercial software.

NVIDIA MAKES NO REPRESENTATION ABOUT THE SUITABILITY OF THIS SOURCE
CODE FOR ANY PURPOSE.  IT IS PROVIDED "AS IS" WITHOUT EXPRESS OR
IMPLIED WARRANTY OF ANY KIND.  NVIDIA DISCLAIMS ALL WARRANTIES WITH
REGARD TO THIS SOURCE CODE, INCLUDING ALL IMPLIED WARRANTIES OF
MERCHANTABILITY, NONINFRINGEMENT, AND FITNESS FOR A PARTICULAR PURPOSE.
IN NO EVENT SHALL NVIDIA BE LIABLE FOR ANY SPECIAL, INDIRECT, INCIDENTAL,
OR CONSEQUENTIAL DAMAGES, OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS
OF USE, DATA OR PROFITS,  WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE
OR OTHER TORTIOUS ACTION,  ARISING OUT OF OR IN CONNECTION WITH THE USE
OR PERFORMANCE OF THIS SOURCE CODE.

U.S. Government End Users.   This source code is a "commercial item" as
that term is defined at  48 C.F.R. 2.101 (OCT 1995), consisting  of
"commercial computer  software"  and "commercial computer software
documentation" as such terms are  used in 48 C.F.R. 12.212 (SEPT 1995)
and is provided to the U.S. Government only as a commercial end item.
Consistent with 48 C.F.R.12.212 and 48 C.F.R. 227.7202-1 through
227.7202-4 (JUNE 1995), all U.S. Government End Users acquire the
source code with only those rights set forth herein.

Any use of this source code in individual and commercial software must
include, in the user documentation and internal comments to the code,
the above Disclaimer and U.S. Government End Users Notice.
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
