## How to use this image

For public examples, authenticate with `docker login dhi.io`. If you mirror the repository to Docker Hub, replace
`dhi.io/sstarcher-helm-exporter` with `<your-namespace>/dhi-sstarcher-helm-exporter`. FIPS requires the mirror.

Helm Exporter is a Prometheus exporter that reads Helm releases from a Kubernetes cluster and reports their chart,
version, and update timestamp as metrics. This image replaces `sstarcher/helm-exporter` on the 1.x line. Flags,
configuration, and dashboards are documented at https://github.com/sstarcher/helm-exporter.

The Debian 13 runtime tag is `dhi.io/sstarcher-helm-exporter:1`. The Alpine 3.24 runtime tag is
`dhi.io/sstarcher-helm-exporter:1-alpine`. See [FIPS variants](#fips-variants) for entitled tags.

## Start a Helm Exporter image

The entrypoint is `/usr/local/bin/helm-exporter`, the same path as the upstream image, and the image sets no command.
Runtime and FIPS tags run as UID and GID `65532` and contain no shell or package manager. The exporter listens on port
`9571` and serves `/metrics` and `/healthz`.

### Basic usage

There is no version flag. `-help` prints the flag list to standard error and exits 0:

```bash
docker run --rm dhi.io/sstarcher-helm-exporter:1 -help
```

The following command starts the exporter without a cluster. `-latest-chart-version=false` skips the Artifact Hub lookup
described in [Air-gapped clusters and proxies](#air-gapped-clusters-and-proxies):

```bash
docker run -d --name helm-exporter -p 9571:9571 \
  dhi.io/sstarcher-helm-exporter:1 \
  -namespaces=default -latest-chart-version=false
curl --retry 10 --retry-delay 1 --retry-all-errors http://localhost:9571/healthz
curl http://localhost:9571/metrics
```

The exporter takes a moment to open its port after the container starts, so the first request retries until it answers.
`/healthz` returns `I'm healthy!`. Without a cluster, `/metrics` serves only the Go process metrics. Remove the
container with `docker rm -f helm-exporter`.

### Connect to a cluster

In a pod, the exporter uses its service account. Outside a cluster, it reads the kubeconfig named by `KUBECONFIG`. The
credentials need `get`, `list`, and `watch` on namespaces and Secrets, because Helm stores releases in Secrets. Give the
exporter a dedicated, read-only kubeconfig, and make sure its server address is reachable from inside the container:
`127.0.0.1` refers to the container itself.

```bash
docker run -d --name helm-exporter -p 9571:9571 \
  -v "$PWD/kubeconfig:/kubeconfig:ro" \
  -e KUBECONFIG=/kubeconfig \
  dhi.io/sstarcher-helm-exporter:1 \
  -namespaces=monitoring -latest-chart-version=false
```

Each release in the watched namespaces then appears as a `helm_chart_info` and a `helm_chart_timestamp` series on
`http://localhost:9571/metrics`. Omit `-namespaces` to watch all namespaces.

The kubeconfig must be readable by UID `65532`. If it can't be read, the exporter logs `permission denied` at startup
but keeps running: `/healthz` still succeeds, and `/metrics` carries no Helm series. For a `0600` file owned by your
user on Docker Engine for Linux, add `--user "$(id -u):65532"`. The group `65532` keeps the Helm cache directory
writable.

### Environment variables

Each flag can also be set with an upper-case environment variable, with dashes replaced by underscores, such as
`NAMESPACES`, `LATEST_CHART_VERSION`, `CONFIG`, or `LOG_LEVEL`. A flag on the command line takes precedence over its
variable.

| Variable                  | Description                                                                         | Default                                                                      |
| ------------------------- | ----------------------------------------------------------------------------------- | ---------------------------------------------------------------------------- |
| `HELM_CACHE_HOME`         | Helm cache directory. The repository index cache for override registries goes here. | `/.cache/helm`, set by the image                                             |
| `KUBECONFIG`              | Kubeconfig file used outside a cluster                                              | Unset                                                                        |
| `NAMESPACES`              | Comma-separated namespaces to watch, same as `-namespaces`                          | Unset; all namespaces                                                        |
| `LATEST_CHART_VERSION`    | `false` disables the Artifact Hub and override-registry lookups                     | Unset; lookups are enabled                                                   |
| `HTTPS_PROXY`, `NO_PROXY` | Proxy for outbound HTTPS, including the Kubernetes API unless excluded              | Unset                                                                        |
| `SSL_CERT_FILE`           | CA bundle trusted for outbound HTTPS                                                | `/etc/ssl/certs/ca-certificates.crt` on Debian 13 FIPS tags; unset elsewhere |

### Use override registries

To look up the latest version of a chart in your own Helm repository instead of Artifact Hub, write a configuration file
and pass it with `-config`. The upstream chart mounts its configuration at `/config/config.yaml`, so the same path works
here:

```yaml
helmRegistries:
  override:
    - registry:
        url: https://charts.example.com
      charts:
        - my-chart
```

```bash
docker run -d --name helm-exporter -p 9571:9571 \
  -v "$PWD/kubeconfig:/kubeconfig:ro" \
  -e KUBECONFIG=/kubeconfig \
  -v "$PWD/config.yaml:/config/config.yaml:ro" \
  dhi.io/sstarcher-helm-exporter:1 \
  -namespaces=monitoring -config=/config/config.yaml
```

The `latestVersion` label then shows the newest version in that repository, or `FAILURE` if the lookup failed. The
exporter downloads the repository index into `$HELM_CACHE_HOME/repository`, which is `/.cache/helm/repository`. The
image creates `/.cache` owned by UID and GID `65532` with mode `0770`, so this works without a volume.

With a read-only root filesystem, mount a writable directory owned by `65532` at `/.cache`:

```bash
docker run -d --name helm-exporter -p 9571:9571 --read-only \
  --tmpfs /.cache:uid=65532,gid=65532 \
  -v "$PWD/kubeconfig:/kubeconfig:ro" \
  -e KUBECONFIG=/kubeconfig \
  -v "$PWD/config.yaml:/config/config.yaml:ro" \
  dhi.io/sstarcher-helm-exporter:1 \
  -namespaces=monitoring -config=/config/config.yaml
```

To keep the cache somewhere else, set `HELM_CACHE_HOME` to a writable directory. `HELM_REPOSITORY_CACHE` does not move
this cache: the exporter still writes under `$HELM_CACHE_HOME/repository`.

### Air-gapped clusters and proxies

With `-latest-chart-version` enabled, which is the default, the exporter fetches
`https://artifacthub.io/api/v1/helm-exporter` before it starts listening, and again every hour. That request has no
timeout. If outbound traffic is silently dropped, the exporter never opens port `9571`, so `/healthz` probes fail and
Kubernetes restarts the pod. The upstream image behaves the same way.

In an air-gapped cluster, disable the lookup with `-latest-chart-version=false`, `LATEST_CHART_VERSION=false`, or the
chart value `latestChartVersion: false`. The `latestVersion` label is then empty, no `helm_chart_outdated` series is
produced, and override registries are not contacted.

If outbound traffic must go through a proxy, set `HTTPS_PROXY` and add the Kubernetes API server address to `NO_PROXY`.
Otherwise the exporter sends its Kubernetes API requests to the proxy too, and `/metrics` requests hang. In a pod, that
address is the value of `KUBERNETES_SERVICE_HOST`.

### Deploy with the upstream Helm chart

The upstream chart is `helm-exporter` 1.4.0 in the `https://shanestarcher.com/helm-charts` repository. Its container
port, Service, and `/healthz` probes match this image. Create a pull secret for `dhi.io` in the target namespace first.
The following commands prompt for your Docker username and a Docker access token, without echoing the token or saving it
in your shell history:

```bash
read -rp 'Docker username: ' DHI_USERNAME
read -rsp 'Docker access token: ' DHI_TOKEN; echo
kubectl create namespace helm-exporter
kubectl -n helm-exporter create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io \
  --docker-username="$DHI_USERNAME" \
  --docker-password="$DHI_TOKEN"
unset DHI_TOKEN
```

Save these values as `values.yaml`. They select the DHI image, run it as user `65532`, and harden the container:

```yaml
image:
  repository: dhi.io/sstarcher-helm-exporter
  tag: "1"
imagePullSecrets:
  - dhi-pull-secret
podSecurityContext:
  runAsNonRoot: true
  runAsUser: 65532
  runAsGroup: 65532
  seccompProfile:
    type: RuntimeDefault
securityContext:
  allowPrivilegeEscalation: false
  readOnlyRootFilesystem: true
  capabilities:
    drop:
      - ALL
```

Then install the chart and check the exporter:

```bash
helm repo add sstarcher https://shanestarcher.com/helm-charts
helm install helm-exporter sstarcher/helm-exporter --version 1.4.0+e2eee28 \
  --namespace helm-exporter -f values.yaml
kubectl -n helm-exporter rollout status deployment/helm-exporter
kubectl -n helm-exporter port-forward svc/helm-exporter 9571:9571
```

While the port-forward runs, `curl http://localhost:9571/metrics` from another terminal shows a `helm_chart_info` series
for each release in the cluster.

These settings matter for this image:

- `image.tag`: the chart defaults to the upstream tag `1.4.0`, so always set it. Use `1-alpine` for the Alpine image.
- `imagePullSecrets`: this chart takes a list of secret names, not a list of `name:` objects.
- `runAsUser`: use `65532`, the image's user, or omit `runAsUser` and keep `runAsNonRoot: true`. The image's user is
  numeric, so Kubernetes can check `runAsNonRoot` without it. If your existing values set another UID, such as the
  upstream image's `100`, change it: the image's `/.cache` is writable only by UID or GID `65532`.
- `readOnlyRootFilesystem: true`: the chart mounts its ConfigMap at `/config` and an `emptyDir` at `/.cache` whenever
  the `config` value is set, which it is by default, so the Helm cache stays writable.
- `latestChartVersion: false`: set it in air-gapped clusters, as described in
  [Air-gapped clusters and proxies](#air-gapped-clusters-and-proxies). To reach Artifact Hub through a proxy instead,
  set `HTTPS_PROXY` and `NO_PROXY` with the chart's `env` value.
- `config.helmRegistries.override`: lists override registries in the format shown in
  [Use override registries](#use-override-registries). A list you set replaces the chart's default list.

### Dev variants

Dev tags run as root and include `bash` and a package manager: `apt-get` on `dhi.io/sstarcher-helm-exporter:1-dev`
(Debian 13) and `apk` on `dhi.io/sstarcher-helm-exporter:1-alpine-dev`. They keep the same entrypoint, so they accept
the same flags. To get a shell:

```bash
docker run --rm -it --entrypoint bash dhi.io/sstarcher-helm-exporter:1-dev
```

To debug a chart deployment, set `image.tag` to a dev tag and open a shell in the pod. With the `values.yaml` above, the
shell runs as user `65532`:

```bash
kubectl -n helm-exporter exec -it deploy/helm-exporter -- bash
```

### FIPS variants

With a paid DHI subscription,
[mirror the repository to Docker Hub](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant)
and replace `your-namespace` below with the mirror's namespace. Use `1-fips` for Debian 13 or `1-alpine-fips` for Alpine
3.24. The matching dev tags are `1-fips-dev` and `1-alpine-fips-dev`.

For Helm, create a Docker Hub pull secret in the `helm-exporter` namespace created above. Use a Docker Hub access token
with read access to the mirror:

```bash
read -rp 'Docker Hub username: ' HUB_USERNAME
read -rsp 'Docker Hub access token: ' HUB_TOKEN; echo
kubectl -n helm-exporter create secret docker-registry dhi-fips-pull-secret \
  --docker-server=https://index.docker.io/v1/ \
  --docker-username="$HUB_USERNAME" --docker-password="$HUB_TOKEN"
unset HUB_TOKEN
```

Save this as `fips-values.yaml` and apply it after `values.yaml`:

```yaml
image:
  repository: your-namespace/dhi-sstarcher-helm-exporter
  tag: "1-fips"
imagePullSecrets:
  - dhi-fips-pull-secret
```

```bash
helm upgrade --install helm-exporter sstarcher/helm-exporter --version 1.4.0+e2eee28 \
  --namespace helm-exporter -f values.yaml -f fips-values.yaml
```

The exporter in these tags is built with the Go Cryptographic Module and runs in FIPS mode by default. Its HTTPS
connections to the Kubernetes API, Artifact Hub, and override registries use only TLS 1.2 or TLS 1.3 with FIPS-approved
algorithms. Kubernetes API servers and Artifact Hub negotiate AES-GCM, so a standard deployment needs no change. A
server or proxy that offers only non-approved cipher suites, such as ChaCha20-Poly1305, can't be reached: for an
override registry like that, the `latestVersion` label reads `FAILURE`. The exporter logs the cause,
`remote error: tls: handshake failure`, only at the `warn` log level or above. The default level, and the chart's
default, is `error`, so add `-log-level=warn` or `LOG_LEVEL=warn`, or set the chart value `logLevel: warn`, to see it.
The `/healthz` and `/metrics` endpoints are plain HTTP and work as in the other tags.

The Debian 13 FIPS tags, `1-fips` and `1-fips-dev`, set `SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt`, the image's
CA bundle. The Alpine FIPS tags, the other tags, and the upstream image don't set it, and the exporter reads the same
file by default. To trust a private CA, such as one that signs your override registry's certificate, mount a bundle that
contains it, readable by UID `65532`, and point `SSL_CERT_FILE` at it. This works the same way in every tag, and a value
you set replaces the Debian FIPS default. For the Docker examples, authenticate to Docker Hub with `docker login`:

```bash
FIPS_IMAGE=your-namespace/dhi-sstarcher-helm-exporter:1-fips
docker run -d --name helm-exporter -p 9571:9571 \
  -v "$PWD/kubeconfig:/kubeconfig:ro" \
  -e KUBECONFIG=/kubeconfig \
  -v "$PWD/config.yaml:/config/config.yaml:ro" \
  -v "$PWD/ca-bundle.pem:/etc/ssl/custom/ca-bundle.pem:ro" \
  -e SSL_CERT_FILE=/etc/ssl/custom/ca-bundle.pem \
  "$FIPS_IMAGE" \
  -namespaces=monitoring -config=/config/config.yaml
```

The upstream chart can set `SSL_CERT_FILE` through its `env` value, but it has no value for extra volumes, so add the
bundle's volume and mount to the rendered Deployment yourself, for example with a Helm post-renderer.

The exporter does not use OpenSSL. Under the image's default configuration, the shipped `openssl` CLI loads the OpenSSL
FIPS provider. To list the providers it loads:

```bash
docker run --rm --entrypoint openssl "$FIPS_IMAGE" list -providers
```

## Non-hardened images vs. Docker Hardened Images

- The upstream image runs as UID `100` and GID `101`. Runtime and FIPS tags run as UID and GID `65532`, and dev tags run
  as root. Mounted files, such as a kubeconfig or configuration file, must be readable by the container user.
- The upstream image has no writable Helm cache directory, so override-registry lookups report `latestVersion="FAILURE"`
  unless a writable volume is mounted at `/.cache`, as the upstream chart does. This image creates `/.cache` for UID
  `65532` and sets `HELM_CACHE_HOME=/.cache/helm`, so lookups also work with `docker run` and no volume. A volume
  mounted at `/.cache` still works.
- The Debian 13 FIPS tags set `SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt`; the upstream image sets no
  `SSL_CERT_FILE`. If you trust a private CA, set `SSL_CERT_FILE` to a mounted bundle readable by UID `65532`, as shown
  in [FIPS variants](#fips-variants).
- Like the upstream image, runtime tags contain no shell. Use a dev tag, or Docker Debug, when you need one.
- The upstream image is also published for `linux/ppc64le`. This image is available for `linux/amd64` and `linux/arm64`.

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
