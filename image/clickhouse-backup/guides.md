## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/<repository>:<tag>`
- Mirrored image: `<your-namespace>/dhi-<repository>:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Check the build

The entrypoint passes flags and `clickhouse-backup` subcommands to the binary, so you can check the build without a
ClickHouse server:

```bash
$ docker run --rm dhi.io/clickhouse-backup:2.8.5-debian13 --version
```

```console
Version:	 2.8.5
Git Commit:	 bbed4ad060ece088f1fc58f2e684030d78682eef
...
FIPS 140-3:	 false
```

## Common ClickHouse Backup use cases

The examples below use Docker Compose with `dhi.io/clickhouse-server` as the ClickHouse server. Put the following
`compose.yaml` in an empty directory:

```yaml
services:
  clickhouse:
    image: dhi.io/clickhouse-server:25.8-debian13
    ulimits:
      nofile:
        soft: 262144
        hard: 262144
    environment:
      CLICKHOUSE_USER: backup
      CLICKHOUSE_PASSWORD: ${CLICKHOUSE_PASSWORD:?set CLICKHOUSE_PASSWORD}
    volumes:
      - clickhouse-data:/var/lib/clickhouse

  backup:
    image: dhi.io/clickhouse-backup:2.8.5-debian13
    # Match the uid that owns the ClickHouse data directory (1001 for dhi.io/clickhouse-server).
    user: "1001:1001"
    environment:
      CLICKHOUSE_HOST: clickhouse
      CLICKHOUSE_USERNAME: backup
      CLICKHOUSE_PASSWORD: ${CLICKHOUSE_PASSWORD:?set CLICKHOUSE_PASSWORD}
    volumes:
      - clickhouse-data:/var/lib/clickhouse

  api:
    image: dhi.io/clickhouse-backup:2.8.5-debian13
    command: ["server"]
    user: "1001:1001"
    environment:
      CLICKHOUSE_HOST: clickhouse
      CLICKHOUSE_USERNAME: backup
      CLICKHOUSE_PASSWORD: ${CLICKHOUSE_PASSWORD:?set CLICKHOUSE_PASSWORD}
      API_LISTEN: 0.0.0.0:7171
    volumes:
      - clickhouse-data:/var/lib/clickhouse

  probe:
    image: dhi.io/busybox:1

volumes:
  clickhouse-data:
```

### Back up and restore a table

The backup container writes backups into a `backup` directory under `/var/lib/clickhouse`, the shared data volume. The
ClickHouse server runs as uid 1001, so the backup container sets `user` to the same uid. A backup container that runs as
its default user (uid 101) fails `create` with `permission denied`.

Start the server and create a table with some rows:

```bash
$ export CLICKHOUSE_PASSWORD='change-me-now'
$ docker compose up -d clickhouse
$ docker compose exec clickhouse clickhouse-client --user backup --password "$CLICKHOUSE_PASSWORD" \
  --query "CREATE TABLE default.events (id UInt64, body String) ENGINE = MergeTree ORDER BY id"
$ docker compose exec clickhouse clickhouse-client --user backup --password "$CLICKHOUSE_PASSWORD" \
  --query "INSERT INTO default.events SELECT number, toString(number) FROM numbers(1000)"
```

If the `exec` commands fail with a connection error, wait a few seconds for ClickHouse to start and run them again.

Create a backup and list it:

```bash
$ docker compose run --rm backup create bk1
$ docker compose run --rm backup list local
```

Restore can replace an existing table and discard changes made after the backup. Use a disposable table for this
example. Drop the example table, restore it, and verify that it contains 1,000 rows with an ID sum of 499,500:

```bash
$ docker compose exec clickhouse clickhouse-client --user backup --password "$CLICKHOUSE_PASSWORD" \
  --query "DROP TABLE default.events SYNC"
$ docker compose run --rm backup restore bk1
$ docker compose exec clickhouse clickhouse-client --user backup --password "$CLICKHOUSE_PASSWORD" \
  --query "SELECT count(), sum(id) FROM default.events"
```

### Run the REST API server

The `api` service runs `clickhouse-backup server`. It sets `API_LISTEN=0.0.0.0:7171` so that other containers on the
Compose network can reach it. The default listener is `localhost:7171`, which only accepts connections from inside the
API container.

The image has no `curl`, so call the API from the `probe` container, which uses `wget` from `dhi.io/busybox:1`. Start
the API, then use the probe:

```bash
$ docker compose up -d api
$ docker compose run --rm probe wget -qO- api:7171/backup/version
$ docker compose run --rm probe wget -qO- --post-data='' 'api:7171/backup/create?name=bk3'
$ docker compose run --rm probe wget -qO- api:7171/backup/status
$ docker compose run --rm probe wget -qO- api:7171/backup/list
```

The `POST /backup/create` call starts a backup asynchronously. Poll `GET /backup/status` until the operation reports
`success`. Do not publish port 7171 to networks you do not trust.

When you finish both examples, remove the containers and the example data volume with `docker compose down -v`.

### Custom configuration file

The image has no configuration file. Mount one at `/etc/clickhouse-backup/config.yml` to set storage and command
options. Environment variables take precedence over values in the file.

Create `config.yml` in the current directory. This minimal file sets the ClickHouse host and port; the other keys take
their defaults:

```yaml
general:
  remote_storage: none
clickhouse:
  host: clickhouse.example.internal
  port: 9000
```

Mount the file read-only and print the resolved configuration:

```bash
$ docker run --rm -v "$(pwd)/config.yml:/etc/clickhouse-backup/config.yml:ro" \
  dhi.io/clickhouse-backup:2.8.5-debian13 print-config
```

### Custom storage commands and restart commands

Custom storage commands, and `restart_command` entries that start with `exec:`, run tools inside the container. The
runtime image includes `bash` and `sh`, but it does not include `rsync`, `rclone`, the AWS CLI, `gpg`, or
`clickhouse-client`. A command that calls one of these tools fails in a runtime image.

Use a `-dev` variant, such as `dhi.io/clickhouse-backup:2.8.5-debian13-dev`, which includes a package manager, or build
a derived image that installs the tools. Dev variants run as root.

## FIPS mode

The `-fips` and `-fips-dev` variants build `clickhouse-backup` with the Go Cryptographic Module and set
`GODEBUG=fips140=only`. This strict mode refuses algorithms that FIPS 140 does not approve, and it applies to the S3
client as well. The setting is kept to match upstream's `-fips` image, which sets the same variable, so a migrating user
gets the same fail-closed behavior.

Under `fips140=only`, an S3 secret key shorter than 10 characters causes a panic:
`crypto/hmac: use of keys shorter than 112 bits is not allowed in FIPS 140-only mode`. Use an `S3_SECRET_KEY` of at
least 10 characters with the FIPS variants.

## Non-hardened images vs. Docker Hardened Images

- **User**: The upstream image runs as root. The runtime variants run as the `clickhouse` user, uid 101 and gid 101, and
  the data directory `/var/lib/clickhouse` is owned by that account with mode `0750` (upstream: `2755`). Group
  membership alone does not grant write access. For a mounted data directory, set `user` (or `-u` with `docker run`) to
  the directory owner's uid and gid. Dev variants run as root.
- **Tools**: The image does not include `curl` or `jq`. The Debian runtime also does not include coreutils. Use a
  sidecar container, as in the API example, or a `-dev` variant for tools.
- **FIPS**: The `-fips` variants use strict `GODEBUG=fips140=only` mode, as described above.

## Image variants

Docker Hardened Images come in different variants depending on their intended use.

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

- FIPS variants include `fips` in the variant name and tag. They come in both runtime and build-time variants. These
  variants use cryptographic modules that have been validated under FIPS 140, a U.S. government standard for secure
  cryptographic operations. For example, usage of MD5 fails in FIPS variants.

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
