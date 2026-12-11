## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kratos:<tag>`
- Mirrored image: `<your-namespace>/dhi-kratos:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

Ory Kratos is an API-first identity and user management server. This image is the hardened stand-in for `oryd/kratos`.
For deployment and configuration guidance, see the
[Ory Kratos open-source documentation](https://www.ory.com/docs/oss/kratos/intro). The
[configuration reference](https://www.ory.com/docs/kratos/reference/configuration) lists every configuration key.

The container entrypoint is `kratos` and the default command is `serve`, the same as upstream. Port 4433 serves the
public API and port 4434 serves the admin API. Both ports answer `/health/alive` and `/health/ready`. The runtime image
runs as numeric user 65532 with working directory `/home/ory`.

Kratos reads its configuration from a file passed with `-c` and from environment variables; `DSN` selects the database.
The examples use the `26` tags (Debian 13). Alpine variants are tagged `26-alpine`, for example
`dhi.io/kratos:26-alpine`.

## Start a Kratos image

### Check the version

```bash
docker run --rm dhi.io/kratos:26 version
```

The command prints the `Version`, `Build Commit` and `Build Timestamp` lines and exits.

### Create a configuration

Kratos needs at least a configuration file and an identity schema. Create both in a `kratos-config` directory; the
examples mount it at `/etc/config/kratos`. Replace the example cookie secret with your own.

```bash
mkdir -p kratos-config
cat > kratos-config/kratos.yml <<'YAML'
version: v26.2.0

serve:
  public:
    base_url: http://127.0.0.1:4433/
  admin:
    base_url: http://127.0.0.1:4434/

selfservice:
  default_browser_return_url: http://127.0.0.1:4455/
  methods:
    password:
      enabled: true

identity:
  default_schema_id: default
  schemas:
    - id: default
      url: file:///etc/config/kratos/identity.schema.json

secrets:
  cookie:
    - change-this-cookie-secret-to-32-chars
YAML
cat > kratos-config/identity.schema.json <<'JSON'
{
  "$id": "https://example.com/identity.schema.json",
  "$schema": "http://json-schema.org/draft-07/schema#",
  "title": "Person",
  "type": "object",
  "properties": {
    "traits": {
      "type": "object",
      "properties": {
        "email": {
          "type": "string",
          "format": "email",
          "title": "E-Mail",
          "ory.sh/kratos": {
            "credentials": {
              "password": { "identifier": true },
              "code": { "identifier": true, "via": "email" }
            }
          }
        }
      },
      "required": ["email"],
      "additionalProperties": false
    }
  }
}
JSON
```

### Run Kratos with an in-memory database

`DSN=memory` keeps everything in an in-memory SQLite database and runs the migrations at every start; Kratos logs that
the data is lost when it terminates, so use this for trying Kratos out. The ports bind to loopback because the admin API
has no access control of its own.

```bash
docker run -d --name kratos \
  -p 127.0.0.1:4433:4433 -p 127.0.0.1:4434:4434 \
  -v "$PWD/kratos-config:/etc/config/kratos:ro" \
  -e DSN=memory \
  dhi.io/kratos:26 serve -c /etc/config/kratos/kratos.yml
```

After a few seconds, check health from the host, then create an identity through the admin API:

```bash
curl http://127.0.0.1:4433/health/ready
curl http://127.0.0.1:4434/health/ready
curl -X POST http://127.0.0.1:4434/admin/identities \
  -H 'Content-Type: application/json' \
  -d '{"schema_id":"default","traits":{"email":"alice@example.com"}}'
```

Both health checks return `{"status":"ok"}`, and the last command prints the new identity as JSON with its `id`. Use
`/health/alive` for liveness probes and `/health/ready` for readiness probes. Stop the container with
`docker rm -f kratos`.

## Common Kratos use cases

### Persist data in SQLite

The image ships `/var/lib/sqlite`, writable by the runtime user, for the SQLite database. A new named volume mounted
there inherits that ownership. Run the migrations once, then start the server on the same volume:

```bash
docker volume create kratos-sqlite

docker run --rm \
  -v kratos-sqlite:/var/lib/sqlite \
  -v "$PWD/kratos-config:/etc/config/kratos:ro" \
  -e 'DSN=sqlite:///var/lib/sqlite/db.sqlite?_fk=true&mode=rwc' \
  dhi.io/kratos:26 migrate sql up -e --yes -c /etc/config/kratos/kratos.yml

docker run -d --name kratos \
  -p 127.0.0.1:4433:4433 -p 127.0.0.1:4434:4434 \
  -v kratos-sqlite:/var/lib/sqlite \
  -v "$PWD/kratos-config:/etc/config/kratos:ro" \
  -e 'DSN=sqlite:///var/lib/sqlite/db.sqlite?_fk=true' \
  dhi.io/kratos:26 serve -c /etc/config/kratos/kratos.yml
```

The migration run ends with `Successfully applied migrations!`, and identities survive a container restart. Run the same
`migrate sql up -e --yes` step before starting a newer Kratos version. Stop the container with `docker rm -f kratos`.

### Use PostgreSQL with Docker Compose

For production, use PostgreSQL. This `compose.yaml` runs the migrations as a one-shot service and starts Kratos once
they succeed. Put it next to the `kratos-config` directory and replace the example password.

```yaml
services:
  postgres:
    image: dhi.io/postgres:17
    environment:
      POSTGRES_USER: kratos
      POSTGRES_PASSWORD: change-this-password
      POSTGRES_DB: kratos
    volumes:
      - kratos-postgres:/var/lib/postgresql
    healthcheck:
      test: ["CMD", "pg_isready", "-U", "kratos", "-d", "kratos"]
      interval: 2s
      timeout: 5s
      retries: 30

  kratos-migrate:
    image: dhi.io/kratos:26
    command: migrate sql up -e --yes -c /etc/config/kratos/kratos.yml
    environment:
      DSN: postgres://kratos:change-this-password@postgres:5432/kratos?sslmode=disable
    volumes:
      - ./kratos-config:/etc/config/kratos:ro
    depends_on:
      postgres:
        condition: service_healthy

  kratos:
    image: dhi.io/kratos:26
    command: serve -c /etc/config/kratos/kratos.yml
    environment:
      DSN: postgres://kratos:change-this-password@postgres:5432/kratos?sslmode=disable
    ports:
      - "127.0.0.1:4433:4433"
      - "127.0.0.1:4434:4434"
    volumes:
      - ./kratos-config:/etc/config/kratos:ro
    depends_on:
      kratos-migrate:
        condition: service_completed_successfully

volumes:
  kratos-postgres:
```

```bash
docker compose up -d
```

After a few seconds, `curl http://127.0.0.1:4434/health/ready` returns `{"status":"ok"}`. Remove the stack and its data
with `docker compose down -v`. MySQL and CockroachDB DSNs are described in the upstream configuration reference.

## Use the FIPS variants

The FIPS variants (`dhi.io/kratos:26-fips`, `dhi.io/kratos:26-alpine-fips` and their `-dev` forms) build `kratos` with
the Go Cryptographic Module and add the OpenSSL FIPS provider. Kratos itself does not use OpenSSL. The validated-module
claim covers one configuration only:

- The `password` and `oidc` methods are disabled, and passwordless login uses the `code` method
  (`passwordless_enabled: true`), with codes sent by the HTTP courier.
- The public listener uses TLS with an ECDSA P-256 / SHA-256 certificate. TLS on the admin listener is not covered by
  the validation evidence, so keep the admin API on a private network.
- Identities are created and updated through the admin API with traits only. Do not send a plaintext
  `credentials.password.config.password` to `POST /admin/identities`, `PATCH /admin/identities` or
  `PUT /admin/identities/{id}`: Kratos hashes it with bcrypt or argon2, which run outside the module, even when the
  password method is disabled.

Outside that configuration:

- Password login (any hasher), imported legacy password hashes such as `$md5$`, and OIDC or social login (every
  `ciphers.algorithm` option) do not run as approved module operations. Kratos has no setting that changes this.
- Recovery, verification, passkeys and WebAuthn, TOTP, lookup secrets and webhooks are not covered by the validation
  evidence.
- The FIPS variants are published for `linux/amd64` only. The Go Cryptographic Module certificate (CMVP #5247) lists
  Alpine Linux 3.16 or later and Debian 13 or later as vendor-affirmed operating environments, not tested ones. The
  OpenSSL FIPS Provider certificate (CMVP #4985) was tested on other platforms and lists no vendor-affirmed ones.
- The FIPS binary runs with `fips140=on` by default, which does not refuse MD5, bcrypt or the AES-GCM nonce use of
  `ciphers.algorithm: aes`. Setting `GODEBUG=fips140=only` makes logins with imported MD5 hashes abort with
  `crypto/md5: use of MD5 is not allowed in FIPS 140-only mode` and OIDC login with the `aes` cipher return
  `Unable to encrypt state`; it still does not block bcrypt. The supported configuration runs in both modes.

To try the supported configuration, reuse the identity schema from above, create an ECDSA certificate with `openssl`,
and make the key readable by user 65532:

```bash
mkdir -p kratos-fips
cp kratos-config/identity.schema.json kratos-fips/
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -sha256 -days 365 -nodes \
  -keyout kratos-fips/tls.key -out kratos-fips/tls.crt \
  -subj /CN=127.0.0.1 -addext subjectAltName=IP:127.0.0.1
sudo chown 65532:65532 kratos-fips/tls.key
cat > kratos-fips/kratos.yml <<'YAML'
version: v26.2.0

serve:
  public:
    base_url: https://127.0.0.1:4433/
    tls:
      cert:
        path: /etc/config/kratos/tls.crt
      key:
        path: /etc/config/kratos/tls.key
  admin:
    base_url: http://127.0.0.1:4434/

selfservice:
  default_browser_return_url: https://127.0.0.1:4455/
  methods:
    password:
      enabled: false
    oidc:
      enabled: false
    code:
      enabled: true
      passwordless_enabled: true

identity:
  default_schema_id: default
  schemas:
    - id: default
      url: file:///etc/config/kratos/identity.schema.json

secrets:
  cookie:
    - change-this-cookie-secret-to-32-chars

courier:
  delivery_strategy: http
  http:
    request_config:
      url: https://mailer.example.com/send
      method: POST
YAML
```

Replace the courier `url` with your delivery endpoint (see
https://www.ory.com/docs/kratos/self-hosted/mail-courier-selfhosted), then start the server:

```bash
docker run -d --name kratos \
  -p 127.0.0.1:4433:4433 -p 127.0.0.1:4434:4434 \
  -v "$PWD/kratos-fips:/etc/config/kratos:ro" \
  -e DSN=memory \
  dhi.io/kratos:26-fips serve -c /etc/config/kratos/kratos.yml --watch-courier
```

After a few seconds, check the TLS listener:

```bash
curl --cacert kratos-fips/tls.crt https://127.0.0.1:4433/health/ready
```

The check returns `{"status":"ok"}` over TLS 1.3. Stop the container with `docker rm -f kratos`.

## Non-hardened images vs. Docker Hardened Images

- The runtime user is uid 65532 instead of upstream's `ory` user (uid 10000, gid 101). Data that the upstream image
  wrote, such as a SQLite database in `/var/lib/sqlite`, is owned by UID 10000. Kratos can pass readiness checks and
  read existing data while writes fail with `attempt to write a readonly database`. Change ownership once with the `dev`
  variant, which runs as root:

  ```bash
  docker run --rm -v kratos-sqlite:/var/lib/sqlite \
    --entrypoint chown dhi.io/kratos:26-dev -R 65532:65532 /var/lib/sqlite
  ```

  In Kubernetes, set `runAsUser: 65532` and `fsGroup: 65532` in the pod `securityContext` instead.

- The image declares no volumes. Upstream declares `/home/ory` and `/var/lib/sqlite` as volumes; both directories exist
  here, owned by 65532 and writable. Mount a volume at `/var/lib/sqlite` to keep a SQLite database.

- The runtime image has no shell and no package manager. Upstream's Alpine image ships BusyBox `sh`. Use the `dev`
  variant or Docker Debug when you need a shell. The binary is at `/usr/bin/kratos` and the working directory is
  `/home/ory`, as upstream.

- The image sets `SQA_OPT_OUT=true`, so Kratos sends Ory one startup message that records the opt-out and no usage data
  after it. Upstream sends usage data by default and logs `Software quality assurance features are enabled`. Set
  `SQA_OPT_OUT=false` to turn it back on.

- The image is published for `linux/amd64` and `linux/arm64`, and the FIPS variants for `linux/amd64` only. Upstream
  also publishes `linux/arm/v6` and `linux/arm/v7`.

- Tags carry no `v` prefix: `dhi.io/kratos:26.2.0` corresponds to `oryd/kratos:v26.2.0`.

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
