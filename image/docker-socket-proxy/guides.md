## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/docker-socket-proxy:0`
- Mirrored image: `<your-namespace>/dhi-docker-socket-proxy:0`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

Docker Socket Proxy is Tecnativa's HAProxy filter in front of the Docker Engine socket. It replaces
`ghcr.io/tecnativa/docker-socket-proxy:latest` for Docker Engine clients. It uses the upstream release rather than the
nightly build and denies Podman `/libpod` routes. The proxy listens on port 2375 and filters requests before they reach
the Docker socket. For more configuration options, see https://github.com/Tecnativa/docker-socket-proxy.

Publish the proxy on the loopback interface only. Bind the host port to `127.0.0.1`. Do not publish the proxy on a
public interface. The proxy speaks plain HTTP, and a client that can reach it can call every Engine route the proxy
allows.

## Start a Docker Socket Proxy container

Start the container with `--ulimit nofile=65536:65536` to give HAProxy enough file descriptors. If the entrypoint cannot
raise its own limit, it continues with the container's existing limit. HAProxy can fail to start if that limit is too
low.

The Docker socket on a typical host is mode 660 and owned by `root:docker`. The runtime image runs as uid 65532, which
cannot read that socket. Add the socket's group with `--group-add "$(stat -c '%g' /var/run/docker.sock)"` so the process
can open it. The image sets `SOCKET_PATH` to `/var/run/docker.sock`. Mount the host socket at that path.

`GET /version` is allowed by default. `GET /containers/json` is forbidden until you set `CONTAINERS=1`. `POST` is
forbidden until you set `POST=1`, including `POST /version`. A forbidden body contains the text
`Request forbidden by administrative rules.`

```bash
docker run -d --name docker-socket-proxy \
  --ulimit nofile=65536:65536 \
  --group-add "$(stat -c '%g' /var/run/docker.sock)" \
  -p 127.0.0.1:2375:2375 \
  -v /var/run/docker.sock:/var/run/docker.sock \
  dhi.io/docker-socket-proxy:0

# HAProxy is not listening until this returns.
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
  curl -sf -o /dev/null --max-time 2 http://127.0.0.1:2375/version && break
  sleep 0.25
done
curl -sf -o /dev/null --max-time 2 http://127.0.0.1:2375/version

curl -sS http://127.0.0.1:2375/version
curl -sS -D- http://127.0.0.1:2375/containers/json
curl -sS -D- -X POST http://127.0.0.1:2375/version
```

`GET /version` returns Docker Engine version JSON, including `ApiVersion`. The loop above waits until that request is
accepted. `GET /containers/json` and `POST /version` stay forbidden while `CONTAINERS` and `POST` remain `0`.

## Allow the containers API

Remove the container from the previous example, then start the proxy with `CONTAINERS=1`. `GET /containers/json` is then
allowed.

```bash
docker rm -f docker-socket-proxy

docker run -d --name docker-socket-proxy \
  --ulimit nofile=65536:65536 \
  --group-add "$(stat -c '%g' /var/run/docker.sock)" \
  -p 127.0.0.1:2375:2375 \
  -e CONTAINERS=1 \
  -v /var/run/docker.sock:/var/run/docker.sock \
  dhi.io/docker-socket-proxy:0

# HAProxy is not listening until this returns.
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
  curl -sf -o /dev/null --max-time 2 http://127.0.0.1:2375/version && break
  sleep 0.25
done
curl -sf -o /dev/null --max-time 2 http://127.0.0.1:2375/version

curl -sS -D- http://127.0.0.1:2375/containers/json
```

## Runtime shell

The runtime image includes `/bin/sh` because the entrypoint, `docker-entrypoint.sh`, is a shell script.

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
