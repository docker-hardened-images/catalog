## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/langgenius-dify-plugin-daemon:<tag>`
- Mirrored image: `<your-namespace>/dhi-langgenius-dify-plugin-daemon:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

The Dify Plugin Daemon is the plugin runtime of [Dify](https://github.com/langgenius/dify). Dify's API calls it to
install, verify and run plugins, and the daemon starts each Python plugin in its own virtual environment. This image
replaces upstream's `langgenius/dify-plugin-daemon:<version>-local` image. Configuration is documented upstream at
https://github.com/langgenius/dify-plugin-daemon.

The entrypoint is `/usr/bin/tini -g --` and the default command runs the database migration and then the server
(`/app/commandline migrate && exec /app/main`), the same as upstream. The working directory is `/app`. The server
listens on `SERVER_PORT` (5002 in Dify's deployment) and accepts remote plugin debugging connections on
`PLUGIN_REMOTE_INSTALLING_PORT` (5003 in Dify's deployment). The runtime images run as UID and GID 65532.

Tags without a distribution suffix, such as `0.6.20`, are Debian 13. Alpine tags end in `-alpine3.24`.

### What's included in this Dify Plugin Daemon image

This Docker Hardened Dify Plugin Daemon image includes:

- `dify-plugin-daemon` — the plugin daemon server, also available as `/app/main`
- `dify-plugin` — the plugin command-line tool for database migration, plugin packaging and signing, also available as
  `/app/commandline`

The daemon creates each plugin's environment with the included Python 3.12 and `uv`.

## Start a Dify Plugin Daemon instance

The daemon needs PostgreSQL and Redis, and validates its configuration at start-up. To check the image without them, run
the command-line tool:

```bash
$ docker run --rm --entrypoint /usr/bin/dify-plugin dhi.io/langgenius-dify-plugin-daemon:<tag> version
0.6.20
```

### With Docker Compose

This example runs the daemon with PostgreSQL and Redis, using the settings from Dify's own Docker Compose deployment. It
is a daemon-only smoke test: the stack has no Dify API service, so the `api` host name in `DIFY_INNER_API_URL` doesn't
resolve and plugins can't call back into Dify. To run the daemon with Dify, see [Connect Dify](#connect-dify) below.
Create a directory with the shared secrets in `.env`:

```bash
$ mkdir dify-plugin-daemon && cd dify-plugin-daemon
$ echo "DB_PASSWORD=$(openssl rand -base64 24 | tr -d '\n')" >> .env
$ echo "REDIS_PASSWORD=$(openssl rand -hex 24)" >> .env
$ echo "PLUGIN_DAEMON_KEY=$(openssl rand -base64 42 | tr -d '\n')" >> .env
$ echo "PLUGIN_DIFY_INNER_API_KEY=$(openssl rand -base64 42 | tr -d '\n')" >> .env
```

Save the following as `compose.yaml`:

```yaml
services:
  db:
    image: dhi.io/postgres:17
    environment:
      POSTGRES_USER: postgres
      POSTGRES_PASSWORD: ${DB_PASSWORD:?database password required}
      POSTGRES_DB: dify
    volumes:
      - db_data:/var/lib/postgresql
    healthcheck:
      test: ["CMD", "pg_isready", "-U", "postgres", "-d", "dify"]
      interval: 5s
      timeout: 3s
      retries: 30

  redis:
    image: dhi.io/redis:8
    command: ["redis-server", "--requirepass", "${REDIS_PASSWORD:?redis password required}"]

  plugin_daemon:
    image: dhi.io/langgenius-dify-plugin-daemon:<tag>
    environment:
      SERVER_PORT: 5002
      SERVER_KEY: ${PLUGIN_DAEMON_KEY:?plugin daemon key required}
      DIFY_INNER_API_URL: http://api:5001
      DIFY_INNER_API_KEY: ${PLUGIN_DIFY_INNER_API_KEY:?inner API key required}
      DB_USERNAME: postgres
      DB_PASSWORD: ${DB_PASSWORD}
      DB_HOST: db
      DB_PORT: 5432
      DB_DATABASE: dify_plugin
      REDIS_HOST: redis
      REDIS_PORT: 6379
      REDIS_PASSWORD: ${REDIS_PASSWORD}
      PLUGIN_STORAGE_TYPE: local
      PLUGIN_STORAGE_LOCAL_ROOT: /app/storage
      PLUGIN_WORKING_PATH: /app/storage/cwd
      PLUGIN_REMOTE_INSTALLING_HOST: 0.0.0.0
      PLUGIN_REMOTE_INSTALLING_PORT: 5003
    ports:
      - "5002:5002"
      - "5003:5003"
    volumes:
      - plugin_daemon:/app/storage
    depends_on:
      db:
        condition: service_healthy
      redis:
        condition: service_started

volumes:
  db_data:
  plugin_daemon:
```

Start the stack and check the daemon's health endpoint. Compose waits for PostgreSQL but not for the daemon, which runs
its migrations before it serves HTTP, so the check retries until the daemon answers:

```bash
$ docker compose up -d
$ curl --fail --retry 10 --retry-all-errors --retry-delay 1 --max-time 4 http://localhost:5002/health/check
{"active_dispatch_requests":0,"active_requests":1,"build_time":"...","platform":"local","pool_status":{"free":10000,"busy":0,"total":10000},"status":"ok","version":"0.6.20"}
```

On first start the daemon creates the `dify_plugin` database and runs its migrations. It logs a
`database "dify_plugin" does not exist` error before it creates the database; that line is expected. Prometheus metrics
are served at `http://localhost:5002/metrics`.

Keep the entrypoint when you override the command: the Python plugin SDK exits with status 255 when its parent process
is PID 1, so `tini` must stay PID 1.

### Connect Dify

Dify's API and worker call the daemon, and plugins call back into Dify's API, so each side needs an address it can
reach. Set `PLUGIN_DAEMON_URL` and the same `PLUGIN_DAEMON_KEY` and `PLUGIN_DIFY_INNER_API_KEY` values on Dify's API and
worker services, and set `DIFY_INNER_API_URL` on the daemon to the address of Dify's API.

To run this image with Dify, use it as the `plugin_daemon` service in Dify's own Compose file, as described in
[Replace the plugin daemon in an existing Dify deployment](#replace-the-plugin-daemon-in-an-existing-dify-deployment).
That service is on the same network as Dify's `api` and `worker` services, so the service names resolve. Don't run the
example above as a second Compose project next to Dify's stack: Dify's file already runs its own `plugin_daemon` service
that publishes port 5003, and service names from one Compose project don't resolve in another.

### Environment variables

The daemon reads its configuration from environment variables. The table lists the ones the example above sets;
upstream's [`.env.example`](https://github.com/langgenius/dify-plugin-daemon/blob/main/.env.example) lists the rest.

| Variable                                                         | Description                                                            | Required                                             |
| ---------------------------------------------------------------- | ---------------------------------------------------------------------- | ---------------------------------------------------- |
| `SERVER_KEY`                                                     | Key Dify's API sends to the daemon (`PLUGIN_DAEMON_KEY` in Dify)       | Yes                                                  |
| `DIFY_INNER_API_URL`, `DIFY_INNER_API_KEY`                       | Address of Dify's API and the key plugins use to call back into it     | Yes                                                  |
| `DB_HOST`, `DB_PORT`, `DB_USERNAME`, `DB_PASSWORD`               | PostgreSQL connection                                                  | Yes                                                  |
| `DB_DATABASE`                                                    | Database the daemon creates and migrates (`dify_plugin` in Dify)       | Yes                                                  |
| `REDIS_HOST`, `REDIS_PORT`, `REDIS_PASSWORD`                     | Redis connection. Set `REDIS_USE_SSL` and `REDIS_SSL_CA_CERTS` for TLS | Yes                                                  |
| `PLUGIN_WORKING_PATH`                                            | Where plugins are unpacked and their environments are created          | Yes                                                  |
| `PLUGIN_REMOTE_INSTALLING_HOST`, `PLUGIN_REMOTE_INSTALLING_PORT` | Listener for remote plugin debugging                                   | Yes, unless `PLUGIN_REMOTE_INSTALLING_ENABLED=false` |
| `SERVER_PORT`                                                    | Port of the plugin management API                                      | No, defaults to `5002`                               |
| `PLUGIN_STORAGE_TYPE`, `PLUGIN_STORAGE_LOCAL_ROOT`               | Where installed plugin packages are stored                             | No, defaults to `local` and `/app/storage`           |

## Common Dify Plugin Daemon use cases

### Replace the plugin daemon in an existing Dify deployment

In Dify's `docker` directory, change the `image` of the `plugin_daemon` service in `docker-compose.yaml` to
`dhi.io/langgenius-dify-plugin-daemon:<tag>`. The rest of the service definition works unchanged.

Dify's compose file mounts `./volumes/plugin_daemon` at `/app/storage`, and its `init_permissions` job changes the owner
of that directory to UID 1001, upstream's user, on first start. The job then writes `.init_permissions` into the
directory and doesn't change the owner again. Give the directory to UID 65532 before you start the stack. This works for
new and existing deployments, because the flag file makes the job skip the directory:

```bash
$ mkdir -p volumes/plugin_daemon
$ sudo touch volumes/plugin_daemon/.init_permissions
$ sudo chown -R 65532:65532 volumes/plugin_daemon
$ docker compose up -d
```

### Package and sign plugins

The `dify-plugin` tool packages a plugin directory into a `.difypkg` file and signs and verifies packages. Mount a
working directory and run the tool as your own user so it can write there:

```bash
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD":/work -w /work \
  --entrypoint /usr/bin/dify-plugin dhi.io/langgenius-dify-plugin-daemon:<tag> \
  signature generate -f my_key
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD":/work -w /work \
  --entrypoint /usr/bin/dify-plugin dhi.io/langgenius-dify-plugin-daemon:<tag> \
  plugin package ./my_plugin -o my_plugin.difypkg
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD":/work -w /work \
  --entrypoint /usr/bin/dify-plugin dhi.io/langgenius-dify-plugin-daemon:<tag> \
  signature sign my_plugin.difypkg -p my_key.private.pem
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD":/work -w /work \
  --entrypoint /usr/bin/dify-plugin dhi.io/langgenius-dify-plugin-daemon:<tag> \
  signature verify my_plugin.signed.difypkg -p my_key.public.pem
```

To make the daemon accept packages signed with your key, see upstream's documentation for
`THIRD_PARTY_SIGNATURE_VERIFICATION_ENABLED` and `THIRD_PARTY_SIGNATURE_VERIFICATION_PUBLIC_KEYS`.

### Control where plugin dependencies come from

When it installs a plugin, the daemon creates a Python 3.12 virtual environment for it with `uv` and downloads the
plugin's dependencies from a package index. Unless you set `PIP_MIRROR_URL`, the daemon probes `pypi.org`,
`mirrors.aliyun.com` and `pypi.tuna.tsinghua.edu.cn` at start-up and uses a mirror if it answers clearly faster than
PyPI. To use your own index, set `PIP_MIRROR_URL`; the daemon then skips the probe. To always use PyPI, set
`PIP_MIRROR_AUTO_DETECT=false`. `PIP_EXTRA_ARGS` passes extra arguments to the installer.

### Use the FIPS variants

The FIPS tags require a DHI Select or DHI Enterprise subscription and an entitled
[mirrored repository](https://docs.docker.com/dhi/how-to/mirror/). Reference them as
`<your-namespace>/dhi-langgenius-dify-plugin-daemon:<tag>`, with a tag that ends in `-fips` or `-fips-dev`.

In the FIPS variants, the daemon and `dify-plugin` use the Go FIPS 140-3 cryptographic module, and Python's `ssl` and
`hashlib` and `uv` use the system OpenSSL FIPS provider. Plugins run with this Python, so their standard-library
cryptography uses the provider too. Python packages that plugins install into their own environments and that bundle
their own cryptography library, for example the OpenSSL statically linked into `cryptography` wheels, are outside the
FIPS claim.

The daemon and `dify-plugin` ship with Go's default FIPS mode, `GODEBUG=fips140=on`. The stricter `fips140=only` mode
isn't supported: with `GODEBUG=fips140=only`, both programs exit with status 2 before they run any command, with
`panic: crypto/sha1: use of SHA-1 is not allowed in FIPS 140-only mode`. The panic comes from the Redis client library,
which hashes its Lua scripts with SHA-1 when it starts.

## Non-hardened images vs. Docker Hardened Images

- The runtime images run as UID and GID 65532, with `HOME=/home/nonroot`. Upstream runs as the `dify` user (UID and GID
  1001\) with `HOME=/home/dify`. Before you start this image on a directory or volume that upstream used, change its
  owner, for example `sudo chown -R 65532:65532 volumes/plugin_daemon`. In Kubernetes, set `fsGroup: 65532`.
- `/app` belongs to root and the runtime user can't write to it. Upstream's user owns `/app`. The image creates
  `/app/storage`, `/app/cwd`, `/app/logs` and `/app/.tiktoken` for UID 65532. If you set `PLUGIN_WORKING_PATH`,
  `PLUGIN_STORAGE_LOCAL_ROOT` or `LOG_FILE` to another location, including a relative path that resolves elsewhere under
  `/app`, mount a volume there that UID 65532 can write to.
- The images don't include compilers, `ffmpeg`, `git`, `curl` or the `pip` command, and don't preinstall the
  `dify_plugin` package. Upstream includes them so that any plugin dependency can be compiled at install time. Plugin
  environments download all their dependencies, including `dify_plugin`, when the plugin is installed. If a plugin needs
  a dependency without a prebuilt wheel, or needs `ffmpeg`, build your own image from a `-dev` tag and add the packages,
  for example `apt-get update && apt-get install -y build-essential ffmpeg` on Debian or `apk add build-base ffmpeg` on
  Alpine.
- The tiktoken cache in `/app/.tiktoken` is empty. Upstream preloads six encodings. Plugins that use tiktoken download
  the encoding files on first use. Without internet access, mount a cache directory that already contains the files at
  `/app/.tiktoken`.
- The Alpine images use musl. Most plugin dependencies publish musllinux wheels. A dependency without one falls back to
  its pure-Python implementation, if it has one, or needs a compiler. Use the Debian tags if a plugin's dependencies
  only ship glibc wheels.
- This image replaces upstream's `-local` image. Upstream's `-serverless` image runs the same server with
  `PLATFORM=serverless`; this image is not tested in that mode.

**This image is an exception to the no-shell statements below.** The runtime variants include `bash`, which the default
command needs; the Alpine runtime variants also include BusyBox. They don't include a package manager.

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
