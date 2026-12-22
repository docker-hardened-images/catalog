## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/victoriametrics-victoria-logs:<tag>`
- Mirrored image: `<your-namespace>/dhi-victoriametrics-victoria-logs:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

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

The same variants are published with minor and full versions, such as `1.56` and `1.56.0-alpine-fips`, and with the
distribution release in the tag, such as `1.56.0-debian13` and `1.56.0-alpine3.24`.

## Start a VictoriaLogs instance

VictoriaLogs is a single binary that stores logs on local disk and serves its ingestion APIs, the LogsQL query API, and
the web UI on port 9428. The entrypoint is `/victoria-logs-prod`, as in the upstream image, so you pass VictoriaLogs
flags as the container command.

The following command starts VictoriaLogs with a named volume for its data:

```bash
docker run -d --name victoria-logs -p 127.0.0.1:9428:9428 \
  -v victoria-logs-data:/victoria-logs-data \
  dhi.io/victoriametrics-victoria-logs:1
```

By default, anyone who can reach port 9428 can write and read logs: the ingestion and query APIs and the web UI require
no credentials. The examples in this guide therefore publish the port on the host's loopback interface only. To accept
logs from other hosts, publish it on a wider address only after you turn on authentication, for example HTTP basic
authentication with `-httpAuth.username` and `-httpAuth.password`, or put an authenticating proxy in front of it.

Check that it's ready. The command prints `OK`:

```bash
curl http://localhost:9428/health
```

### Send and query logs

Send a log entry in the JSON lines format. The `_stream_fields` parameter lists the fields that identify the log stream:

```bash
curl -X POST 'http://localhost:9428/insert/jsonline?_stream_fields=app' \
  -d '{"_msg":"hello from VictoriaLogs","app":"demo"}'
```

Logs become searchable about a second after ingestion. Query them with LogsQL:

```bash
curl http://localhost:9428/select/logsql/query -d 'query=hello'
```

The response has one JSON object per matching entry, with the `_msg`, `_stream`, `_stream_id`, `_time`, and `app`
fields.

To explore logs in a browser, open the web UI at `http://localhost:9428/select/vmui/`. VictoriaLogs also serves its own
metrics in Prometheus format at `http://localhost:9428/metrics`.

The same port accepts logs over other protocols, such as the Loki, Elasticsearch bulk, and OpenTelemetry APIs. See
[Data ingestion](https://docs.victoriametrics.com/victorialogs/data-ingestion/) and
[LogsQL](https://docs.victoriametrics.com/victorialogs/logsql/) in the VictoriaLogs documentation.

## Common VictoriaLogs use cases

### Persist data in a different directory

The image stores data in `/victoria-logs-data`, the default `-storageDataPath`. The image also creates `/vlogs`, the
path the upstream Compose examples pass as `--storageDataPath=/vlogs`. Both directories are owned by UID and GID
`65532`, so a new named volume mounted at either one is writable by the default user with no extra steps:

```bash
docker run -d --name victoria-logs -p 127.0.0.1:9428:9428 -v vlogs:/vlogs \
  dhi.io/victoriametrics-victoria-logs:1 --storageDataPath=/vlogs
```

If you mount a volume at any other path, for example `-storageDataPath=/data`, Docker creates the mount point owned by
`root`. VictoriaLogs can't write to it and exits at startup with
`cannot create lock file "/data/flock.lock": ... permission denied`. For a new, empty volume, change the owner of the
mount point with the dev variant before you start VictoriaLogs:

```bash
docker volume create vl-data
docker run --rm --entrypoint chown -v vl-data:/data \
  dhi.io/victoriametrics-victoria-logs:1-dev 65532:65532 /data
docker run -d --name victoria-logs -p 127.0.0.1:9428:9428 -v vl-data:/data \
  dhi.io/victoriametrics-victoria-logs:1 -storageDataPath=/data
```

That command changes only the mount point. A volume that already holds data, such as one the upstream image wrote at
`/vlogs`, also contains root-owned files, including `flock.lock`, so the server still exits with the same error. Stop
the container that wrote it and change the owner recursively at your actual storage path, as described under **User** in
[Non-hardened images vs. Docker Hardened Images](#non-hardened-images-vs-docker-hardened-images).

For a bind mount, the host directory and every file already in it must be writable by UID `65532`: run
`chown -R 65532:65532` on the host directory.

### Run with Docker Compose

This Compose file keeps 30 days of logs, accepts syslog messages over TCP on port 5140, and uses the binary's
`-healthcheck` flag as a health check, because the runtime image has no shell, `curl`, or `wget`:

```yaml
services:
  victoria-logs:
    image: dhi.io/victoriametrics-victoria-logs:1
    command:
      - -retentionPeriod=30d
      - -syslog.listenAddr.tcp=:5140
    ports:
      - "127.0.0.1:9428:9428"
      - "127.0.0.1:5140:5140"
    volumes:
      - victoria-logs-data:/victoria-logs-data
    healthcheck:
      test: ["CMD", "/victoria-logs-prod", "-healthcheck"]
      interval: 10s
      timeout: 5s
      retries: 5

volumes:
  victoria-logs-data: {}
```

Start it and wait for the health check to pass:

```bash
docker compose up -d --wait
```

Send a syslog message with the `logger` command from util-linux. Compose publishes the syslog port on the IPv4 loopback
address only, so send to `127.0.0.1`: `logger` tries only the first address `localhost` resolves to, which can be the
IPv6 `::1`.

```bash
logger --tcp -n 127.0.0.1 -P 5140 -t myapp "hello over syslog"
```

VictoriaLogs makes new entries searchable about a second after it receives them, so a query sent immediately can return
nothing. This command queries by application name and retries until the entry appears:

```bash
until curl -s http://localhost:9428/select/logsql/query -d 'query=app_name:myapp' | grep .; do sleep 1; done
```

See [Syslog setup](https://docs.victoriametrics.com/victorialogs/data-ingestion/syslog/) for UDP, TLS, and other syslog
options.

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

docker run -d --name victoria-logs -p 127.0.0.1:9428:9428 -v "$PWD/certs:/certs:ro" \
  dhi.io/victoriametrics-victoria-logs:1 \
  -tls -tlsCertFile=/certs/tls.crt -tlsKeyFile=/certs/tls.key

curl --cacert certs/tls.crt https://localhost:9428/health
```

If VictoriaLogs exits with `cannot load TLS cert`, check that UID `65532` can read both files.

### Deploy with the VictoriaLogs Helm chart

The upstream [victoria-logs-single](https://docs.victoriametrics.com/helm/victoria-logs-single/) chart can run this
image. Set the tag explicitly, because the chart defaults to the upstream `v`-prefixed tag, which this repository
doesn't publish. The chart stores data on a persistent volume at `/storage` and runs with a read-only root file system,
which this image supports. The three `podSecurityContext` settings run the pod as the image's own user and group,
`65532`. They are optional: with the chart's default user and group, `fsGroup` also makes the volume writable.

Create a Kubernetes image pull secret for `dhi.io` in the target namespace first, as described in
[Use a Docker Hardened Image in Kubernetes](https://docs.docker.com/dhi/how-to/k8s/), and replace
`<your-registry-secret>` with its name:

```bash
helm repo add victoriametrics https://victoriametrics.github.io/helm-charts
helm repo update

helm upgrade --install victoria-logs victoriametrics/victoria-logs-single \
  --namespace victoria-logs \
  --set "global.imagePullSecrets[0].name=<your-registry-secret>" \
  --set server.image.registry=dhi.io \
  --set server.image.repository=victoriametrics-victoria-logs \
  --set server.image.tag=1 \
  --set server.podSecurityContext.runAsUser=65532 \
  --set server.podSecurityContext.runAsGroup=65532 \
  --set server.podSecurityContext.fsGroup=65532
```

### Run the FIPS variants

The FIPS variants are built with the Go Cryptographic Module v1.0.0 and run in its FIPS 140-3 mode by default. All TLS
that VictoriaLogs performs uses that module: the HTTPS API (`-tls`), syslog over TLS (`-syslog.tls`), and connections to
storage nodes in cluster mode (`-storageNode.tls`). The image also includes the OpenSSL FIPS provider for OpenSSL-based
tools; VictoriaLogs itself doesn't use OpenSSL.

To use a FIPS variant, change the tag, for example to `1-fips` or `1-alpine-fips`. The examples in this guide work
unchanged. In FIPS mode, VictoriaLogs only negotiates FIPS-approved TLS parameters. With the default settings, the FIPS
variants were tested with these choices:

- Server certificates: RSA 2048-bit and ECDSA P-256, P-384, and P-521 certificates all work.
- Key exchange: clients that offer P-256, P-384, or P-521 connect. A client that offers only X25519 fails the handshake
  with a `handshake failure` alert. Common clients, such as `curl` and Go programs, offer P-256 alongside X25519 by
  default.

Keep the image's default FIPS mode in production. Go's stricter `GODEBUG=fips140=only` setting is a best-effort mode for
testing and assessment, not for production. See
[The fips140 GODEBUG option](https://go.dev/doc/security/fips140#the-fips140-godebug-option) in the Go documentation.

## Non-hardened images vs. Docker Hardened Images

Compared with the upstream image `victoriametrics/victoria-logs:v1.56.0`:

- **Image and tags.** The image is `dhi.io/victoriametrics-victoria-logs`, and its tags have no `v` prefix: use
  `1.56.0`, not `v1.56.0`.

- **Entrypoint.** The entrypoint is `/victoria-logs-prod` with no default command and `/` as the working directory, as
  upstream, so existing flags and Compose `command` lists work unchanged.

- **User.** The non-dev variants, including `1-fips`, run as UID and GID `65532` instead of `root`. The default data
  directory, `/victoria-logs-data`, and `/vlogs`, the upstream Compose data path, are owned by that user. To use a data
  volume that the upstream image wrote, which belongs to `root`, stop the upstream container with `docker stop` so that
  it flushes its data, change the owner of the volume and everything in it, and then start this image on the same
  volume. Read the volume's name from the stopped container instead of guessing it. This example uses a container named
  `victoria-logs` with its data at `/vlogs`; replace both with your own:

  ```bash
  docker stop victoria-logs
  VOLUME=$(docker inspect victoria-logs \
    --format '{{range .Mounts}}{{if eq .Destination "/vlogs"}}{{.Name}}{{end}}{{end}}')
  echo "$VOLUME"
  docker run --rm --entrypoint chown -v "$VOLUME":/vlogs \
    dhi.io/victoriametrics-victoria-logs:1-dev -R 65532:65532 /vlogs
  docker run -d --name victoria-logs-dhi -p 127.0.0.1:9428:9428 -v "$VOLUME":/vlogs \
    dhi.io/victoriametrics-victoria-logs:1 --storageDataPath=/vlogs
  ```

  If `echo` prints nothing, the path is not a named volume: check the path, or for a bind mount run `chown -R` on the
  host directory. Compose prefixes volume names with the project name, so the upstream Compose key `vldata` is a volume
  such as `myproject_vldata`. A `-v vldata:/vlogs` flag would create a new, empty volume and leave your data untouched.
  For a Compose deployment, run `docker compose stop victorialogs`, pass the container ID from
  `docker compose ps -a -q victorialogs` to the `docker inspect` command above, run the `chown` command, then change the
  service's `image` and run `docker compose up -d`. Compose attaches the same volume again.

  If you can't change the owner, run the runtime image with `--user 0`.

- **Compression.** The binary is built without cgo and uses a pure-Go zstd implementation instead of the C library that
  the upstream `amd64` and `arm64` images link. The on-disk format is the same: either image can read data that the
  other wrote.

- **Platforms.** The image is published for `linux/amd64` and `linux/arm64`. The upstream image also supports
  `linux/arm/v7` and `linux/ppc64le`.

- **Version output.** `-version` prints `victoria-logs-tags-v1.56.0`. The upstream image prints a string that also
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
