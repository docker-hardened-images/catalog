## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kubeflow-pipelines-cache-server:<tag>`
- Mirrored image: `<your-namespace>/dhi-kubeflow-pipelines-cache-server:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

The Kubeflow Pipelines cache server is the Kubernetes mutating admission webhook behind step caching for Kubeflow
Pipelines (KFP) v1 and raw Argo steps. When a pod labelled `pipelines.kubeflow.org/cache_enabled: "true"` is created, it
computes a cache key from the step's Argo template. If an identical step already succeeded in the same namespace, it
rewrites the pod to reuse the stored outputs. A watcher records succeeded steps in MySQL (the default) or PostgreSQL.
Standard KFP v2 component pods bypass this webhook. This image replaces `ghcr.io/kubeflow/kfp-cache-server`. Kubeflow
Pipelines is documented upstream at https://www.kubeflow.org/docs/components/pipelines/.

The server connects to its database and to the Kubernetes API before it opens its HTTPS listener on port 8443, so it
runs in a cluster, not with a standalone `docker run`. Upstream removed the cache server from the KFP main branch
together with KFP v1 support. This image follows the maintained 2.17 and 2.18 release lines.

## Start a Kubeflow Pipelines Cache Server image

### List the server flags

```bash
docker run --rm dhi.io/kubeflow-pipelines-cache-server:<tag> -help
```

The command prints the flags and exits with status 0. The server is configured with flags, which upstream's Deployment
passes as container `args`. The main ones are:

| Flag                                        | Default on 2.17       | Default on 2.18       | Purpose                                                                                     |
| ------------------------------------------- | --------------------- | --------------------- | ------------------------------------------------------------------------------------------- |
| `--db_driver`                               | `mysql`               | `mysql`               | `mysql` on either line; `pgx` (PostgreSQL) on 2.18 only                                     |
| `--db_host`                                 | `mysql`               | none                  | Database host                                                                               |
| `--db_port`                                 | `3306`                | none                  | Database port                                                                               |
| `--db_name`                                 | `cachedb`             | `cachedb`             | Database name; the server creates the database if it is missing                             |
| `--db_user`                                 | `root`                | none                  | Database user                                                                               |
| `--db_password`                             | none                  | none                  | Database password                                                                           |
| `--namespace_to_watch`                      | `kubeflow`            | `kubeflow`            | Namespace whose succeeded pods are recorded in the cache                                    |
| `--listen_port`                             | `8443`                | `8443`                | HTTPS port of the webhook                                                                   |
| `--tls_cert_filename`, `--tls_key_filename` | `cert.pem`, `key.pem` | `cert.pem`, `key.pem` | File names inside `/etc/webhook/certs`; for a cert-manager Secret, use `tls.crt`, `tls.key` |

## Common Kubeflow Pipelines Cache Server use cases

### Install Kubeflow Pipelines with the hardened cache server

In a Kubeflow Pipelines installation, upstream's cache deployer creates the webhook's TLS Secret (`webhook-server-tls`)
and its `MutatingWebhookConfiguration`, and the `cache-server` Deployment runs the image in its `server` container. To
use this image, override the image in upstream's manifests with kustomize. This example uses upstream's
`platform-agnostic` overlay, which runs MySQL. Use the same KFP release for `PIPELINE_VERSION`, for `ref`, and for the
image tag. The example uses 2.18.3; for a 2.17.3 installation, substitute 2.17.3 in all three places. The floating `2`
tag follows 2.18 and is not suitable for pinning a 2.17 installation.

Install the cluster-scoped resources, as in upstream's
[installation guide](https://www.kubeflow.org/docs/components/pipelines/operator-guides/installation/):

```bash
export PIPELINE_VERSION=2.18.3
kubectl apply -k "github.com/kubeflow/pipelines/manifests/kustomize/cluster-scoped-resources?ref=$PIPELINE_VERSION"
kubectl wait --for condition=established --timeout=60s crd/applications.app.k8s.io
```

Store your `dhi.io` credentials in the `kubeflow` namespace so the cluster can pull the image:

```bash
kubectl create secret docker-registry dhi-pull-secret -n kubeflow \
  --docker-server=dhi.io --docker-username=<docker-username> --docker-password=<docker-access-token>
```

Upstream's Deployment runs the `server` container as `runAsUser: 1000` and `runAsGroup: 0`, which would override the
image's user. Create a `kustomization.yaml` that replaces the cache server image, adds the pull secret to its
Deployment, and runs the container as the image's user and group, `65532:65532`:

```yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - github.com/kubeflow/pipelines/manifests/kustomize/env/platform-agnostic?ref=2.18.3
images:
  - name: ghcr.io/kubeflow/kfp-cache-server
    newName: dhi.io/kubeflow-pipelines-cache-server
    newTag: 2.18.3-debian13
patches:
  - target:
      kind: Deployment
      name: cache-server
    patch: |-
      apiVersion: apps/v1
      kind: Deployment
      metadata:
        name: cache-server
      spec:
        template:
          spec:
            imagePullSecrets:
              - name: dhi-pull-secret
            containers:
              - name: server
                securityContext:
                  runAsUser: 65532
                  runAsGroup: 65532
```

Apply it from the directory that holds `kustomization.yaml`, then wait for the cache server:

```bash
kubectl apply -k .
kubectl -n kubeflow rollout status deployment/cache-server
```

The Deployment has no readiness probe, so the rollout completes before the server reaches MySQL. The server waits
several minutes for the database and restarts if it is still unreachable, so a few restarts while MySQL starts are
expected. Once it is running, cache-enabled KFP v1 step pods carry a `pipelines.kubeflow.org/execution_cache_key`
annotation.

The server needs no writable directory, and it reads the TLS Secret, which Kubernetes mounts read-only and
world-readable, so it runs unchanged as the image's user. Upstream's other security settings (`runAsNonRoot`, no
privilege escalation, all capabilities dropped, the `RuntimeDefault` seccomp profile) stay in place.

### Switch an existing installation to the hardened image

Create the `dhi-pull-secret` Secret as shown above. Then attach it to the Deployment, run its `server` container as the
image's user and group (`65532:65532`) instead of upstream's `1000:0`, and change the container's image:

```bash
kubectl -n kubeflow patch deployment cache-server --type strategic \
  -p '{"spec":{"template":{"spec":{"imagePullSecrets":[{"name":"dhi-pull-secret"}],"containers":[{"name":"server","securityContext":{"runAsUser":65532,"runAsGroup":65532}}]}}}}'
kubectl -n kubeflow set image deployment/cache-server server=dhi.io/kubeflow-pipelines-cache-server:<tag>
kubectl -n kubeflow rollout status deployment/cache-server
```

Applying upstream's manifests again restores the upstream image. Keep the override in a kustomization, as in the
previous example, to make the change permanent.

## Long step templates are not cached on MySQL

This is upstream behavior and the upstream image behaves the same way. On a new MySQL database, KFP 2.18 creates the
`ExecutionTemplate` and `ExecutionOutput` columns of `cachedb.execution_caches` as `varchar(255)`, which limits each
stored value to 255 characters. In strict SQL mode, MySQL rejects longer values and the watcher does not record the
step. The log shows `Error 1406 (22001): Data too long for column` and names the affected column. The step itself runs
normally but is never served from the cache.

## Non-hardened images vs. Docker Hardened Images

- The runtime and FIPS images have no shell and no package manager. Upstream's Alpine-based image ships BusyBox `sh` and
  `apk`. The `dev` variants add `bash`, coreutils, findutils and `apt` (Debian) or `apk` (Alpine), and run as root.
- The runtime and FIPS images run as the numeric user and group 65532 (`nonroot`). Upstream's image runs as `appuser`
  (UID 100 in 2.17.3 and 101 in 2.18.3, both with GID 65533). Upstream's Deployment overrides that with
  `runAsUser: 1000` and `runAsGroup: 0`. The examples in this guide set both fields to 65532.
- FIPS variants: `cache_server` is built with the Go FIPS 140-3 module, and the image adds the OpenSSL FIPS provider.
  The webhook's HTTPS listener accepts only FIPS-approved TLS: a client that offers only ChaCha20-Poly1305 cipher suites
  gets a handshake failure, while AES-GCM suites work on TLS 1.2 and TLS 1.3. kube-apiserver connects to the webhook
  normally with the RSA 2048 certificate that upstream's cache deployer issues.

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
  cryptographic operations. For example, usage of MD5 fails in FIPS variants.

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
