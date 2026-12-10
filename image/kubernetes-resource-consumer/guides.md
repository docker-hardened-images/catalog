## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kubernetes-resource-consumer:<tag>`
- Mirrored image: `<your-registry>/<your-namespace>/dhi-kubernetes-resource-consumer:<tag>`, where `<your-registry>` is
  the host of your mirror (for Docker Hub, `docker.io`)

For the examples with the public tags, you must first use `docker login dhi.io` to authenticate to the registry to pull
the images.

Replace `<tag>` with the tag you want to run, for example `1` (Debian), `1-alpine` (Alpine), `1-fips`, or
`1-alpine-fips`. The FIPS tags (`1-fips`, `1-alpine-fips`, and their `-fips-dev` counterparts) are entitled variants:
pull them from your entitled mirror, as shown in [FIPS variants](#fips-variants), not from `dhi.io` with the examples
below.

resource-consumer is the load generator that the Kubernetes end-to-end (e2e) autoscaling tests run as the scale target
of a Horizontal Pod Autoscaler (HPA). On request, it burns CPU, allocates memory, or publishes a custom metric for a
fixed duration. For the upstream source and documentation, see
[the upstream resource-consumer source tree](https://github.com/kubernetes/kubernetes/tree/master/test/images/resource-consumer).

### What's included in this Kubernetes resource-consumer image

This Docker Hardened Kubernetes resource-consumer image includes:

- `consumer` — the HTTP server and the image entrypoint. It listens on port 8080 and accepts a single flag, `-port`.
- `consume-cpu` — the helper that `consumer` starts to burn the requested millicores for the requested duration.
- `stress` — the load generator (version 1.0.7) that `consumer` starts to allocate the requested memory for the
  requested duration.

You don't run `consume-cpu` or `stress` yourself; `consumer` starts them for each request.

## Start a Kubernetes resource-consumer image

### Basic usage

```bash
$ docker run -d --name resource-consumer -p 8080:8080 \
  dhi.io/kubernetes-resource-consumer:<tag>
```

Verify that it's running. `GET /metrics` returns `200 OK` (with an empty body until you publish a metric) and is the
endpoint to use for health checks and probes:

```bash
$ curl -s -o /dev/null -w '%{http_code}\n' http://localhost:8080/metrics
200
```

### Listen on a different port

`consumer` accepts one flag, `-port` (default `8080`). Arguments after the image name are passed to the `/consumer`
entrypoint:

```bash
$ docker run -d --name resource-consumer-8081 -p 8081:8081 \
  dhi.io/kubernetes-resource-consumer:<tag> -port=8081
```

## Common Kubernetes resource-consumer use cases

The load endpoints take their parameters as query strings and accept only `POST`; any other method returns
`400 Bad request. Not a POST request`. Each request runs for `durationSec` seconds and then stops on its own, and
concurrent requests add up. The only `GET` endpoint is `/metrics`.

### Generate CPU load

```bash
$ curl -X POST "http://localhost:8080/ConsumeCPU?millicores=250&durationSec=60"
ConsumeCPU
250 millicores
60 durationSec
```

The container's CPU usage rises to about a quarter of a core (about `25%` in `docker stats`):

```bash
$ docker stats --no-stream resource-consumer
```

### Generate memory load

```bash
$ curl -X POST "http://localhost:8080/ConsumeMem?megabytes=100&durationSec=60"
ConsumeMem
100 megabytes
60 durationSec
```

### Publish a custom metric

`BumpMetric` adds `delta` to a gauge with the given name, served in Prometheus text format on `GET /metrics`, and
subtracts it again after `durationSec`. Use it to test HPAs that scale on custom or external metrics.

```bash
$ curl -X POST "http://localhost:8080/BumpMetric?metric=QPS&delta=10&durationSec=60"
BumpMetric
QPS metric
10 delta
60 durationSec
$ curl http://localhost:8080/metrics
# HELP QPS info message.
# TYPE QPS gauge
QPS 10.000000
```

### Autoscale a Deployment in Kubernetes

The following manifest runs resource-consumer the way the e2e framework does: the default entrypoint on port 8080 behind
a Service on port 80, with a CPU request so that the HPA can compute utilization. The readiness probe uses
`GET /metrics` because the other endpoints reject `GET`. The security context matches the nonroot user of the runtime
tags (`1`, `1-alpine`, `1-fips`, `1-alpine-fips`), UID and GID 65532; use one of those tags, not a dev tag, which runs
as root.

Before you apply it, make sure that:

- The cluster serves the Resource Metrics API (`metrics.k8s.io`), usually from
  [Metrics Server](https://github.com/kubernetes-sigs/metrics-server). The CPU request alone isn't enough: without that
  API, the HPA can't read CPU utilization and never scales. `kubectl top pods` works once the API is available.

- The nodes can pull the image. Running `docker login dhi.io` on your workstation doesn't give the cluster credentials.
  Create an image pull secret named `dhi-pull` for `dhi.io` in the namespace, as described in
  [Pull an image from a private registry](https://kubernetes.io/docs/tasks/configure-pod-container/pull-image-private-registry/),
  for the public tags (`1`, `1-alpine`).

- For a FIPS tag (`1-fips` or `1-alpine-fips`), the image must come from your entitled mirror. Set `image` to
  `<your-registry>/<your-namespace>/dhi-kubernetes-resource-consumer:1-fips` (or `1-alpine-fips`), using the same
  `<your-registry>` host as the mirror login, and create the `dhi-pull` secret for that registry, not for `dhi.io`:

  ```bash
  $ kubectl create secret docker-registry dhi-pull --namespace <namespace> \
    --docker-server=<your-registry> --docker-username=<username> --docker-password=<token>
  ```

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: resource-consumer
spec:
  replicas: 1
  selector:
    matchLabels:
      app: resource-consumer
  template:
    metadata:
      labels:
        app: resource-consumer
    spec:
      securityContext:
        runAsNonRoot: true
        runAsUser: 65532
        runAsGroup: 65532
      imagePullSecrets:
        - name: dhi-pull
      containers:
        - name: resource-consumer
          image: dhi.io/kubernetes-resource-consumer:<tag>
          ports:
            - containerPort: 8080
          resources:
            requests:
              cpu: 500m
              memory: 200Mi
          readinessProbe:
            httpGet:
              path: /metrics
              port: 8080
---
apiVersion: v1
kind: Service
metadata:
  name: resource-consumer
spec:
  selector:
    app: resource-consumer
  ports:
    - port: 80
      targetPort: 8080
---
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata:
  name: resource-consumer
spec:
  scaleTargetRef:
    apiVersion: apps/v1
    kind: Deployment
    name: resource-consumer
  minReplicas: 1
  maxReplicas: 5
  metrics:
    - type: Resource
      resource:
        name: cpu
        target:
          type: Utilization
          averageUtilization: 50
```

Send load through the Service, for example from a port-forward. `kubectl port-forward` runs in the foreground, so start
it in one terminal. This example forwards local port 18080, because the Docker quick start above already uses 8080:

```bash
$ kubectl port-forward service/resource-consumer 18080:80
```

Then send the request from a second terminal:

```bash
$ curl -X POST "http://localhost:18080/ConsumeCPU?millicores=400&durationSec=300"
```

A port-forward sends every request to a single pod. The e2e framework spreads requests across pods with a separate
controller (`agnhost resource-consumer-controller`).

To run resource-consumer as a sidecar, as the e2e framework also does, override the command so that it listens on
another port:

```yaml
- name: resource-consumer-sidecar
  image: dhi.io/kubernetes-resource-consumer:<tag>
  command: ["/consumer", "-port=8081"]
  ports:
    - containerPort: 8081
```

### Use with the Kubernetes e2e autoscaling tests

The Kubernetes e2e tests pin the resource-consumer tag per branch in `test/utils/image/manifest.go`: `1.15.0` on
`master`, `1.14` on `release-1.36` and `release-1.37`, and `1.13` on `release-1.34` and `release-1.35`. From 1.13 to
1.15.0 the Go sources only lost an unused constant and the `// +build` constraint lines, so this 1.15.0 image serves the
same API as the image pinned on any of those branches.

The e2e framework builds the reference as `<registry>/resource-consumer:<pinned tag>`, where `<registry>` is the
`promoterE2eRegistry` group (default `registry.k8s.io/e2e-test-images`). To change it, point `KUBE_TEST_REPO_LIST` at a
YAML file (a path or an `http(s)://` URL) that sets that key:

```yaml
promoterE2eRegistry: <your-registry>/e2e-test-images
```

Each key in that file moves one registry group, and keys you leave out keep their defaults. The image name and tag don't
change, so mirror this image to `<your-registry>/e2e-test-images/resource-consumer` with the tag the branch pins (for
example `1.14` on `release-1.37`). `promoterE2eRegistry` also serves the other e2e test images, including the `agnhost`
image whose `resource-consumer-controller` the autoscaling tests start next to resource-consumer, so mirror every image
those tests use from that group at its pinned tag, or the tests fail to pull them.

## Non-hardened images vs. Docker Hardened Images

The entrypoint (`/consumer`), working directory (`/`), port (8080), and HTTP API match the upstream
`registry.k8s.io/e2e-test-images/resource-consumer` image. The differences are:

- **Nonroot user**: the runtime and FIPS tags run as UID and GID 65532. The upstream image runs as root.
  resource-consumer doesn't need root privileges, and port 8080 is unprivileged, so no changes are needed. The pod can
  set `runAsNonRoot: true`.
- **No shell or package manager**: the upstream image is Debian-based and includes a shell, coreutils, and `apt`. The
  runtime tags include only `consumer`, `consume-cpu`, `stress`, and their runtime libraries, plus, in `1-fips` and
  `1-alpine-fips`, the `openssl` command and the OpenSSL FIPS provider. Commands such as `kubectl exec <pod> -- sh`
  fail. Use a dev tag or Docker Debug instead.
- **Binary locations**: `consumer` and `stress` are installed in `/usr/bin`, and `consume-cpu` in
  `/usr/lib/kubernetes-resource-consumer`. The upstream paths `/consumer` and `/consume-cpu/consume-cpu` are kept as
  symlinks, so manifests that set `command: ["/consumer", ...]` work unchanged.

### Debug with a dev variant

The dev tags (`1-dev`, `1-alpine-dev`, and their `-fips-dev` counterparts) run as root and add `bash`, coreutils,
findutils, and the package manager (`apt` on Debian, `apk` on Alpine). They keep the same entrypoint, so you can run one
in place of the runtime tag and open a shell in it. This example publishes host port 8082 so that it doesn't collide
with the quick-start container on 8080; alternatively, remove that container first with
`docker rm -f resource-consumer`:

```bash
$ docker run -d --name resource-consumer-dev -p 8082:8080 \
  dhi.io/kubernetes-resource-consumer:1-dev
$ docker exec -it resource-consumer-dev bash
```

### FIPS variants

The FIPS tags are `1-fips`, `1-alpine-fips`, and their `-fips-dev` counterparts. In them:

- `consumer` is built with `GOFIPS140=v1.0.0-c2097c7c` and links the Go Cryptographic Module, with FIPS mode on by
  default.
- `consume-cpu` is built with the same setting, but it performs no cryptography, so it links no module code.
- The image also ships OpenSSL, with the OpenSSL FIPS provider active by default. It is the operating system's
  cryptographic provider, used by the `openssl` command; neither Go binary uses it.

resource-consumer serves plain HTTP, not TLS, and performs no cryptographic operations, so the FIPS tags behave like the
standard tags, with the same entrypoint, port, and API. `1-fips` and `1-alpine-fips` run as the nonroot user, UID and
GID 65532; the `-fips-dev` tags run as root, like the other dev tags.

### Pull a FIPS tag from your mirror

FIPS tags come from your entitled mirror, so log in to that registry instead of `dhi.io`. Replace `<your-registry>` with
the registry that hosts your mirror (for Docker Hub, `docker.io`) and `<your-namespace>` with your namespace:

```bash
$ docker login <your-registry>
$ docker pull <your-registry>/<your-namespace>/dhi-kubernetes-resource-consumer:1-fips
$ docker run -d --name resource-consumer-fips -p 8080:8080 \
  <your-registry>/<your-namespace>/dhi-kubernetes-resource-consumer:1-fips
```

Use `1-alpine-fips` in place of `1-fips` for the Alpine FIPS image. For the Kubernetes deployment, see
[Autoscale a Deployment in Kubernetes](#autoscale-a-deployment-in-kubernetes).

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
