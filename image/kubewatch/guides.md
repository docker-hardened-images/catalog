## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kubewatch:<tag>`
- Mirrored image: `<your-namespace>/dhi-kubewatch:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

Kubewatch watches Kubernetes resources and sends a notification for each change to a handler such as Slack, a webhook,
Microsoft Teams, Mattermost, Flock, Lark, SMTP, or CloudEvents. This image replaces `robustadev/kubewatch` on the 2.x
line. Handler options and the full configuration reference are documented at https://github.com/robusta-dev/kubewatch.

The Debian 13 runtime tag is `dhi.io/kubewatch:2`. The Alpine 3.24 runtime tag is `dhi.io/kubewatch:2-alpine3.24`. Dev
and FIPS tags add `-dev`, `-fips`, or `-fips-dev`, for example `dhi.io/kubewatch:2-fips`.

## Start a Kubewatch image

The entrypoint is `/bin/kubewatch`, the same path as the upstream image, and the image sets no command. Runtime and FIPS
tags run as user 65532 and contain no shell or package manager.

### Check the version

```bash
docker run --rm dhi.io/kubewatch:2 version
```

The output includes `gitCommit: v2.17.0`.

### Connect to a cluster

Kubewatch uses the pod's service account when it runs inside a cluster. Outside a cluster, it reads the kubeconfig named
by `KUBECONFIG`. The image leaves `KUBECONFIG` unset, so kubewatch falls back to `$HOME/.kube/config`: that is
`/home/nonroot/.kube/config` on runtime and FIPS tags, which run as user 65532, and `/root/.kube/config` on dev and
FIPS-dev tags, which run as root. Without a kubeconfig, it exits with `Can not get kubernetes config`.

A kubeconfig is a credential. Give kubewatch a dedicated kubeconfig whose user can only get, list, and watch the
resources you want watched, and keep it private on the host. For example, with that kubeconfig saved as
`kubewatch.kubeconfig`:

```bash
mkdir -p -m 0700 "$HOME/.kubewatch"
install -m 0600 kubewatch.kubeconfig "$HOME/.kubewatch/kubeconfig"
```

Kubewatch posts notifications to a webhook that you provide. Set `WEBHOOK_URL` to an endpoint that accepts HTTP `POST`
requests and is reachable from the container:

```bash
export WEBHOOK_URL=https://hooks.example.net/kubewatch
```

The following command watches ConfigMaps and posts each change to `$WEBHOOK_URL`, configured only through environment
variables. It uses your host UID with the image's group 65532 for the `0600` kubeconfig. The private tmpfs lets that
same user create the empty `.kubewatch.yaml` at startup and disappears when the container stops:

```bash
docker run --rm \
  --user "$(id -u):65532" \
  --tmpfs "/opt/bitnami/kubewatch:rw,noexec,nosuid,nodev,uid=$(id -u),gid=65532,mode=0700" \
  -v "$HOME/.kubewatch/kubeconfig:/kubeconfig:ro" \
  -e KUBECONFIG=/kubeconfig \
  -e KW_CONFIGMAP=true \
  -e KW_WEBHOOK_URL="$WEBHOOK_URL" \
  dhi.io/kubewatch:2
```

Without `--user`, the runtime container runs as UID 65532. On engines that enforce the host file's numeric ownership and
mode, a `0600` bind-mounted kubeconfig can produce `permission denied` if the effective UID doesn't map to the file's
owner. Docker Desktop may present the file differently. The example uses the host UID, which matches on Docker Engine
for Linux without user namespace remapping. With rootless Docker or user namespace remapping, use the container UID that
maps to the file's owner in both `--user` and the tmpfs `uid` option. With rootless Docker, that UID is `0` for a file
owned by the user running the daemon.

The API server address in the kubeconfig must also be reachable from inside the container: `127.0.0.1` refers to the
container itself, so kubewatch logs `connection refused` and keeps retrying.

Kubewatch logs `Kubewatch controller synced and ready` for each watched resource once its initial sync completes. It
doesn't send notifications for objects in the initial listing, but later updates and deletions still send notifications.
To test the webhook with a new object, wait two seconds after the ready log for that resource before creating it.
Kubewatch 2.17.0 can skip a create whose timestamp falls in the same second as controller startup, even after the ready
log.

### Environment variables

| Variable          | Description                                                                         | Default                                     |
| ----------------- | ----------------------------------------------------------------------------------- | ------------------------------------------- |
| `KW_CONFIG`       | Directory that holds `.kubewatch.yaml`                                              | `/opt/bitnami/kubewatch`                    |
| `KUBECONFIG`      | Kubeconfig file used outside a cluster                                              | Unset; kubewatch reads `$HOME/.kube/config` |
| `KW_WEBHOOK_URL`  | Webhook handler URL, used when the config file sets no webhook URL                  | Unset                                       |
| `KW_WEBHOOK_CERT` | CA certificate file used to verify the webhook endpoint                             | Unset                                       |
| `KW_POD`          | Set to `true` to watch Pods, in addition to the resources in the config file        | Unset                                       |
| `KW_SERVICE`      | Set to `true` to watch Services, in addition to the resources in the config file    | Unset                                       |
| `KW_CONFIGMAP`    | Set to `true` to watch ConfigMaps, in addition to the resources in the config file  | Unset                                       |
| `KW_DEPLOYMENT`   | Set to `true` to watch Deployments, in addition to the resources in the config file | Unset                                       |

### Use a configuration file

Kubewatch reads `$KW_CONFIG/.kubewatch.yaml`, which is `/opt/bitnami/kubewatch/.kubewatch.yaml` in this image. The
directory is writable by user 65532, so when no file is mounted, kubewatch creates an empty one and takes its settings
from the environment variables above. Mount your own file at that path to configure several resources or another
handler.

A configuration file can hold credentials, such as a webhook URL with a token in it or a Slack token, so keep it private
like the kubeconfig. The following command saves a configuration file as `kubewatch.yaml` in the private
`$HOME/.kubewatch` directory from the previous section, with mode `0600`. It watches Deployments, Pods, and Services and
posts to the `$WEBHOOK_URL` you set earlier:

```bash
(umask 077; cat > "$HOME/.kubewatch/kubewatch.yaml") <<EOF
handler:
  webhook:
    url: ${WEBHOOK_URL}
resource:
  deployment: true
  pod: true
  services: true
namespace: ""
EOF
```

Then mount it, with the kubeconfig from the previous section. The same `--user` setting lets kubewatch read both `0600`
files:

```bash
docker run --rm \
  --user "$(id -u):65532" \
  -v "$HOME/.kubewatch/kubeconfig:/kubeconfig:ro" \
  -e KUBECONFIG=/kubeconfig \
  -v "$HOME/.kubewatch/kubewatch.yaml:/opt/bitnami/kubewatch/.kubewatch.yaml:ro" \
  dhi.io/kubewatch:2
```

Use the lowercase long resource names shown above, such as `pod`, `services`, `deployment`, and `configmap`. Don't copy
the output of `kubewatch config sample`: its short keys, such as `po` and `svc`, are not read from the file, so
kubewatch starts without watching those resources.

### Metrics

Kubewatch serves Prometheus metrics on port 2112. Publish the port with `-p 2112:2112` and scrape
`http://localhost:2112/metrics`. The `kubewatch_events_total` counter counts observed events by resource and event type.

### Deploy with the upstream Helm chart

The upstream chart is `kubewatch` 3.5.0 in the `https://robusta-charts.storage.googleapis.com` repository. It mounts its
generated configuration at `/opt/bitnami/kubewatch/.kubewatch.yaml`. Create a pull secret for `dhi.io` in the target
namespace first. The following commands prompt for your Docker username and a Docker access token, without echoing the
token or saving it in your shell history:

```bash
read -rp 'Docker username: ' DHI_USERNAME
read -rsp 'Docker access token: ' DHI_TOKEN; echo
kubectl create namespace kubewatch
kubectl -n kubewatch create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io \
  --docker-username="$DHI_USERNAME" \
  --docker-password="$DHI_TOKEN"
unset DHI_TOKEN
```

Then install the chart with the DHI image and a webhook handler that posts to `$WEBHOOK_URL`:

```bash
helm repo add robusta https://robusta-charts.storage.googleapis.com
helm install kubewatch robusta/kubewatch --version 3.5.0 \
  --namespace kubewatch \
  --set image.repository=dhi.io/kubewatch \
  --set image.tag=2 \
  --set 'image.pullSecrets[0]=dhi-pull-secret' \
  --set rbac.create=true \
  --set containerSecurityContext.enabled=true \
  --set containerSecurityContext.runAsUser=65532 \
  --set containerSecurityContext.runAsNonRoot=true \
  --set slack.enabled=false \
  --set webhook.enabled=true \
  --set-literal webhook.url="$WEBHOOK_URL" \
  --set resourcesToWatch.event=false
kubectl -n kubewatch rollout status deployment/kubewatch
```

These settings matter for this image:

- `image.tag`: the chart's default tag (`v2.9.0`) doesn't follow the application version, so always set it.
- `--set-literal webhook.url`: passes the URL to the chart unchanged. `--set` splits values at commas, so a URL that
  contains one, such as a query string, fails with `failed parsing --set data`.
- `rbac.create=true`: creates the ClusterRole that lets kubewatch list and watch resources.
- `containerSecurityContext.runAsUser=65532`: set it whenever `containerSecurityContext.enabled=true`. The chart renders
  an empty `runAsUser` otherwise, which the API server rejects.
- `slack.enabled=false`: the chart enables Slack with placeholder credentials by default, and a configured Slack handler
  takes precedence over every other handler. Disable it whenever you configure another handler.
- `resourcesToWatch.event=false`: the chart watches Events by default, but its ClusterRole doesn't grant access to the
  `events.k8s.io` API, so kubewatch logs repeated `Failed to watch` errors.

The chart's `diagnosticMode.enabled=true` replaces the container command with `sleep infinity`, which needs a dev tag
such as `2-dev`, because runtime tags have no `sleep`. Dev tags run as root unless a security context sets a user, such
as the `runAsUser=65532` above.

### FIPS variants

FIPS tags build kubewatch with the Go FIPS 140 module and include the OpenSSL FIPS provider. Kubewatch refuses outbound
TLS connections that need a cipher suite FIPS 140 doesn't approve. For example, a webhook endpoint that offers only
ChaCha20-Poly1305 fails with `remote error: tls: handshake failure`, while an endpoint that offers AES-GCM works.

## Non-hardened images vs. Docker Hardened Images

- The upstream image runs as root, so its default kubeconfig is `/root/.kube/config`. Runtime and FIPS tags run as user
  65532 with the home directory `/home/nonroot`, so their default is `/home/nonroot/.kube/config`, and mounted
  kubeconfig and configuration files must be readable by the container user. To migrate, mount the file at the new path
  or set `KUBECONFIG`, as in [Connect to a cluster](#connect-to-a-cluster).
- The upstream image has no `/opt/bitnami/kubewatch` directory and exits with
  `open /opt/bitnami/kubewatch/.kubewatch.yaml: no such file or directory` unless a configuration file is mounted. This
  image creates the directory, so kubewatch can run from environment variables alone.
- The upstream image includes a shell and tools such as `curl`. Runtime and FIPS tags don't; use a dev tag or Docker
  Debug for troubleshooting.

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
