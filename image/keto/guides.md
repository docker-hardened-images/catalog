## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/keto:<tag>`
- Mirrored image: `<your-namespace>/dhi-keto:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

Ory Keto is a permission server based on Google's Zanzibar model. This image is the hardened stand-in for `oryd/keto`.
For deployment and configuration guidance, see the
[Ory Keto open-source documentation](https://www.ory.com/docs/oss/keto). The
[configuration reference](https://www.ory.com/docs/keto/reference/configuration) lists every configuration key.

The container entrypoint is `keto` and the default command is `serve`, the same as upstream. Port 4466 serves the read
API and port 4467 serves the write API. Each port serves REST and gRPC and answers `/health/alive` and `/health/ready`.
The runtime image runs as numeric user 65532.

The image sets `HOME=/home/ory`, so Keto reads `/home/ory/keto.yml` when you don't pass `-c`, like upstream. `DSN`
selects the database. The examples use the `26` tags (Debian 13). Alpine variants are tagged `26-alpine`, for example
`dhi.io/keto:26-alpine`.

## Start a Keto image

### Check the version

```bash
docker run --rm dhi.io/keto:26 version
```

The command prints the `Version`, `Build Commit` and `Build Timestamp` lines and exits.

### Create a configuration

This configuration defines two namespaces in the Ory Permission Language, like upstream's cat videos example. Create it
in a `keto-config` directory. The examples mount it at `/home/ory`.

```bash
mkdir -p keto-config
cat > keto-config/keto.yml <<'YAML'
dsn: memory

namespaces:
  location: file:///home/ory/namespaces.ts

serve:
  read:
    host: 0.0.0.0
    port: 4466
  write:
    host: 0.0.0.0
    port: 4467
YAML
cat > keto-config/namespaces.ts <<'TS'
import { Namespace, SubjectSet } from "@ory/keto-namespace-types"

class User implements Namespace {}

class Video implements Namespace {
  related: {
    owner: User[]
    view: (User | SubjectSet<Video, "owner">)[]
  }
}
TS
```

### Run Keto with an in-memory database

`dsn: memory` keeps everything in memory and runs the migrations at every start, so the data is gone when the container
stops. Use it to try Keto out. The ports bind to loopback because the write API has no access control of its own.

```bash
docker run -d --name keto \
  -p 127.0.0.1:4466:4466 -p 127.0.0.1:4467:4467 \
  -v "$PWD/keto-config:/home/ory:ro" \
  dhi.io/keto:26
```

After a few seconds, use the `keto` CLI in the container to make Alice the owner of a video and to give the video's
owners the `view` relation. Then ask Keto who can view it.

```bash
docker exec keto keto relation-tuple create User:Alice owner Video:/cats/1.mp4 --insecure-disable-transport-security
docker exec keto keto relation-tuple create 'Video:/cats/1.mp4#owner' view Video:/cats/1.mp4 --insecure-disable-transport-security
docker exec keto keto check User:Alice view Video:/cats/1.mp4 --insecure-disable-transport-security
docker exec keto keto check User:Bob view Video:/cats/1.mp4 --insecure-disable-transport-security
```

The checks print `Allowed` and `Denied`. The CLI also warns that it falls back to the default remote address, which is
expected here. The same check works over REST on the read port.

```bash
curl 'http://127.0.0.1:4466/relation-tuples/check/openapi?namespace=Video&object=/cats/1.mp4&relation=view&subject_set.namespace=User&subject_set.object=Alice&subject_set.relation='
```

It returns `{"allowed":true}`. Use `/health/alive` for liveness probes and `/health/ready` for readiness probes. Stop
the container with `docker rm -f keto`.

## Common Keto use cases

### Persist data in SQLite

The image ships `/var/lib/sqlite`, writable by the runtime user. A new named volume mounted there inherits that
ownership. Run the migrations once, then start the server on the same volume.

```bash
docker volume create keto-sqlite

docker run --rm \
  -v keto-sqlite:/var/lib/sqlite \
  -v "$PWD/keto-config:/home/ory:ro" \
  -e 'DSN=sqlite:///var/lib/sqlite/db.sqlite?_fk=true&mode=rwc' \
  dhi.io/keto:26 migrate up -y

docker run -d --name keto \
  -p 127.0.0.1:4466:4466 -p 127.0.0.1:4467:4467 \
  -v keto-sqlite:/var/lib/sqlite \
  -v "$PWD/keto-config:/home/ory:ro" \
  -e 'DSN=sqlite:///var/lib/sqlite/db.sqlite?_fk=true' \
  dhi.io/keto:26
```

The migration run prints `Successfully applied all migrations` and a table of the applied migrations. Relationships
survive a container restart. Run the same `migrate up -y` step before you start a newer Keto version. Stop the container
with `docker rm -f keto`.

### Use PostgreSQL with Docker Compose

For production, use PostgreSQL. This `compose.yaml` runs the migrations as a one-shot service and starts Keto once they
succeed. Put it next to the `keto-config` directory and replace the example password.

```yaml
services:
  postgres:
    image: dhi.io/postgres:17
    environment:
      POSTGRES_USER: keto
      POSTGRES_PASSWORD: change-this-password
      POSTGRES_DB: keto
    volumes:
      - keto-postgres:/var/lib/postgresql
    healthcheck:
      test: ["CMD", "pg_isready", "-U", "keto", "-d", "keto"]
      interval: 2s
      timeout: 5s
      retries: 30

  keto-migrate:
    image: dhi.io/keto:26
    command: migrate up -y
    environment:
      DSN: postgres://keto:change-this-password@postgres:5432/keto?sslmode=disable
    volumes:
      - ./keto-config:/home/ory:ro
    depends_on:
      postgres:
        condition: service_healthy

  keto:
    image: dhi.io/keto:26
    environment:
      DSN: postgres://keto:change-this-password@postgres:5432/keto?sslmode=disable
    ports:
      - "127.0.0.1:4466:4466"
      - "127.0.0.1:4467:4467"
    volumes:
      - ./keto-config:/home/ory:ro
    depends_on:
      keto-migrate:
        condition: service_completed_successfully

volumes:
  keto-postgres:
```

```bash
docker compose up -d
```

After a few seconds, `curl http://127.0.0.1:4467/health/ready` returns `{"status":"ok"}`. Remove the stack and its data
with `docker compose down -v`. MySQL and CockroachDB DSNs are described in the upstream configuration reference.

### Use TLS

Keto serves plain HTTP and gRPC. Version 26 accepts `serve.read.tls` and `serve.write.tls` in the configuration but
doesn't use them, so put a TLS proxy or an ingress in front of both ports.

The `keto` CLI uses TLS by default and trusts the system CA bundle. Point it at the proxy with `KETO_READ_REMOTE` and
`KETO_WRITE_REMOTE`, and set `SSL_CERT_FILE` to trust a private CA. Pass `--insecure-disable-transport-security` only
for a plain-text endpoint, as in the examples above.

## Use the FIPS variants

The FIPS variants (`dhi.io/keto:26-fips`, `dhi.io/keto:26-alpine-fips` and their `-dev` forms) build `keto` with the Go
Cryptographic Module and add the OpenSSL FIPS provider. Keto itself doesn't use OpenSSL. Keto's TLS client connections
run in the Go module. That covers the `keto` CLI talking to a TLS endpoint, database connections with TLS, and trace
exporters. In FIPS mode the CLI leaves X25519 and ChaCha20-Poly1305 out of its offer, so it refuses a server that only
offers X25519.

Keto serves no TLS of its own. Terminate TLS in front of Keto with a proxy that uses a validated module, and keep the
plain-text hop on a private network.

List requests return page tokens that Keto seals with NaCl secretbox (XSalsa20 and Poly1305). These algorithms aren't
approved and run outside the module. Keto has no setting that changes this.

The FIPS binary runs with `fips140=on` by default. `GODEBUG=fips140=only` isn't supported. Keto builds a UUIDv5 for
every relationship with SHA-1, so in that mode every write and check fails with a panic in `crypto/sha1`.

The FIPS variants are published for `linux/amd64` only. The Go Cryptographic Module certificate (CMVP #5247) lists
Alpine Linux 3.16 or later and Debian 13 or later as vendor-affirmed operating environments, not tested ones. The
OpenSSL FIPS Provider certificate (CMVP #4985) was tested on other platforms and lists no vendor-affirmed ones.

Run a FIPS variant the same way as the examples above, with the `26-fips` tag. To see the OpenSSL FIPS provider refuse a
non-approved algorithm, ask it for an MD5 digest.

```bash
docker run --rm --entrypoint openssl dhi.io/keto:26-fips dgst -md5 /etc/hostname
```

The command fails with an `unsupported` error.

## Non-hardened images vs. Docker Hardened Images

The runtime user is uid 65532 instead of upstream's `ory` user (uid 100, gid 101). Data that the upstream image wrote to
a volume, such as a SQLite database, is owned by uid 100, and Keto can't write to it here. Change ownership once with
the `dev` variant, which runs as root.

```bash
docker run --rm -v keto-sqlite:/var/lib/sqlite \
  --entrypoint chown dhi.io/keto:26-dev -R 65532:65532 /var/lib/sqlite
```

In Kubernetes, set `runAsUser: 65532` and `fsGroup: 65532` in the pod `securityContext` instead.

Upstream sets no `HOME`, so Docker uses `/home/ory`, the `ory` user's home, which upstream doesn't create. This image
sets `HOME=/home/ory` and doesn't create it either, so a configuration mounted at `/home/ory` works the same way.

The image adds `/var/lib/sqlite`, owned by uid 65532, for SQLite databases. Upstream's default image doesn't have it.

The runtime image has no shell and no package manager. Upstream's Alpine image ships BusyBox `sh` and `apk`. Use the
`dev` variant or Docker Debug when you need a shell.

The image sets `SQA_OPT_OUT=true`, so Keto doesn't report usage to Ory. Upstream reports usage by default and logs
`Software quality assurance features are enabled`. Set `SQA_OPT_OUT=false` to turn it back on.

The image is published for `linux/amd64` and `linux/arm64`, and the FIPS variants for `linux/amd64` only. Upstream also
publishes `linux/arm/v6` and `linux/arm/v7`.

Tags carry no `v` prefix. `dhi.io/keto:26.2.0` corresponds to `oryd/keto:v26.2.0`.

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
