## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/azure-workload-identity-webhook:<tag>`
- Mirrored image: `<your-namespace>/dhi-azure-workload-identity-webhook:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

This image packages the Azure Workload Identity mutating admission webhook. The webhook runs inside a Kubernetes cluster
and mutates pods labeled `azure.workload.identity/use: "true"`: it injects the Microsoft Entra environment variables and
a projected service account token, so Azure SDKs in the pod can get Entra tokens without stored credentials. This image
replaces `mcr.microsoft.com/oss/v2/azure/workload-identity/webhook`. The project, including cluster and Entra setup, is
documented at https://azure.github.io/azure-workload-identity/docs/.

The Debian 13 runtime tag is `dhi.io/azure-workload-identity-webhook:1.6.3`. The Alpine 3.24 runtime tag is
`dhi.io/azure-workload-identity-webhook:1.6.3-alpine3.24`.

## Start an Azure Workload Identity Webhook image

The entrypoint is `/manager`, the same path as the upstream image, and the image sets no command. Runtime tags run as
user 65532 and contain no shell.

The webhook needs a Kubernetes API server. It finds one through its in-cluster service account or, outside a cluster,
through `--kubeconfig`. Without either, it can only print its version and flags:

```bash
docker run --rm dhi.io/azure-workload-identity-webhook:<tag> --version
```

```bash
docker run --rm dhi.io/azure-workload-identity-webhook:<tag> --help
```

The webhook serves admission requests over TLS on port 9443, `/healthz` and `/readyz` on port 9440, and Prometheus
metrics at `/metrics` on port 8095. It reads its serving certificate from `/certs` (`--webhook-cert-dir`), where the
chart mounts the `azure-wi-webhook-server-cert` Secret. Unless `--disable-cert-rotation` is set, the webhook generates
and rotates the certificate in that Secret through the Kubernetes API, so the certificate mount can stay read-only.

### Install with the upstream Helm chart

The upstream chart is `workload-identity-webhook` in the `azure-workload-identity` Helm repository; the chart name is
not the image name. Create the namespace and an image pull secret for `dhi.io` first:

```bash
kubectl create namespace azure-workload-identity-system
kubectl -n azure-workload-identity-system create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<access-token>
```

Then install the chart. `azureTenantID` is required and is the ID of your Microsoft Entra tenant. The chart builds the
image reference from `image.repository` and `image.release`, and it defaults `image.release` to a `v`-prefixed upstream
tag, so set both. Pin the chart with `--version` and use an image tag from the same release, for example chart version
1.6.3 with tag `1.6.3`, so the chart and the image's proxy images match:

```bash
helm repo add azure-workload-identity https://azure.github.io/azure-workload-identity/charts
helm repo update
helm install workload-identity-webhook azure-workload-identity/workload-identity-webhook \
  --version 1.6.3 \
  --namespace azure-workload-identity-system \
  --set azureTenantID=<tenant-id> \
  --set image.repository=dhi.io/azure-workload-identity-webhook \
  --set image.release=<tag> \
  --set 'imagePullSecrets[0].name=dhi-pull-secret'
```

The chart already runs the container as user and group 65532 with a read-only root filesystem, which matches this image,
so no security context override is needed. The Deployment becomes available once both replicas pass the `/readyz` probe:

```bash
kubectl -n azure-workload-identity-system rollout status deployment/azure-wi-webhook-controller-manager
```

### Check that pods are mutated

A server-side dry run sends a pod through the webhook without creating it. Create a service account that carries the
client ID of your Entra application or managed identity:

```bash
kubectl create serviceaccount workload-identity-sa
kubectl annotate serviceaccount workload-identity-sa azure.workload.identity/client-id=<client-id>
```

Save the following as `workload-identity-test.yaml`. The `azure.workload.identity/inject-proxy-sidecar` annotation also
asks the webhook to inject its token proxy, which only applications that still request tokens from the Azure Instance
Metadata Service endpoint need:

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: workload-identity-test
  labels:
    azure.workload.identity/use: "true"
  annotations:
    azure.workload.identity/inject-proxy-sidecar: "true"
spec:
  serviceAccountName: workload-identity-sa
  containers:
    - name: app
      image: dhi.io/busybox:1
      command: ["sleep", "3600"]
```

The first command prints the variables injected into the `app` container: `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`,
`AZURE_FEDERATED_TOKEN_FILE` and `AZURE_AUTHORITY_HOST`. The second prints the image of the `azwi-proxy-init` init
container, then the image of the `azwi-proxy` sidecar. The sidecar is a native sidecar in `initContainers` on Kubernetes
1.32 and later and a regular container on earlier versions, so the query selects it by name from both lists:

```bash
kubectl apply --dry-run=server -f workload-identity-test.yaml -o jsonpath='{.spec.containers[?(@.name=="app")].env[*].name}{"\n"}'
kubectl apply --dry-run=server -f workload-identity-test.yaml -o jsonpath='{.spec.initContainers[?(@.name=="azwi-proxy-init")].image}{"\n"}{.spec.initContainers[?(@.name=="azwi-proxy")].image}{.spec.containers[?(@.name=="azwi-proxy")].image}{"\n"}'
```

### Use a FIPS variant

FIPS tags are not on `dhi.io`. They are served by a Docker Hardened Images Select or Enterprise mirror, under your own
namespace ([compliance variants](https://docs.docker.com/dhi/how-to/use/#use-compliance-and-els-variants)). Setting only
`image.release` keeps the chart on `dhi.io`, where the FIPS tag cannot be pulled, so set the mirror in both
`image.repository` and the pull secret as shown below.

Use the same registry host in `image.repository` and in the pull secret's `--docker-server`. The examples use
`docker.io`, where a short name such as `<your-namespace>/dhi-azure-workload-identity-webhook` resolves. For a mirror
hosted elsewhere, write its full host in both places, for example
`registry.example.com/<your-namespace>/dhi-azure-workload-identity-webhook` with `--docker-server=registry.example.com`.
Create the pull secret in `azure-workload-identity-system`, where the webhook runs:

```bash
kubectl create namespace azure-workload-identity-system
kubectl -n azure-workload-identity-system create secret docker-registry dhi-pull-secret \
  --docker-server=docker.io \
  --docker-username=<username> \
  --docker-password=<access-token>
```

Then install with the mirror repository, the FIPS release tag and the secret:

```bash
helm install workload-identity-webhook azure-workload-identity/workload-identity-webhook \
  --version 1.6.3 \
  --namespace azure-workload-identity-system \
  --set azureTenantID=<tenant-id> \
  --set image.repository=<your-namespace>/dhi-azure-workload-identity-webhook \
  --set image.release=1.6.3-fips \
  --set 'imagePullSecrets[0].name=dhi-pull-secret'
```

The command above uses the Debian 13 FIPS tag; for the Alpine 3.24 FIPS variant set
`image.release=1.6.3-alpine3.24-fips`. In FIPS variants, the webhook's own TLS, both the admission server on port 9443
and its connections to the Kubernetes API server, uses the Go Cryptographic Module. The OpenSSL FIPS provider in these
images covers OpenSSL-based tools in the image; the webhook does not use OpenSSL.

## Non-hardened images vs. Docker Hardened Images

Like the upstream image, this image sets `PROXY_IMAGE` and `PROXY_INIT_IMAGE`, which choose the proxy images the webhook
injects, to the same Microsoft images for the release: `mcr.microsoft.com/oss/v2/azure/workload-identity/proxy:v1.6.3-6`
and `mcr.microsoft.com/oss/v2/azure/workload-identity/proxy-init:v1.6.3-4`. To point them at a mirror, pass both
variables through the chart's `extraEnv`, which takes precedence over the image's values:

```bash
helm upgrade workload-identity-webhook azure-workload-identity/workload-identity-webhook \
  --version 1.6.3 \
  --namespace azure-workload-identity-system \
  --reuse-values \
  --set 'extraEnv[0].name=PROXY_IMAGE' \
  --set 'extraEnv[0].value=<registry>/azure/workload-identity/proxy:v1.6.3-6' \
  --set 'extraEnv[1].name=PROXY_INIT_IMAGE' \
  --set 'extraEnv[1].value=<registry>/azure/workload-identity/proxy-init:v1.6.3-4'
```

The webhook binary is `/usr/bin/azure-workload-identity-webhook`. Both upstream paths, `/manager` and
`/usr/bin/manager`, link to it, so manifests that run either path work unchanged.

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
