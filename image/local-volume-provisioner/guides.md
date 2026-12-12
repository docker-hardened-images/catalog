## How to use this image

The Community examples in this guide use the public image. If you've mirrored the repository for your own use (for
example, to your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/local-volume-provisioner:<tag>`
- Mirrored image: `<your-namespace>/dhi-local-volume-provisioner:<tag>`

For the Community examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start a Local Volume Provisioner image

The Local Volume Provisioner runs in Kubernetes as a DaemonSet. On each node it discovers the filesystems mounted (or
the block devices linked) under the host directory of each configured storage class, creates a `local` PersistentVolume
for each one, and cleans and republishes a volume when its claim is released. Debian-based images use plain tags, for
example `2`, and Alpine-based images add `-alpine`, for example `2-alpine`.

Outside a cluster you can list the provisioner's flags:

```bash
$ docker run --rm dhi.io/local-volume-provisioner:<tag> -help
```

The image keeps the upstream entry point, `/local-provisioner`, and the upstream cleaner scripts in `/scripts/`
(`quick_reset.sh`, `shred.sh`, `dd_zero.sh`, `blkdiscard.sh`, and `fsclean.sh`), so the upstream Helm chart, its
arguments, and its `blockCleanerCommand` values work unchanged. For the configuration reference, see the
[upstream documentation](https://github.com/kubernetes-sigs/sig-storage-local-static-provisioner).

## Common Local Volume Provisioner use cases

### Deploy with the upstream Helm chart

Describe your storage classes in a values file. This example publishes every filesystem mounted under `/mnt/fast-disks`
on a node, and creates a `fast-disks` StorageClass for them:

```yaml
# values.yaml
classes:
  - name: fast-disks
    hostDir: /mnt/fast-disks
    volumeMode: Filesystem
    storageClass: true
```

Install the upstream chart with the hardened image. Use the chart release whose app version matches the provisioner
version of the image tag, for example chart `2.10.0` for an image tagged `2.10.0`:

```bash
$ helm repo add sig-storage-local-static-provisioner https://kubernetes-sigs.github.io/sig-storage-local-static-provisioner
$ helm install local-volume-provisioner sig-storage-local-static-provisioner/local-static-provisioner \
    --version <chart-version> \
    --namespace local-volume-provisioner --create-namespace \
    -f values.yaml \
    --set image=dhi.io/local-volume-provisioner:<tag> \
    --set securityContext.runAsUser=0
```

`securityContext.runAsUser=0` runs the provisioner as root, which it needs to clean released volumes. See
[Run the provisioner as root in Kubernetes](#run-the-provisioner-as-root-in-kubernetes). If your nodes need credentials
to pull from `dhi.io`, see [Pull the image with registry credentials](#pull-the-image-with-registry-credentials).

Each mount point under `/mnt/fast-disks` becomes an available PersistentVolume:

```bash
$ kubectl get pv
NAME                CAPACITY   ACCESS MODES   RECLAIM POLICY   STATUS      CLAIM   STORAGECLASS   AGE
local-pv-750d958a   64Mi       RWO            Delete           Available           fast-disks     28s
```

### View logs and metrics

By default the provisioner only logs errors. To also log discovery and cleanup events, add the `-stderrthreshold=INFO`
argument to `values.yaml` and install or upgrade the release with it:

```yaml
additionalArgs:
  - -stderrthreshold=INFO
```

```bash
$ kubectl -n local-volume-provisioner logs daemonset/local-volume-provisioner-local-static-provisioner
```

The provisioner serves Prometheus metrics on port 8080, which the chart names `metrics`. To read them from your machine:

```bash
$ kubectl -n local-volume-provisioner port-forward daemonset/local-volume-provisioner-local-static-provisioner 8080:8080
```

The metrics are then at `http://localhost:8080/metrics`.

### Pull the image with registry credentials

If your nodes need credentials to pull from `dhi.io`, create a registry secret in the release namespace before you
install the chart:

```bash
$ kubectl create namespace local-volume-provisioner
$ kubectl -n local-volume-provisioner create secret docker-registry <secret> \
    --docker-server=dhi.io --docker-username=<username> --docker-password=<access-token>
```

Pass it to the chart with `--set 'imagePullSecrets[0].name=<secret>'`. The chart adds it to the provisioner DaemonSet
only. The cleanup Jobs that the provisioner starts for Block volumes (see
[Clean block volumes with Jobs](#clean-block-volumes-with-jobs-use-a-compat-tag)) run the same image, but without the
chart's pull secret or ServiceAccount: they run under the namespace's `default` ServiceAccount. Add the secret to that
ServiceAccount, so that a node that has to pull the image for a Job can. First list the pull secrets it already has:

```bash
$ kubectl -n local-volume-provisioner get serviceaccount default -o jsonpath='{.imagePullSecrets}'
```

If the output is empty, as in a namespace you just created, set the list:

```bash
$ kubectl -n local-volume-provisioner patch serviceaccount default \
    -p '{"imagePullSecrets": [{"name": "<secret>"}]}'
```

If it already lists secrets, append yours instead, because the patch above replaces the whole list:

```bash
$ kubectl -n local-volume-provisioner patch serviceaccount default --type=json \
    -p '[{"op": "add", "path": "/imagePullSecrets/-", "value": {"name": "<secret>"}}]'
```

Alternatively, give the nodes themselves credentials for `dhi.io`, for example with a kubelet credential provider.

## FIPS variants

FIPS images use `-fips` tags, for example `2-fips` or `2-alpine-fips`. The FIPS compat tags are `2-compat-fips` and
`2-alpine-compat-fips`.

In the FIPS variants, the provisioner is built with the Go Cryptographic Module and runs in FIPS 140-3 mode by default.
Its only cryptography is the TLS connection to the Kubernetes API. The images also include OpenSSL with the FIPS
provider configured.

To use a [FIPS variant](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant), mirror the
repository to your Docker Hub organization with a Docker Hardened Images Select or Enterprise subscription. Run
`docker login` with Docker Hub credentials that can pull from the mirror. Replace `<your-namespace>` with your Docker
Hub organization namespace to check that the OpenSSL FIPS provider is active.

```bash
$ docker run --rm --entrypoint openssl '<your-namespace>/dhi-local-volume-provisioner:2-fips' list -providers
```

## Non-hardened images vs. Docker Hardened Images

### Run the provisioner as root in Kubernetes

The upstream image runs as root, and the upstream chart relies on that: it runs the provisioner container privileged but
sets no user. The runtime images run as the nonroot user (UID 65532). A privileged container that runs as a non-root
user gets no capabilities, so the provisioner still discovers volumes and creates PersistentVolumes, but it cannot clean
them. It fails to delete the files that a workload wrote as root in a released Filesystem volume, for example
`unlinkat /mnt/fast-disks/vol2/sub/file: permission denied`, and it cannot open a released block device for writing. The
PersistentVolume stays `Released`.

Run the provisioner as root. With the Helm chart, pass `--set securityContext.runAsUser=0`, as in the example above. The
chart still adds its default `privileged: true` next to it. With your own manifests, set both in the provisioner
container:

```yaml
containers:
  - name: provisioner
    image: dhi.io/local-volume-provisioner:<tag>
    securityContext:
      privileged: true
      runAsUser: 0
```

The dev and compat images already run as root and don't need this setting.

### Clean block volumes with Jobs: use a compat tag

With `useJobForCleaning: true`, the provisioner doesn't clean a released Block volume itself. It starts a Job named
`cleanup-<pv-name>` that runs the `blockCleanerCommand` in the same image, because the chart passes its `image` value to
the provisioner as `JOB_CONTAINER_IMAGE`. The Job's container is privileged but sets no user, so it runs as the image's
user. The chart's `securityContext` doesn't apply to the Job, and no chart value sets the Job's user or image
separately. With a runtime tag, the Job runs as UID 65532 and fails, for example
`shred: /mnt/block-disks/blk1: failed to open for writing: Operation not permitted`.

For Job-based cleaning of Block volumes, deploy a compat tag, for example `2-compat` or `2-alpine-compat`. Compat images
run as root, so they need no `securityContext` override, and the cleanup Jobs run as root too.

Add a Block class to `values.yaml` and turn on Job cleaning. Helm replaces the whole `classes` list, so keep every
Filesystem class the release still serves, such as `fast-disks` from the first example. A class you leave out loses its
StorageClass and is no longer discovered.

```yaml
# values.yaml
useJobForCleaning: true
classes:
  - name: fast-disks
    hostDir: /mnt/fast-disks
    volumeMode: Filesystem
    storageClass: true
  - name: block-disks
    hostDir: /mnt/block-disks
    volumeMode: Block
    blockCleanerCommand:
      - /scripts/shred.sh
      - "2"
    storageClass: true
```

Install the release, or upgrade the one from the first example, with a compat tag:

```bash
$ helm upgrade --install local-volume-provisioner sig-storage-local-static-provisioner/local-static-provisioner \
    --version <chart-version> \
    --namespace local-volume-provisioner --create-namespace \
    -f values.yaml \
    --set image=dhi.io/local-volume-provisioner:<tag>
```

Replace `<tag>` with a compat tag. An upgrade doesn't keep the values you set earlier with `--set`, so pass
`imagePullSecrets` again if you use it. A cleanup Job pulls the image with the secrets of the namespace's `default`
ServiceAccount; see [Pull the image with registry credentials](#pull-the-image-with-registry-credentials).

`useJobForCleaning` doesn't change how Filesystem volumes are cleaned: the provisioner pod always cleans them itself. On
a runtime tag they need `runAsUser: 0` whatever `useJobForCleaning` is set to.

### Shell

The cleaner scripts in `/scripts/` are Bash scripts that the provisioner runs, so the runtime images include Bash. On
Debian, `/bin/sh` is Bash. On Alpine, `/bin/sh` is BusyBox. The runtime images have no package manager.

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
