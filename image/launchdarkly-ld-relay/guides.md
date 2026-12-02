## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/launchdarkly-ld-relay:<tag>`
- Mirrored image: `<your-namespace>/dhi-launchdarkly-ld-relay:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start a LaunchDarkly Relay Proxy image

Relay Proxy keeps one connection to LaunchDarkly for your environments and serves flag data to SDKs on your network. It
listens on port `8030`. The examples below use `9.1`, the newest line; use any tag from the Tags tab, for example `8.23`
for the 8.x line.

### Basic usage

Each environment is configured with an SDK key in an environment variable named `LD_ENV_<name>`. The name is the
environment label that appears in the Relay status output. Replace `YOUR_SDK_KEY` with your SDK key.

```bash
$ docker run -d --name ld-relay -p 8030:8030 \
  -e LD_ENV_production=YOUR_SDK_KEY \
  dhi.io/launchdarkly-ld-relay:9.1
```

Check that Relay is up. `/status` returns `200` even while an environment is still connecting:

```bash
$ curl -s http://localhost:8030/status
```

### With a configuration file

Relay reads `/ldr/ld-relay.conf` when it starts. The file is optional; the image starts without it. Mount a file to use
the upstream configuration format:

```bash
$ docker run -d --name ld-relay -p 8030:8030 \
  -v "$PWD/ld-relay.conf:/ldr/ld-relay.conf:ro" \
  dhi.io/launchdarkly-ld-relay:9.1
```

Environment variables override values in the file, as they do upstream.

### With Docker Compose

```yaml
services:
  ld-relay:
    image: dhi.io/launchdarkly-ld-relay:9.1
    container_name: ld-relay
    ports:
      - "8030:8030"
    environment:
      - LD_ENV_production=YOUR_SDK_KEY
    read_only: true
    tmpfs:
      - /tmp
```

### Environment variables

| Variable           | Description                                                                                           | Default                              | Required                              |
| ------------------ | ----------------------------------------------------------------------------------------------------- | ------------------------------------ | ------------------------------------- |
| `LD_ENV_<name>`    | SDK key for one environment. The environment name is the part after `LD_ENV_`.                        | none                                 | Yes, unless `FILE_DATA_SOURCE` is set |
| `PORT`             | Port Relay listens on inside the container.                                                           | `8030`                               | No                                    |
| `FILE_DATA_SOURCE` | Path to an offline archive. Relay serves flags from the archive and does not connect to LaunchDarkly. | none                                 | No                                    |
| `TLS_ENABLED`      | Set to `true` to serve HTTPS from Relay itself.                                                       | `false`                              | No                                    |
| `TLS_CERT`         | Path to the PEM certificate used when `TLS_ENABLED` is `true`.                                        | none                                 | No                                    |
| `TLS_KEY`          | Path to the PEM private key used when `TLS_ENABLED` is `true`.                                        | none                                 | No                                    |
| `SSL_CERT_FILE`    | CA bundle Relay uses for outbound TLS.                                                                | `/etc/ssl/certs/ca-certificates.crt` | No                                    |

### Offline mode with a read-only root filesystem

With `FILE_DATA_SOURCE`, Relay unpacks the archive into a temporary directory. A read-only root filesystem therefore
needs a writable `/tmp`:

```bash
$ docker run -d --name ld-relay -p 8030:8030 \
  --read-only --tmpfs /tmp \
  -e FILE_DATA_SOURCE=/offline/offline.tar.gz \
  -v "$PWD/offline.tar.gz:/offline/offline.tar.gz:ro" \
  dhi.io/launchdarkly-ld-relay:9.1
```

Without `--tmpfs /tmp`, Relay exits with `unable to create relay` and `read-only file system`.

### Serving HTTPS from Relay

Mount the certificate and key, and make both readable by the container user, `65532`. The example also sets an SDK key,
because Relay exits when no environment is configured:

```bash
$ docker run -d --name ld-relay -p 8030:8030 \
  -e LD_ENV_production=YOUR_SDK_KEY \
  -e TLS_ENABLED=true \
  -e TLS_CERT=/tmp/tls/cert.pem \
  -e TLS_KEY=/tmp/tls/key.pem \
  --read-only --tmpfs /tmp \
  -v "$PWD/cert.pem:/tmp/tls/cert.pem:ro" \
  -v "$PWD/key.pem:/tmp/tls/key.pem:ro" \
  dhi.io/launchdarkly-ld-relay:9.1
```

A key file that is only readable by its owner makes Relay exit with `permission denied` when it opens the key.

## Diagnostic and usage events are not sent

Upstream Relay sends diagnostic and usage events to LaunchDarkly in online mode. The DHI build removes both, so Relay
never sends them. Flag synchronization, SDK serving and event forwarding for your SDKs work as upstream. No setting in
the image re-enables the upstream events.

## Migrating from 8.x

- **User and file ownership.** The 8.x images from upstream run as user `1000`. DHI images run as `nonroot`, which is
  `65532`. Files you mount into the container, such as configuration files, certificates and offline archives, must be
  readable by `65532`.
- **Working directory.** The DHI image starts in `/home/nonroot`. Upstream 8.x images start in `/`. The configuration
  path is absolute, so this only matters for relative paths in your own commands.
- **Shell and package manager.** The runtime image has neither a shell nor a package manager. Use the `-dev` tag in a
  build stage if you need them.
- **Built-in GODEBUG defaults.** On 8.16 to 8.21 the binary is built with the Go 1.26 defaults
  (`tracebacklabels=0,x509sslcertoverrideplatform=0`). Upstream sets older defaults for the same lines, for example
  `tlssha1=1` on 8.16. To restore one setting, pass it with `-e GODEBUG=<setting>=<value>`.

## Non-hardened images vs. Docker Hardened Images

The table below lists only the behavior that differs from upstream. Everything else matches upstream: the entrypoint,
the default configuration path, the exposed port, and the runtime environment on 9.x.

| Area                  | Upstream            | Docker Hardened Image |
| --------------------- | ------------------- | --------------------- |
| Diagnostic events     | Sent in online mode | Not sent              |
| Usage events          | Sent in online mode | Not sent              |
| Shell                 | Present on 8.x      | Dev variants only     |
| User on 8.x           | `1000`              | `65532` (`nonroot`)   |
| Working directory 8.x | `/`                 | `/home/nonroot`       |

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
