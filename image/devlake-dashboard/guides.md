## How to use this image

Run `docker login dhi.io` before pulling public images. For mirrored images, use
`<your-namespace>/dhi-<repository>:<tag>` and authenticate to your mirror's registry.

This image is the Grafana front end of [Apache DevLake](https://devlake.apache.org/). At startup its entrypoint picks
the MySQL or PostgreSQL dashboard set, starts Grafana, and creates the data source that points at DevLake's database. It
is a drop-in replacement for `apache/devlake-dashboard`: the entrypoint, environment variables, port, `/grafana`
sub-path and default user (UID 101, GID 0) are the same.

## Start a DevLake Dashboard container

Run the dashboard on the same network as DevLake's database. This example starts an empty PostgreSQL database. Set
`GF_SECURITY_ADMIN_PASSWORD` in your shell to a strong password of your choice before running any startup example. The
quick start disables plugin downloads to work with restricted egress; the bundled datasources still work.

```console
$ docker network create devlake

$ docker run -d --name postgres --network devlake \
  -e POSTGRES_USER=merico -e POSTGRES_PASSWORD=merico -e POSTGRES_DB=lake \
  dhi.io/postgres:17

$ docker run -d --name devlake-dashboard --network devlake -p 127.0.0.1:3000:3000 \
  -e DATABASE_TYPE=postgresql \
  -e DATABASE_HOST=postgres \
  -e DATABASE_USER=merico \
  -e DATABASE_PASSWORD=merico \
  -e GF_SECURITY_ADMIN_PASSWORD="${GF_SECURITY_ADMIN_PASSWORD:?Set a Grafana admin password}" \
  -e GF_PLUGINS_PREINSTALL_DISABLED=true \
  dhi.io/devlake-dashboard:1
```

Open `http://localhost:3000/grafana` and sign in as `admin` with the password you set. The container logs
`Datasource created successfully` when the DevLake data source exists. To check Grafana from the command line:

```console
$ curl http://localhost:3000/grafana/api/health
```

### Connect to MySQL

This example expects `mysql` on the `devlake` network, with DevLake's `lake` database and a `merico` user:

```console
$ docker run -d --name devlake-dashboard --network devlake -p 127.0.0.1:3000:3000 \
  -e DATABASE_TYPE=mysql \
  -e DATABASE_HOST=mysql \
  -e DATABASE_USER=merico \
  -e DATABASE_PASSWORD=merico \
  -e GF_SECURITY_ADMIN_PASSWORD="${GF_SECURITY_ADMIN_PASSWORD:?Set a Grafana admin password}" \
  dhi.io/devlake-dashboard:1
```

### Environment variables

| Variable                     | Description                                                            | Default               |
| ---------------------------- | ---------------------------------------------------------------------- | --------------------- |
| `DATABASE_TYPE`              | `mysql` or `postgresql`. Any other value stops the container.          | Not set               |
| `DATABASE_HOST`              | Database host name                                                     | `mysql` or `postgres` |
| `DATABASE_PORT`              | Database port                                                          | `3306` or `5432`      |
| `DATABASE_NAME`              | DevLake database                                                       | `lake`                |
| `DATABASE_USER`              | Database user                                                          | `merico`              |
| `DATABASE_PASSWORD`          | Database password                                                      | `merico`              |
| `DATABASE_SSL_MODE`          | PostgreSQL `sslmode`, for example `require` or `verify-full`           | `disable`             |
| `DATABASE_SSL_ROOT_CERT`     | PostgreSQL CA certificate file                                         | Not set               |
| `DATABASE_SSL_CERT`          | PostgreSQL client certificate file                                     | Not set               |
| `DATABASE_SSL_KEY`           | PostgreSQL client key file                                             | Not set               |
| `DATASOURCE_CLEAN_SLATE`     | `true` deletes all data sources on start; `false` keeps other ones     | `true`                |
| `GF_SECURITY_ADMIN_USER`     | Grafana admin user, also used by the entrypoint to add the data source | `admin`               |
| `GF_SECURITY_ADMIN_PASSWORD` | Grafana admin password, also used by the entrypoint                    | `admin`               |

Other Grafana settings use the usual `GF_<SECTION>_<KEY>` variables. For the full list, see the
[Grafana configuration documentation](https://grafana.com/docs/grafana/latest/setup-grafana/configure-grafana/).

The image turns off Grafana's usage reporting and update checks. To turn one back on, set
`GF_ANALYTICS_REPORTING_ENABLED`, `GF_ANALYTICS_CHECK_FOR_UPDATES` or `GF_ANALYTICS_CHECK_FOR_PLUGIN_UPDATES` to `true`.

#### Legacy `MYSQL_*` and `POSTGRES_*` variables

When `DATABASE_TYPE` is not set, the entrypoint falls back to the variables used by older DevLake releases. Only the URL
selects the database; the other variables of that set supply its connection settings and have no defaults:

- A non-empty `POSTGRES_URL` (`host:port`) selects PostgreSQL with `POSTGRES_DATABASE`, `POSTGRES_USER` and
  `POSTGRES_PASSWORD`, even if `MYSQL_URL` is also set.
- Otherwise a non-empty `MYSQL_URL` (`host:port`) selects MySQL with `MYSQL_DATABASE`, `MYSQL_USER` and
  `MYSQL_PASSWORD`.
- Without either URL, the container logs `WARNING: No database vars. Defaulting to mysql.` and connects to `mysql:3306`,
  database `lake`, as `merico` with password `merico`, whatever other legacy variables are set.

When `DATABASE_TYPE` is set, the legacy variables are ignored. DevLake's own Compose files set both sets to the same
values, which works with this image.

## Common DevLake Dashboard use cases

### Connect to PostgreSQL over TLS

Mount the certificates and pass their paths. The files must be readable by the container user (UID 101 or group 0):

```console
$ docker run -d --name devlake-dashboard --network devlake -p 127.0.0.1:3000:3000 \
  -v ./certs:/certs:ro \
  -e DATABASE_TYPE=postgresql \
  -e DATABASE_HOST=postgres \
  -e DATABASE_USER=merico \
  -e DATABASE_PASSWORD=merico \
  -e DATABASE_SSL_MODE=verify-full \
  -e DATABASE_SSL_ROOT_CERT=/certs/ca.crt \
  -e GF_SECURITY_ADMIN_PASSWORD="${GF_SECURITY_ADMIN_PASSWORD:?Set a Grafana admin password}" \
  dhi.io/devlake-dashboard:1
```

For client certificate authentication, also set `DATABASE_SSL_CERT=/certs/client.crt` and
`DATABASE_SSL_KEY=/certs/client.key`.

The entrypoint creates the data source without testing the connection, so `Datasource created successfully` does not
mean the database is reachable. Test it in Grafana under **Connections > Data sources**, or with the API:

```console
$ curl -u admin http://localhost:3000/grafana/api/datasources/uid/devlake-postgres-api/health
```

Curl prompts for the admin password. The MySQL data source UID is `devlake-mysql-api`.

### Keep other data sources

By default (`DATASOURCE_CLEAN_SLATE=true`) every start deletes **all** data sources stored in Grafana and then creates
DevLake's. If you added your own data sources, or other teams share the Grafana database, set
`DATASOURCE_CLEAN_SLATE=false`. The entrypoint then replaces only the DevLake data source and keeps the others.

### Admin credentials and the /grafana sub-path

Grafana applies `GF_SECURITY_ADMIN_USER` and `GF_SECURITY_ADMIN_PASSWORD` only when it creates the admin account in a
new database. If you change them later for an existing data directory, the entrypoint can no longer sign in and logs
`API error (HTTP 401)` followed by `Check GF_SECURITY_ADMIN_USER / GF_SECURITY_ADMIN_PASSWORD`. Keep them matching the
admin account stored in the data directory.

The entrypoint always exports both variables (with `admin` as the default) before it starts Grafana. Because of that,
`GF_SECURITY_ADMIN_USER__FILE` and `GF_SECURITY_ADMIN_PASSWORD__FILE` don't work: the container logs
`ERROR: Both GF_SECURITY_ADMIN_PASSWORD and GF_SECURITY_ADMIN_PASSWORD__FILE are set (but are exclusive)` and Grafana
does not start. The upstream image does the same. Pass the admin password as a variable, for example from a Kubernetes
secret. The check covers every `GF_*__FILE` variable, so `__FILE` works only for a setting with no plain value from you,
the image (see `docker inspect`) or the entrypoint, such as `GF_SMTP_PASSWORD__FILE`.

Grafana is served under `/grafana`. If the address changes, set `GF_SERVER_ROOT_URL` and keep that path. For example,
with `-p 127.0.0.1:8080:3000`, add `-e GF_SERVER_ROOT_URL=http://localhost:8080/grafana`.

### Use your own grafana.ini

Mount the file over `/etc/grafana/grafana.ini`. It must be readable by UID 101 or group 0:

```console
$ docker run -d --name devlake-dashboard --network devlake -p 127.0.0.1:3000:3000 \
  -v ./grafana.ini:/etc/grafana/grafana.ini:ro \
  -e DATABASE_TYPE=postgresql \
  -e DATABASE_HOST=postgres \
  -e DATABASE_USER=merico \
  -e DATABASE_PASSWORD=merico \
  -e GF_SECURITY_ADMIN_PASSWORD="${GF_SECURITY_ADMIN_PASSWORD:?Set a Grafana admin password}" \
  dhi.io/devlake-dashboard:1
```

Environment variables take precedence over the file. That includes the `GF_*` variables the image sets, such as
`GF_SERVER_ROOT_URL` and `GF_SERVER_SERVE_FROM_SUB_PATH`, so a `root_url` in your file has no effect unless you also set
`GF_SERVER_ROOT_URL`.

### Persist data with Docker Compose

Grafana stores users, preferences and data sources in `/var/lib/grafana`. Export `GF_SECURITY_ADMIN_PASSWORD` before
running `docker compose up -d`.

```yaml
services:
  postgres:
    image: dhi.io/postgres:17
    environment:
      POSTGRES_USER: merico
      POSTGRES_PASSWORD: merico
      POSTGRES_DB: lake

  grafana:
    image: dhi.io/devlake-dashboard:1
    ports:
      - "127.0.0.1:3000:3000"
    volumes:
      - grafana-storage:/var/lib/grafana
    environment:
      GF_SECURITY_ADMIN_PASSWORD: ${GF_SECURITY_ADMIN_PASSWORD:?Set a Grafana admin password}
      DATABASE_TYPE: postgresql
      DATABASE_HOST: postgres
      DATABASE_USER: merico
      DATABASE_PASSWORD: merico
    depends_on:
      - postgres

volumes:
  grafana-storage:
```

DevLake's development Compose bind mounts also work unchanged, for example
`./grafana/dashboards/postgresql:/etc/grafana/dashboards:ro`.

The writable directories (`/var/lib/grafana`, `/var/log/grafana`, `/etc/grafana/provisioning` and
`/etc/grafana/dashboards`) are owned by `root:root` with mode `0770`. The default user and any other UID in group 0 can
write them, so the image also runs with an arbitrary UID, as on OpenShift (for example `--user 12345:0`). Grafana
creates its files without group write permission, so if you later run an existing volume with a different UID, repeat
the database permission step in [Migrate a volume](#migrate-a-volume-from-apachedevlake-dashboard).

### Plugins

The image bundles only the MySQL and PostgreSQL data source plugins. Grafana logs
`Core plugin expected to be loaded as external, but it is missing pluginID=canvas` at startup; DevLake does not use it.

The two bundled plugins are built by Docker and are unsigned. The image lists them in
`GF_PLUGINS_ALLOW_LOADING_UNSIGNED_PLUGINS=mysql,grafana-postgresql-datasource` and sets
`GF_PLUGINS_PREINSTALL_AUTO_UPDATE=false`, so Grafana does not replace them with downloads. Grafana replaces the whole
allow list with the value you set. If you add your own unsigned plugin, keep both IDs in the list. Otherwise Grafana
logs `plugin 'mysql' has no signature` and the DevLake data source stops working:

```console
$ docker run -d --name devlake-dashboard --network devlake -p 127.0.0.1:3000:3000 \
  -v ./my-panel:/var/lib/grafana/plugins/my-panel:ro \
  -e GF_PLUGINS_ALLOW_LOADING_UNSIGNED_PLUGINS=mysql,grafana-postgresql-datasource,my-panel \
  -e DATABASE_TYPE=postgresql \
  -e DATABASE_HOST=postgres \
  -e DATABASE_USER=merico \
  -e DATABASE_PASSWORD=merico \
  -e GF_SECURITY_ADMIN_PASSWORD="${GF_SECURITY_ADMIN_PASSWORD:?Set a Grafana admin password}" \
  dhi.io/devlake-dashboard:1
```

Non-FIPS variants normally download Grafana's default plugins into `/var/lib/grafana/plugins`. With restricted egress,
use `GF_PLUGINS_PREINSTALL_DISABLED=true` as in the quick start to avoid catalog timeouts delaying shutdown. This also
disables `GF_PLUGINS_PREINSTALL_SYNC`. You can ignore `plugin prometheus not found` if you only use DevLake's
dashboards.

### Migrate a volume from apache/devlake-dashboard

This image runs as the same UID 101 and group 0 as `apache/devlake-dashboard` v1.0.3, so a volume that image wrote works
as is. Two cases need a one-time step as root, with your volume mounted (see `docker volume ls`).

**Database not writable.** With a volume from an older DevLake dashboard image (`grafana.db` owned by UID 472) or one
written as another UID, the entrypoint logs `WARNING: /var/lib/grafana/grafana.db not writable by 101:0` and
`ERROR: /var/lib/grafana/grafana.db is still read-only for gid 0`, and Grafana fails with `permission denied`. Give
group 0 write access:

```console
$ docker run --rm --user 0 --entrypoint /bin/sh \
  -v grafana-storage:/var/lib/grafana \
  dhi.io/devlake-dashboard:1 \
  -c 'chgrp -R 0 /var/lib/grafana && chmod -R g+rwX /var/lib/grafana'
```

**Plugin copies.** The upstream image can update its bundled plugins into the volume. Grafana then loads that
`plugins/mysql` or `plugins/grafana-postgresql-datasource` copy instead of the shipped plugin and logs
`Skipping loading of plugin as it's a duplicate pluginId=mysql`. Check the plugins folder:

```console
$ docker run --rm --user 0 --entrypoint ls \
  -v grafana-storage:/var/lib/grafana \
  dhi.io/devlake-dashboard:1 -A /var/lib/grafana/plugins
```

If either folder is listed, remove it:

```console
$ docker run --rm --user 0 --entrypoint rm \
  -v grafana-storage:/var/lib/grafana \
  dhi.io/devlake-dashboard:1 -rf /var/lib/grafana/plugins/mysql /var/lib/grafana/plugins/grafana-postgresql-datasource
```

### FIPS variants

The `-fips` variants run FIPS builds of Grafana and of the MySQL and PostgreSQL plugin backends, with the OpenSSL FIPS
provider. Database connections only negotiate FIPS-approved TLS cipher suites. For example, a PostgreSQL server that
only offers ChaCha20-Poly1305 fails the data source health check with `tls: handshake failure`, while the non-FIPS
variants connect.

FIPS variants require a paid subscription. [Mirror the repository](https://docs.docker.com/dhi/how-to/mirror/) and log
in to that registry before pulling or running a FIPS tag. Replace `<your-namespace>` with your Docker Hub mirror
namespace, or use your mirror's full repository path.

FIPS variants disable plugin preinstall. Only the shipped plugin backends are in the FIPS boundary; copies in a reused
volume can shadow them. Stop Grafana and back up the volume before removing all installed plugins, including hidden
entries. This leaves `grafana.db` and the plugins directory intact:

```console
$ docker run --rm --user 0 --entrypoint /bin/sh \
  -v grafana-storage:/var/lib/grafana \
  <your-namespace>/dhi-devlake-dashboard:1-fips \
  -c 'cd /var/lib/grafana/plugins && rm -rf -- * .[!.]* ..?*'
```

### Dev variants

Dev variants start the same dashboard as root. Debian `1-dev` and `1-fips-dev` include `apt`; Alpine `1-alpine3.24-dev`
and `1-alpine3.24-fips-dev` include `apk`. Use them for debugging or as a build stage:

```console
$ docker run --rm --entrypoint bash dhi.io/devlake-dashboard:1-dev -c 'id && grafana -v'
```

## Non-hardened images vs. Docker Hardened Images

| Feature              | `apache/devlake-dashboard`                  | Docker Hardened Image                              |
| -------------------- | ------------------------------------------- | -------------------------------------------------- |
| Base image           | Alpine Linux                                | Debian 13 or Alpine 3.24                           |
| User                 | UID 101, GID 0                              | UID 101, GID 0 (dev variants: root)                |
| Writable directories | Group 0 writable, mostly UID 472 and `0777` | `root:root`, mode `0770`                           |
| Bundled plugins      | 14 data sources and Canvas, signed, updated | MySQL and PostgreSQL, built by Docker, not updated |
| Shell and tools      | BusyBox and `apk`                           | `/bin/sh`, `curl`, no runtime package manager      |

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
