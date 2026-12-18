## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/local-volume-node-cleanup:<tag>`
- Mirrored image: `<your-namespace>/dhi-local-volume-node-cleanup:<tag>`

For the Docker examples, first run `docker login dhi.io`. For Helm, configure credentials in the cluster as shown below;
a local Docker login doesn't authenticate pulls by Kubernetes nodes.

## Start a Local Volume Node Cleanup Controller image

The Local Volume Node Cleanup Controller runs in Kubernetes as a single-replica Deployment. When a Node is deleted from
the cluster, it waits for the PVC deletion delay (one minute by default) and then deletes the PersistentVolumeClaims
bound to `local` PersistentVolumes on that Node. It also checks every 10 seconds by default for PersistentVolumes that
are pinned to a Node that no longer exists, and deletes those that are `Available`, or `Released` with a `Delete`
reclaim policy. It only acts on volumes whose StorageClass you list with `--storageclass-names`, and it never touches
the data on the disks.

Debian-based images use plain tags, for example `2` or `2.10.0`, and Alpine-based images add `-alpine`, for example
`2-alpine` or `2.10.0-alpine3.24`.

To list the controller's flags:

```bash
$ docker run --rm dhi.io/local-volume-node-cleanup:<tag> --help
```

As in the upstream image, the command prints the flags and then exits with status 2. The image keeps the upstream entry
point, `/main`, with no default arguments, so you don't need to override the controller command in the upstream Helm
chart or manifests. For the full reference, see the
[upstream documentation](https://github.com/kubernetes-sigs/sig-storage-local-static-provisioner/blob/master/docs/node-cleanup-controller.md).

## Common Local Volume Node Cleanup Controller use cases

### Deploy with the upstream Helm chart

List the StorageClasses whose volumes the controller may clean up in a values file. The controller does nothing until
you list at least one:

```yaml
# values.yaml
storageClassNames:
  - local-storage
```

Before installing the chart, create the release namespace and a pull secret for `dhi.io`. Set `DHI_USERNAME` and
`DHI_ACCESS_TOKEN` to your Docker username and an access token with read permission. If you use a mirror, use the
mirror's registry and credentials instead.

```bash
$ kubectl create namespace node-cleanup
$ kubectl -n node-cleanup create secret docker-registry dhi-pull-secret \
    --docker-server=dhi.io --docker-username="$DHI_USERNAME" --docker-password="$DHI_ACCESS_TOKEN"
```

Install the upstream `node-cleanup-controller` chart with the hardened image. Use the chart release whose app version
matches the controller version of the image tag, for example chart `2.10.0` for an image tagged `2.10.0`:

```bash
$ helm repo add sig-storage-local-static-provisioner https://kubernetes-sigs.github.io/sig-storage-local-static-provisioner
$ helm install node-cleanup-controller sig-storage-local-static-provisioner/node-cleanup-controller \
    --version '<chart-version>' \
    --namespace node-cleanup \
    -f values.yaml \
    --set 'image=dhi.io/local-volume-node-cleanup:<tag>' \
    --set 'imagePullSecrets[0].name=dhi-pull-secret'
```

The chart already runs the controller as UID and GID 65532 with a read-only root filesystem and all capabilities
dropped, which matches the nonroot user of the runtime images, so you don't need to change its security settings. The
chart values `pvcDeletionDelay` and `stalePVDiscoveryInterval` set the two delays described above.

### View logs and metrics

```bash
$ kubectl -n node-cleanup logs deployment/node-cleanup-controller
```

At startup the controller logs:

```text
I1217 03:56:06.269137       1 controller.go:127] Starting to Run CleanupController
I1217 03:56:06.269352       1 controller.go:132] Waiting for informer caches to sync
I1217 03:56:06.269394       1 main.go:116] Starting metrics server at :8080
I1217 03:56:06.370066       1 controller.go:138] Starting workers, count: 10
I1217 03:56:06.370215       1 controller.go:144] Started workers
```

Each cleanup is logged too, for example `Deleted PVC "<name>" that pointed to non-existent Nodes ["<node>"]`.

The controller serves Prometheus metrics over plain HTTP on port 8080, which the chart names `metrics`. To read them
from your machine:

```bash
$ kubectl -n node-cleanup port-forward deployment/node-cleanup-controller 8080:8080
```

The metrics are then at `http://localhost:8080/metrics`. The controller's own counters start with
`local_volume_node_cleanup_`. After the controller has deleted a claim and a volume, they look like this:

```bash
$ curl -s http://localhost:8080/metrics | grep '^local_volume_node_cleanup_'
local_volume_node_cleanup_persistentvolume_delete_total{phase="Available"} 1
local_volume_node_cleanup_persistentvolumeclaim_delete_failed_total 0
local_volume_node_cleanup_persistentvolumeclaim_delete_total 1
```

To have the Prometheus Operator scrape them, set `serviceMonitor.enabled=true` in the chart values.

### Run outside a cluster

Outside a cluster, pass a kubeconfig file with `--kubeconfig`. The controller doesn't read the `KUBECONFIG` environment
variable. Without `--kubeconfig` it looks for an in-cluster configuration and exits with
`unable to load in-cluster configuration, KUBERNETES_SERVICE_HOST and KUBERNETES_SERVICE_PORT must be defined`.

```bash
$ docker run --rm --user "$(id -u):$(id -g)" \
    -v "$HOME/.kube/config:/kubeconfig:ro" \
    dhi.io/local-volume-node-cleanup:<tag> \
    --kubeconfig=/kubeconfig --storageclass-names=local-storage
```

Only the mounted file reaches the container, so the kubeconfig must be self-contained. Use one for an identity with the
controller's RBAC permissions (those in the upstream chart's ClusterRole: get, list, watch and delete on
PersistentVolumes and PersistentVolumeClaims, get, list and watch on Nodes, and create and patch on Events). Embed the
CA certificate and the credentials (`certificate-authority-data`, `client-certificate-data` and `client-key-data`, or
`token`) instead of referring to files on the host. Don't use an `exec` credential plugin: the image has no cloud CLI or
other helper, and with one the controller logs `getting credentials: exec: executable <name> not found` and never starts
cleaning up.

The API server address in the kubeconfig must be reachable from inside the container. `--user` runs the controller as
your own user, so that it can read a kubeconfig file that only you can read. See
[Run as a nonroot user](#run-as-a-nonroot-user).

## FIPS variants

FIPS images use `-fips` tags, for example `2-fips` or `2.10.0-debian13-fips` on Debian, and `2-alpine-fips` or
`2.10.0-alpine3.24-fips` on Alpine. The FIPS dev tags add `-dev`, for example `2-fips-dev`.

In the FIPS variants, the controller is built with the Go Cryptographic Module and runs in FIPS 140-3 mode by default.
Its only cryptography is the TLS connection to the Kubernetes API, which then uses only FIPS-approved key exchange: it
works with P-256, but a TLS endpoint that offers only X25519 fails with `remote error: tls: handshake failure`. The
images also include OpenSSL with the FIPS provider configured.

To use a [FIPS variant](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant), mirror the
repository to your Docker Hub organization with a Docker Hardened Images Select or Enterprise subscription. Run
`docker login` with Docker Hub credentials that can pull from the mirror. Replace `<your-namespace>` with your Docker
Hub organization namespace to check that the OpenSSL FIPS provider is active.

```bash
$ docker run --rm --entrypoint openssl '<your-namespace>/dhi-local-volume-node-cleanup:2-fips' list -providers
```

The output lists the `fips` provider, `OpenSSL FIPS Provider`, with `status: active`.

## Non-hardened images vs. Docker Hardened Images

### Run as a nonroot user

The upstream image runs as root. The runtime and FIPS runtime images run as the nonroot user (UID 65532), the user the
upstream chart already sets. The controller only talks to the Kubernetes API and needs no privileges, so manifests that
don't set a user also work unchanged.

Any file you mount must be readable by that user. For example, a kubeconfig file with mode `0600` that the upstream
image reads as root fails with `open /kubeconfig: permission denied`. Run the container as the file's owner, as in
[Run outside a cluster](#run-outside-a-cluster), or make the file readable by UID 65532.

The dev images run as root.

### Debug with a dev image

The runtime images have no shell. The dev images add Bash, coreutils, findutils, and the package manager (`apt` on
Debian, `apk` on Alpine), with the same entry point. To get a shell next to a running controller, attach a dev image as
an ephemeral container:

```bash
$ kubectl -n node-cleanup get pods -l app.kubernetes.io/name=node-cleanup-controller
$ kubectl -n node-cleanup debug -it <pod> --profile=general \
    --image=dhi.io/local-volume-node-cleanup:<dev-tag> \
    --target=node-cleanup-controller -- bash
```

Replace `<dev-tag>` with a dev tag, for example `2-dev` or `2-alpine-dev`. The ephemeral container shares the
controller's process namespace, so `/proc/1/cmdline` shows the controller's arguments. It inherits the chart's pod
security context, so the shell runs as UID 65532, not root.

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
