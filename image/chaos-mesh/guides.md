## How to use this image

The quickstart uses the public image. If you've mirrored the repository for your own use (for example, to your Docker
Hub namespace), update your commands to reference the mirror. The FIPS example uses a mirrored image.

For example:

- Public image: `dhi.io/chaos-mesh:<tag>`
- Mirrored image: `<your-namespace>/dhi-chaos-mesh:<tag>`

Before running the local `docker run` examples, authenticate with `docker login dhi.io`.

This image contains `chaos-controller-manager`, the Chaos Mesh controller and admission webhooks for the
`chaos-mesh.org` custom resources. It is meant to run inside a Kubernetes cluster, deployed by the upstream Chaos Mesh
Helm chart. The controller reads its configuration from environment variables that the chart sets. Its only flags are
`-kubeconfig` and `-version`. As in the upstream image, the image has no entrypoint, so a `docker run` command replaces
the default command and names the controller first. To check the version:

```bash
$ docker run --rm dhi.io/chaos-mesh:2.8.10-debian13 /usr/local/bin/chaos-controller-manager -version
```

Run with no arguments, the image starts the controller, which exits when it finds neither in-cluster credentials nor a
kubeconfig.

## Install Chaos Mesh with the upstream Helm chart

You need Helm, `kubectl` access to the cluster, and a Kubernetes version that the Chaos Mesh line supports:

| Chaos Mesh line | Kubernetes versions | Chart version | Example image tag |
| :-------------- | :------------------ | :------------ | :---------------- |
| 2.8             | 1.35 to 1.37        | `2.8.10`      | `2.8.10-debian13` |
| 2.7             | 1.26 to 1.28        | `2.7.4`       | `2.7.4-debian13`  |

Upstream ships only security fixes for 2.7. Use the chart version that matches the image version.

The chart builds the controller image reference from `controllerManager.image.registry` (or `images.registry`, default
`cr.chaos-mesh.dev`), `controllerManager.image.repository` (default `chaos-mesh/chaos-mesh`), and
`controllerManager.image.tag` (or `images.tag`, default `v2.8.10`). Set all three `controllerManager.image` values. Do
not change `images.registry` or `images.tag`, because they also select the chaos-daemon, dashboard, and DNS server
images.

Before installing, create the namespace and a pull secret for `dhi.io`. A local `docker login` does not give Kubernetes
nodes credentials. Set `DOCKER_USERNAME` and `DOCKER_PAT` to your Docker username and a personal access token with pull
access. See [Docker's Kubernetes authentication guide](https://docs.docker.com/dhi/how-to/use/#use-with-kubernetes). If
the namespace and a pull secret for this registry already exist, skip their creation and use the existing secret name in
the Helm command. If the nodes already have registry credentials configured, omit the pull-secret setting.

```bash
$ kubectl create namespace chaos-mesh
$ kubectl --namespace chaos-mesh create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io --docker-username="$DOCKER_USERNAME" --docker-password="$DOCKER_PAT"
$ helm repo add chaos-mesh https://charts.chaos-mesh.org
$ helm install chaos-mesh chaos-mesh/chaos-mesh \
  --version 2.8.10 \
  --namespace chaos-mesh \
  --set 'imagePullSecrets[0].name=dhi-pull-secret' \
  --set controllerManager.image.registry=dhi.io \
  --set controllerManager.image.repository=chaos-mesh \
  --set controllerManager.image.tag=2.8.10-debian13 \
  --set controllerManager.securityContext.runAsNonRoot=true \
  --set chaosDaemon.runtime=containerd \
  --set chaosDaemon.socketPath=/run/containerd/containerd.sock
$ kubectl --namespace chaos-mesh rollout status deployment/chaos-controller-manager --timeout=5m
```

For the 2.7 line, use `--version 2.7.4` and `controllerManager.image.tag=2.7.4-debian13`.

The chart applies `imagePullSecrets` to all of its pods. If you're installing from a private mirror, use a secret for
that registry and set `controllerManager.image.registry` and `controllerManager.image.repository` to the mirror.

`chaosDaemon.runtime` and `chaosDaemon.socketPath` tell chaos-daemon which container runtime socket to use on the nodes.
The example uses containerd at its default socket path. For Docker, CRI-O, or a different socket path, see the
[Chaos Mesh installation docs](https://chaos-mesh.org/docs/production-installation-using-helm/).

### Components this image does not replace

The chart also deploys chaos-daemon (a DaemonSet that injects network, stress, I/O, and other node-level faults), the
Chaos Dashboard, and the Chaos DNS server. Those keep the upstream images from `cr.chaos-mesh.dev`, so cluster nodes
must be able to pull from that registry. Set `dashboard.create=false` or `dnsServer.create=false` if you do not use
them. The chart always deploys chaos-daemon.

### Ports

- `10250/tcp`: admission webhooks (HTTPS). The chart sets `WEBHOOK_PORT` to 10250; the binary default is 9443.
- `10080/tcp`: Prometheus metrics on `/metrics`.
- `10081/tcp`: Go pprof, served because the chart's `enableProfiling` value defaults to `true`. Set
  `enableProfiling=false` to turn it off.

## Run a chaos experiment

The following `PodChaos` resource kills one pod labeled `app=web` in the `default` namespace. Change the selector to
match a workload in your cluster. Pod kill uses the Kubernetes API only; network, stress, and other node-level faults
also need chaos-daemon.

```yaml
apiVersion: chaos-mesh.org/v1alpha1
kind: PodChaos
metadata:
  name: pod-kill-demo
  namespace: default
spec:
  action: pod-kill
  mode: one
  selector:
    namespaces:
      - default
    labelSelectors:
      app: web
```

Apply it, then check the events. An `Applied` event names the pod that was killed. The resource lives in the namespace
its manifest sets, so `describe` names that namespace. If you change `metadata.namespace`, use the same namespace here.

```bash
$ kubectl apply -f pod-kill.yaml
$ kubectl --namespace default describe podchaos pod-kill-demo
$ kubectl delete -f pod-kill.yaml
```

## Select a FIPS or dev variant

The variants for each distribution are listed below. Use the `2.7.4` tags for the 2.7 line.

| Variant  | Debian 13 tag              | Alpine 3.24 tag              |
| :------- | :------------------------- | :--------------------------- |
| Runtime  | `2.8.10-debian13`          | `2.8.10-alpine3.24`          |
| FIPS     | `2.8.10-debian13-fips`     | `2.8.10-alpine3.24-fips`     |
| Dev      | `2.8.10-debian13-dev`      | `2.8.10-alpine3.24-dev`      |
| FIPS dev | `2.8.10-debian13-fips-dev` | `2.8.10-alpine3.24-fips-dev` |

In the `-fips` variants, the controller's own cryptography, including TLS for the webhook server and for its connections
to the Kubernetes API server and chaos-daemon, uses the Go Cryptographic Module, which is compiled into the binary and
enabled by default. No extra environment variable is needed.

To deploy a [FIPS variant](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant), use a DHI
Select or Enterprise subscription to [mirror the repository](https://docs.docker.com/dhi/how-to/mirror/). The following
command switches an installed release to the Debian 13 FIPS variant in a Docker Hub mirror. Replace `your-namespace`
with your Docker Hub namespace. Create a `docker-registry` secret named `mirror-pull-secret` in the `chaos-mesh`
namespace using credentials for the mirror. For a fresh installation, use that secret and substitute the image settings
below in the `helm install` command above.

```bash
$ helm upgrade chaos-mesh chaos-mesh/chaos-mesh \
  --version 2.8.10 \
  --namespace chaos-mesh \
  --reuse-values \
  --set controllerManager.image.registry=docker.io \
  --set controllerManager.image.repository=your-namespace/dhi-chaos-mesh \
  --set controllerManager.image.tag=2.8.10-debian13-fips \
  --set 'imagePullSecrets[0].name=mirror-pull-secret'
```

The `-dev` variants run as root and include `bash` and a package manager (`apt` on Debian, `apk` on Alpine). Use them
for debugging. Kubernetes refuses to start them while `controllerManager.securityContext.runAsNonRoot` is `true`. To
open a shell in a dev variant:

```bash
$ docker run --rm -it dhi.io/chaos-mesh:2.8.10-debian13-dev bash
```

## Non-hardened images vs. Docker Hardened Images

These differences from the upstream `ghcr.io/chaos-mesh/chaos-mesh` image affect deployment:

- Default command: neither image has an entrypoint. Upstream's default command is `/bin/sh`; this image's is
  `/usr/local/bin/chaos-controller-manager`, the path upstream's chart sets as the container `command:`, so chart
  deployments run unchanged. A command passed to `docker run`, such as
  `/usr/local/bin/chaos-controller-manager -version`, replaces the default as it does upstream, and a bare `docker run`
  starts the controller instead of a shell. For a shell, use a dev variant with `bash` as the command, or Docker Debug.
- User: the runtime and FIPS variants run as UID 65532 instead of root. `runAsNonRoot: true` works, as in the install
  example, and no `runAsUser: 0` override is needed. If you set `runAsUser`, use 65532.
- Shell and package manager: the runtime variants include neither, while upstream includes BusyBox and `apk`. Use the
  dev variants when you need them.
- Read-only root filesystem: the chart does not set `readOnlyRootFilesystem` for the controller. If you enforce it
  another way, for example with a Helm post-renderer or an admission policy, also mount an `emptyDir` volume at `/tmp`.
  When it reconciles a `RemoteCluster` resource, the controller downloads the Chaos Mesh chart into `/tmp`.
- 2.7 `RemoteCluster` charts: the 2.7 controller carries Helm security fixes that upstream 2.7.4 lacks. They apply only
  to the chart the controller loads to reconcile a `RemoteCluster` resource, downloaded or read from
  `LOCAL_HELM_CHART_PATH`, not to the `helm` CLI you install Chaos Mesh with. The controller rejects a chart larger than
  100 MiB decompressed or containing a file larger than 5 MiB. It also rejects a `values.schema.json` whose `$ref`
  points to another file or a URL; references within the same schema, such as `#/definitions/...`, still work. Upstream
  2.7.4 accepts these charts, so a custom chart may stop reconciling after you switch images, and the controller logs
  `fail to list or install remote helm release`. Move referenced definitions into the chart's `values.schema.json`, and
  remove oversized files from the chart. The upstream 2.7.4 chart loads and validates unchanged.
- 2.7 control server: the 2.7 image does not include the chaosctl control server, the code behind CVE-2025-59358,
  CVE-2025-59359, CVE-2025-59360, and CVE-2025-59361. Chaos Mesh 2.8 does not have it either. If you set the 2.7 chart's
  `enableCtrlServer=true`, the chart still sets `CTRL_ADDR` and declares port 10082, but nothing listens on it, so
  `chaosctl` cannot connect. Leave `enableCtrlServer` at its default, `false`.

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
