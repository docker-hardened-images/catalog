## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/datahub-ai-service:<tag>`
- Mirrored image: `<your-namespace>/dhi-datahub-ai-service:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

The DataHub AI service serves DataHub's MCP tools over streamable HTTP at `/mcp` on port 9005, so AI agents and IDEs can
search and manage metadata in a DataHub instance. When DataHub authentication is on, it sends each tool call to DataHub
GMS with the calling user's own personal access token. This image is the hardened stand-in for
`acryldata/datahub-ai-service`. It also contains `datahub-mcp-stdio`, which serves the same tools over stdin and stdout,
and the `datahub` CLI. See the
[DataHub MCP server documentation](https://docs.datahub.com/docs/features/feature-guides/mcp) and the
[service source and README](https://github.com/datahub-project/datahub/tree/v1.10.0/packages/datahub-ai-service).

The image has no entrypoint, and the default command is `datahub-ai-service serve`, the same as upstream. Runtime
variants run as UID 1000 and GID 1000 (user `datahub`), with working directory and `HOME` set to `/home/datahub`, as
upstream does. Debian 13 tags such as `1` and `1.10.0` are the default. Alpine tags add `-alpine3.24` or `-alpine`, for
example `1.10.0-alpine3.24`.

## Start a DataHub AI service image

### Run the MCP service

The service needs the address of DataHub GMS in `DATAHUB_GMS_URL`. This example assumes GMS runs as a container named
`datahub-gms` on the `datahub` Docker network:

```bash
$ docker run -d --name datahub-ai-service --network datahub -p 9005:9005 \
    -e DATAHUB_GMS_URL=http://datahub-gms:8080 \
    dhi.io/datahub-ai-service:<tag>
```

Without `DATAHUB_GMS_URL`, the service exits with `Error: DATAHUB_GMS_URL is required`. Startup doesn't contact GMS, so
the service can start before GMS is healthy. Check that it's up:

```bash
$ curl http://localhost:9005/health
```

The response is JSON with `"status":"ok"`. `/health` never contacts GMS. Its `mcp.available` field is a cached
service-level signal, computed from whether MCP is enabled and from the DataHub authentication mode and MCP settings
state the service last saw from GMS. It isn't the result of the last request or a live GMS readiness check. While GMS is
unreachable, `/mcp` answers with HTTP 503.

### Connect an MCP client

Point your MCP client at `http://localhost:9005/mcp` with the streamable HTTP transport. When DataHub authentication is
on, each client sends its own
[DataHub personal access token](https://docs.datahub.com/docs/authentication/personal-access-tokens) as
`Authorization: Bearer <token>`, and tool calls run as that user. To check the endpoint by hand, send an MCP
`initialize` request:

```bash
$ curl -X POST http://localhost:9005/mcp \
    -H 'Authorization: Bearer <your-personal-access-token>' \
    -H 'Content-Type: application/json' \
    -H 'Accept: application/json, text/event-stream' \
    -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"curl","version":"1"}}}'
```

The service answers with an event whose `serverInfo` is `{"name":"datahub","version":"1.10.0"}`. A request without a
token gets HTTP 401 with `WWW-Authenticate: Bearer` while DataHub authentication is on.

The service refuses a shared `DATAHUB_GMS_TOKEN`. It exits with `DATAHUB_GMS_TOKEN is not allowed`, because a shared
token would let every caller act as its owner.

When DataHub authentication is off, `/mcp` needs no token, and every tool call runs as DataHub's system user, whoever
sends it. Anyone who can reach `/mcp` can then act with that identity, so restrict network access to the service. To
protect against DNS rebinding, `/mcp` then only answers requests addressed to `localhost`, `127.0.0.1` or `[::1]`, and
returns HTTP 403 `forbidden_host` for any other `Host` header. This allow-list, and `DATAHUB_AI_ALLOWED_ORIGINS` for
browser origins, check where a request is addressed and where it comes from; they don't authenticate the caller. If
clients reach the service by another name, such as a Compose service name or an ingress hostname, list it in
`DATAHUB_AI_ALLOWED_HOSTS`.

### Environment variables

| Variable                          | Description                                                                                         | Default                               | Required |
| --------------------------------- | --------------------------------------------------------------------------------------------------- | ------------------------------------- | -------- |
| `DATAHUB_GMS_URL`                 | Base URL of DataHub GMS. It may include a path prefix.                                              | None                                  | Yes      |
| `DATAHUB_AI_AUTH_MODE`            | `auto` follows GMS. `required` serves `/mcp` only while DataHub authentication is on.               | `auto`                                | No       |
| `DATAHUB_AI_ALLOWED_HOSTS`        | Comma-separated hosts that `/mcp` answers while DataHub authentication is off.                      | `localhost`, `127.0.0.1`, `[::1]`     | No       |
| `DATAHUB_AI_ALLOWED_ORIGINS`      | Comma-separated origins (`scheme://host`) accepted while DataHub authentication is off.             | `http(s)://` forms of the hosts above | No       |
| `DATAHUB_AI_TRUSTED_PROXIES`      | IPs, networks or hostnames of proxies whose `X-Forwarded-Host` header is trusted.                   | None                                  | No       |
| `DATAHUB_AI_MCP_RESPONSE_MODE`    | `sse` streams responses. `json` returns one body, for proxies that can't stream.                    | `sse`                                 | No       |
| `DATAHUB_AI_METRICS_ENABLED`      | Serves Prometheus metrics at `/metrics`, without authentication.                                    | `true`                                | No       |
| `DATAHUB_AI_USAGE_EVENTS_ENABLED` | Records each tool call in DataHub as a usage event attributed to its caller.                        | `true`                                | No       |
| `DATAHUB_AI_PORT`                 | Port the service listens on.                                                                        | `9005`                                | No       |
| `DATAHUB_TELEMETRY_ENABLED`       | Anonymous product telemetry. Set to `true` to send it as upstream does (see the differences below). | `false`                               | No       |

`DATAHUB_AI_GMS_TIMEOUT_SECONDS` (default 30), `DATAHUB_AI_TOOL_TIME_LIMIT_SECONDS` (default 300) and
`DATAHUB_MCP_TOKEN_CACHE_TTL_SECONDS` (default 300) set the GMS request timeout, the time one tool call may keep calling
GMS, and how long a verified token is trusted.

## Common DataHub AI service use cases

### Run with Docker Compose and a health check

The image declares no `HEALTHCHECK`. Upstream's image probes `/health` with `python3` every 10 seconds. `python3`
resolves to the service's virtual environment on `PATH`, so the same command works in a Compose `healthcheck`. Add this
service to the Compose project that runs DataHub GMS, or set `DATAHUB_GMS_URL` to the address of your GMS:

```yaml
services:
  datahub-ai-service:
    image: dhi.io/datahub-ai-service:<tag>
    ports:
      - "9005:9005"
    environment:
      DATAHUB_GMS_URL: http://datahub-gms:8080
      DATAHUB_AI_ALLOWED_HOSTS: localhost,127.0.0.1,datahub-ai-service
    healthcheck:
      test: ["CMD", "python3", "-c", "import os, urllib.request; urllib.request.urlopen('http://localhost:' + os.environ.get('DATAHUB_AI_PORT', '9005') + '/health', timeout=4)"]
      interval: 10s
      timeout: 5s
      start_period: 5s
      retries: 3
```

```bash
$ docker compose up -d
$ docker compose ps
```

The service shows as `healthy` after the first probe. `DATAHUB_AI_ALLOWED_HOSTS` lets other containers in the project
reach `/mcp` at `http://datahub-ai-service:9005/mcp` when DataHub authentication is off.

### Run in Kubernetes

Probe `/health` with `httpGet` on port 9005. `/health` answers while GMS is unreachable, so the probes track the
process, not GMS. The service writes only under `/home/datahub`, so a read-only root filesystem works with an `emptyDir`
mounted there:

```yaml
containers:
  - name: datahub-ai-service
    image: dhi.io/datahub-ai-service:<tag>
    env:
      - name: DATAHUB_GMS_URL
        value: http://datahub-gms:8080
    ports:
      - containerPort: 9005
    readinessProbe:
      httpGet:
        path: /health
        port: 9005
    livenessProbe:
      httpGet:
        path: /health
        port: 9005
    securityContext:
      runAsUser: 1000
      runAsGroup: 1000
      runAsNonRoot: true
      readOnlyRootFilesystem: true
      allowPrivilegeEscalation: false
    volumeMounts:
      - name: home
        mountPath: /home/datahub
volumes:
  - name: home
    emptyDir: {}
```

With Docker, use `--read-only --tmpfs /home/datahub:uid=1000,gid=1000` for the same setup. The mount hides the
`/home/datahub/.venv` link, which the service itself doesn't use.

### Run the stdio MCP server

`datahub-mcp-stdio` serves the same tools to one local user over stdin and stdout, for MCP clients that start a server
as a subprocess. Unlike the HTTP service, it calls DataHub as one user, with `DATAHUB_GMS_URL` and `DATAHUB_GMS_TOKEN`.
Put your personal access token in `DATAHUB_GMS_TOKEN` in your shell's environment, so it isn't written into the command
line. `read -rs` prompts for it without echoing it:

```bash
$ read -rs DATAHUB_GMS_TOKEN && export DATAHUB_GMS_TOKEN
```

Run the server with `-i` so it can read requests. `-e DATAHUB_GMS_TOKEN` without a value passes the variable from your
environment:

```bash
$ docker run -i --rm --network datahub \
    -e DATAHUB_GMS_URL=http://datahub-gms:8080 \
    -e DATAHUB_GMS_TOKEN \
    dhi.io/datahub-ai-service:<tag> datahub-mcp-stdio
```

In an MCP client configuration, use `docker` as the command and the same arguments, and set `DATAHUB_GMS_TOKEN` in the
environment the client gives the server instead of writing the token into the arguments. Set `DATAHUB_MCP_TOOL_GROUPS`
to a comma-separated list, such as `read_metadata`, to serve only some tool groups. By default, it serves all groups,
including `write_metadata` and `ingestion`.

## FIPS scope

The FIPS variants use the OpenSSL FIPS provider for the workload's OpenSSL-backed operations. These include outbound
HTTPS to DataHub through Python's `ssl`, SHA-256 hashing of caller tokens through `hashlib`, and operations through the
`cryptography` package linked to the system OpenSSL. This does not cover all of `hashlib`: `hashlib.blake2b` and
`hashlib.blake2s` still compute digests through CPython's built-in `_blake2` module, outside the OpenSSL FIPS provider.

The TLS client offers only FIPS-approved cipher suites, so a DataHub endpoint that accepts only ChaCha20-Poly1305 fails
the handshake. The service listens on plain HTTP; terminate TLS for it in a proxy or ingress.

MD5 fails: `hashlib.md5()` raises `ValueError: [digital envelope routines] unsupported` unless the caller passes
`usedforsecurity=False`, and MD5 through `cryptography` raises `InternalError`. The MCP tools don't use MD5, but some
DataHub SDK and CLI code does, and fails in the FIPS variants:

- `datahub.emitter.mce_builder.datahub_guid`, which derives container, domain and other key-based URNs (for example
  through `datahub.emitter.mcp_builder` keys), and the `datahub` CLI and SDK commands that build those URNs.
- Ingestion helpers that hash schemas or identifiers with MD5, such as the Confluent Schema Registry, Pulsar,
  Elasticsearch, dbt, sqlmesh, Fivetran, Monte Carlo and BigQuery usage sources.
- Parsing an Avro protocol with `avro.protocol`.

Use the non-FIPS variants for workloads that need these code paths.

## Non-hardened images vs. Docker Hardened Images

- Runtime variants have no shell, no package manager and no `pip`. Upstream's image ships `sh`, `apk` and `pip`. The
  service's virtual environment is `/usr/lib/datahub-ai-service`, owned by root, so packages can't be installed into it
  at runtime. `/home/datahub/.venv` links to it, so upstream paths such as `/home/datahub/.venv/bin/python` keep
  working.
- Dev variants run as root and include a shell, `pip`, and `apt` (Debian) or `apk` (Alpine). They set `PIP_PYTHON`, so
  `pip install <package>` installs into the service's virtual environment. To ship extra packages in a runtime image,
  install them in a dev stage and copy `/usr/lib/datahub-ai-service` into a runtime stage with the same `<tag>`.
- The image sets `DATAHUB_TELEMETRY_ENABLED=false`. Upstream leaves it unset, so the DataHub SDK sends anonymous startup
  telemetry to `track.datahubproject.io`. Set `DATAHUB_TELEMETRY_ENABLED=true` to restore that behavior.
- The image declares no `HEALTHCHECK`. Add one as shown in
  [Run with Docker Compose and a health check](#run-with-docker-compose-and-a-health-check) or
  [Run in Kubernetes](#run-in-kubernetes).
- `datahub-ai-service --version` prints `1.10.0` instead of upstream's `1.10.0+docker`.
- The image is based on Debian 13 (glibc) or Alpine 3.24 (musl) instead of upstream's Wolfi base.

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
