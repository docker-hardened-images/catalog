## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/authentik:<tag>`
- Mirrored image: `<your-namespace>/dhi-authentik:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

authentik is an open-source identity provider. This image replaces `ghcr.io/goauthentik/server` and
`docker.io/authentik/server`. As upstream, one image runs both the authentik `server` and the `worker`, and the
container command selects which. Configuration, flows and providers are documented upstream at
https://docs.goauthentik.io.

The entrypoint is `dumb-init -- ak` and there is no default command, the same as upstream. The server listens on port
9000 for HTTP, 9443 for HTTPS and 9300 for metrics. The runtime images run as UID 65532.

## Start an authentik instance

authentik keeps its state in PostgreSQL. This example follows upstream's
[Docker Compose installation](https://docs.goauthentik.io/install-config/install/docker-compose/) and runs PostgreSQL,
the server and the worker.

Create a directory with the database password and the secret key in `.env`, and the directories for uploaded files and
certificates, owned by UID 65532:

```bash
$ mkdir authentik && cd authentik
$ echo "PG_PASS=$(openssl rand -base64 36 | tr -d '\n')" >> .env
$ echo "AUTHENTIK_SECRET_KEY=$(openssl rand -base64 60 | tr -d '\n')" >> .env
$ echo "AUTHENTIK_WEB__BASE_URL=http://localhost:9000" >> .env
$ mkdir -p data certs custom-templates
$ sudo chown 65532:65532 data certs
```

For a deployment behind a reverse proxy, replace `http://localhost:9000` with the URL users visit, such as
`https://auth.example.com`. Starting in 2026.11, authentik requires a Base URL after initial setup. Before upgrading an
existing instance, verify **System > Settings > Base URL** is set. If it is empty, the environment variable above can
seed it without overwriting an existing value. Review the
[upstream upgrade notes](https://docs.goauthentik.io/releases/2026.11/) before switching tags.

Save the following as `compose.yaml`.

```yaml
services:
  postgresql:
    image: docker.io/library/postgres:16-alpine
    restart: unless-stopped
    env_file:
      - .env
    environment:
      POSTGRES_DB: ${PG_DB:-authentik}
      POSTGRES_PASSWORD: ${PG_PASS:?database password required}
      POSTGRES_USER: ${PG_USER:-authentik}
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -d $${POSTGRES_DB} -U $${POSTGRES_USER}"]
      interval: 30s
      timeout: 5s
      retries: 5
      start_period: 20s
    volumes:
      - database:/var/lib/postgresql/data

  server:
    image: dhi.io/authentik:<tag>
    command: server
    restart: unless-stopped
    env_file:
      - .env
    environment: &authentik-env
      AUTHENTIK_POSTGRESQL__HOST: postgresql
      AUTHENTIK_POSTGRESQL__NAME: ${PG_DB:-authentik}
      AUTHENTIK_POSTGRESQL__PASSWORD: ${PG_PASS}
      AUTHENTIK_POSTGRESQL__USER: ${PG_USER:-authentik}
      AUTHENTIK_SECRET_KEY: ${AUTHENTIK_SECRET_KEY:?secret key required}
    shm_size: 512mb
    ports:
      - "9000:9000"
      - "9443:9443"
    volumes:
      - ./data:/data
      - ./custom-templates:/templates
    healthcheck: &authentik-healthcheck
      test: ["CMD", "ak", "healthcheck"]
      interval: 30s
      timeout: 30s
      retries: 3
      start_period: 120s
    depends_on:
      postgresql:
        condition: service_healthy

  worker:
    image: dhi.io/authentik:<tag>
    command: worker
    restart: unless-stopped
    env_file:
      - .env
    environment: *authentik-env
    shm_size: 512mb
    volumes:
      - ./data:/data
      - ./certs:/certs
      - ./custom-templates:/templates
    healthcheck: *authentik-healthcheck
    depends_on:
      postgresql:
        condition: service_healthy

volumes:
  database:
    driver: local
```

Start the stack:

```bash
$ docker compose up -d
```

The first start runs the database migrations and takes two to three minutes. When `docker compose ps` lists the `server`
and `worker` containers as `healthy`, open `http://localhost:9000/`. Follow the redirect to the initial setup flow to
set the email address and password of the `akadmin` user.

This file differs from upstream's `compose.yml` in three places:

- The `image` is `dhi.io/authentik:<tag>`.
- Each authentik service declares the healthcheck that upstream's image declares itself. Docker Hardened Images carry no
  `HEALTHCHECK` metadata.
- The worker has no `user: root` and no Docker socket. To give it the Docker socket, see
  [Let the worker manage outposts through Docker](#let-the-worker-manage-outposts-through-docker).

authentik only allows file uploads when `/data` is a mounted volume, as upstream does, so keep the `./data` mount.

## Common authentik use cases

### Let the worker manage outposts through Docker

Upstream's compose file runs the worker as root so that it can add itself to the group that owns the Docker socket. The
runtime images can't start as root (see
[Non-hardened images vs. Docker Hardened Images](#non-hardened-images-vs-docker-hardened-images)), so give the worker
that group with `group_add`. Record the socket's group ID on the Docker host:

```bash
$ echo "DOCKER_GID=$(stat -c '%g' /var/run/docker.sock)" >> .env
```

Save the following as `compose.override.yaml` next to `compose.yaml`. Compose merges it into the worker service:

```yaml
services:
  worker:
    group_add:
      - "${DOCKER_GID:?docker socket group required}"
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
```

Run `docker compose up -d` again. The worker then creates the **Local Docker connection** outpost integration, which
authentik reports as healthy. The integration itself is described in upstream's
[Docker outpost integration](https://docs.goauthentik.io/add-secure-apps/outposts/integrations/docker/) docs.

### Deploy with the authentik Helm chart

Upstream's [Kubernetes installation](https://docs.goauthentik.io/install-config/install/kubernetes/) uses the
`authentik/authentik` Helm chart with your `values.yaml`. Point the chart at this image and run the pods as UID 65532
with a second values file, `values-dhi.yaml`:

```yaml
global:
  image:
    repository: dhi.io/authentik
    tag: 2026.11.1-debian13
  imagePullSecrets:
    - name: <pull-secret>
  securityContext:
    runAsUser: 65532
    runAsGroup: 65532
    fsGroup: 65532
```

Install the chart with both files:

```bash
$ helm repo add authentik https://charts.goauthentik.io
$ helm repo update
$ helm upgrade --install authentik authentik/authentik --version 2026.11.1 -f values.yaml -f values-dhi.yaml
```

For the 2026.8 line, use chart version `2026.8.7` with image tag `2026.8.7-debian13` or `2026.8.7-alpine3.24`.

The chart's `server` and `worker` arguments work with this image unchanged, as do the server's HTTP probes and the
worker's `ak healthcheck` probes. `fsGroup` makes the volumes you add, for example for `/data`, writable by the
authentik user.

## Non-hardened images vs. Docker Hardened Images

- The runtime images run as UID and GID 65532, and `/data`, `/media` and `/certs` belong to that user. Upstream runs as
  UID 1000. Before you start this image on directories or volumes that upstream used, change their owner, for example
  `sudo chown -R 65532:65532 data certs`. In Kubernetes, set `fsGroup: 65532`.
- The runtime images do not support root startup. Upstream starts as root when you set `user: root`, as its compose file
  does for the worker: it then adds itself to the Docker socket's group, changes the owner of `/data` and `/certs` and
  drops to UID 1000. Remove `user` from your compose file, add the socket's group with `group_add` as shown above and
  change the owner of your volumes beforehand.
- The dev variants run as root and keep upstream's root start. When `ak` starts `server` or `worker` as root, it adds
  the `authentik` user (UID 1000) to the Docker socket's group, changes the owner of `/data` and `/certs` to that user,
  and drops to it. In the dev variants, `/data`, `/media` and `/certs` are owned by UID 1000. Upstream's compose file
  works with the dev tags unchanged.
- The images have no `HEALTHCHECK`. Declare `ak healthcheck` in your compose file, as in the example above, with an
  interval of 30s, timeout of 30s, 3 retries, and a start period of 120s.
- authentik is installed under `/usr/lib/authentik`, in place of upstream's `/authentik`, `/lifecycle`, `/web`,
  `/manage.py` and `/ak-root/.venv`. The `ak`, `python`, `gunicorn` and `dumb-init` commands are on `PATH`. `/data`,
  `/media`, `/certs`, `/blueprints` (including custom blueprints mounted at `/blueprints/custom`), `/templates` and the
  `AUTHENTIK_*` environment variables work as upstream. Like upstream, the images ship no configuration file: authentik
  reads `/etc/authentik/config.yml` when you mount it. If you mounted files into `/authentik`, `/lifecycle` or `/web`,
  mount them at the same relative path under `/usr/lib/authentik` instead.
- The image sets `AUTHENTIK_DISABLE_UPDATE_CHECK=true` and `AUTHENTIK_DISABLE_STARTUP_ANALYTICS=true`, so authentik
  doesn't check for updates or send startup analytics. Set either to `false` to turn it back on. It also sets
  `AUTHENTIK_ERROR_REPORTING__ENABLED=false`, which is upstream's default.
- The enterprise edition is not included, so enterprise features are unavailable, with or without a license.
- The GeoLite2 databases are not included. Mount `GeoLite2-City.mmdb` and `GeoLite2-ASN.mmdb` at `/geoip`, or run
  `geoipupdate` as described in upstream's [GeoIP](https://docs.goauthentik.io/sys-mgmt/ops/geoip/) docs.
- `uv` is not included, so authentik's debugger mode and the `test-all` command are not supported.
- Kerberos sources support the MIT kadmin type only. The Heimdal kadmin client library is not included.
- Tags without a distribution suffix, such as `2026.8.7`, are Debian 13. Alpine 3.24 is available on the 2026.8 line
  (`2026.8.7-alpine3.24`), while 2026.11 is Debian-only. The `2026` tag follows 2026.11 on Debian; `2026-alpine3.24`
  follows 2026.8.

**authentik is an exception to the no-shell statements below.** The runtime variants include `bash` and `coreutils`; the
Alpine runtime variants also include BusyBox. They don't include a package manager.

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
