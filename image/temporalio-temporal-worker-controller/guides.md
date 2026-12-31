## How to use this image

The standard examples use the public image. If you've mirrored the repository for your own use, update those commands to
reference the mirrored image. The FIPS upgrade example uses an entitled Docker Hub mirror.

For example:

- Public image: `dhi.io/temporalio-temporal-worker-controller:<tag>`
- Mirrored image: `<your-namespace>/dhi-temporalio-temporal-worker-controller:<tag>`

For the public image examples, first use `docker login dhi.io` to authenticate to the registry.

### Image tags

| Tag                 | Base        | Variant                |
| ------------------- | ----------- | ---------------------- |
| `1`                 | Debian 13   | Runtime                |
| `1-dev`             | Debian 13   | Build-time (dev)       |
| `1-fips`            | Debian 13   | Runtime, FIPS          |
| `1-fips-dev`        | Debian 13   | Build-time (dev), FIPS |
| `1-alpine`          | Alpine 3.24 | Runtime                |
| `1-alpine-dev`      | Alpine 3.24 | Build-time (dev)       |
| `1-alpine-fips`     | Alpine 3.24 | Runtime, FIPS          |
| `1-alpine-fips-dev` | Alpine 3.24 | Build-time (dev), FIPS |

The same variants are published with minor and full versions and with the distribution release in the tag, such as
`<version>-debian13`, `<version>-alpine3.24`, and `<version>-alpine3.24-fips`. See the Tags tab for available versions.

## Start a Temporal Worker Controller image

Temporal Worker Controller is a Kubernetes operator. It watches `WorkerDeployment` resources, runs one Deployment per
worker version, and uses a `Connection` resource to reach Temporal and move workflow traffic between versions. It also
serves a validating admission webhook for `WorkerResourceTemplate` resources, so it always needs a TLS certificate.

### Check the image

This command doesn't need a cluster:

```bash
docker run --rm dhi.io/temporalio-temporal-worker-controller:1 -h
```

It prints the controller's flags and exits. The controller has no `--version` flag.

### Install with the upstream Helm chart

You need a Kubernetes cluster, `helm`, `kubectl`, and `timeout` (available in GNU coreutils). Upstream installs the
controller with two Helm charts, one for the custom resource definitions (CRDs) and one for the controller. By default,
the controller chart asks [cert-manager](https://cert-manager.io/docs/installation/) for the webhook certificate.
Install a [supported cert-manager release](https://cert-manager.io/docs/releases/) first.

Choose a published full controller version (without a `v` prefix) and the upstream chart release whose `appVersion`
matches it. Use the same chart release for the CRDs chart and the controller chart. Replace `<version>` and
`<chart-version>` below, check the controller chart's `appVersion`, then install the CRDs:

```bash
CONTROLLER_VERSION='<version>'
CHART_VERSION='<chart-version>'

helm show chart oci://docker.io/temporalio/temporal-worker-controller --version "$CHART_VERSION"

helm install temporal-worker-controller-crds \
  oci://docker.io/temporalio/temporal-worker-controller-crds \
  --version "$CHART_VERSION" \
  --namespace temporal-system \
  --create-namespace
```

Wait up to two minutes for the cert-manager API and admission webhook to accept a Certificate in `temporal-system`. The
server-side dry run does not create a Certificate or issue a certificate. If the check times out, the controller install
does not run; check the cert-manager webhook before retrying.

```bash
(
  readiness_manifest="$(mktemp)" || exit
  trap 'rm -f "$readiness_manifest"' EXIT
  cat > "$readiness_manifest" <<'YAML' || exit
apiVersion: cert-manager.io/v1
kind: Certificate
metadata:
  name: temporal-worker-controller-readiness
spec:
  secretName: temporal-worker-controller-readiness
  dnsNames:
    - temporal-worker-controller-webhook-service.temporal-system.svc
  issuerRef:
    kind: Issuer
    name: temporal-worker-controller-selfsigned-issuer
  usages:
    - digital signature
    - key encipherment
YAML

  timeout 2m sh -c '
    until kubectl --namespace temporal-system --request-timeout=15s apply --dry-run=server -f "$1"; do
      sleep 5
    done
  ' sh "$readiness_manifest"
) &&
helm install temporal-worker-controller \
  oci://docker.io/temporalio/temporal-worker-controller \
  --version "$CHART_VERSION" \
  --namespace temporal-system \
  --set image.repository=dhi.io/temporalio-temporal-worker-controller \
  --set-string image.tag="$CONTROLLER_VERSION" &&
kubectl -n temporal-system rollout status deployment/temporal-worker-controller-manager
```

About these values:

- **Image tag.** Always set `image.tag`. Without it, the chart uses `v` followed by its `appVersion`, and this
  repository's tags have no `v` prefix. For another variant, use its full tag, such as `<version>-alpine3.24`. Use a
  runtime tag to run the controller; the dev variants run as root.
- **User.** The chart's default pod security context sets `runAsNonRoot: true` without a UID, which works with the
  image's numeric non-root user, `65532`. If you set `podSecurityContext`, use `runAsUser: 65532`.
- **Pulling the image.** If your nodes need credentials to pull from `dhi.io`, create a `docker-registry` Secret in
  `temporal-system` and add `--set 'image.pullSecrets[0].name=<secret-name>'`.
- **Webhook certificate.** The chart mounts the `webhook-server-cert` Secret at `/tmp/k8s-webhook-server/serving-certs`.
  To provide your own certificate instead of cert-manager's, see
  [Webhook TLS Configuration](https://github.com/temporalio/temporal-worker-controller/blob/HEAD/README.md#webhook-tls-configuration)
  in the upstream README.

Next, create a `Connection` for your Temporal server and a `WorkerDeployment` for your worker. The upstream
[migration guide](https://github.com/temporalio/temporal-worker-controller/blob/HEAD/docs/migration-to-versioned.md) and
[configuration reference](https://github.com/temporalio/temporal-worker-controller/blob/HEAD/docs/configuration.md)
describe both resources.

## Common Temporal Worker Controller use cases

### Run the controller without the Helm chart

If you write your own manifests, give the controller the settings that the chart sets. The controller reads these
environment variables:

| Variable               | Description                                                                                                                                                                                                           | Required |
| ---------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------- |
| `POD_NAMESPACE`        | The namespace the controller runs in. The controller reads the namespace's UID at startup to complete its identity. Set it from `metadata.namespace` with the downward API.                                           | Yes      |
| `CONTROLLER_IDENTITY`  | The prefix of the identity the controller uses with Temporal. The chart sets `<release>/<namespace>`.                                                                                                                 | Yes      |
| `SERVICE_ACCOUNT_NAME` | The controller's service account. When it's set, the webhook also checks that this account may manage each resource a `WorkerResourceTemplate` contains. Set it from `spec.serviceAccountName` with the downward API. | No       |
| `ALLOWED_KINDS`        | Comma-separated resource kinds that `WorkerResourceTemplate` resources may contain, such as `HorizontalPodAutoscaler`. When it's empty, every kind is rejected.                                                       | No       |
| `WATCH_NAMESPACES`     | Comma-separated namespaces to watch, the same as `--watch-namespaces`. When it's empty, the controller watches all namespaces.                                                                                        | No       |

The controller exits with code 1 if `POD_NAMESPACE` or `CONTROLLER_IDENTITY` is not set, or if `tls.crt` and `tls.key`
are missing from the webhook certificate directory, `/tmp/k8s-webhook-server/serving-certs` by default (change it with
`--webhook-cert-dir`). It serves metrics on port 8080 (`--metrics-bind-address`), `/healthz` and `/readyz` on port 8081
(`--health-probe-bind-address`), and the webhook on port 9443 (`--webhook-port`). Run more than one replica with
`--leader-elect`, as the chart does.

To try the controller from your workstation, run it against a cluster that you reach with `kubectl`, that has the CRDs
installed, and that doesn't already run the controller. Give the container a self-contained kubeconfig. These commands
write the current context into a file that only your user can read, with its certificate files embedded:

```bash
TWC_KUBECONFIG="$(mktemp)"
kubectl config view --minify --flatten > "$TWC_KUBECONFIG"
```

Flattening embeds certificate files, but not a `tokenFile` or an `exec` credential plugin, such as the cloud providers'
login helpers. Use a context that authenticates with a client certificate or an inline token.

No webhook configuration points at a controller outside the cluster, but the webhook server still needs a certificate to
start, so create a self-signed one:

```bash
mkdir twc-certs
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj "/CN=localhost" \
  -keyout twc-certs/tls.key -out twc-certs/tls.crt
```

This example uses `--network host`. Run it on native Linux Docker Engine, or use Docker Desktop 4.34 or later and turn
on **Enable host networking** under **Settings > Resources > Network**. See
[Host network driver](https://docs.docker.com/engine/network/drivers/host/) for setup details.

Start the controller. `POD_NAMESPACE` must name a namespace that exists, such as the one you installed the CRDs chart
in:

```bash
docker run -d --name twc --network host --user "$(id -u):$(id -g)" \
  -e POD_NAMESPACE=temporal-system \
  -e CONTROLLER_IDENTITY=local/temporal-system \
  -v "$TWC_KUBECONFIG:/kubeconfig:ro" \
  -v "$PWD/twc-certs:/tmp/k8s-webhook-server/serving-certs:ro" \
  dhi.io/temporalio-temporal-worker-controller:1 \
  --kubeconfig=/kubeconfig
```

`--user` runs the controller as your user, so it can read the kubeconfig and the private key. Check that it's ready:

```bash
curl -i --retry 10 --retry-connrefused --retry-delay 1 http://localhost:8081/readyz
```

It returns `200` with the body `ok`. If it doesn't, read the controller's output with `docker logs twc`. Stop the
container when you're done:

```bash
docker rm -f twc
rm -r "$TWC_KUBECONFIG" twc-certs
```

### Run the FIPS variants

The FIPS variants are built with the Go Cryptographic Module v1.0.0 and run in its FIPS 140-3 mode by default, so the
controller's TLS connections to the Kubernetes API server and to Temporal, and its webhook server, use only
FIPS-approved algorithms. A server that offers only non-approved cipher suites, such as ChaCha20-Poly1305, is refused.

To switch the Helm release above to a FIPS variant, reuse the controller and chart versions you selected. Make sure the
FIPS tag is available in your entitled Docker Hub mirror. Replace the namespace and username below, then enter a Docker
Hub access token with read access to that repository to create the pull secret in `temporal-system`:

```bash
DOCKERHUB_NAMESPACE='<your-namespace>'
DOCKERHUB_USERNAME='<your-username>'
read -r -s -p 'Docker Hub access token: ' DOCKERHUB_TOKEN
printf '\n'
kubectl -n temporal-system create secret docker-registry dhi-dockerhub \
  --docker-server=https://index.docker.io/v1/ \
  --docker-username="$DOCKERHUB_USERNAME" \
  --docker-password="$DOCKERHUB_TOKEN"
unset DOCKERHUB_TOKEN
```

`--reuse-values` keeps the release's other settings. Explicitly replace the public image repository, tag, and pull
secrets:

```bash
helm upgrade temporal-worker-controller \
  oci://docker.io/temporalio/temporal-worker-controller \
  --version "$CHART_VERSION" \
  --namespace temporal-system \
  --reuse-values \
  --set-string image.repository="docker.io/${DOCKERHUB_NAMESPACE}/dhi-temporalio-temporal-worker-controller" \
  --set-string image.tag="${CONTROLLER_VERSION}-fips" \
  --set-json 'image.pullSecrets=[{"name":"dhi-dockerhub"}]'

kubectl -n temporal-system rollout status deployment/temporal-worker-controller-manager
```

Use `${CONTROLLER_VERSION}-alpine3.24-fips` for the Alpine 3.24 variant. Keep the image's default FIPS mode in
production. Go's stricter `GODEBUG=fips140=only` setting is a best-effort mode for testing and assessment, not for
production. See [The fips140 GODEBUG option](https://go.dev/doc/security/fips140#the-fips140-godebug-option) in the Go
documentation.

### Debug with a dev variant

The dev variants run as root and include `bash`, coreutils, findutils, and the package manager (`apt` on Debian, `apk`
on Alpine). Use them to inspect the image, not to run the controller:

```bash
docker run --rm --entrypoint bash dhi.io/temporalio-temporal-worker-controller:1-dev \
  -c 'id -u; readlink /usr/local/bin/temporal-worker-controller'
```

The output is `0` and `/usr/bin/temporal-worker-controller`.

## Non-hardened images vs. Docker Hardened Images

Compared with the upstream image `temporalio/temporal-worker-controller:v<version>`:

- **Tags.** The tags have no `v` prefix: use `<version>`, not `v<version>`. Set `image.tag` when you install the
  upstream chart.
- **Runtime contract.** The entrypoint, `temporal-worker-controller`, the user, `65532`, the working directory, `/app`,
  and `SSL_CERT_FILE` match upstream, so manifests and chart values written for the upstream image work unchanged.
- **Variants.** Upstream publishes one distroless image. This repository adds dev variants, which run as root with a
  shell and package manager, and FIPS variants.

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
