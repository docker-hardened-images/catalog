## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/<repository>:<tag>`
- Mirrored image: `<your-namespace>/dhi-<repository>:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start a socat instance

socat is a command-line utility that establishes two bidirectional byte streams and transfers data between them. It is
commonly used as a TCP relay, port forwarder, or protocol translator.

Run the following command and replace `<tag>` with the image variant you want to run.

```bash
docker run --rm dhi.io/socat:<tag> -V
```

This prints socat's version and compiled-in features, confirming the binary is working.

To start a TCP port forwarder that relays traffic from port 8080 to a remote host:

```bash
docker run --rm -p 8080:8080 dhi.io/socat:<tag> TCP-LISTEN:8080,fork,reuseaddr TCP:remote-host:80
```

## Common socat use cases

### TCP port forwarding

Forward local traffic on port 8080 to a remote service:

```bash
docker run --rm -p 8080:8080 dhi.io/socat:<tag> TCP-LISTEN:8080,fork,reuseaddr TCP:example.com:80
```

### Unix socket to TCP relay

Expose a Unix socket over TCP. This is useful for accessing Docker or other socket-based services remotely:

```bash
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock -p 2375:2375 \
  dhi.io/socat:<tag> TCP-LISTEN:2375,fork,reuseaddr UNIX-CONNECT:/var/run/docker.sock
```

### TLS termination proxy

Relay plaintext traffic over a TLS connection:

```bash
docker run --rm -p 8443:8443 -v /path/to/certs:/certs:ro \
  dhi.io/socat:<tag> OPENSSL-LISTEN:8443,cert=/certs/server.pem,verify=0,fork,reuseaddr TCP:backend:8080
```

## alpine/socat vs Docker Hardened Images

### Key differences

| Feature         | alpine/socat                        | Docker Hardened socat                               |
| --------------- | ----------------------------------- | --------------------------------------------------- |
| Security        | Standard base with common utilities | Minimal, hardened base with security patches        |
| Shell access    | Full shell (bash/sh) available      | No shell in runtime variants                        |
| Package manager | apt/apk available                   | No package manager in runtime variants              |
| User            | Runs as root by default             | Runs as nonroot user                                |
| Attack surface  | Larger due to additional utilities  | Minimal, only essential components                  |
| Debugging       | Traditional shell debugging         | Use Docker Debug or Image Mount for troubleshooting |

### Why no shell or package manager?

Docker Hardened Images prioritize security through minimalism:

- Reduced attack surface: Fewer binaries mean fewer potential vulnerabilities
- Immutable infrastructure: Runtime containers shouldn't be modified after deployment
- Compliance ready: Meets strict security requirements for regulated environments

The hardened images intended for runtime don't contain a shell nor any tools for debugging. Common debugging methods for
applications built with Docker Hardened Images include:

- [Docker Debug](https://docs.docker.com/reference/cli/docker/debug/) to attach to containers
- Docker's Image Mount feature to mount debugging tools
- Ecosystem-specific debugging approaches

Docker Debug provides a shell, common debugging tools, and lets you install other tools in an ephemeral, writable layer
that only exists during the debugging session.

For example, you can use Docker Debug:

```bash
docker debug <image-name>
```

or mount debugging tools with the Image Mount feature:

```bash
docker run --rm -it --pid container:my-image \
  --mount=type=image,source=<your-namespace>/dhi-busybox,destination=/dbg,ro \
  <your-namespace>/<image-name>:<tag> /dbg/bin/sh
```

## Image variants

Docker Hardened Images come in different variants depending on their intended use. The socat image has the following
variants.

- Runtime variants are designed to run your application in production. These images are intended to be used either
  directly or as the `FROM` image in the final stage of a multi-stage build. These images typically:

  - Run as the nonroot user
  - Do not include a shell or a package manager
  - Contain only the minimal set of libraries needed to run the app

- Build-time variants typically include `dev` in the variant name and are intended for use in the first stage of a
  multi-stage Dockerfile. These images typically:

  - Run as the root user
  - Include a shell and package manager
  - Are used to build or compile applications

- FIPS variants include `fips` in the variant name and tag. They can come in both runtime and build-time variants. These
  variants use cryptographic modules that have been validated under FIPS 140, a U.S. government standard for secure
  cryptographic operations.

FIPS variants include `fips` in the variant name and tag. They come in both runtime and build-time variants. These
variants use cryptographic modules that have been validated under FIPS 140, a U.S. government standard for secure
cryptographic operations. For example, usage of MD5 fails in FIPS variants.

### Platform differences

The socat binary is built differently depending on the base distribution:

- **Alpine (alpine-3.23, alpine-3.24):** socat is compiled with readline support. The `READLINE` address type works as
  expected. Helper scripts (`socat-broker.sh`, `socat-chain.sh`, `socat-mux.sh`) and the man page are not included in
  the image; install the `socat-scripts` (helper scripts) and `socat-doc` (man page) APKs in a dev image if you need
  them.

- **Debian (debian-13):** socat is compiled without readline support and with TCP wrappers (libwrap). The `READLINE`
  address type is not available; use `STDIN`/`STDOUT` instead. libwrap is linked in; socat checks `/etc/hosts.allow` and
  `/etc/hosts.deny` only when a listening address sets the `tcpwrap` option.

## Migrate to a Docker Hardened Image

To migrate your application to a Docker Hardened Image, you must update your Dockerfile. At minimum, you must update the
base image in your existing Dockerfile to a Docker Hardened Image. This and a few other common changes are listed in the
following table of migration notes:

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
| Entrypoint         | The DHI image uses `socat` as the entrypoint. Pass socat address arguments directly as CMD.                                                                                                                                                                                                                                  |
| No shell           | The runtime image does not include a shell. The `EXEC` address type requires binaries that exist in the image (socat, procan, filan).                                                                                                                                                                                        |
| Ports              | The image runs as nonroot. Socat cannot bind to privileged ports (below 1024) without additional capabilities.                                                                                                                                                                                                               |

The following steps outline the general migration process.

1. Find hardened images for your app.

   A hardened image may have several variants. Inspect the image tags and find the image variant that meets your needs.

1. Update the base image in your Dockerfile.

Update the base image in your application's Dockerfile to the hardened image you found in the previous step. For
framework images, this is typically going to be an image tagged as `dev` because it has the tools needed to install
packages and dependencies.

1. For multi-stage Dockerfiles, update the runtime image in your Dockerfile.

To ensure that your final image is as minimal as possible, you should use a multi-stage build. All stages in your
Dockerfile should use a hardened image. While intermediary stages will typically use images tagged as `dev`, your final
runtime stage should use a non-dev image variant.

1. Install additional packages

Docker Hardened Images contain minimal packages in order to reduce the potential attack surface. You may need to install
additional packages in your Dockerfile. Inspect the image variants to identify which packages are already installed.

Only images tagged as `dev` typically have package managers. You should use a multi-stage Dockerfile to install the
packages. Install the packages in the build stage that uses a `dev` image. Then, if needed, copy any necessary artifacts
to the runtime stage that uses a non-dev image. For Alpine-based images, you can use `apk` to install packages. For
Debian-based images, you can use `apt-get` to install packages.

## Troubleshooting migration

The following are common issues that you may encounter during migration.

### General debugging

The hardened images intended for runtime don't contain a shell nor any tools for debugging. The recommended method for
debugging applications built with Docker Hardened Images is to use
[Docker Debug](https://docs.docker.com/engine/reference/commandline/debug/) to attach to these containers. Docker Debug
provides a shell, common debugging tools, and lets you install other tools in an ephemeral, writable layer that only
exists during the debugging session.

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
