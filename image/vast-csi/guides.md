## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/vast-csi:<tag>`
- Mirrored image: `<your-namespace>/dhi-vast-csi:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

### What's included in this VAST CSI Driver image

This Docker Hardened Image packages the [VAST CSI driver](https://github.com/vast-data/vast-csi), the Python driver that
upstream publishes as `docker.io/vastdataorg/csi`. It registers with Kubernetes under the driver name
`csi.vastdata.com`. The image entry point is `/usr/lib/vast-csi/bin/python -m vast_csi` with no default command, and it
takes the same subcommands as upstream: `serve` runs the CSI controller or node plugin, `run-nfs-services` runs the NFS
client daemons sidecar, and `info` prints the driver version.

The image also carries the host tools the driver calls: the NFS client (`mount.nfs`), `rpcbind`, `rpc.statd`,
`rpc.idmapd` and `rpc.mountd` for the NFS services sidecar, `mkfs` and resize tools for ext4 and XFS block volumes,
`keyctl` for NFS mTLS client certificates, and `tlshd` for NFS over TLS. The Alpine FIPS variants don't include `tlshd`;
see [FIPS variants](#fips-variants).

The CSI sidecars that the upstream Helm chart runs next to the driver (`csi-provisioner`, `csi-attacher`,
`csi-snapshotter`, `csi-resizer` and `csi-node-driver-registrar`) are separate images and aren't part of this image.

### Choose a tag

- Release line: `2`, `2.7` and `2.7.5` ship driver v2.7.5.
- Distribution: tags without a distribution suffix, and tags with `-debian` or `-debian13`, are Debian 13. Alpine 3.24
  tags carry `-alpine` or `-alpine3.24`, for example `2.7.5-alpine`.
- Variant: no suffix is the runtime image. Add `-dev`, `-fips` or `-fips-dev` for the other variants, for example
  `2.7.5-fips` or `2.7.5-alpine-fips`.

Use the image version that matches the version of the Helm chart you deploy.

## Start a VAST CSI Driver image

The driver is designed to run inside a Kubernetes cluster and to manage volumes on a VAST cluster. Outside a cluster,
you can print the driver name and version:

```bash
$ docker run --rm dhi.io/vast-csi:<tag> info
```

The driver also has a mock mode that serves the CSI gRPC interface without a VAST cluster, which is useful to check that
the image starts and answers CSI calls. The following command starts the controller plugin in mock mode with its CSI
endpoint on TCP port 50051:

```bash
$ docker run -d --name vast-csi -p 50051:50051 \
    -e X_CSI_MOCK_VAST=true \
    -e X_CSI_MODE=controller \
    -e CSI_ENDPOINT=tcp://0.0.0.0:50051 \
    dhi.io/vast-csi:<tag> serve --plugin=nfs
```

The driver takes a few seconds to start listening. Wait up to 60 seconds for its startup log line:

```bash
$ timeout 60 sh -c 'until docker logs vast-csi 2>&1 | grep -q "Server started"; do sleep 1; done'
$ docker logs vast-csi
```

The `timeout` command exits nonzero if the driver didn't start in time; `docker logs vast-csi` then shows why. Once it
has started, the log includes `Server started as 'controller', listening on 0.0.0.0:50051`. To call the CSI Identity
service, use the Python runtime and gRPC bindings that ship in the image:

```bash
$ docker exec vast-csi /usr/lib/vast-csi/bin/python -c "
import grpc
from vast_csi.proto import csi_pb2, csi_pb2_grpc
stub = csi_pb2_grpc.IdentityStub(grpc.insecure_channel('127.0.0.1:50051'))
print(stub.GetPluginInfo(csi_pb2.GetPluginInfoRequest()))
"
$ docker rm -f vast-csi
```

The call prints `name: "csi.vastdata.com"` and the driver version.

### Environment variables

The Helm chart sets the endpoint, mode, node ID and metrics variables for you. They're listed here for the standalone
examples in this guide.

| Variable                | Description                                                            | Default                    | Required |
| ----------------------- | ---------------------------------------------------------------------- | -------------------------- | -------- |
| `CSI_ENDPOINT`          | CSI gRPC endpoint, `unix://<path>` or `tcp://<address>:<port>`         | `unix:///var/run/csi.sock` | No       |
| `X_CSI_MODE`            | Plugin role: `controller`, `node` or `controller_and_node`             | `controller_and_node`      | No       |
| `X_CSI_NODE_ID`         | Node name that the node plugin reports to Kubernetes                   | The container's FQDN       | No       |
| `X_CSI_MOCK_VAST`       | Serve CSI calls from an in-memory mock instead of a VAST cluster       | `false`                    | No       |
| `X_CSI_METRICS_ENABLED` | Serve Prometheus metrics on `/metrics` and a health check on `/health` | `false`                    | No       |
| `X_CSI_METRICS_PORT`    | Port of the metrics HTTP server                                        | `9090`                     | No       |

The runtime image runs as a nonroot user that can't write to `/var/run`, so set `CSI_ENDPOINT` to a writable path or a
TCP address when you run the image outside the chart.

## Common VAST CSI Driver use cases

### Deploy with the upstream Helm chart

VAST publishes the `vastcsi` chart for NFS volumes at https://vast-data.github.io/vast-csi. Install the chart version
that matches the driver version of the image, for example `2.7.5`, and point its `image.csiVastPlugin` values at the
hardened image. Put the VAST endpoint, credentials and storage classes in `values.yaml` as described in the upstream
documentation.

Chart 2.7.5 renders a `VolumeSnapshotClass` when the VMS credential Secret is configured, even if `snapshotClasses` is
empty. Before installing the chart, install CSI snapshot CRDs that serve `snapshot.storage.k8s.io/v1`.

Use your distribution's CRDs or install them from a
[compatible external-snapshotter release](https://github.com/kubernetes-csi/external-snapshotter#compatibility). This
example matches the chart's sidecar version:

```bash
$ kubectl apply -k 'github.com/kubernetes-csi/external-snapshotter/client/config/crd?ref=v8.6.0'
```

Wait for the CRDs:

```bash
$ kubectl wait --for=condition=Established --timeout=60s \
    crd/volumesnapshotclasses.snapshot.storage.k8s.io \
    crd/volumesnapshotcontents.snapshot.storage.k8s.io \
    crd/volumesnapshots.snapshot.storage.k8s.io
```

To use snapshots, you also need a
[compatible snapshot controller](https://github.com/kubernetes-csi/external-snapshotter#usage) in the cluster. The
chart's `csi-snapshotter` sidecar does not replace it.

`<pull-secret>` is an image pull secret in the `vast-csi` namespace with credentials that can pull from `dhi.io`:

```bash
$ helm repo add vast https://vast-data.github.io/vast-csi
$ helm install csi-driver vast/vastcsi --version 2.7.5 -f values.yaml \
    --namespace vast-csi --create-namespace \
    --set image.csiVastPlugin.repository=dhi.io/vast-csi \
    --set image.csiVastPlugin.tag=<tag> \
    --set 'imagePullSecrets[0].name=<pull-secret>'
```

The chart runs this image in the `csi-vast-plugin` container of the `csi-vast-controller` Deployment and of the
`csi-vast-node` DaemonSet, and, when you set `node.nfsServices.enabled=true`, in the `csi-nfs-services` sidecar of the
DaemonSet. The `vastblock` chart for block volumes takes the same `image.csiVastPlugin` values and names its workloads
`block-vast-controller` and `block-vast-node`.

With `extensions.enabled=true`, the chart also deploys an extension controller whose image defaults to the
`image.csiVastPlugin` repository with an `-extensions` tag suffix. This repository doesn't publish `-extensions` tags,
so set `image.vastExtensionController.repository` and `image.vastExtensionController.tag` to the extension controller
image you use.

Then run the driver containers as root, as described in the next section.

### Run the driver containers as root

The runtime and FIPS images run as the nonroot user (uid 65532) by default. The upstream image runs as root, and the
upstream chart relies on that: it marks the driver containers `privileged` but sets no `runAsUser`, and it has no values
for a per-container security context. The driver containers need uid 0:

- The node plugin mounts and unmounts volumes under the kubelet directory, uses `chroot`, and loads NFS mTLS client
  certificates into the kernel keyring with `keyctl`.
- The controller plugin mounts the VAST export locally when it deletes volume data that the VAST trash API doesn't
  handle.
- The NFS services sidecar starts `rpcbind`, `rpc.statd` and the other NFS client daemons. As uid 65532, `rpcbind`
  doesn't start and the sidecar reports `rpcbind: failed to become ready within 30s`.

After installing the chart, set `runAsUser: 0` and `runAsNonRoot: false` on the `csi-vast-plugin` containers. The
patches keep `privileged: true` and the other settings the chart renders:

```bash
$ kubectl -n vast-csi patch daemonset csi-vast-node --patch \
    '{"spec":{"template":{"spec":{"containers":[{"name":"csi-vast-plugin","securityContext":{"runAsUser":0,"runAsNonRoot":false}}]}}}}'
$ kubectl -n vast-csi patch deployment csi-vast-controller --patch \
    '{"spec":{"template":{"spec":{"containers":[{"name":"csi-vast-plugin","securityContext":{"runAsUser":0,"runAsNonRoot":false}}]}}}}'
```

If you installed with `node.nfsServices.enabled=true`, also patch the `csi-nfs-services` sidecar. Don't run this patch
otherwise, because it would add a container without an image to the DaemonSet:

```bash
$ kubectl -n vast-csi patch daemonset csi-vast-node --patch \
    '{"spec":{"template":{"spec":{"containers":[{"name":"csi-nfs-services","securityContext":{"runAsUser":0,"runAsNonRoot":false}}]}}}}'
```

For the `vastblock` chart, patch the `csi-vast-plugin` containers of `block-vast-node` and `block-vast-controller` the
same way, in the namespace you installed that chart into.

The patches roll out new pods. Wait until both rollouts finish:

```bash
$ kubectl -n vast-csi rollout status daemonset/csi-vast-node --timeout=5m
$ kubectl -n vast-csi rollout status deployment/csi-vast-controller --timeout=5m
```

Each `rollout status` command exits nonzero if its pods aren't ready within the timeout. In that case, run
`kubectl -n vast-csi describe pods -l app=csi-vast-node` or `-l app=csi-vast-controller` to see the scheduling or
container error.

`helm upgrade` renders the chart's pod templates again without the patch, so apply the patches again after each upgrade.

### Collect Prometheus metrics

The chart enables metrics with `controller.metrics.enabled` and `node.metrics.enabled`. To try the metrics endpoint
outside a cluster, add `X_CSI_METRICS_ENABLED=true` to the mock-mode example and publish port 9090:

```bash
$ docker run -d --name vast-csi -p 9090:9090 \
    -e X_CSI_MOCK_VAST=true \
    -e X_CSI_MODE=controller \
    -e CSI_ENDPOINT=tcp://0.0.0.0:50051 \
    -e X_CSI_METRICS_ENABLED=true \
    dhi.io/vast-csi:<tag> serve --plugin=nfs
$ curl -fsS --retry 30 --retry-delay 2 --retry-all-errors http://localhost:9090/health
$ curl http://localhost:9090/metrics
$ docker rm -f vast-csi
```

The metrics server starts a few seconds after the container, so the first `curl` retries connection errors for up to
about a minute before it fails, and may print `Connection reset by peer` while it waits. `--retry-all-errors` needs curl
7.71.0 or later. `/health` returns `{"status": "ok"}`, and `/metrics` returns the metrics in the Prometheus text format.

For storage classes, snapshots, NFS over TLS and the full installation flow, refer to the upstream documentation at
https://github.com/vast-data/vast-csi.

## FIPS variants

The FIPS variants (`-fips` and `-fips-dev` tags) route the driver's cryptography through the OpenSSL FIPS provider:
Python's `ssl` and `hashlib` modules, the `cryptography` package and gRPC TLS all use the system OpenSSL, which covers
TLS to the VAST management API and the encryption of stored credentials. The images select the provider through the
`OPENSSL_CONF` and `OPENSSL_MODULES` environment variables.

NFS over TLS uses `tlshd`, which performs the TLS handshake with GnuTLS, not OpenSSL. The two distributions differ:

- Debian FIPS images ship `tlshd` with `GNUTLS_FORCE_FIPS_MODE=1`, the same `tlshd` and setting as the
  `dhi.io/ktls-utils` FIPS images. In both, GnuTLS doesn't run in FIPS 140 mode, so the `tlshd` handshake is outside the
  image's FIPS coverage.
- Alpine FIPS images (`-alpine-fips` and `-alpine-fips-dev` tags) don't ship `tlshd`, because there is no FIPS-validated
  GnuTLS module for Alpine and `tlshd` has no OpenSSL backend. With these images, the chart's `tlshd` override mode,
  which sets `node.nfsServices.tlshd.configMap` and `node.nfsServices.tlshd.certificates.secretName` so the
  `csi-nfs-services` sidecar runs its own `tlshd`, is not available. NFS over TLS works only in host-agent mode: leave
  both values empty, and run `tlshd` on the node itself. The sidecar runs with the host's process namespace, sees the
  host `tlshd` and doesn't start its own. A `tlshd` on the host is the node's software, outside the image and its FIPS
  coverage. If you don't use NFS over TLS, don't list `tlshd` in `node.nfsServices.services`.

In host-agent mode with any image, when `node.nfsServices.enabled=true` and `node.nfsServices.services` lists `tlshd`,
the chart mounts the node's `/etc/tlshd.conf` into the `csi-nfs-services` sidecar as a `hostPath` volume of type `File`.
Kubernetes won't start the pod on a node where that file doesn't exist, so create `/etc/tlshd.conf` on every node that
runs the sidecar before you install or upgrade. A host `tlshd` that reads its package's default `/etc/tlshd/config`
doesn't create `/etc/tlshd.conf`, so copy the node's `tlshd` configuration there. On a node where no host `tlshd` is
running, a sidecar that ships `tlshd` starts its own with this file. When `node.nfsServices.services` doesn't list
`tlshd`, which is the default (`statd,rpcbind`), the chart doesn't mount the file and the nodes don't need it.

FIPS tags require a
[Docker Hardened Images Select or Enterprise subscription with FIPS access](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant).
[Mirror the repository](https://docs.docker.com/dhi/how-to/mirror/) into your organization's Docker Hub namespace and
wait for the FIPS tag to appear. In the Helm install command above, set
`image.csiVastPlugin.repository=YOUR_NAMESPACE/dhi-vast-csi` and select a FIPS tag with `image.csiVastPlugin.tag`, such
as `2.7.5-fips` with chart version `2.7.5`. Replace `YOUR_NAMESPACE` with your mirror's namespace and use an
`imagePullSecrets[0].name` with credentials that can pull from the mirror. Apply the same root override when you deploy
a FIPS runtime image.

## Non-hardened images vs. Docker Hardened Images

- The upstream image runs as root. The runtime and FIPS images run as the nonroot user (uid 65532), so set
  `runAsUser: 0` on the driver containers as shown in
  [Run the driver containers as root](#run-the-driver-containers-as-root). The dev images run as root.
- The entry point is `/usr/lib/vast-csi/bin/python -m vast_csi` instead of `/root/.venv/bin/python -m vast_csi`, and the
  working directory is `/` instead of `/root`. The subcommands and their arguments are unchanged, so the arguments the
  chart passes work as they are. If you override `command:` with the upstream path, change it to the new one.
- The `test` subcommand doesn't work, because the image doesn't ship `pytest`. Upstream's `/root/charts` and
  `/root/tests` directories aren't included.
- The runtime images include `/bin/sh` (`dash` on Debian, BusyBox on Alpine), because the driver runs shell-based
  helpers. They have no `bash` and no package manager. The dev images add `bash` and `apt` (Debian) or `apk` (Alpine).
- On the Alpine images, the musl C library ignores the `GLIBC_TUNABLES` variable that the chart sets on the driver
  containers to reduce memory use, so that setting has no effect there.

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
