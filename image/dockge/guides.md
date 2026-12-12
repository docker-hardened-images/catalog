## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/dockge:<tag>`
- Mirrored image: `<your-namespace>/dhi-dockge:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

Replace `<tag>` with a tag from the Tags tab. For example, `1.5.0` is the Debian 13 runtime image and `1.5.0-dev` is the
Debian 13 dev image.

## Start a Dockge image

Dockge listens on port 5001. It manages stacks through the Docker daemon on the host, so it needs the Docker socket, a
volume for its database, and a host directory for stacks. Stacks are written under `/opt/stacks`.

The runtime image runs as the nonroot user (uid 65532). Create the stacks directory on the host and make it writable by
that user before the first start:

```console
sudo mkdir -p /opt/stacks
sudo chown 65532:65532 /opt/stacks
```

On a Linux host, grant the runtime user access to the Docker socket with its numeric group ID. Then start the container:

```console
docker run -d --name dockge -p 5001:5001 \
  --group-add "$(stat -c %g /var/run/docker.sock)" \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -v dockge-data:/app/data \
  -v /opt/stacks:/opt/stacks \
  dhi.io/dockge:<tag>
```

Open http://localhost:5001 in a browser. On first start, create the admin account.

For a persistent setup, use Docker Compose. Replace `999` with the group ID of the Docker socket on the host
(`stat -c %g /var/run/docker.sock`):

```yaml
services:
  dockge:
    image: dhi.io/dockge:<tag>
    container_name: dockge
    ports:
      - "5001:5001"
    group_add:
      - "999"
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
      - dockge-data:/app/data
      - /opt/stacks:/opt/stacks

volumes:
  dockge-data:
```

## Migrate from upstream Dockge

The upstream image runs as root. This image runs as the nonroot user by default, which changes four things:

- **Docker socket.** The runtime user can't use `/var/run/docker.sock` unless its group has access. Add the socket's
  numeric group with `--group-add` (or `group_add:` in Compose), as shown above. To use a remote daemon instead, set
  `DOCKER_HOST` to a TCP endpoint and don't mount the socket.

- **Stacks directory.** `/opt/stacks` is a host bind mount that must be writable by uid 65532. Upstream installs often
  create it as root. Change its owner on the host:

  ```console
  sudo chown -R 65532:65532 /opt/stacks
  ```

  Mount `/opt/stacks` at the same path inside the container and on the host. The Docker daemon resolves the bind-mount
  paths of your stacks on the host.

- **Data directory.** Dockge stores its database in `/app/data`. A new, empty named volume (`dockge-data` in the
  examples above) takes the image's ownership and needs no change. An existing volume that holds root-owned upstream
  data stays root-owned, so change its owner once with the dev image, which runs as root:

  ```console
  docker run --rm --user root -v dockge-data:/app/data --entrypoint chown dhi.io/dockge:<dev tag> -R 65532:65532 /app/data
  ```

  If the data directory is a host bind mount instead of a volume, change its owner on the host with
  `sudo chown -R 65532:65532 <host-data-dir>`.

- **Running as root.** To keep upstream's root behavior, set `user: root` in Compose, or pass `--user root` to
  `docker run`. The root account exists in the image.

- **Registry credentials.** Upstream reads registry logins from `/root/.docker`. The runtime user's home directory is
  `/home/nonroot`, so mount the credentials at `/home/nonroot/.docker` instead.

- **Health check.** Upstream defines a health check that runs `extra/healthcheck` through `/bin/sh`. This image defines
  no health check and doesn't ship that helper, because the runtime image has no shell. If you use the container's
  health status, for example with `depends_on` and `condition: service_healthy`, add this probe to the service. It runs
  Node directly, uses upstream's timing, and honours `DOCKGE_HOST` and `DOCKGE_PORT`. It uses HTTPS when both
  `DOCKGE_SSL_KEY` and `DOCKGE_SSL_CERT` are set.

  ```yaml
  healthcheck:
    test: ["CMD", "node", "-e", "const e=process.env,h=e.DOCKGE_HOST||'127.0.0.1',p=e.DOCKGE_PORT||'5001',t=e.DOCKGE_SSL_KEY&&e.DOCKGE_SSL_CERT?require('https'):require('http'),q=t.get({host:h,port:p,path:'/',rejectUnauthorized:false,timeout:28000},r=>{r.resume();process.exit(0)});q.on('timeout',()=>{q.destroy();process.exit(1)});q.on('error',()=>process.exit(1))"]
    interval: 60s
    timeout: 30s
    start_period: 60s
    retries: 5
  ```

## Reset the admin password

The runtime image has no shell and no npm. Run upstream's reset script with `tsx` in the running container. The script
is interactive, so keep `-it`:

```console
docker exec -it dockge tsx ./extra/reset-password.ts
```

## Console mode

The interactive console (`DOCKGE_ENABLE_CONSOLE=true`) is off by default, and it needs bash. The runtime image has no
bash, so use the dev variant for console mode. The dev variant has a shell and runs as root, so it doesn't need
`--group-add`:

```console
docker run -d --name dockge -p 5001:5001 \
  -e DOCKGE_ENABLE_CONSOLE=true \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -v dockge-data:/app/data \
  -v /opt/stacks:/opt/stacks \
  dhi.io/dockge:<dev tag>
```

## Update checks

Update checks are off in this image, so Dockge doesn't contact its update server until you turn them on. You can enable
update checks in the Settings page.

## Non-hardened images vs. Docker Hardened Images

The following differences from the upstream `louislam/dockge` image affect how you run Dockge.

| Area           | Upstream image | Docker Hardened Image runtime                                  |
| -------------- | -------------- | -------------------------------------------------------------- |
| User           | root           | nonroot (uid 65532). See the migration notes above             |
| Shell and npm  | Included       | Not included. Use `tsx` with `docker exec`, or the dev variant |
| Docker Compose | Compose v2     | Compose v5                                                     |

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
