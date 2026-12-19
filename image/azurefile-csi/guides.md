## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/azurefile-csi:<tag>`
- Mirrored image: `<your-namespace>/dhi-azurefile-csi:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

### What's included in this Azure File CSI Driver image

This Docker Hardened Image packages the Azure File CSI driver from the
[azurefile-csi-driver](https://github.com/kubernetes-sigs/azurefile-csi-driver) project, the component upstream
publishes as `mcr.microsoft.com/oss/v2/kubernetes-csi/azurefile-csi`. The upstream Helm chart runs this one image in
four containers, and the image ships what each of them needs.

The driver binary, `/azurefileplugin`, is the image entry point. It serves as the CSI controller plugin in the
`csi-azurefile-controller` Deployment and as the CSI node plugin in the `csi-azurefile-node` DaemonSet. On the node it
mounts shares with `mount.cifs` and `mount.nfs`, and the controller uses `azcopy` to copy data when it clones a volume
or restores a snapshot.

The `/azurefile-proxy` directory holds the `azurefile-proxy` binary, its systemd unit, and the `init.sh` and
`install-proxy.sh` scripts. The chart's `install-azurefile-proxy` init container runs `/azurefile-proxy/init.sh`, which
installs the proxy on the host.

The image also ships `azfilesauthmanager` and `azfilesrefresh` from
[AzFilesAuthenticator](https://github.com/Azure/AzFilesAuthenticator). They let the driver mount SMB shares with a
Kerberos ticket obtained through the node's managed identity, instead of a storage account key. The driver calls
`azfilesauthmanager` for those mounts, and the chart runs `azfilesrefresh` as a node sidecar that renews the tickets.
The chart enables both by default (`node.enableManagedIdentityAuth=true`).

The sig-storage sidecars (`csi-provisioner`, `csi-snapshotter`, `csi-resizer`, `livenessprobe` and
`csi-node-driver-registrar`) are separate images and are not part of this image.

### Choose a tag

Tags combine a driver release line, a base distribution and a variant:

- Release lines: `1.35` ships driver v1.35.11 and `1.34` ships driver v1.34.11. The bare `1` tag follows the newest
  line.
- Distributions: tags without a distribution suffix, and tags with `-debian` or `-debian13`, are Debian 13. Alpine 3.24
  tags always carry `-alpine` or `-alpine3.24`, for example `1.35-alpine`.
- Variants: no suffix is the runtime image. Add `-dev`, `-fips` or `-fips-dev` for the other variants, for example
  `1.35-fips` or `1.34-alpine-fips`.

Use an image line that matches the version of the Helm chart you deploy.

## Start an Azure File CSI Driver image

The driver is designed to run inside a Kubernetes cluster on Azure, using the cluster's cloud provider configuration.
Outside a cluster, you can check the build information of the driver:

```bash
$ docker run --rm dhi.io/azurefile-csi:<tag> --version
```

You can also start the driver with its CSI endpoint on a TCP port and no Kubernetes client, which upstream uses for
debugging the gRPC interface:

```bash
$ docker run -d --name azurefile-csi -p 10000:10000 dhi.io/azurefile-csi:<tag> \
    --endpoint=tcp://0.0.0.0:10000 --nodeid=test-node --kubeconfig=no-need-kubeconfig
$ docker logs azurefile-csi
$ docker rm -f azurefile-csi
```

## Common Azure File CSI Driver use cases

### Deploy with the upstream Helm chart

Each upstream release tag ships its packaged chart under `charts/v<version>/`. Install the chart whose version matches
the driver version of the image, for example `1.35.11` for the `1.35` line or `1.34.11` for the `1.34` line, and point
its `azurefile` image at the hardened image. The chart uses `image.azurefile.repository` as given when it does not start
with `/`:

```bash
$ helm install azurefile-csi-driver \
    https://raw.githubusercontent.com/kubernetes-sigs/azurefile-csi-driver/v<version>/charts/v<version>/azurefile-csi-driver-<version>.tgz \
    --namespace kube-system \
    --set image.azurefile.repository=dhi.io/azurefile-csi \
    --set image.azurefile.tag=<tag> \
    --set windows.enabled=false \
    --set controller.strategyType=Recreate \
    --set controller.replicas=<replicas> \
    --set 'imagePullSecrets[0].name=<pull-secret>'
```

The hardened images are Linux-only. The chart enables its Windows node DaemonSet by default, and that DaemonSet would
pull a `-windows-hp` tag that doesn't exist for this image, so `windows.enabled=false` turns it off.

The chart runs the controller on the host network, so two controller pods can't share a node because their host port
(`29614`, the metrics port) conflicts. By default the chart runs two controller replicas and uses a `RollingUpdate`
strategy, which starts each replacement pod before it stops an old one. The patch in the next section replaces the
controller pods, so a rolling update needs one more eligible Linux node than there are replicas. Otherwise the
replacement stays `Pending` with `didn't have free ports for the requested pod ports`.
`controller.strategyType=Recreate` stops the old pods first. Set `<replicas>` to at most the number of Linux nodes that
can run the controller: `1` on a single-node cluster, or `2`, the chart's default, when two or more nodes are available.

Then run the driver containers as root, as described in the next section.

### Run the driver containers as root

The runtime and FIPS images run as the nonroot user (uid 65532) by default. The upstream image runs as root, and the
upstream chart relies on that: it sets no `runAsUser`, and it has no values for a per-container security context. All
four containers that run this image need root:

- The node plugin (`azurefile`) mounts shares under `/var/lib/kubelet`.
- The init container (`install-azurefile-proxy`) writes to the host's `/usr` and `/etc`.
- The `azfilesrefresh` sidecar writes Kerberos ticket caches and `/var/log`.
- The controller plugin (`azurefile`) reads the root-only cloud configuration in `/etc/kubernetes/azure.json` and writes
  `azcopy` job files under `/root/.azcopy`.

After installing the chart, set `runAsUser: 0` and `runAsNonRoot: false` on those containers. The patches leave the node
containers' `privileged: true` and the sidecars as the chart renders them:

```bash
$ kubectl -n kube-system patch daemonset csi-azurefile-node --patch \
    '{"spec":{"template":{"spec":{"initContainers":[{"name":"install-azurefile-proxy","securityContext":{"runAsUser":0,"runAsNonRoot":false}}],"containers":[{"name":"azfilesrefresh","securityContext":{"runAsUser":0,"runAsNonRoot":false}},{"name":"azurefile","securityContext":{"runAsUser":0,"runAsNonRoot":false}}]}}}}'
$ kubectl -n kube-system patch deployment csi-azurefile-controller --patch \
    '{"spec":{"template":{"spec":{"containers":[{"name":"azurefile","securityContext":{"runAsUser":0,"runAsNonRoot":false}}]}}}}'
```

If you install with `node.enableManagedIdentityAuth=false`, the chart renders no `azfilesrefresh` container. Remove the
`azfilesrefresh` entry from the DaemonSet patch, because the patch would otherwise add a container without an image.

The patches roll out new pods. Wait until both rollouts finish, then list the pods:

```bash
$ kubectl -n kube-system rollout status daemonset/csi-azurefile-node --timeout=5m
$ kubectl -n kube-system rollout status deployment/csi-azurefile-controller --timeout=5m
$ kubectl -n kube-system get pods -l app=csi-azurefile-node
$ kubectl -n kube-system get pods -l app=csi-azurefile-controller
```

Each `rollout status` command exits nonzero if its pods aren't ready within the timeout. In that case, run
`kubectl -n kube-system describe pods` with the same label to see the scheduling or container error.

For the cloud provider configuration, workload identity, storage classes and the full installation flow, refer to the
upstream documentation at https://github.com/kubernetes-sigs/azurefile-csi-driver.

## FIPS variant

The FIPS variants (`-fips` and `-fips-dev` tags) route the cryptography performed in the container through FIPS 140
modules:

- The driver, `azurefile-proxy` and `azcopy` use Go's native FIPS 140 module, selected at build time. They run in Go's
  default FIPS mode (`fips140=on`), not the strict `fips140=only` mode.
- The Python runtime of `azfilesauthmanager` and `azfilesrefresh` (`ssl`, `hashlib` and the `cryptography` package) and
  the libcurl request that fetches the Kerberos ticket use OpenSSL with the OpenSSL FIPS provider.

Kerberos SMB authentication is done by the node kernel and the host's cifs.upcall. The image's krb5 library only stores
the service ticket and performs no Kerberos cryptography.

FIPS tags require a
[Docker Hardened Images Select or Enterprise subscription with FIPS access](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant).
[Mirror the repository](https://docs.docker.com/dhi/how-to/mirror/) into your organization's Docker Hub namespace and
wait for the FIPS tag to appear. For local Docker checks, run `docker login` with credentials that can pull from the
mirror and use its FIPS image reference. In the Helm install command above, set
`image.azurefile.repository=YOUR_NAMESPACE/dhi-azurefile-csi` and select a matching FIPS tag with `image.azurefile.tag`,
such as `1.35.11-debian13-fips` with chart version `1.35.11`. Replace `YOUR_NAMESPACE` with your mirror's namespace and
use an `imagePullSecrets[0].name` from `kube-system` with credentials that can pull from the mirror. Apply the same root
override when deploying a FIPS runtime image.

## Non-hardened images vs. Docker Hardened Images

- The upstream image runs as root. The runtime and FIPS images run as the nonroot user (uid 65532), so set
  `runAsUser: 0` on the four driver containers as shown in
  [Run the driver containers as root](#run-the-driver-containers-as-root). The dev images run as root.
- The runtime images include `/bin/sh` (`dash` on Debian, BusyBox on Alpine), because the driver runs `azcopy` job
  commands through `sh -c` and the chart's init container runs the `/azurefile-proxy/init.sh` script. They have no
  `bash` and no package manager. The dev images add `bash` and `apt` (Debian) or `apk` (Alpine).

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
