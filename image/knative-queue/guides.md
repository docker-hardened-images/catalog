## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/<repository>:<tag>`
- Mirrored image: `<your-namespace>/dhi-<repository>:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

FIPS tags are available through a DHI Select or Enterprise subscription. Mirror the repository to your organization
first and pull FIPS tags from the mirror, for example `<your-namespace>/dhi-knative-queue:<tag>`.

## Start a Knative queue-proxy image

The queue-proxy is the sidecar that Knative Serving injects into every Revision pod. It receives traffic on port 8012,
enforces the Revision's container concurrency, forwards each request to the user container on `USER_PORT`, answers the
readiness probe for the pod, and reports request statistics to the autoscaler on port 9090. The Knative Serving
controller configures it entirely through environment variables. It reads no flags and no configuration file. It runs on
a read-only root filesystem with no `tmpfs` mounts, as Knative Serving runs it.

### Quick start: proxy requests to an application

This example reproduces a Revision pod with Docker: an application listening on port 8080, and the queue-proxy sharing
its network namespace in front of it. The application here is `traefik/whoami`, which echoes each request it receives.

```bash
$ docker run -d --name user-app -p 127.0.0.1:8012:8012 traefik/whoami:v1.11 --port 8080

$ docker run -d --name queue-proxy --network container:user-app \
  --read-only --cap-drop ALL --security-opt no-new-privileges \
  -e SERVING_NAMESPACE=default -e SERVING_CONFIGURATION=hello -e SERVING_REVISION=hello-00001 \
  -e SERVING_POD=hello-pod -e SERVING_POD_IP=127.0.0.1 \
  -e QUEUE_SERVING_PORT=8012 -e QUEUE_SERVING_TLS_PORT=8112 -e USER_PORT=8080 \
  -e CONTAINER_CONCURRENCY=0 -e REVISION_TIMEOUT_SECONDS=300 \
  -e SERVING_LOGGING_CONFIG= -e SERVING_LOGGING_LEVEL= \
  -e SERVING_READINESS_PROBE='{"tcpSocket":{"port":8080,"host":"127.0.0.1"},"successThreshold":1}' \
  dhi.io/knative-queue:<tag>
```

Send a request through the queue-proxy. The application answers, and its echo shows the request arrived through the
proxy with an `X-Forwarded-For` header added:

```bash
$ curl -s http://127.0.0.1:8012/hello
...
GET /hello HTTP/1.1
Host: 127.0.0.1:8012
User-Agent: curl/8.7.1
Accept: */*
...
X-Forwarded-For: 172.17.0.1
```

Send the readiness probe that kubelet sends to the queue-proxy container. It returns `200` while the application accepts
connections on port 8080, and `503` when it does not:

```bash
$ curl -s -o /dev/null -w '%{http_code}\n' -H 'K-Network-Probe: queue' -A 'kube-probe/1.35' http://127.0.0.1:8012/
200
```

Clean up:

```bash
$ docker rm -f queue-proxy user-app
```

Without the injected environment, the queue-proxy exits with status 1 and names the first missing variable:

```bash
$ docker run --rm dhi.io/knative-queue:<tag>
required key CONTAINER_CONCURRENCY missing value
```

## Common Knative queue-proxy use cases

### Use the image in Knative Serving

Knative Serving reads the queue-proxy image from the `queue-sidecar-image` key of the `config-deployment` ConfigMap in
the `knative-serving` namespace. These steps assume a running Knative Serving installation of the same release line as
the image tag; to install one, see
[Installing Knative Serving using YAML files](https://knative.dev/docs/install/yaml-install/serving/install-serving-with-yaml/).

The kubelet needs registry credentials in each namespace that runs Knative Services. A `docker login` on your
workstation does not authenticate the kubelet. Create a registry secret for `dhi.io` in each of those namespaces:

```bash
$ kubectl create secret docker-registry dhi-pull -n default \
  --docker-server=dhi.io --docker-username=<your-docker-id> --docker-password=<your-access-token>
```

Revision pods inherit pull secrets from their service account only when their `imagePullSecrets` list is empty. For
those Revisions, add `dhi-pull` to the service account (`default` unless the Service sets `serviceAccountName`). Check
whether that account already lists pull secrets:

```bash
$ kubectl get serviceaccount default -n default -o jsonpath='{.imagePullSecrets}'
```

If it prints nothing, add the secret:

```bash
$ kubectl patch serviceaccount default -n default -p '{"imagePullSecrets":[{"name":"dhi-pull"}]}'
```

If it lists other secrets, append `dhi-pull` to preserve them:

```bash
$ kubectl patch serviceaccount default -n default --type json \
  -p '[{"op":"add","path":"/imagePullSecrets/-","value":{"name":"dhi-pull"}}]'
```

For a mirrored repository, create the secret for your mirror's registry instead
(`--docker-server=https://index.docker.io/v1/` for Docker Hub).

If a Service sets `spec.template.spec.imagePullSecrets`, add `dhi-pull` to that list and keep the existing entries. This
creates a new Revision. Existing Revisions are immutable. For any existing Revision with an explicit list, add the DHI
registry credentials to a Secret it already references while preserving that Secret's other credentials, or move traffic
to a prepared successor and retire the old Revision before proceeding.

The ConfigMap change applies across the cluster and rolls the Deployments for existing Revisions as they are reconciled.
Verify that every affected Revision can pull the image through its effective pull secrets before patching the ConfigMap.
Replacement pods without credentials can fail with `ErrImagePull`.

```bash
$ kubectl patch configmap config-deployment -n knative-serving --type merge \
  -p '{"data":{"queue-sidecar-image":"dhi.io/knative-queue:<tag>"}}'
```

Deploy a Service to see the queue-proxy in a Revision pod:

```yaml
apiVersion: serving.knative.dev/v1
kind: Service
metadata:
  name: hello
  namespace: default
spec:
  template:
    spec:
      containers:
        - image: ghcr.io/knative/helloworld-go:latest
          ports:
            - containerPort: 8080
          env:
            - name: TARGET
              value: "Docker Hardened Images"
```

```bash
$ kubectl apply -f hello.yaml
$ kubectl wait ksvc hello -n default --for condition=ConfigurationsReady --timeout=180s
$ kubectl get pod -n default -l serving.knative.dev/service=hello \
  -o jsonpath='{range .items[0].spec.containers[*]}{.name}{"\t"}{.image}{"\n"}{end}'
user-container	ghcr.io/knative/helloworld-go@sha256:...
queue-proxy	dhi.io/knative-queue:<tag>
```

The Revision becomes ready only after its pod passes the readiness probe that the queue-proxy answers, so a ready
Configuration shows the queue-proxy is serving.

### Serve system-internal TLS

When Knative Serving's system-internal TLS is enabled, the controller mounts a certificate as `tls.crt` and `tls.key` in
`/var/lib/knative/certs`, and the queue-proxy then also serves HTTPS on `QUEUE_SERVING_TLS_PORT` (8112) for the
activator. The files must be readable by UID 65532. The minimum TLS version defaults to 1.3; operators change it with
the `queue-sidecar-tls-min-version` key of `config-deployment`, which the controller passes as
`QUEUE_PROXY_TLS_MIN_VERSION`.

To try it with Docker, create a self-signed certificate, start the application with port 8112 published, and mount the
certificate directory into the queue-proxy:

```bash
$ mkdir certs
$ openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 1 \
  -keyout certs/tls.key -out certs/tls.crt -subj /CN=localhost
$ chmod 644 certs/tls.key certs/tls.crt

$ docker run -d --name user-app -p 127.0.0.1:8112:8112 traefik/whoami:v1.11 --port 8080

$ docker run -d --name queue-proxy --network container:user-app --read-only \
  -v "$PWD/certs:/var/lib/knative/certs:ro" \
  -e SERVING_NAMESPACE=default -e SERVING_CONFIGURATION=hello -e SERVING_REVISION=hello-00001 \
  -e SERVING_POD=hello-pod -e SERVING_POD_IP=127.0.0.1 \
  -e QUEUE_SERVING_PORT=8012 -e QUEUE_SERVING_TLS_PORT=8112 -e USER_PORT=8080 \
  -e CONTAINER_CONCURRENCY=0 -e REVISION_TIMEOUT_SECONDS=300 \
  -e SERVING_LOGGING_CONFIG= -e SERVING_LOGGING_LEVEL= \
  dhi.io/knative-queue:<tag>

$ curl -sk --http1.1 https://127.0.0.1:8112/secure | grep GET
GET /secure HTTP/1.1
```

The queue-proxy logs `Starting tls server main :8112` when it finds both files. The key is world-readable here only so
the container's UID can read it; in Kubernetes the controller mounts it from a Secret.

Clean up:

```bash
$ docker rm -f queue-proxy user-app
$ rm -r certs
```

### Export request metrics

With `request-metrics-protocol: prometheus` in the `config-observability` ConfigMap, the controller sets
`OBSERVABILITY_CONFIG` so that the queue-proxy serves Prometheus request metrics on port 9091. With Docker, pass the
same setting and publish the port:

```bash
$ docker run -d --name user-app -p 127.0.0.1:8012:8012 -p 127.0.0.1:9091:9091 traefik/whoami:v1.11 --port 8080

$ docker run -d --name queue-proxy --network container:user-app --read-only \
  -e SERVING_NAMESPACE=default -e SERVING_CONFIGURATION=hello -e SERVING_REVISION=hello-00001 \
  -e SERVING_POD=hello-pod -e SERVING_POD_IP=127.0.0.1 \
  -e QUEUE_SERVING_PORT=8012 -e QUEUE_SERVING_TLS_PORT=8112 -e USER_PORT=8080 \
  -e CONTAINER_CONCURRENCY=0 -e REVISION_TIMEOUT_SECONDS=300 \
  -e SERVING_LOGGING_CONFIG= -e SERVING_LOGGING_LEVEL= \
  -e OBSERVABILITY_CONFIG='{"requestMetrics":{"protocol":"prometheus"}}' \
  dhi.io/knative-queue:<tag>

$ curl -s http://127.0.0.1:8012/ > /dev/null
$ curl -s http://127.0.0.1:9091/metrics | grep -c 'http_response_status_code="200"'
```

The last command prints a non-zero count once the request has been recorded.

Clean up:

```bash
$ docker rm -f queue-proxy user-app
```

### Graceful shutdown

On `SIGTERM` the queue-proxy fails its readiness probe with `503`, waits until no request has arrived for 30 seconds,
then exits with status 0. Knative Serving sets a `preStop` hook on the user container that calls `/wait-for-drain` on
the admin port 8022, so the user container is not stopped while requests are still in flight. Knative Serving sets the
pod's termination grace period to the Revision's `timeoutSeconds` (300 seconds by default). A `timeoutSeconds` below 30
lets Kubernetes kill the pod before the drain completes.

Upstream documentation:

- https://knative.dev/docs/serving/
- https://knative.dev/docs/serving/request-flow/
- https://knative.dev/docs/serving/encryption/system-internal-tls/

## Non-hardened images vs. Docker Hardened Images

| Item                 | Upstream image (`gcr.io/knative-releases/knative.dev/serving/cmd/queue`) | Docker Hardened Image                                                        |
| :------------------- | :----------------------------------------------------------------------- | :--------------------------------------------------------------------------- |
| Entry point          | `/ko-app/queue`                                                          | `queue`, which resolves to `/usr/bin/queue`                                  |
| Upstream binary path | `/ko-app/queue`                                                          | `/ko-app/queue` is kept as a symlink to `/usr/bin/queue`                     |
| User                 | `65532`                                                                  | `65532` (runtime variants), `root` (`dev` variants)                          |
| `KO_DATA_PATH`       | Set to `/var/run/ko`                                                     | Not set. The queue-proxy reads no `kodata` files                             |
| `PATH`               | Includes `/ko-app`                                                       | Standard `PATH`. `queue` resolves from `/usr/bin`                            |
| Platforms            | `linux/amd64`, `linux/arm64`, `linux/arm/v7`, `linux/s390x`              | `linux/amd64`, `linux/arm64`                                                 |
| FIPS                 | No FIPS variant                                                          | FIPS variants use the Go FIPS 140-3 module, which refuses X25519 in TLS      |
| Shell and tools      | None                                                                     | None in runtime variants. `dev` variants include a shell and package manager |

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

   Update the base image in your application's Dockerfile to the hardened image you found in the previous step.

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
