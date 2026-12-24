## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/gitlab-kas:<tag>`
- Mirrored image: `<your-namespace>/dhi-gitlab-kas:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start a GitLab KAS instance

GitLab KAS (the GitLab agent server for Kubernetes) is the GitLab-side server that the in-cluster agent (`agentk`)
connects to. It is not a standalone service: it needs a GitLab instance, a Redis server, and a configuration file, and
it exits at startup if Redis is unreachable or a required secret is missing. Use a tag that matches your GitLab version,
because GitLab pins the KAS version it supports for each release.

The image entry point is the `kas` binary, and the container runs as the nonroot user (UID `65532`). There is no default
command, so you must pass `--configuration-file`. For the full deployment guide, see the
[GitLab agent server for Kubernetes administration documentation](https://docs.gitlab.com/administration/clusters/kas/).

### Check the version

```bash
$ docker run --rm dhi.io/gitlab-kas:<tag> --version
```

### Basic usage

Create a private directory on the Docker host. Its mode `0700` prevents other local users from reaching the secrets. The
`kas/` child is readable by KAS (UID `65532`), and the separate `redis.conf` is readable by Redis. Mount them directly
into their respective containers, read-only, without mounting the private parent.

```bash
$ kas_dir=$(mktemp -d "$HOME/kas-config.XXXXXXXX") && install -d -m 0755 "$kas_dir/kas" && (
  umask 022
  head -c 72 /dev/urandom | base64 > "$kas_dir/kas/websocket.secret"
  head -c 32 /dev/urandom | base64 > "$kas_dir/kas/private-api.secret"
  head -c 32 /dev/urandom | base64 | tr -d '\n' > "$kas_dir/kas/redis.secret"
  {
    printf 'requirepass '
    cat "$kas_dir/kas/redis.secret"
    printf '\n'
  } > "$kas_dir/redis.conf"
)
```

Copy your GitLab instance's `.gitlab_kas_secret` file into the private directory's `kas/` child, replacing the source
path below. KAS uses this shared secret to authenticate to GitLab and to verify incoming API requests from GitLab Rails.
KAS reads the Redis password as-is, so `redis.secret` must not end with a newline.

```bash
$ install -m 0644 /path/to/.gitlab_kas_secret "$kas_dir/kas/gitlab.secret"
```

Save the following as `$kas_dir/kas/config.yaml`. Replace `http://gitlab.example.com` with the internal URL of your
GitLab instance:

```yaml
gitlab:
  address: http://gitlab.example.com
  authentication_secret_file: /etc/kas/gitlab.secret
agent:
  listen:
    address: 0.0.0.0:8150
  kubernetes_api:
    websocket_token_secret_file: /etc/kas/websocket.secret
api:
  listen:
    address: 0.0.0.0:8153
    authentication_secret_file: /etc/kas/gitlab.secret
private_api:
  listen:
    authentication_secret_file: /etc/kas/private-api.secret
observability:
  listen:
    address: 0.0.0.0:8151
redis:
  server:
    address: redis:6379
  password_file: /etc/kas/redis.secret
```

Make the config readable by KAS, then start Redis and KAS on a shared network. Pass Redis the mounted config path so the
password stays out of command-line arguments and Docker command metadata:

```bash
$ chmod 0644 "$kas_dir/kas/config.yaml"
$ docker network create gitlab-kas
$ docker run -d --name redis --network gitlab-kas \
  --mount "type=bind,source=$kas_dir/redis.conf,target=/etc/redis.conf,readonly" \
  dhi.io/redis:7 \
  redis-server /etc/redis.conf
$ docker run -d --name kas --network gitlab-kas \
  -p 8150:8150 -p 8151:8151 -p 8153:8153 -p 8154:8154 \
  --mount "type=bind,source=$kas_dir/kas,target=/etc/kas,readonly" \
  dhi.io/gitlab-kas:<tag> \
  --configuration-file=/etc/kas/config.yaml
```

Check that KAS is up:

```bash
$ curl -i http://localhost:8151/liveness
$ curl -i http://localhost:8151/readiness
```

Both endpoints return `200 OK`, and Prometheus metrics are available at `http://localhost:8151/metrics`. KAS logs to
standard output, so use `docker logs kas` to follow it. Until GitLab is reachable at `gitlab.address`, the logs contain
errors about requests to GitLab.

KAS doesn't write to the container filesystem, so it also runs with `--read-only`. For every configuration option, see
the upstream
[configuration reference](https://gitlab.com/gitlab-org/cluster-integration/gitlab-agent/-/blob/master/pkg/kascfg/kascfg_proto_docs.md).

### Listeners

KAS listeners are set in the configuration file, not in the image. By default, the agent, observability, and API
listeners bind to `127.0.0.1`, so they can't be reached from outside the container until you set their `address` to
`0.0.0.0:<port>`, as in the preceding example.

| Port   | Configuration key                     | Default address  | Purpose                                              |
| :----- | :------------------------------------ | :--------------- | :--------------------------------------------------- |
| `8150` | `agent.listen.address`                | `127.0.0.1:8150` | Connections from `agentk`                            |
| `8151` | `observability.listen.address`        | `127.0.0.1:8151` | `/liveness`, `/readiness`, and `/metrics`            |
| `8153` | `api.listen.address`                  | `127.0.0.1:8153` | Internal API that GitLab calls                       |
| `8154` | `agent.kubernetes_api.listen.address` | `:8154`          | Kubernetes API proxy for GitLab users and CI/CD jobs |
| `8155` | `private_api.listen.address`          | `:8155`          | Communication between KAS replicas                   |

### Use the image with the GitLab Helm chart

The image has the same entry point, user, working directory, and environment as the upstream Cloud Native GitLab (CNG)
`gitlab-kas` image, so you can use it with the [GitLab Helm chart](https://docs.gitlab.com/charts/charts/gitlab/kas/) by
overriding the KAS image in your values file:

```yaml
gitlab:
  kas:
    image:
      repository: dhi.io/gitlab-kas
      tag: <tag>
      pullSecrets:
        - name: <dhi-pull-secret>
```

Set `tag` explicitly. Docker Hardened Image tags don't use the `v` prefix that upstream CNG tags use (for example,
`19.6.4` instead of `v19.6.4`). `<dhi-pull-secret>` is a Kubernetes image pull secret with credentials for `dhi.io`.

When migrating from CNG to the Debian-based hardened image, replace legacy time zone names in `global.time_zone` with
their canonical IANA equivalents. For example, use `America/New_York` instead of `US/Eastern`: with `US/Eastern`, the
hardened image logs in UTC, while CNG logs in Eastern time. Both log in Eastern time with `America/New_York`.

## Non-hardened images vs. Docker Hardened Images

The runtime image uses the same entry point (`/usr/bin/kas`), user (`65532`), working directory (`/home/nonroot`), and
`SSL_CERT_FILE` setting as `registry.gitlab.com/gitlab-org/build/cng/gitlab-kas`. The following differences apply:

- Tags don't have the `v` prefix that upstream uses. Each supported GitLab minor release has its own tag line (`19.7`,
  `19.6`, and `19.5`), and the most specific tag (for example, `19.6.4`) matches the GitLab version.
- Alpine-based variants are also available. Upstream doesn't publish an Alpine-based image.
- Ordinary (non-FIPS, non-dev) runtimes omit upstream base libraries such as OpenSSL, `libstdc++`, and zlib. The Debian
  and Alpine FIPS runtimes include `libssl.so.3` and `libcrypto.so.3` for the system OpenSSL FIPS provider. KAS does not
  use them for its own cryptography.
- License files for the embedded GLAZ policy engine are under `/usr/share/licenses/` instead of `/licenses/`.
- In FIPS variants, `kas` is built with the Go Cryptographic Module in FIPS 140 mode. TLS listeners, the JWTs that KAS
  exchanges with GitLab, and token handling all use the validated module. The embedded GLAZ policy engine includes its
  own random number generator, which isn't FIPS-validated. KAS uses it only for policy evaluation (for example, random
  values and UUIDs in policies), not for security functions.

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
