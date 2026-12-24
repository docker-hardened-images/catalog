## How to use this image

The standard examples use the public image. If you've mirrored the repository to your Docker Hub namespace, use your
mirrored reference instead. The FIPS Helm example requires a mirror.

For example:

- Public image: `dhi.io/victoriametrics-operator:<tag>`
- Mirrored image: `<your-namespace>/dhi-victoriametrics-operator:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

VictoriaMetrics Operator is a Kubernetes operator. It watches VictoriaMetrics custom resources such as `VMSingle`,
`VMCluster`, `VMAgent` and `VMAlert` and creates the Deployments, StatefulSets, services and configuration for them. You
normally run this image inside a Kubernetes cluster, deployed with the VictoriaMetrics Helm chart or the upstream
manifests. Upstream documentation is at https://docs.victoriametrics.com/operator/.

The tags `0`, `0.76` and the full version such as `0.76.0` are the Debian 13 runtime image. Alpine 3.24 tags carry
`-alpine3.24` or `-alpine`, for example `0-alpine3.24`. Add `-dev`, `-fips` or `-fips-dev` for the other variants, for
example `0-dev`, `0-fips` or `0-alpine3.24-fips-dev`. Pin a full version tag in production.

## Start a victoriametrics-operator image

The entrypoint is `/app`, the same as upstream, and the image sets no command. Arguments that you pass to `docker run`
are flags for the operator. Runtime tags run as user `65532` and contain no shell.

### Basic usage

Print the operator version and the list of flags:

```bash
docker run --rm dhi.io/victoriametrics-operator:0 --version
docker run --rm dhi.io/victoriametrics-operator:0 --help
```

The operator is also configured through environment variables, such as `WATCH_NAMESPACE` and the `VM_*` variables that
set the default images for the components it deploys. Print these configuration variables with their default values:

```bash
docker run --rm dhi.io/victoriametrics-operator:0 --printDefaults --printFormat list
```

The list covers the operator's configuration settings only. Variables that the operator reads elsewhere, such as
`KUBECONFIG` in the next section, aren't listed.

### Ports and probes

The operator serves Prometheus metrics on port `8080` at `/metrics` and health checks on port `8081` at `/health` and
`/ready`. With `--webhook.enable` it also serves the validation webhook on port `9443`. The pprof debug server listens
on port `8435` by default; pass `--pprof-addr=` to turn it off. `--metrics-bind-address`, `--health-probe-bind-address`,
`--webhook.port` and `--pprof-addr` change these listeners.

### Running outside a cluster

Before running the operator from your machine, have a cluster administrator install the CRDs and RBAC from the upstream
release that matches your image tag. For DHI `0.76.0`, use upstream `v0.76.0`. This example uses `yq` v4 to apply only
the namespace, CRDs, service account, roles and bindings from the no-webhook manifest:

```bash
curl -fsSL https://github.com/VictoriaMetrics/operator/releases/download/v0.76.0/install-no-webhook.yaml \
  | yq 'select(.kind | test("^(Namespace|CustomResourceDefinition|ServiceAccount|Role|RoleBinding|ClusterRole|ClusterRoleBinding)$"))' \
  | kubectl apply --server-side -f -
```

Wait for the CRDs to be established. The upstream bindings grant the operator's permissions to the `vm-operator` service
account in the `vm` namespace. Use that identity in your kubeconfig, or have the administrator bind the upstream
operator roles to the identity your kubeconfig uses. Before starting Docker, make sure no in-cluster operator is
managing the same resources.

The operator has no `--kubeconfig` flag. Mount the kubeconfig and point the `KUBECONFIG` environment variable at it:

```bash
docker run --rm -v "$PWD/kubeconfig:/kubeconfig:ro" -e KUBECONFIG=/kubeconfig \
  dhi.io/victoriametrics-operator:0.76.0
```

The kubeconfig file must be readable by user `65532`, and its API server address must be reachable from inside the
container. The image ships no kubeconfig exec credential plugins, such as cloud provider CLIs or `kubelogin`, so use a
kubeconfig whose credentials work without one, for example a service account token or a client certificate. Without a
kubeconfig or an in-cluster service account, the operator exits with `unable to get kubeconfig`.

## Common victoriametrics-operator use cases

### Supported platforms

The images are published for `linux/amd64` and `linux/arm64`. Upstream also publishes `linux/ppc64le` and `linux/s390x`.
If your cluster has nodes of other architectures, restrict the operator to `amd64` and `arm64` nodes before you switch
to this image. Both deployment routes below show how.

### Deploy with the VictoriaMetrics Helm chart

The `victoria-metrics-operator` chart installs the CRDs, RBAC, the operator Deployment and the validation webhook. These
steps use chart `0.69.0`, which ships operator `v0.76.0`.

1. Create the namespace and a pull secret for `dhi.io`.

   ```bash
   kubectl create namespace vm
   kubectl -n vm create secret docker-registry dhi-pull-secret \
     --docker-server=dhi.io --docker-username=<username> --docker-password=<token>
   ```

1. Write a values file that limits the operator to the architectures this image is published for. The chart sets no node
   affinity by default, so without it the pod can be scheduled on any node.

   ```bash
   cat > arch-affinity.yaml <<'EOF'
   affinity:
     nodeAffinity:
       requiredDuringSchedulingIgnoredDuringExecution:
         nodeSelectorTerms:
           - matchExpressions:
               - key: kubernetes.io/arch
                 operator: In
                 values: [amd64, arm64]
   EOF
   ```

1. Install the chart with this image.

   ```bash
   helm repo add vm https://victoriametrics.github.io/helm-charts/
   helm repo update
   helm install vmoperator vm/victoria-metrics-operator --version 0.69.0 --namespace vm \
     --set image.registry=dhi.io \
     --set image.repository=victoriametrics-operator \
     --set-string image.tag=0.76.0-debian13 \
     --set 'imagePullSecrets[0].name=dhi-pull-secret' \
     --set podSecurityContext.runAsUser=65532 \
     --set podSecurityContext.fsGroup=65532 \
     -f arch-affinity.yaml
   kubectl -n vm rollout status deployment/vmoperator-victoria-metrics-operator
   ```

Pin `image.tag` to the operator version that matches the chart. Without it, the chart uses `v0.76.0`, but DHI tags have
no `v` prefix. The chart defaults to UID `1000`; use `65532` to match the image. Keep the chart's other security
defaults and use runtime tags in the cluster; `-dev` tags run as root by default.

#### Deploy the FIPS image with Helm

FIPS variants require a Docker Hardened Images Select or Enterprise subscription. In Docker Hub, select your
organization in **My Hub**, open **Hardened Images** > **Catalog**, and select `victoriametrics-operator`. Choose **Use
this image** > **Mirror repository**, then follow the
[mirroring steps](https://docs.docker.com/dhi/how-to/mirror/#mirror-a-dhi-repository-to-your-organization) and wait for
`0.76.0-debian13-fips` to appear in your organization's `dhi-victoriametrics-operator` repository.

Use this install in place of the standard Helm install; both use the same release name. Set up the chart repository and
`arch-affinity.yaml` as above, and create the `vm` namespace if it doesn't already exist
(`kubectl create namespace vm`). Set `DOCKERHUB_NAMESPACE` to your organization namespace and `DOCKERHUB_USER` and
`DOCKERHUB_TOKEN` to Docker Hub credentials with pull access to the mirror. The `dhi.io` secret from the standard
example cannot authenticate pulls from Docker Hub.

```bash
kubectl -n vm create secret docker-registry dockerhub-pull-secret \
  --docker-server=https://index.docker.io/v1/ \
  --docker-username="$DOCKERHUB_USER" --docker-password="$DOCKERHUB_TOKEN"

helm install vmoperator vm/victoria-metrics-operator --version 0.69.0 --namespace vm \
  --set image.registry=docker.io \
  --set-string image.repository="${DOCKERHUB_NAMESPACE}/dhi-victoriametrics-operator" \
  --set-string image.tag=0.76.0-debian13-fips \
  --set 'imagePullSecrets[0].name=dockerhub-pull-secret' \
  --set podSecurityContext.runAsUser=65532 \
  --set podSecurityContext.fsGroup=65532 \
  -f arch-affinity.yaml
kubectl -n vm rollout status deployment/vmoperator-victoria-metrics-operator
```

### Deploy with the upstream manifests

The upstream release publishes `install-no-webhook.yaml`, which creates the `vm` namespace, the CRDs, RBAC and the
`vm-operator` Deployment. Its node affinity allows `amd64`, `arm64`, `ppc64le` and `s390x` nodes. Apply it, limit the
Deployment to `amd64` and `arm64` nodes, then switch it to this image:

```bash
kubectl apply -f https://github.com/VictoriaMetrics/operator/releases/download/v0.76.0/install-no-webhook.yaml
kubectl -n vm create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<token>
kubectl -n vm patch serviceaccount vm-operator -p '{"imagePullSecrets":[{"name":"dhi-pull-secret"}]}'
kubectl -n vm patch deployment vm-operator -p '{"spec":{"template":{"spec":{"affinity":{"nodeAffinity":{"requiredDuringSchedulingIgnoredDuringExecution":{"nodeSelectorTerms":[{"matchExpressions":[{"key":"kubernetes.io/arch","operator":"In","values":["amd64","arm64"]},{"key":"kubernetes.io/os","operator":"In","values":["linux"]}]}]}}}}}}}'
kubectl -n vm set image deployment/vm-operator manager=dhi.io/victoriametrics-operator:0.76.0-debian13
kubectl -n vm rollout status deployment/vm-operator
```

The patch replaces the manifest's node selector term and keeps its `linux` requirement. The manifest sets `runAsNonRoot`
and doesn't set a user, so the pod runs as the image's user `65532`.

### Images the operator deploys

This image changes only the operator. The components it creates keep the upstream defaults, such as
`victoriametrics/vmagent` and `victoriametrics/victoria-metrics`, with the config-reloader sidecar from
`victoriametrics/operator:config-reloader-v0.76.0`. To use other images, set `spec.image` on a custom resource, or set
the operator's `VM_*` image variables (listed by `--printDefaults`), for example `VM_VMAGENTDEFAULT_IMAGE`,
`VM_VMAGENTDEFAULT_VERSION` and `VM_CONFIG_RELOADER_IMAGE`. With the Helm chart, pass them in `env`, or use
`configReloader.image` for the config reloader. See
[environment variables](https://docs.victoriametrics.com/operator/configuration/#environment-variables) in the upstream
documentation.

## Non-hardened images vs. Docker Hardened Images

- **User:** Runtime and FIPS runtime tags run as user `65532`, the same UID as upstream. The `-dev` tags run as root.

- **Shell:** Like upstream, which is built from `scratch`, the runtime tags have no shell. The `-dev` tags add `bash`,
  coreutils, findutils and the package manager (`apk` on Alpine, `apt` on Debian) for debugging and multi-stage builds.
  The entrypoint stays `/app`, so pass `--entrypoint bash` to get a shell:

  ```bash
  docker run --rm -it --entrypoint bash dhi.io/victoriametrics-operator:0-dev
  ```

- **Binary path:** `/app` is a symlink to `/usr/bin/victoriametrics-operator`, which is also on `PATH` as
  `victoriametrics-operator`.

- **Base:** The image is built on Debian 13 or Alpine 3.24 and includes CA certificates and time zone data.

## FIPS variants

- The `-fips` and `-fips-dev` tags build the operator with the Go Cryptographic Module (FIPS 140-3), with `fips140=on`
  as the default runtime setting. They also include the OpenSSL FIPS provider.
- On FIPS tags `--version` ends in `-fips`, for example `v0.76.0-fips`. The operator derives its default config-reloader
  image from that version, so it deploys the upstream FIPS config reloader,
  `victoriametrics/operator:config-reloader-v0.76.0-fips`, the same as the upstream FIPS operator. Set
  `VM_CONFIG_RELOADER_IMAGE` to use a different image. The other components keep their non-FIPS upstream defaults unless
  you set their images.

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
