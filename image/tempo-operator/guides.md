## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/tempo-operator:<tag>`
- Mirrored image: `<your-namespace>/dhi-tempo-operator:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

Tempo Operator is the Kubernetes operator for Grafana Tempo. It deploys and manages Tempo instances that you declare as
`TempoStack` (microservices mode) or `TempoMonolithic` (single-pod mode) custom resources in the
`tempo.grafana.com/v1alpha1` API group. This image replaces `ghcr.io/grafana-community/tempo-operator/tempo-operator`.
The full upstream documentation is at https://grafana.com/docs/tempo/latest/setup/operator/.

The Debian 13 images use the tags `0.25.0`, `0.25`, and `0`. The Alpine 3.24 images add an `-alpine3.24` suffix, for
example `0.25.0-alpine3.24`. The other variants append `-dev`, `-fips`, or `-fips-dev`, for example `0.25.0-fips` or
`0.25.0-alpine3.24-fips`.

## Start a Tempo Operator image

The entrypoint is `/manager`, the same path as the upstream image, and the image sets no command. The binary has three
subcommands: `start` runs the operator, `generate` renders the manifests for a `TempoStack` without a cluster, and
`version` prints build information. The runtime and FIPS tags run as the numeric user `65532`, which is the same user as
upstream.

Print the operator version and the Tempo version it deploys by default:

```bash
docker run --rm dhi.io/tempo-operator:0.25.0 version
```

The output is a JSON object that includes `"operator-version":"0.25.0"` and `"tempo-version":"2.10.11"`. The `start`
subcommand needs a Kubernetes API server, so run the operator in a cluster as shown in the next section.

### Install the operator with the release manifest

You need a Kubernetes cluster, `kubectl`, and [cmctl v2.6.2](https://github.com/cert-manager/cmctl/releases/tag/v2.6.2).
Install the v2.6.2 binary for your OS and architecture and use it for the readiness check below. With cert-manager
v1.21.3, the webhook rejects the dry-run CertificateRequest from cmctl v2.7.0, causing the check to time out.

The upstream release manifest requests the webhook serving certificate from cert-manager, so install cert-manager first.
See https://cert-manager.io/docs/installation/ for other methods.

```bash
kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/v1.21.3/cert-manager.yaml
kubectl -n cert-manager wait --for=condition=Available deployment --all --timeout=5m
cmctl check api --wait=2m
```

Continue only after `cmctl` reports `The cert-manager API is ready`. The Deployments can be Available before the webhook
is ready to admit the Issuer and Certificate in the operator manifest.

Install version `0.25.0` of the upstream release manifest and replace the operator image with Kustomize. The release
Deployment starts the container with `args: [--zap-log-level=info, start]` and no `command`, so the image entrypoint
runs the operator and you don't need to change anything else. Save the following as `kustomization.yaml` in an empty
directory:

```yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - https://github.com/grafana-community/tempo-operator/releases/download/v0.25.0/tempo-operator.yaml
images:
  - name: ghcr.io/grafana-community/tempo-operator/tempo-operator
    newName: dhi.io/tempo-operator
    newTag: 0.25.0
```

Apply it from that directory and wait for the operator:

```bash
kubectl apply -k .
kubectl -n tempo-operator-system wait --for=condition=Available deployment/tempo-operator-controller --timeout=5m
kubectl -n tempo-operator-system get pods
```

The `tempo-operator-controller-...` pod shows `1/1 Running`. Use a runtime tag such as `0.25.0-alpine3.24` in `newTag`
for the Alpine image. The `-dev` tags run as root, and the release Deployment sets `runAsNonRoot: true`, so Kubernetes
refuses to start them.

If your cluster needs credentials to pull from `dhi.io`, create the namespace with
`kubectl create namespace tempo-operator-system`, create a `docker-registry` secret in it, and add the secret to the
operator Deployment with a Kustomize patch that sets `spec.template.spec.imagePullSecrets`.

For a [FIPS installation](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant), you need a
Docker Hardened Images Select or Enterprise subscription. Mirror the image repository to your Docker Hub organization,
then [create an image pull secret](https://docs.docker.com/dhi/how-to/use/#create-an-image-pull-secret) in the
`tempo-operator-system` namespace using `--docker-server=docker.io` and an access token with pull access to the mirror.
In `kustomization.yaml`, set `newName: <your-namespace>/dhi-tempo-operator` and `newTag: 0.25.0-fips`, and add the pull
secret as described in the previous paragraph.

## Common Tempo Operator use cases

### Deploy a TempoMonolithic instance

A `TempoMonolithic` resource runs all Tempo components in one pod. Without a `spec`, it stores traces in memory, which
is enough to try the operator. Save the following as `tempo-monolithic.yaml`:

```yaml
apiVersion: v1
kind: Namespace
metadata:
  name: tempo
---
apiVersion: tempo.grafana.com/v1alpha1
kind: TempoMonolithic
metadata:
  name: sample
  namespace: tempo
```

Apply it and wait for the instance to become ready:

```bash
kubectl apply -f tempo-monolithic.yaml
kubectl -n tempo wait --for=condition=Ready tempomonolithic/sample --timeout=5m
kubectl -n tempo get tempomonolithic,pods,services
```

The `TempoMonolithic` reports `TEMPO VERSION 2.10.11` and `READY True`. Send traces to the `tempo-sample` service on
port `4317` (OTLP/gRPC) or `4318` (OTLP/HTTP), and query the Tempo API on port `3200`. For persistent and object
storage, multitenancy, and the microservices `TempoStack` resource, see the upstream documentation.

### Run the Tempo components on Docker Hardened Images

The operator takes the images for the Tempo pods it creates from `RELATED_IMAGE_*` environment variables, which the
release Deployment sets and the image does not. By default they point to the upstream `docker.io/grafana/tempo` and
`docker.io/grafana/tempo-query` images. To use the Docker Hardened Images for Tempo and Tempo Query instead, add a patch
to `kustomization.yaml`. Use the Tempo version that the operator reports in `version`, `2.10.11` for this release:

```yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - https://github.com/grafana-community/tempo-operator/releases/download/v0.25.0/tempo-operator.yaml
images:
  - name: ghcr.io/grafana-community/tempo-operator/tempo-operator
    newName: dhi.io/tempo-operator
    newTag: 0.25.0
patches:
  - target:
      kind: Deployment
      name: tempo-operator-controller
    patch: |-
      apiVersion: apps/v1
      kind: Deployment
      metadata:
        name: tempo-operator-controller
      spec:
        template:
          spec:
            containers:
              - name: manager
                env:
                  - name: RELATED_IMAGE_TEMPO
                    value: dhi.io/tempo:2.10.11
                  - name: RELATED_IMAGE_TEMPO_QUERY
                    value: dhi.io/tempo-query:2.10.11
```

Apply it again with `kubectl apply -k .`. After the operator restarts, it updates existing instances to the new images.
`dhi.io/tempo` runs the Tempo container, and `dhi.io/tempo-query` runs the Jaeger query plugin container that the
operator adds when you enable the Jaeger UI. The Tempo pods run in the namespace of each instance, so if they need
credentials to pull from `dhi.io`, create a service account with `imagePullSecrets` in that namespace and set its name
in the instance's `spec.serviceAccount`.

### Render manifests without a cluster

The `generate` subcommand reads a `TempoStack` from standard input and prints the Kubernetes objects the operator would
create for it. It doesn't connect to a cluster. Save the following as `tempostack.yaml`:

```yaml
apiVersion: tempo.grafana.com/v1alpha1
kind: TempoStack
metadata:
  name: simplest
  namespace: tempo
spec:
  storage:
    secret:
      name: minio-test
      type: s3
  storageSize: 1Gi
```

Pass the image for the Tempo containers with `RELATED_IMAGE_TEMPO`. Without it, the rendered containers have no image:

```bash
docker run --rm -i -e RELATED_IMAGE_TEMPO=dhi.io/tempo:2.10.11 \
  dhi.io/tempo-operator:0.25.0 generate < tempostack.yaml > tempostack-manifests.yaml
```

`tempostack-manifests.yaml` holds the objects of the stack, such as the component Deployments, the ingester StatefulSet,
Services, the Tempo ConfigMap, and NetworkPolicies. Run `docker run --rm dhi.io/tempo-operator:0.25.0 generate --help`
for the storage flags.

## Non-hardened images vs. Docker Hardened Images

- **Unchanged:** The entrypoint `/manager`, the user `65532`, and the working directory `/` match upstream, so the
  upstream release manifest works with only the image replaced.
- **Dev tags:** The `-dev` and `-fips-dev` tags run as root and include `bash` and a package manager (`apt` on Debian,
  `apk` on Alpine). A pod security context with `runAsNonRoot: true` rejects them.
- **CA certificates on Alpine:** The Debian tags ship the same CA bundle as upstream. The Alpine tags ship Alpine's
  bundle, which follows the current Mozilla root store and leaves out roots that Mozilla no longer trusts for TLS. This
  matters only when you run the operator with a kubeconfig whose cluster entry has no certificate authority, against an
  API server whose certificate chains to one of those roots. In that case the operator stops with
  `x509: certificate signed by unknown authority`. Keep verification on and add the API server's CA to the kubeconfig
  with `certificate-authority-data` or `certificate-authority`, or mount a bundle that contains it at
  `/etc/ssl/certs/ca-certificates.crt`. Don't set `insecure-skip-tls-verify`. The in-cluster deployment from the release
  manifest uses the service account's CA and isn't affected.

## FIPS variants

- The `-fips` and `-fips-dev` tags build the operator with the Go Cryptographic Module (`GOFIPS140=v1.0.0`) and run in
  Go's default `fips140=on` mode. The operator's TLS connections use this module: to the Kubernetes API server, and on
  its webhook (`9443`) and metrics (`8443`) endpoints.
- On those endpoints, TLS clients that offer only non-approved parameters, such as only the X25519 key exchange or only
  ChaCha20-Poly1305 cipher suites, fail the handshake. Clients that also offer P-256 and AES-GCM connect normally, and
  the Kubernetes API server reaches the webhooks without any change.
- The FIPS images also include the OpenSSL FIPS provider 3.1.2 for the operating system's OpenSSL. The operator itself
  does not use OpenSSL.
- The FIPS runtime tags run as user `65532`, the same as the other runtime tags.

The Debian 13 FIPS tags are `0.25.0-fips` (runtime) and `0.25.0-fips-dev` (dev). The Alpine 3.24 FIPS tags are
`0.25.0-alpine3.24-fips` (runtime) and `0.25.0-alpine3.24-fips-dev` (dev).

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
