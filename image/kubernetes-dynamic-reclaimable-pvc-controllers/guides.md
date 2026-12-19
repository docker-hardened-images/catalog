## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kubernetes-dynamic-reclaimable-pvc-controllers:0`
- Mirrored image: `<your-namespace>/dhi-kubernetes-dynamic-reclaimable-pvc-controllers:0`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

Kubernetes Dynamic Reclaimable PVC Controllers is a pair of Kubernetes controllers for volumes that keep their data from
one consumer to the next, such as CI build caches. This image ships both controllers and replaces
`ghcr.io/plumber-cd/kubernetes-dynamic-reclaimable-pvc-controllers` on the 0.x line. The full documentation is at
https://github.com/plumber-cd/kubernetes-dynamic-reclaimable-pvc-controllers.

Debian 13 is the primary runtime tag: `dhi.io/kubernetes-dynamic-reclaimable-pvc-controllers:0`. The Alpine 3.24 runtime
tag is `dhi.io/kubernetes-dynamic-reclaimable-pvc-controllers:0-alpine3.24`. Dev, FIPS, and FIPS dev tags add `-dev`,
`-fips`, or `-fips-dev`, for example `0-dev`, `0-fips`, and `0-alpine3.24-fips-dev`. Every tag is also published with
the full release version, for example `0.2.4-debian13`.

## Start a Kubernetes Dynamic Reclaimable PVC Controllers image

The image contains two programs in `/usr/bin`:

- `reclaimable-pv-releaser` watches PersistentVolumes. When a PV is `Released` and its StorageClass carries the
  annotation `reclaimable-pv-releaser.kubernetes.io/controller-id` set to this controller's `-controller-id`, it clears
  `spec.claimRef` so the PV becomes `Available` again with its data intact.
- `dynamic-pvc-provisioner` watches Pending pods. For each volume `<volume>` annotated with
  `dynamic-pvc-provisioner.kubernetes.io/<volume>.enabled: "true"`, it creates the PersistentVolumeClaim described in
  `dynamic-pvc-provisioner.kubernetes.io/<volume>.pvc`, under the claim name that the pod's volume references.

The image has no entry point, the same as upstream. Select a controller by naming it as the command, either by name or
by absolute path, and put its flags after it. The default command is `/usr/bin/reclaimable-pv-releaser`.

### Check the version

```bash
docker run --rm dhi.io/kubernetes-dynamic-reclaimable-pvc-controllers:0 reclaimable-pv-releaser version
docker run --rm dhi.io/kubernetes-dynamic-reclaimable-pvc-controllers:0 dynamic-pvc-provisioner version
```

Each command prints the release version, for example `v0.2.4`, and exits 0. Pass `-h` instead of `version` to list a
controller's flags.

### Run the releaser with a kubeconfig

Both controllers require `-controller-id`, `-lease-lock-name`, and a namespace for the lease. The lease namespace comes
from `-lease-lock-namespace`, or from `-namespace` when `-lease-lock-namespace` is not set. A controller exits with an
error if the ID, the lease name, or both namespace flags are missing. The lease lock is a `coordination.k8s.io` Lease
that the controller holds while it runs, so only one instance with the same lease namespace and name is active. The
examples set `-lease-lock-namespace` explicitly.

Runtime tags run as UID 65532, so a mounted kubeconfig must be readable by that user. A kubeconfig in your home
directory usually has mode `0600`, which UID 65532 can't read. The following example runs the container as your own UID
instead. The API server address in the kubeconfig must be reachable from inside the container. If it points at
`127.0.0.1`, for example on a local test cluster, add `--network host`.

```bash
docker run -d --name reclaimable-pv-releaser \
  --user "$(id -u):$(id -g)" \
  -v "$HOME/.kube/config:/kubeconfig:ro" \
  dhi.io/kubernetes-dynamic-reclaimable-pvc-controllers:0 \
  reclaimable-pv-releaser -kubeconfig=/kubeconfig \
  -controller-id=build-cache \
  -lease-lock-name=reclaimable-pv-releaser -lease-lock-namespace=default
```

`docker logs reclaimable-pv-releaser` shows `Started reclaimable-pv-releaser controller` once the controller holds its
lease and watches PVs. `docker stop reclaimable-pv-releaser` releases the lease, and the container exits 0.

Logs go to standard error. To write log files instead, pass `-logtostderr=false` with `-log_dir=<dir>` and mount a
directory at `<dir>` that the container user can write to. Without `-log_dir`, the files go to `/tmp` inside the
container and are lost when the container is removed.

### Run the provisioner

The provisioner and the build-cache Pod both use the `ci` namespace. Create it before starting the provisioner:

```bash
kubectl create namespace ci --dry-run=client -o yaml | kubectl apply -f -

docker run -d --name dynamic-pvc-provisioner \
  --user "$(id -u):$(id -g)" \
  -v "$HOME/.kube/config:/kubeconfig:ro" \
  dhi.io/kubernetes-dynamic-reclaimable-pvc-controllers:0 \
  dynamic-pvc-provisioner -kubeconfig=/kubeconfig \
  -controller-id=build-cache -namespace=ci \
  -lease-lock-name=dynamic-pvc-provisioner -lease-lock-namespace=ci
```

`-namespace` limits the provisioner to pods in one namespace. Without it, the provisioner watches every namespace. The
provisioner adds the label `dynamic-pvc-provisioner.kubernetes.io/managed-by=<controller-id>` to each claim it creates.

### FIPS variants

FIPS tags, such as `0-fips` and `0-alpine3.24-fips`, build both controllers with the Go Cryptographic Module and include
the OpenSSL FIPS provider. The controllers run in FIPS mode by default, so no flag or environment variable is needed. In
FIPS mode they only negotiate FIPS-approved TLS with the Kubernetes API server. An API server that offers only
non-approved cipher suites, such as ChaCha20-Poly1305, fails with `tls: handshake failure`, and the controller keeps
retrying without taking its lease.

### Dev variants

Dev tags run as root and include `bash`, a package manager (`apt-get` on Debian 13, `apk` on Alpine 3.24), and the same
two controllers. They keep the same default command, so pass `bash` to get a shell:

```bash
docker run --rm dhi.io/kubernetes-dynamic-reclaimable-pvc-controllers:0-dev bash -c 'command -v reclaimable-pv-releaser dynamic-pvc-provisioner'
```

## Common Kubernetes Dynamic Reclaimable PVC Controllers use cases

### Reusable build cache volumes

The releaser makes a volume's data available to whichever claim binds to it next, without cleaning it. Use it only for
data that every consumer may read, such as build caches.

Annotate a StorageClass with the releaser's controller ID and set `reclaimPolicy: Retain`, so that deleting a claim
leaves the PV `Released` instead of deleting it. This example uses the `rancher.io/local-path` provisioner. Use the
provisioner of your cluster's storage.

```yaml
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: build-cache
  annotations:
    reclaimable-pv-releaser.kubernetes.io/controller-id: build-cache
provisioner: rancher.io/local-path
reclaimPolicy: Retain
volumeBindingMode: WaitForFirstConsumer
```

Before applying the build Pod, create a pull secret in `ci`. Set `DOCKER_USERNAME` to your Docker username and
`DOCKER_ACCESS_TOKEN` to an access token with pull access:

```bash
kubectl create secret docker-registry dhi-pull --namespace ci --docker-server=dhi.io \
  --docker-username="$DOCKER_USERNAME" --docker-password="$DOCKER_ACCESS_TOKEN" \
  --dry-run=client -o yaml | kubectl apply -f -
```

A build pod references a claim that doesn't exist yet, and describes that claim in its annotations. The annotation
prefix, `cache` here, is the name of the pod volume. The claim manifest needs `apiVersion` and `kind`. The provisioner
creates it in the pod's namespace under the volume's `claimName`, with an owner reference to the pod.

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: build
  namespace: ci
  annotations:
    dynamic-pvc-provisioner.kubernetes.io/cache.enabled: "true"
    dynamic-pvc-provisioner.kubernetes.io/cache.pvc: |
      apiVersion: v1
      kind: PersistentVolumeClaim
      spec:
        storageClassName: build-cache
        accessModes:
          - ReadWriteOnce
        resources:
          requests:
            storage: 1Gi
spec:
  restartPolicy: Never
  imagePullSecrets:
    - name: dhi-pull
  containers:
    - name: build
      image: dhi.io/busybox:1
      command: ["sh", "-c", "cat /cache/runs 2>/dev/null; date >> /cache/runs"]
      volumeMounts:
        - name: cache
          mountPath: /cache
  volumes:
    - name: cache
      persistentVolumeClaim:
        claimName: build-cache
```

With both controllers running, apply the StorageClass, then the pod. When you delete the pod, Kubernetes deletes the
claim it owns, the PV becomes `Released`, and the releaser makes it `Available`. The next pod with the same annotations
gets a new claim that binds to that PV, and its log shows the timestamps that earlier runs wrote.

### Deploy with the upstream Helm charts

The upstream charts `plumber-cd/reclaimable-pv-releaser` and `plumber-cd/dynamic-pvc-provisioner` run each controller by
its absolute path and leave the pod and container `securityContext` empty, so the pods run as the image's user, UID
65532\. They authenticate with the service account the chart creates. Each chart also creates the ClusterRole its
controller needs. Override `image.repository` and `image.tag` to use this image, and add a pull secret for `dhi.io` in
each release namespace. Set `DOCKER_USERNAME` to your Docker username and `DOCKER_ACCESS_TOKEN` to an access token
first:

```bash
kubectl create secret docker-registry dhi-pull --docker-server=dhi.io \
  --docker-username="$DOCKER_USERNAME" --docker-password="$DOCKER_ACCESS_TOKEN"
kubectl create namespace ci --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret docker-registry dhi-pull --namespace ci --docker-server=dhi.io \
  --docker-username="$DOCKER_USERNAME" --docker-password="$DOCKER_ACCESS_TOKEN" \
  --dry-run=client -o yaml | kubectl apply -f -

helm repo add plumber-cd https://plumber-cd.github.io/helm/
helm repo update

helm install releaser plumber-cd/reclaimable-pv-releaser \
  --set image.repository=dhi.io/kubernetes-dynamic-reclaimable-pvc-controllers \
  --set-string image.tag=0 \
  --set 'imagePullSecrets[0].name=dhi-pull' \
  --set controllerId=build-cache
```

The charts pass extra flags through `extraArgs`, a map from flag to value. To limit the provisioner to the `ci`
namespace, install it with this values file:

```yaml
image:
  repository: dhi.io/kubernetes-dynamic-reclaimable-pvc-controllers
  tag: "0"
imagePullSecrets:
  - name: dhi-pull
controllerId: build-cache
extraArgs:
  "-namespace": ci
```

```bash
helm install provisioner plumber-cd/dynamic-pvc-provisioner --namespace ci -f provisioner-values.yaml
```

## Non-hardened images vs. Docker Hardened Images

| Item            | Upstream `ghcr.io/plumber-cd/kubernetes-dynamic-reclaimable-pvc-controllers:v0.2.4`         | Docker Hardened Image                                                                                                                                                                                                                                                                               |
| :-------------- | :------------------------------------------------------------------------------------------ | :-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Default command | `bash`                                                                                      | `/usr/bin/reclaimable-pv-releaser`. A `docker run` with no command starts the releaser, which exits with `unable to get controller id (missing controller-id flag)`. A command that names a controller works unchanged. For a shell, run a dev tag with `bash` as the command, or use Docker Debug. |
| User            | Root.                                                                                       | UID 65532 on runtime and FIPS tags, root on dev tags. A mounted kubeconfig must be readable by UID 65532, or run the container with `--user`. File logging needs a location UID 65532 can write to; see the logging note under *Run the releaser with a kubeconfig*.                                |
| Home kubeconfig | Without `-kubeconfig`, `KUBECONFIG`, or in-cluster credentials, reads `/root/.kube/config`. | In the same case, reads `/home/nonroot/.kube/config` on runtime and FIPS tags. Pass `-kubeconfig` or set `KUBECONFIG` instead of mounting a file at `/root/.kube/config`.                                                                                                                           |
| Shell           | `bash` and `sh`.                                                                            | No shell on runtime and FIPS tags. Dev tags include `bash`.                                                                                                                                                                                                                                         |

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
