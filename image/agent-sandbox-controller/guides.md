## How to use this image

The standard examples use the public image. If you've mirrored the repository, update those commands to reference your
mirror. FIPS tags must be pulled from an entitled mirror.

For example:

- Public image: `dhi.io/agent-sandbox-controller:<tag>`
- Mirrored image: `<your-namespace>/dhi-agent-sandbox-controller:<tag>`

For the public-image examples, first run `docker login dhi.io`.

The Agent Sandbox Controller reconciles `Sandbox` resources (`agents.x-k8s.io/v1beta1`) through the Kubernetes API and,
with `--extensions`, `SandboxTemplate`, `SandboxClaim` and `SandboxWarmPool` resources. This image replaces
`registry.k8s.io/agent-sandbox/agent-sandbox-controller`. Concepts, APIs and configuration are documented at
https://agent-sandbox.sigs.k8s.io.

The Debian 13 runtime tag is `dhi.io/agent-sandbox-controller:1.0.15` (also `1.0.15-debian13`). The Alpine 3.24 runtime
tag is `dhi.io/agent-sandbox-controller:1.0.15-alpine3.24`. Append `-dev`, `-fips` or `-fips-dev` for the other
variants, for example `1.0.15-fips` or `1.0.15-alpine3.24-dev`.

## Start an Agent Sandbox Controller image

The entrypoint is `/agent-sandbox-controller`, the same path as in the upstream image, and the image sets no command.
Runtime tags run as user 65532 and contain no shell.

### Basic usage

Print the controller version:

```bash
docker run --rm dhi.io/agent-sandbox-controller:<tag> -version
```

The first line of output is `agent-sandbox-controller, version v1.0.15 (revision: ad761ce)`. Run with `--help` to list
every flag.

By default, the controller serves metrics on `--metrics-bind-address` (`:8080`) and the `/healthz` and `/readyz` probes
on `--health-probe-bind-address` (`:8081`). Leader election (`--leader-elect`) is on by default.

Inside a cluster, the controller uses its service account. To run it outside a cluster against a cluster where the Agent
Sandbox CRDs are installed, mount a kubeconfig that user 65532 can read, and turn off leader election, which needs an
in-cluster namespace unless you set `--leader-election-namespace`:

```bash
docker run --rm --network host \
  -v "$PWD/kubeconfig:/home/nonroot/kubeconfig:ro" \
  dhi.io/agent-sandbox-controller:<tag> \
  --kubeconfig /home/nonroot/kubeconfig --leader-elect=false
```

### Install with the upstream Helm chart

Upstream ships its Helm chart in the `helm/` directory of the
[agent-sandbox repository](https://github.com/kubernetes-sigs/agent-sandbox/tree/v1.0.15/helm), not in a chart
repository, so install it from a checkout of the release tag. Chart `0.1.9` installs the CRDs from `helm/crds` and the
controller Deployment. The [v1.0.15 release](https://github.com/kubernetes-sigs/agent-sandbox/releases/tag/v1.0.15) also
provides matching `sandbox.yaml` and `sandbox-with-extensions.yaml` installation manifests for deployments without Helm.
To use this image with Helm, set `image.repository` and `image.tag`. The tag is required. DHI tags have no `v` prefix:
upstream's `v1.0.15` is `1.0.15` here.

Clone the chart, then create the namespace and an image pull secret for `dhi.io`:

```bash
git clone --depth 1 --branch v1.0.15 https://github.com/kubernetes-sigs/agent-sandbox.git
kubectl create namespace agent-sandbox-system
kubectl -n agent-sandbox-system create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<access-token>
```

Save the following values as `dhi-values.yaml`. Quote the tag so that YAML doesn't read a tag such as `1.0` as a number:

```yaml
image:
  repository: dhi.io/agent-sandbox-controller
  tag: "<tag>"
imagePullSecrets:
  - name: dhi-pull-secret
podSecurityContext:
  runAsNonRoot: true
  runAsUser: 65532
  runAsGroup: 65532
  seccompProfile:
    type: RuntimeDefault
containerSecurityContext:
  allowPrivilegeEscalation: false
  readOnlyRootFilesystem: true
  capabilities:
    drop:
      - ALL
```

Install the chart. `namespace.create=false` tells the chart to use the namespace you created for the pull secret:

```bash
helm install agent-sandbox ./agent-sandbox/helm \
  --namespace agent-sandbox-system \
  --set namespace.create=false \
  -f dhi-values.yaml
kubectl -n agent-sandbox-system rollout status deployment/agent-sandbox-controller
```

The chart sets no security context unless you provide one. Runtime tags run as the numeric user 65532, so
`runAsNonRoot: true` passes the kubelet's check, and `runAsUser` and `runAsGroup` match the image's user and group. The
controller writes nothing to its filesystem, so `readOnlyRootFilesystem: true` works.

To check the probes, forward the health port in one terminal:

```bash
kubectl -n agent-sandbox-system port-forward deployment/agent-sandbox-controller 8081:8081
```

Then, in another terminal, request the liveness endpoint. It returns `ok`:

```bash
curl http://localhost:8081/healthz
```

The controller watches all namespaces by default. To limit it to specific namespaces, pass `--namespace` with a
comma-separated list (or set `WATCH_NAMESPACE` if the flag is empty). With Helm, set `controller.watchNamespace`. The
chart then omits its cluster-wide role and binding. Provide workload roles and bindings in the watched namespaces. If
leader election is enabled, also grant its permissions in the controller namespace or in
`controller.leaderElectionNamespace` if set.

### Dev tags and runAsNonRoot

Dev tags run as root (user 0), and they add `bash`, coreutils, findutils and the package manager (`apt` on Debian, `apk`
on Alpine). This means they aren't compatible with `runAsNonRoot`. With `runAsNonRoot: true` and no `runAsUser`, as in
the chart's commented example, the kubelet refuses to start a dev tag: the pod stays in `CreateContainerConfigError`
with the event `container has runAsNonRoot and image will run as root`. If you set `runAsUser: 65532`, as
`dhi-values.yaml` does, the container starts as that user instead of root. Deploy the controller with a runtime tag. Use
dev tags as a build stage, or to get a shell next to the controller binary:

```bash
docker run --rm -it --entrypoint bash dhi.io/agent-sandbox-controller:1.0.15-dev
```

## Common Agent Sandbox Controller use cases

### Create a Sandbox

When the controller is running, create a `Sandbox` that runs your agent image:

```yaml
apiVersion: agents.x-k8s.io/v1beta1
kind: Sandbox
metadata:
  name: my-sandbox
spec:
  podTemplate:
    spec:
      containers:
        - name: my-container
          image: <your-agent-image>
```

Save it as `sandbox.yaml`, apply it, and check its status:

```bash
kubectl apply -f sandbox.yaml
kubectl get sandbox my-sandbox
```

The controller creates a pod named `my-sandbox`. A running pod isn't enough for the `READY` column to show `True`: the
pod must also pass its readiness checks and have an IP address, and if the Sandbox has a Service, that Service must
exist. Until then, `READY` stays `False` with a message such as `Pod is Running but not Ready`. To block until the
Sandbox is ready:

```bash
kubectl wait --for=condition=Ready sandbox/my-sandbox --timeout=60s
```

Starting with [v1.0.14](https://github.com/kubernetes-sigs/agent-sandbox/releases/tag/v1.0.14), the controller matches a
Sandbox's Service to its Pod with the `agents.x-k8s.io/sandbox-uid` label. If your automation reads `status.selector`,
parse it as a Kubernetes label selector rather than assuming it contains a single requirement.

For a `Sandbox` or `SandboxTemplate` that uses `volumeClaimTemplates`, set
`spec.persistentVolumeClaimRetentionPolicy.whenDeleted` to `Retain` to keep its persistent volume claims after Sandbox
deletion. The default is `Delete`.

### Enable the extensions

The `SandboxTemplate`, `SandboxClaim` and `SandboxWarmPool` controllers run only with `--extensions`. The chart installs
their CRDs either way. To turn the controllers on, set `controller.extensions`:

```bash
helm upgrade agent-sandbox ./agent-sandbox/helm \
  --namespace agent-sandbox-system \
  --set namespace.create=false \
  -f dhi-values.yaml \
  --set controller.extensions=true
```

### Serve metrics over HTTPS and run the FIPS variant

With `--metrics-secure-serving`, the metrics endpoint is served over HTTPS with a TLS certificate that the controller
generates at startup. To serve your own certificate instead, pass `--metrics-cert-dir` with a directory that contains
both `tls.crt` and the matching `tls.key`, readable by UID 65532, and mount it read-only. If either file is missing, the
controller exits at startup with `metrics cert not found` or `metrics key not found`. The chart has no value for extra
volumes, so you have to add that mount to the Deployment yourself, for example from a Kubernetes TLS Secret, which
stores exactly those two keys. HTTPS metrics still listen on `--metrics-bind-address` (`:8080` by default), so the
chart's Service continues to reach them. Pass these flags through `controller.extraArgs`, for example
`--set 'controller.extraArgs={--metrics-secure-serving}'`.

To run a FIPS variant, [mirror the repository](https://docs.docker.com/dhi/how-to/mirror/) using a subscription with
[FIPS access](https://docs.docker.com/dhi/explore/security-concepts/fips/). For a Docker Hub mirror, create a pull
Secret in the controller namespace. Set `MIRROR_USERNAME` and `MIRROR_ACCESS_TOKEN` to Docker Hub credentials that can
read the mirrored repository:

```bash
kubectl -n agent-sandbox-system create secret docker-registry dhi-fips-pull-secret \
  --docker-server=https://index.docker.io/v1/ \
  --docker-username="$MIRROR_USERNAME" --docker-password="$MIRROR_ACCESS_TOKEN"
```

Save these overrides as `dhi-fips-values.yaml`, replacing `<your-namespace>` with the Docker Hub namespace that owns the
mirror. Use `1.0.15-alpine3.24-fips` for Alpine 3.24 instead of the Debian 13 tag shown here.

```yaml
image:
  repository: docker.io/<your-namespace>/dhi-agent-sandbox-controller
  tag: "1.0.15-fips"
imagePullSecrets:
  - name: dhi-fips-pull-secret
controller:
  extraArgs:
    - --metrics-secure-serving
```

Use the FIPS values after `dhi-values.yaml` to select the mirror image and pull Secret and enable HTTPS metrics:

```bash
helm upgrade --install agent-sandbox ./agent-sandbox/helm \
  --namespace agent-sandbox-system --set namespace.create=false \
  -f dhi-values.yaml -f dhi-fips-values.yaml
kubectl -n agent-sandbox-system rollout status deployment/agent-sandbox-controller
```

The FIPS variants use the Go Cryptographic Module in FIPS mode and include the OpenSSL FIPS provider. The HTTPS metrics
endpoint rejects a TLS client that offers only ChaCha20-Poly1305.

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
