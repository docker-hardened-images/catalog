## How to use this image

The standard examples use the public image. If you've mirrored the repository, use the mirrored reference instead. FIPS
tags are available only from an [entitled mirror](#run-the-fips-variants).

For example:

- Public image: `dhi.io/victoriametrics-victoria-metrics:<tag>`
- Mirrored image: `<your-namespace>/dhi-victoriametrics-victoria-metrics:<tag>`

For the public examples, first run `docker login dhi.io`.

### Image tags

| Tag                 | Base        | Variant                |
| ------------------- | ----------- | ---------------------- |
| `1`                 | Debian 13   | Runtime                |
| `1-dev`             | Debian 13   | Build-time (dev)       |
| `1-fips`            | Debian 13   | Runtime, FIPS          |
| `1-fips-dev`        | Debian 13   | Build-time (dev), FIPS |
| `1-alpine`          | Alpine 3.24 | Runtime                |
| `1-alpine-dev`      | Alpine 3.24 | Build-time (dev)       |
| `1-alpine-fips`     | Alpine 3.24 | Runtime, FIPS          |
| `1-alpine-fips-dev` | Alpine 3.24 | Build-time (dev), FIPS |

The same variants are published with minor and full versions, such as `1.159` and `1.159.0-alpine-fips`, and with the
distribution release in the tag, such as `1.159.0-debian13` and `1.159.0-alpine3.24`.

## Start a VictoriaMetrics server

VictoriaMetrics is a single binary that stores time series on local disk and serves its ingestion APIs, the
Prometheus-compatible query API, and the vmui web UI on port 8428. The entrypoint is `/victoria-metrics-prod`, as in the
upstream image, so you pass VictoriaMetrics flags as the container command.

The following command starts VictoriaMetrics with a named volume for its data:

```bash
docker run -d --name victoria-metrics -p 127.0.0.1:8428:8428 \
  -v victoria-metrics-data:/victoria-metrics-data \
  dhi.io/victoriametrics-victoria-metrics:1
```

By default, anyone who can reach port 8428 can write and read metrics: the ingestion and query APIs and vmui require no
credentials. The examples in this guide therefore publish the port on the host's loopback interface only. Before you
publish it on a wider address, turn on authentication, for example HTTP basic authentication with `-httpAuth.username`
and `-httpAuth.password`, or put an authenticating proxy in front of it.

Wait until it's ready. The server takes a moment to start, so this command retries for up to 30 seconds. It may print a
connection error while it waits, and then prints `OK`:

```bash
curl -sS --fail --retry 30 --retry-delay 1 --retry-all-errors http://localhost:8428/health
```

### Send and query metrics

Import a sample in the Prometheus text format, then ask VictoriaMetrics to flush recently ingested data to storage:

```bash
curl -d 'temperature_celsius{room="kitchen"} 21.5' http://localhost:8428/api/v1/import/prometheus
curl -X POST http://localhost:8428/internal/force_flush
```

The sample is searchable about a second after the flush. By default, queries also leave out points from the last 30
seconds (`-search.latencyOffset`), so this query passes `latency_offset=1ms` to see the new sample right away:

```bash
curl 'http://localhost:8428/api/v1/query?query=temperature_celsius&latency_offset=1ms'
```

The response is a Prometheus API vector with the `temperature_celsius{room="kitchen"}` series and its value, `21.5`.

To explore metrics in a browser, open vmui at `http://localhost:8428/vmui/`. VictoriaMetrics also serves its own metrics
in Prometheus format at `http://localhost:8428/metrics`.

The same port accepts Prometheus remote write, InfluxDB line protocol, and other formats. See
[How to import time series data](https://docs.victoriametrics.com/victoriametrics/single-server-victoriametrics/#how-to-import-time-series-data)
and [MetricsQL](https://docs.victoriametrics.com/victoriametrics/metricsql/) in the VictoriaMetrics documentation.

## Common VictoriaMetrics use cases

Each example starts its own server on host port 8428, and most of them name the container `victoria-metrics`. Before you
switch to another example, stop and remove the previous server with
`docker stop victoria-metrics && docker rm victoria-metrics`, or with `docker compose down` for the Compose example.
Neither deletes named volumes or host directories, and both stop the server gracefully so it writes recently ingested
data to disk. Avoid `docker rm -f`, which kills the server and loses data ingested in the last few seconds.

### Store data in a host directory

The image runs as UID and GID `65532` and creates its data directories, `/victoria-metrics-data` and `/storage`, owned
by that user. A new named volume mounted at either path inherits that ownership. A host bind mount keeps the host
directory's ownership instead, so VictoriaMetrics exits at startup with
`cannot create lock file "/victoria-metrics-data/flock.lock": ... permission denied`. Change the owner of the host
directory before you start the container:

```bash
mkdir victoria-metrics-data
sudo chown -R 65532:65532 ./victoria-metrics-data
docker run -d --name victoria-metrics -p 127.0.0.1:8428:8428 \
  -v "$PWD/victoria-metrics-data:/victoria-metrics-data" \
  dhi.io/victoriametrics-victoria-metrics:1
```

### Run with Docker Compose

This Compose file uses the same flags and `/storage` data path as upstream's `compose-vm-single.yml`, without the
vmalert proxy. It accepts Graphite on port 2003, OpenTSDB on port 4242, and InfluxDB line protocol on port 8089, in
addition to the HTTP APIs on port 8428. The health check uses the binary's `-healthcheck` flag, because the runtime
image has no shell, `curl`, or `wget`:

```yaml
services:
  victoriametrics:
    image: dhi.io/victoriametrics-victoria-metrics:1
    ports:
      - "127.0.0.1:8428:8428"
      - "127.0.0.1:8089:8089"
      - "127.0.0.1:8089:8089/udp"
      - "127.0.0.1:2003:2003"
      - "127.0.0.1:2003:2003/udp"
      - "127.0.0.1:4242:4242"
    volumes:
      - vmdata:/storage
    command:
      - "--storageDataPath=/storage"
      - "--graphiteListenAddr=:2003"
      - "--opentsdbListenAddr=:4242"
      - "--httpListenAddr=:8428"
      - "--influxListenAddr=:8089"
    healthcheck:
      test: ["CMD", "/victoria-metrics-prod", "-healthcheck"]
      interval: 10s
      timeout: 5s
      retries: 5
    restart: always

volumes:
  vmdata: {}
```

Start it and wait for the health check to pass:

```bash
docker compose up -d --wait
```

Write a point in InfluxDB line protocol over HTTP and flush it. VictoriaMetrics stores the `temperature` field of the
`weather` measurement as the metric `weather_temperature`:

```bash
curl -d 'weather,room=kitchen temperature=21.5' http://localhost:8428/write
curl -X POST http://localhost:8428/internal/force_flush
```

About a second later, query it:

```bash
curl 'http://localhost:8428/api/v1/query?query=weather_temperature&latency_offset=1ms'
```

### Deploy with the VictoriaMetrics Helm chart

The upstream [victoria-metrics-single](https://docs.victoriametrics.com/helm/victoria-metrics-single/) chart can run
this image. Set the tag explicitly, because the chart defaults to the upstream `v`-prefixed tag, which this repository
doesn't publish. The chart stores data on a persistent volume at `/storage` and sets no pod security context, so the
volume keeps its own ownership. Set `fsGroup` to `65532` so that the image's user can write to it.

Create a Kubernetes image pull secret for `dhi.io` in the target namespace first, as described in
[Use a Docker Hardened Image in Kubernetes](https://docs.docker.com/dhi/how-to/k8s/), and replace
`<your-registry-secret>` with its name:

```bash
helm repo add victoriametrics https://victoriametrics.github.io/helm-charts
helm repo update

helm upgrade --install victoria-metrics victoriametrics/victoria-metrics-single \
  --namespace victoria-metrics \
  --set "global.imagePullSecrets[0].name=<your-registry-secret>" \
  --set server.image.registry=dhi.io \
  --set server.image.repository=victoriametrics-victoria-metrics \
  --set server.image.tag=1 \
  --set server.podSecurityContext.fsGroup=65532
```

In your own manifests, set `securityContext.fsGroup: 65532` on the pod.

### Serve the API over HTTPS

Mount a certificate and key and pass the TLS flags. This example creates a self-signed ECDSA P-256 certificate, which
also works with the FIPS variants. The container runs as UID `65532`, so the key must be readable by that user. For a
local test, make it world-readable. In production, give UID `65532` read access instead:

```bash
mkdir certs
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 365 \
  -subj "/CN=localhost" -addext "subjectAltName=DNS:localhost" \
  -keyout certs/tls.key -out certs/tls.crt
chmod 0644 certs/tls.key

docker run -d --name victoria-metrics -p 127.0.0.1:8428:8428 -v "$PWD/certs:/certs:ro" \
  dhi.io/victoriametrics-victoria-metrics:1 \
  -tls -tlsCertFile=/certs/tls.crt -tlsKeyFile=/certs/tls.key

curl -sS --fail --retry 30 --retry-delay 1 --retry-all-errors --cacert certs/tls.crt https://localhost:8428/health
```

The `curl` command retries for up to 30 seconds while the server starts. It may print a connection error while it waits,
and then prints `OK`.

### Run the FIPS variants

The VictoriaMetrics binary in the FIPS variants is built with the Go Cryptographic Module v1.0.0 and runs in its FIPS
mode by default. All TLS that VictoriaMetrics performs uses that module, including the HTTPS API (`-tls`) and scraping
`https` targets. The binary doesn't use OpenSSL. The image also includes the OpenSSL FIPS provider for system
cryptography, such as the `openssl` command.

FIPS variants require a paid Docker Hardened Images subscription and an
[entitled mirror](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant). Mirror the repository
and authenticate to the registry hosting the mirror, not `dhi.io`, to pull the FIPS image. For a Docker Hub mirror,
replace the public runtime image reference with `<your-namespace>/dhi-victoriametrics-victoria-metrics:1-fips` only in
`docker run` commands that start VictoriaMetrics and in the VictoriaMetrics Compose service's `image:` field. Use
`1-alpine-fips` for Alpine.

For Helm, create an image pull Secret with credentials for the mirror in the `victoria-metrics` namespace. After adding
the Helm repository as shown above, deploy using the mirrored registry, repository, and tag. This example uses a Docker
Hub mirror; for another registry, replace `docker.io` with its hostname:

```bash
helm upgrade --install victoria-metrics victoriametrics/victoria-metrics-single \
  --namespace victoria-metrics \
  --set "global.imagePullSecrets[0].name=<your-mirror-secret>" \
  --set server.image.registry=docker.io \
  --set "server.image.repository=<your-namespace>/dhi-victoriametrics-victoria-metrics" \
  --set-string server.image.tag=1-fips \
  --set server.podSecurityContext.fsGroup=65532
```

In FIPS mode, VictoriaMetrics only negotiates FIPS-approved key exchanges: a client that offers P-256 connects, and a
client that offers only X25519 fails the handshake with a `handshake failure` alert. Common clients, such as `curl` and
Go programs, offer P-256 alongside X25519 by default.

## Non-hardened images vs. Docker Hardened Images

Compared with the upstream image `victoriametrics/victoria-metrics:v1.159.0`:

- **Image and tags.** The image is `dhi.io/victoriametrics-victoria-metrics`, and its tags have no `v` prefix: use
  `1.159.0`, not `v1.159.0`.

- **Entrypoint.** The entrypoint is `/victoria-metrics-prod` with no default command and `/` as the working directory,
  as upstream, so existing flags and Compose `command` lists work unchanged.

- **User.** The runtime and FIPS variants run as UID and GID `65532` instead of `root`. The dev variants run as `root`.
  A data volume that the upstream image wrote belongs to `root`, so the server exits with a `permission denied` error on
  `flock.lock`. Stop the upstream container so that it flushes its data, change the owner of the volume and everything
  in it with the dev variant, and then start this image on the same volume. This example uses a container named
  `victoria-metrics-upstream` with the named volume `vmdata` at `/storage`; replace them with your own:

  ```bash
  docker stop victoria-metrics-upstream
  docker run --rm --entrypoint chown -v vmdata:/storage \
    dhi.io/victoriametrics-victoria-metrics:1-dev -R 65532:65532 /storage
  docker run -d --name victoria-metrics -p 127.0.0.1:8428:8428 -v vmdata:/storage \
    dhi.io/victoriametrics-victoria-metrics:1 -storageDataPath=/storage
  ```

  For a FIPS deployment, keep `1-dev` for the `chown` step: the FIPS runtime doesn't include `chown`. Use the
  [mirrored FIPS runtime](#run-the-fips-variants) only in the final `docker run` that starts VictoriaMetrics on the same
  volume.

  Compose prefixes volume names with the project name, so the upstream Compose volume `vmdata` is a volume such as
  `myproject_vmdata`; check `docker volume ls`. For a bind mount, run `chown -R 65532:65532` on the host directory.

- **Platforms.** The image is published for `linux/amd64` and `linux/arm64`. The upstream image also supports other
  architectures, such as `linux/arm/v7` and `linux/ppc64le`.

- **Version output.** `-version` prints `victoria-metrics-tags-v1.159.0`. The upstream image prints a string that also
  contains the build date and commit.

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
