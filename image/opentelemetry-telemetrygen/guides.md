## How to use this image

The non-FIPS examples in this guide use the public image. If you've mirrored the repository for your own use (for
example, to your Docker Hub namespace), update those commands to reference the mirrored image instead.

For example:

- Public image: `dhi.io/opentelemetry-telemetrygen:<tag>`
- Mirrored image: `<your-namespace>/dhi-opentelemetry-telemetrygen:<tag>`

Use `docker login dhi.io` before pulling the public images used in these examples.

telemetrygen sends synthetic traces, metrics and logs over OTLP to an OpenTelemetry Collector or any other OTLP
endpoint, then exits. Use it to smoke-test or load-test a telemetry pipeline. For every flag, see the
[telemetrygen documentation](https://github.com/open-telemetry/opentelemetry-collector-contrib/tree/main/cmd/telemetrygen).

## Start an OpenTelemetry telemetrygen image

The image has no default command. Pass a subcommand, `traces`, `metrics` or `logs`, and either a count (`--traces`,
`--metrics` or `--logs`) or a `--duration`. Without a count or a duration, the command exits with status 1 and an error
that names the selected signal, for example `` either `traces` or `duration` must be greater than 0 `` for `traces`.

Start an OpenTelemetry Collector on a user-defined network. The Docker Hardened OpenTelemetry Collector's default
configuration receives OTLP over gRPC on port 4317 and over HTTP on port 4318, and prints what it receives with the
`debug` exporter:

```bash
docker network create otel
docker run -d --name collector --network otel dhi.io/opentelemetry-collector:0
```

Send one trace to the collector. `--otlp-insecure` sends plaintext OTLP; without it, telemetrygen expects TLS and the
export fails with `tls: first record does not look like a TLS handshake`:

```bash
docker run --rm --network otel dhi.io/opentelemetry-telemetrygen:<tag> \
  traces --otlp-endpoint collector:4317 --otlp-insecure --traces 1
```

Read the collector's output:

```bash
docker logs collector
```

The output includes a `Traces` entry with `"spans": 2`, the resource attribute `service.name: Str(telemetrygen)`, and
the spans `lets-go` and `okey-dokey-0`. Each trace has one child span by default; change that with `--child-spans`.

## Common OpenTelemetry telemetrygen use cases

### Send metrics and logs

```bash
docker run --rm --network otel dhi.io/opentelemetry-telemetrygen:<tag> \
  metrics --otlp-endpoint collector:4317 --otlp-insecure --metrics 5 --otlp-metric-name smoke.test
docker run --rm --network otel dhi.io/opentelemetry-telemetrygen:<tag> \
  logs --otlp-endpoint collector:4317 --otlp-insecure --logs 3 --body "hello from telemetrygen"
```

The collector prints the metric `smoke.test` and a `Logs` entry with `"log records": 3`.

`metrics` and `logs` exit with status 1 when an export fails. `traces` logs the failure, for example
`traces export: exporter export timeout`, and still exits with status 0, as upstream does. For a pass or fail check in a
script, use `metrics` or `logs`, or check what the collector received.

### Send over OTLP/HTTP

Add `--otlp-http` and use the collector's HTTP port. telemetrygen posts to `/v1/traces`, `/v1/metrics` or `/v1/logs`;
change the path with `--otlp-http-url-path`:

```bash
docker run --rm --network otel dhi.io/opentelemetry-telemetrygen:<tag> \
  traces --otlp-http --otlp-endpoint collector:4318 --otlp-insecure --traces 1 --service http-smoke
```

The collector prints `service.name: Str(http-smoke)`.

### Generate sustained load

`--workers` runs parallel generators, `--rate` limits each worker to about that many spans, metric data points or log
records per second, and `--duration` replaces the count:

```bash
docker run --rm --network otel dhi.io/opentelemetry-telemetrygen:<tag> \
  traces --otlp-endpoint collector:4317 --otlp-insecure --workers 4 --rate 50 --duration 10s
```

With two spans per trace, each worker sends about 25 traces per second, and each of the four workers logs
`traces generated` with about 250 traces when the run ends.

### Script runs with a dev variant

Runtime variants have no shell. To script several runs in one container, use a dev variant, for example `0-dev` or
`0-alpine-dev`. Dev variants run as root and include `bash`, coreutils, findutils, and `apt-get` (Debian) or `apk`
(Alpine). With the plaintext collector still running, and `<tag>` a dev tag:

```bash
docker run --rm --network otel --entrypoint bash dhi.io/opentelemetry-telemetrygen:<tag> -c \
  'for signal in traces metrics logs; do telemetrygen "$signal" --otlp-endpoint collector:4317 --otlp-insecure --"$signal" 2 || exit 1; done'
```

Each run logs `traces generated`, `metrics generated` and `logs generated` with a count of 2.

### Send to a TLS endpoint signed by a private CA

This example replaces the plaintext collector with one that serves OTLP/gRPC over TLS, with a certificate signed by a
test certificate authority (CA). Create the CA and the server certificate with OpenSSL 3. The collector image also runs
as UID 65532, so the test server key is made readable to it:

```bash
docker rm -f collector
mkdir tls
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj "/CN=Example CA" \
  -keyout tls/ca.key -out tls/ca.crt
openssl req -newkey rsa:2048 -nodes -subj "/CN=collector" -addext "subjectAltName=DNS:collector" \
  -keyout tls/server.key -out tls/server.csr
openssl x509 -req -in tls/server.csr -CA tls/ca.crt -CAkey tls/ca.key -CAcreateserial \
  -days 30 -copy_extensions copy -out tls/server.crt
chmod 644 tls/server.key
```

Write the collector configuration and start the collector:

```bash
cat <<EOF > tls-config.yaml
receivers:
  otlp:
    protocols:
      grpc:
        endpoint: 0.0.0.0:4317
        tls:
          cert_file: /etc/otelcol/tls/server.crt
          key_file: /etc/otelcol/tls/server.key
exporters:
  debug:
service:
  pipelines:
    traces:
      receivers: [otlp]
      exporters: [debug]
    metrics:
      receivers: [otlp]
      exporters: [debug]
    logs:
      receivers: [otlp]
      exporters: [debug]
EOF
docker run -d --name collector --network otel \
  -v "$PWD/tls:/etc/otelcol/tls:ro" \
  -v "$PWD/tls-config.yaml:/etc/otelcol/tls-config.yaml:ro" \
  dhi.io/opentelemetry-collector:0 --config /etc/otelcol/tls-config.yaml
```

Mount the CA certificate read-only and pass it with `--ca-cert`. Leave out `--otlp-insecure`:

```bash
docker run --rm --network otel -v "$PWD/tls/ca.crt:/certs/ca.crt:ro" \
  dhi.io/opentelemetry-telemetrygen:<tag> \
  logs --otlp-endpoint collector:4317 --ca-cert /certs/ca.crt --logs 1
```

The command exits with status 0 and the collector prints `"log records": 1`. Without `--ca-cert`, the export fails with
`x509: certificate signed by unknown authority`, because the CA is not in the image's default trust store.

In the runtime variants, including the runtime FIPS variants, telemetrygen runs as UID 65532 and must be able to read
the CA file, and with `--mtls` also the `--client-cert` and `--client-key` files. The `dev` and `fips-dev` variants run
as root and are not affected. In a runtime variant, a file with mode `0600` that belongs to your host user fails with
`failed to get TLS credentials: open /certs/ca.crt: permission denied`. Make the file readable to UID 65532, for example
with mode `0644` for a CA certificate, or by giving a private key to UID 65532 with `chown 65532`.

### FIPS variants

FIPS variants, such as `0-fips` and `0-alpine-fips`, run telemetrygen built with the Go FIPS 140-3 cryptographic module.
To repeat the private-CA example with FIPS, first
[mirror the entitled FIPS tags](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant) to your
Docker Hub namespace. Sign in to Docker Hub with `docker login` to pull from that mirror. Replace `YOUR_NAMESPACE` with
your Docker Hub namespace, then run either the Debian or the Alpine command:

```bash
docker run --rm --network otel -v "$PWD/tls/ca.crt:/certs/ca.crt:ro" \
  YOUR_NAMESPACE/dhi-opentelemetry-telemetrygen:0-fips \
  logs --otlp-endpoint collector:4317 --ca-cert /certs/ca.crt --logs 1
docker run --rm --network otel -v "$PWD/tls/ca.crt:/certs/ca.crt:ro" \
  YOUR_NAMESPACE/dhi-opentelemetry-telemetrygen:0-alpine-fips \
  logs --otlp-endpoint collector:4317 --ca-cert /certs/ca.crt --logs 1
```

In the FIPS variants, TLS connections use FIPS-approved algorithms only:

- An endpoint that offers only ChaCha20-Poly1305 cipher suites fails with `tls: handshake failure`; the same endpoint
  works with the non-FIPS variants. Configure the endpoint to offer AES-GCM cipher suites. A TLS 1.3 endpoint with the
  collector's default TLS settings, as in
  [Send to a TLS endpoint signed by a private CA](#send-to-a-tls-endpoint-signed-by-a-private-ca), works with either
  mirrored FIPS tag shown above.
- Plaintext OTLP with `--otlp-insecure` is not affected.

### Clean up

```bash
docker rm -f collector
docker network rm otel
```

## Non-hardened images vs. Docker Hardened Images

- The runtime variants, including the runtime FIPS variants, run as the nonroot user, UID and GID `65532`. The upstream
  image runs as `10001:10001`. For those variants, mounted files, such as a CA certificate or a client key, must be
  readable by `65532`. In Kubernetes, set `runAsUser`, `runAsGroup` and `fsGroup` to `65532` if you set them at all. The
  `dev` and `fips-dev` variants run as root.

- The default trust store comes from the distribution's CA bundle. Alpine-based tags trust the same root certificates as
  the upstream image. Debian-based tags, which include tags without a distribution name such as `0`, trust Debian's set
  instead: it adds roots, and it lacks some roots that the upstream image trusts, for example Telia RSA TLS Root CA v3
  and SECOM TLS RSA Root CA 2024. An export to an endpoint whose certificate chains only to such a root fails on a
  Debian-based tag with `x509: certificate signed by unknown authority`. Mount that root certificate and pass it with
  `--ca-cert`, as in [Send to a TLS endpoint signed by a private CA](#send-to-a-tls-endpoint-signed-by-a-private-ca), or
  use an Alpine-based tag.

- The entrypoint is `/telemetrygen`, as in the upstream image, so existing commands and Kubernetes `args` work
  unchanged.

- telemetrygen has no `--version` flag, in this image or upstream. Read the version from the image label instead:

  ```bash
  docker inspect --format '{{ index .Config.Labels "com.docker.dhi.version" }}' dhi.io/opentelemetry-telemetrygen:<tag>
  ```

- Tags have no `v` prefix, for example `0.167.0` instead of upstream's `v0.167.0`, and there is no `latest` tag. Use `0`
  to follow the newest 0.x release. Tags without a distribution name, such as `0`, are Debian-based; Alpine-based tags
  include `alpine`, for example `0-alpine`.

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
