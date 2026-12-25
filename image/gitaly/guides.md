## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/gitaly:<tag>`
- Mirrored image: `<your-namespace>/dhi-gitaly:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

### What's included in this Gitaly image

This Docker Hardened Gitaly image includes:

- `gitaly` — Git RPC server that stores repositories and serves Git operations to GitLab over gRPC
- `praefect` — router and transaction manager that replicates repositories across a Gitaly Cluster
- `gitaly-backup` — backup and restore client that streams repositories to and from Gitaly
- `gitaly-wrapper` — process supervisor that adopts a running Gitaly during zero-downtime upgrades
- `gitaly-blackbox` — Prometheus exporter that probes Git HTTP remotes and reports fetch and push timings
- `gitaly-debug` — diagnostic tool that simulates and analyzes the server-side workload of a Git HTTP clone

The image also ships the upstream Cloud Native GitLab (CNG) start scripts under `/scripts`, plus `gomplate` and
`gitlab-logger`, which those scripts use. Git itself is bundled inside `gitaly` and is not on `PATH`; see
[Run Git commands with the bundled Git](#run-git-commands-with-the-bundled-git).

## Start a Gitaly instance

Gitaly is the Git storage service of a GitLab deployment. It is not a standalone service: it calls the GitLab internal
API for authorization and hooks, so it needs the URL of your GitLab Workhorse or Webservice and the shared GitLab Shell
secret. For a complete deployment, use the [GitLab Helm chart](https://docs.gitlab.com/charts/). For the full
configuration reference, see the [Gitaly documentation](https://docs.gitlab.com/administration/gitaly/).

### Check the version

```bash
$ docker run --rm --entrypoint gitaly dhi.io/gitaly:<tag> -version
```

### Provide a configuration template

Like the upstream image, the entry point (`/scripts/entrypoint.sh`) renders every `*.tpl` file in
`CONFIG_TEMPLATE_DIRECTORY` with `gomplate`, using `{%` and `%}` as delimiters, and writes the result to
`CONFIG_DIRECTORY`. Other `*.yml`, `*.yaml`, `*.toml`, `*.rb` and `*.json` files in the template directory are copied
unchanged. The default configuration in the image has no `[gitlab]` section, so a container started without your own
configuration exits with `could not create GitLab API client: ... unknown GitLab URL prefix`.

Create `gitaly-templates/config.toml.tpl`. Replace the sample `url` with the internal GitLab Workhorse or Webservice URL
reachable from the Gitaly container. If using the sample URL, `gitlab-webservice-default` must resolve on the shared
Docker network.

```toml
bin_dir = "/usr/local/bin"
listen_addr = "0.0.0.0:8075"

[[storage]]
name = "default"
path = "/home/git/repositories"

[logging]
format = "json"
level = "info"

[gitlab]
url = "http://gitlab-webservice-default:8181"
secret = "{% .Env.GITLAB_SHELL_SECRET | strings.TrimSpace %}"

[gitlab-shell]
dir = "/srv/gitlab-shell"
```

Both examples join an existing private Docker network shared with GitLab and do not publish the Gitaly port on the host.
Export `GITLAB_NETWORK` with the network's name and `GITLAB_SHELL_SECRET` with the shared secret from your GitLab
deployment. The sample listener is unauthenticated, so use it only on a trusted network for a smoke test. For a GitLab
deployment, configure a matching Gitaly `[auth]` token on the server and its GitLab clients before exposing the service.
This token is separate from the GitLab Shell secret; see
[Configure Gitaly](https://docs.gitlab.com/administration/gitaly/configure_gitaly/).

### Basic usage

The following command uses the same directory layout as the GitLab Helm chart: templates in `/etc/gitaly/templates`,
rendered configuration in `/etc/gitaly`. It keeps repositories in a named volume and adds the upstream health check:

```bash
$ docker run -d --name gitaly --network "$GITLAB_NETWORK" \
  -e CONFIG_TEMPLATE_DIRECTORY=/etc/gitaly/templates \
  -e CONFIG_DIRECTORY=/etc/gitaly \
  -e GITALY_CONFIG_FILE=/etc/gitaly/config.toml \
  -e GITLAB_SHELL_SECRET \
  -v "$PWD/gitaly-templates:/etc/gitaly/templates:ro" \
  -v gitaly-repositories:/home/git/repositories \
  --health-cmd /scripts/healthcheck --health-interval 30s --health-timeout 10s --health-retries 5 \
  dhi.io/gitaly:<tag>
```

The CNG process wrapper writes Gitaly's output to `/var/log/gitaly/gitaly.log`, and `gitlab-logger` forwards it to the
container output as JSON:

```bash
$ docker logs gitaly
```

Check that Gitaly is listening on port 8075. The script exits `0` and prints the listening socket:

```bash
$ docker exec gitaly /scripts/healthcheck
```

The socket check does not contact GitLab. Check the configured URL and GitLab Shell secret separately:

```bash
$ docker exec gitaly gitaly check /etc/gitaly/config.toml
```

### With Docker Compose

The Compose service uses the same container name as the previous example, so remove that container first:

```bash
$ docker rm -f gitaly
```

Save the following as `compose.yaml` next to the `gitaly-templates` directory, then run `docker compose up -d`:

```yaml
services:
  gitaly:
    image: dhi.io/gitaly:<tag>
    container_name: gitaly
    environment:
      CONFIG_TEMPLATE_DIRECTORY: /etc/gitaly/templates
      CONFIG_DIRECTORY: /etc/gitaly
      GITALY_CONFIG_FILE: /etc/gitaly/config.toml
      GITLAB_SHELL_SECRET: ${GITLAB_SHELL_SECRET:?Set the GitLab Shell shared secret}
    networks:
      - gitlab
    volumes:
      - ./gitaly-templates:/etc/gitaly/templates:ro
      - gitaly-repositories:/home/git/repositories
    healthcheck:
      test: ["CMD", "/scripts/healthcheck"]
      interval: 30s
      timeout: 10s
      retries: 5

volumes:
  gitaly-repositories:

networks:
  gitlab:
    external: true
    name: ${GITLAB_NETWORK:?Set the private GitLab Docker network name}
```

`docker compose ps` reports the service as `healthy` after the first socket check. Then verify connectivity and
authentication to GitLab:

```bash
$ docker compose exec -T gitaly gitaly check /etc/gitaly/config.toml
```

### Environment variables

The start scripts read the following variables. All of them behave as in the upstream image:

| Variable                    | Description                                                                     | Default                                  |
| :-------------------------- | :------------------------------------------------------------------------------ | :--------------------------------------- |
| `CONFIG_TEMPLATE_DIRECTORY` | Directory scanned for `*.tpl` templates and plain configuration files           | `/etc/gitaly`                            |
| `CONFIG_DIRECTORY`          | Directory the rendered and copied configuration is written to                   | `CONFIG_TEMPLATE_DIRECTORY`              |
| `GITALY_CONFIG_FILE`        | Configuration file passed to `gitaly`                                           | `$CONFIG_TEMPLATE_DIRECTORY/config.toml` |
| `USE_GITLAB_LOGGER`         | `1` forwards `/var/log/gitaly` as JSON with `gitlab-logger`; `0` uses `tail -f` | `1`                                      |
| `USE_TINI`                  | `1` runs the process under `tini` as PID 1; `0` executes it directly            | `1`                                      |
| `USE_PRAEFECT_SERVICE`      | `1` starts `praefect` instead of `gitaly`                                       | `0`                                      |
| `PRAEFECT_CONFIG_FILE`      | Configuration file passed to `praefect`                                         | `$CONFIG_TEMPLATE_DIRECTORY/config.toml` |
| `PRAEFECT_AUTO_MIGRATE`     | `1` runs `praefect sql-migrate` against the Praefect database before starting   | `1`                                      |

To run the Gitaly Cluster router, set `USE_PRAEFECT_SERVICE=1` and point `PRAEFECT_CONFIG_FILE` at a Praefect
configuration. Praefect needs a reachable PostgreSQL database; see
[Configure Gitaly Cluster](https://docs.gitlab.com/administration/gitaly/praefect/configure/).

## Common Gitaly use cases

### Persist repositories and logs

The runtime image runs as the `git` user (UID 1000, GID 1000). The following directories exist and are writable by that
user, so you can mount volumes over them:

| Path                     | Contents                                                           |
| :----------------------- | :----------------------------------------------------------------- |
| `/home/git/repositories` | Repository storage used by the example configuration               |
| `/var/log/gitaly`        | Gitaly and Praefect log files                                      |
| `/etc/gitaly`            | Rendered configuration (`CONFIG_DIRECTORY` in the examples)        |
| `/home/git/custom_hooks` | Server-side Git hooks, when `[hooks] custom_hooks_dir` points here |
| `/srv/gitlab-shell`      | GitLab Shell directory referenced by the `[gitlab-shell]` section  |

When you mount a host directory instead of a named volume, make sure it is owned by UID 1000.

### Run Git commands with the bundled Git

Gitaly carries its own Git build and does not install `git` on `PATH`. To run Git with the same binary and configuration
Gitaly uses, call it through `gitaly git`:

```bash
$ docker exec gitaly gitaly git -c /etc/gitaly/config.toml -- version
```

## Non-hardened images vs. Docker Hardened Images

The Docker Hardened Gitaly image replaces the upstream `registry.gitlab.com/gitlab-org/build/cng/gitaly` image. It keeps
the upstream entry point, command, `/scripts` start scripts, port, user, and directory layout. The notable differences
are:

- Two OS bases are published: Debian 13 and Alpine 3.24.
- No `HEALTHCHECK` is declared in the image metadata. Upstream declares `/scripts/healthcheck` with a 30-second
  interval, a 10-second timeout, and 5 retries. The script is shipped, so add it with `--health-cmd` or a Compose
  `healthcheck` as shown above, or use it as a Kubernetes exec probe.
- The runtime variants have no package manager, but they include `bash`, `coreutils`, `findutils` and `grep` because the
  start scripts and `/scripts/healthcheck` need them.
- Not shipped: `xtail` and `/scripts/ca-distrust`. With `USE_GITLAB_LOGGER=0`, the logs are followed with `tail -f`,
  which picks up only the log files that exist when the container starts.

## Migrate Gitaly from GitLab CNG

Select a patch-qualified tag that matches the version of GitLab you already deploy. For example, for GitLab 19.6.4 use
`dhi.io/gitaly:19.6.4-debian13`; the floating `19` tag can move to a newer minor. Check
[GitLab's version compatibility guidance](https://docs.gitlab.com/administration/gitaly/troubleshooting/#check-versions-when-using-standalone-gitaly-servers)
before switching.

For FIPS, select the matching `-fips` image, for example `dhi.io/gitaly:19.6.4-debian13-fips`. The FIPS image ships with
the Go FIPS module and OpenSSL FIPS provider active by default. Setting upstream RHEL compatibility variables does not
convert a standard image to FIPS.

For the GitLab Helm chart, update only the Gitaly image in your existing values. Keep the existing repository storage
volumes, storage names, Gitaly authentication token, and GitLab Shell shared secret.

```yaml
gitlab:
  gitaly:
    image:
      repository: dhi.io/gitaly
      tag: 19.6.4-debian13
```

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
