## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/<repository>:<tag>`
- Mirrored image: `<your-namespace>/dhi-<repository>:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

Debian 13 tags include `2-debian13`, and Alpine 3.24 tags include `2-alpine3.24`. The examples below use `2-alpine3.24`.
Each distro also publishes `-dev` and `-fips` variants; see [Image variants](#image-variants).

## Start a Portainer CE image

Portainer CE serves its web UI and API over HTTPS on port `9443`. The first start generates a self-signed certificate
for that listener. The image also serves HTTP on port `9000` and listens on port `8000` for Edge agent tunnels.

### Basic usage

```bash
docker run -d --name portainer \
  -p 9443:9443 \
  -v portainer_data:/data \
  dhi.io/portainer-portainer-ce:2-alpine3.24
```

Open `https://localhost:9443` in your browser and accept the self-signed certificate warning. The first visit shows an
administrator setup form. The form asks for a setup token, which the server prints to the container logs at startup:

```bash
docker logs portainer 2>&1 | grep setup_token
```

To choose the token yourself, set `PORTAINER_SETUP_TOKEN` as described in
[Environment variables](#environment-variables).

### With Docker Compose

```yaml
services:
  portainer:
    image: dhi.io/portainer-portainer-ce:2-alpine3.24
    container_name: portainer
    ports:
      - "9443:9443"
    volumes:
      - portainer_data:/data

volumes:
  portainer_data:
```

Start it with `docker compose up -d`, then open `https://localhost:9443` as shown above.

### Environment variables

| Variable                | Description                                                                     | Default                                      |
| ----------------------- | ------------------------------------------------------------------------------- | -------------------------------------------- |
| `PORTAINER_SETUP_TOKEN` | Token that the administrator setup form requires. Set it to use your own value. | Generated at startup and printed to the logs |

The image sets no other variable that you need to run Portainer.

## Common Portainer CE use cases

### Basic server

To try Portainer without keeping its data, run it without a volume. Its state stays in the container and is lost when
you remove the container.

```bash
docker run -d --name portainer -p 9443:9443 dhi.io/portainer-portainer-ce:2-alpine3.24
```

### Server with persistence

Portainer keeps its database, certificates, and stack files in `/data`. The runtime image runs as uid and gid `65532`,
so `/data` must be writable by that user. Choose one of these options:

- **Named volume:** Docker copies the image's `/data` ownership into a new named volume, so the
  [Basic usage](#basic-usage) command works without changes.

- **Host directory:** make the directory writable by `65532` before you start the container:

  ```bash
  mkdir -p ./portainer-data
  sudo chown -R 65532:65532 ./portainer-data
  docker run -d --name portainer -p 9443:9443 \
    -v "$(pwd)/portainer-data:/data" \
    dhi.io/portainer-portainer-ce:2-alpine3.24
  ```

- **Volume created by the upstream image:** the upstream image runs as root and creates `/data` owned by root. The
  server then fails with `open /data/portainer.db: permission denied`. Change the ownership once with the `-dev` image,
  which runs as root:

  ```bash
  docker run --rm -v portainer_data:/data --entrypoint chown \
    dhi.io/portainer-portainer-ce:2-alpine3.24-dev -R 65532:65532 /data
  ```

### Docker socket management

To manage the local Docker engine from Portainer, mount the Docker socket and add the socket's group ID with
`--group-add`. The runtime user is not root, so it needs that group to open the socket. Read the group ID from inside a
container with the `-dev` image:

```bash
DOCKER_GID=$(docker run --rm -v /var/run/docker.sock:/var/run/docker.sock --entrypoint stat \
  dhi.io/portainer-portainer-ce:2-alpine3.24-dev -c %g /var/run/docker.sock)

docker run -d --name portainer -p 9443:9443 \
  -v portainer_data:/data \
  -v /var/run/docker.sock:/var/run/docker.sock \
  --group-add "$DOCKER_GID" \
  dhi.io/portainer-portainer-ce:2-alpine3.24
```

On a Linux host, you can read the group ID directly with `stat -c %g /var/run/docker.sock`. Without `--group-add`,
Portainer reports `permission denied` when it connects to the Docker daemon socket, and it cannot create the local
environment.

The Docker socket gives Portainer full control of the Docker host. Mount it only on hosts where that is acceptable.

## Non-hardened images vs. Docker Hardened Images

- **Non-root user:** the runtime image runs as uid and gid `65532` instead of root. Files and directories that Portainer
  reads or writes must be accessible to that user. `/data` is owned by `65532`, so an existing volume created by the
  upstream image needs a one-time ownership change (see [Server with persistence](#server-with-persistence)).
- **No shell or package manager in runtime images:** use the `-dev` tag for a shell, package manager, or one-off
  commands. The `-dev` image runs as root.
- **Binary location:** the binary is at `/usr/lib/portainer-ce/portainer`. The paths `/portainer`, `/public`, and
  `/mustache-templates` are symlinks into `/usr/lib/portainer-ce`, so upstream paths keep working.
- **Docker Desktop extension files:** the image does not include the extension files `metadata.json`,
  `docker-compose.yml`, `Makefile`, `README.md`, and `portainer.svg`. Only Docker Desktop's extension installer reads
  them, so this matters only when you install Portainer as a Docker Desktop extension.
- **Update check disabled:** this build does not check for newer Portainer releases, so the UI shows no update banner.
  Update by pulling a newer image tag.
- **File access for uid `65532`:** any file you pass with `--sslcert`, `--sslkey`, `--admin-password-file`, or
  `--tlscacert`, `--tlscert`, `--tlskey`, and the secret at `/run/secrets/portainer`, must be readable by uid `65532`.
  Portainer cannot read a root-only file, so set the host file's owner to `65532` or give it a mode that allows reading.
  Set the owner or mode of `/run/secrets/portainer` before the first start. If Portainer cannot read it on a new
  instance, it starts with an unencrypted database and only logs `proceeding without encryption key`.
- **Outbound fetch at startup:** Portainer fetches `https://portainer-io-assets.sfo2.digitaloceanspaces.com/motd.json`
  when it starts and every six hours. The request carries no instance identifiers, and the response is dashboard
  announcements, not update or version data. This image keeps the fetch. The update check above is the only release
  lookup this image removes.
- **Business Edition upgrade replaces the image:** the admin-initiated "Upgrade to Business Edition" action calls
  `POST /api/system/upgrade`. It replaces this DHI container with upstream's `portainer/portainer-ee` image through
  `portainer/portainer-updater`, so the running container is no longer a Docker Hardened Image. Do not use the action if
  you need to stay on DHI images.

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
