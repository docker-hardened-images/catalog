## How to use this image

The standard examples use the public image. If you've mirrored the repository to your Docker Hub namespace, use your
mirrored image instead. For FIPS tags, follow [Run the FIPS variants](#run-the-fips-variants).

For example:

- Public image: `dhi.io/eraser-manager:<tag>`
- Mirrored image: `<your-namespace>/dhi-eraser-manager:<tag>`

For public pulls, first authenticate with `docker login dhi.io`.

This image is the Eraser controller manager, the Kubernetes operator at the center of
[Eraser](https://eraser-dev.github.io/eraser/). It replaces `ghcr.io/eraser-dev/eraser-manager`. The manager doesn't
remove images itself: it starts remover, collector, and scanner pods on your nodes. Those run separate upstream images,
which are not part of this image.

### Image tags

| Tag                   | Base        | Variant                |
| --------------------- | ----------- | ---------------------- |
| `1.4`                 | Debian 13   | Runtime                |
| `1.4-dev`             | Debian 13   | Build-time (dev)       |
| `1.4-fips`            | Debian 13   | Runtime, FIPS          |
| `1.4-fips-dev`        | Debian 13   | Build-time (dev), FIPS |
| `1.4-alpine`          | Alpine 3.24 | Runtime                |
| `1.4-alpine-dev`      | Alpine 3.24 | Build-time (dev)       |
| `1.4-alpine-fips`     | Alpine 3.24 | Runtime, FIPS          |
| `1.4-alpine-fips-dev` | Alpine 3.24 | Build-time (dev), FIPS |

The 1.3 line uses the same pattern, for example `1.3-alpine-fips`. Full versions such as `1.4.2` and `1.3.1`, and
distro-qualified tags such as `1.4.2-debian13` and `1.3-alpine3.24`, are also published. Tags have no `v` prefix: use
`1.4.2`, not `v1.4.2`.

The major tag `1` and its forms, such as `1-alpine` and `1-fips`, follow the newest supported minor line, which is
currently 1.4. When Eraser releases a new minor line, `1` moves to it. To stay on one line, use a minor tag such as
`1.4` or `1.3`.

## Start an eraser-manager image

The entrypoint is `/manager`, the same as upstream, and the image sets no command. Runtime variants run as UID 65532 and
contain no shell or package manager.

The manager requires a configuration file passed with `--config`. Started without it, the manager exits with code 1 and
logs `config file was not supplied`. To list its flags:

```bash
docker run --rm dhi.io/eraser-manager:<tag> --help
```

The manager also needs a Kubernetes API server, so you run it in a cluster, as shown in the next sections. It listens on
two ports:

- `8081`: health probes at `/healthz` and `/readyz`.
- `8889`: Prometheus metrics at `/metrics`.

### Deploy with the upstream manifest

Each Eraser release publishes a `deploy/eraser.yaml` manifest. Use the manifest from the release that matches your tag's
line: `v1.4.2` for 1.4 tags and `v1.3.1` for 1.3 tags. Its Deployment already runs
`/manager --config=/config/controller_manager_config.yaml` as user and group 65532, with the `eraser-manager-config`
ConfigMap mounted at `/config`, so only the image needs to change.

Create the namespace and an image pull secret for `dhi.io`:

```bash
kubectl create namespace eraser-system
kubectl -n eraser-system create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<access-token>
```

Then apply the manifest through a Kustomize overlay that replaces the manager image and adds the pull secret, so the
upstream image never starts:

```bash
mkdir eraser-dhi
cat > eraser-dhi/kustomization.yaml <<'EOF'
resources:
  - https://raw.githubusercontent.com/eraser-dev/eraser/v1.4.2/deploy/eraser.yaml
images:
  - name: ghcr.io/eraser-dev/eraser-manager
    newName: dhi.io/eraser-manager
    newTag: "<tag>"
patches:
  - target:
      kind: Deployment
      name: eraser-controller-manager
    patch: |
      - op: add
        path: /spec/template/spec/imagePullSecrets
        value:
          - name: dhi-pull-secret
EOF
kubectl apply -k eraser-dhi
kubectl -n eraser-system rollout status deployment/eraser-controller-manager
```

Keep the quotes around the tag: Kustomize rejects an unquoted tag such as `1.4` because it reads it as a number. For a
1.3 tag, use `v1.3.1` in the manifest URL instead of `v1.4.2`.

### Deploy with the upstream Helm chart

To use the chart instead of the manifest, create the namespace and pull secret as shown in the previous section. Then
install the chart version that matches your tag's line, `1.4.2` for 1.4 tags or `1.3.1` for 1.3 tags, and point it at
this image:

```bash
helm repo add eraser https://eraser-dev.github.io/eraser/charts
helm install eraser eraser/eraser --version 1.4.2 --namespace eraser-system \
  --set deploy.image.repo=dhi.io/eraser-manager \
  --set deploy.image.tag=<tag> \
  --set 'runtimeConfig.manager.pullSecrets[0]=dhi-pull-secret'
kubectl -n eraser-system rollout status deployment/eraser-controller-manager
```

- Always set `deploy.image.tag`. It defaults to the chart's app version, such as `v1.4.2`, which isn't a tag of this
  image.
- The chart sets `runtimeConfig.manager.pullSecrets` as the manager pod's image pull secrets, and the manager also adds
  them to the remover, collector, and scanner pods it starts.
- The chart runs the manager as user and group 65532, with a read-only root filesystem, which this image supports.

### Supply the remover, collector, and scanner images

This image contains only the manager. The manager starts the remover, collector, and scanner from the images set under
`components` in the `eraser-manager-config` ConfigMap, or under `runtimeConfig.components` in the Helm values. The
upstream manifest and chart use `ghcr.io/eraser-dev/remover`, `ghcr.io/eraser-dev/collector`, and
`ghcr.io/eraser-dev/eraser-trivy-scanner`, tagged with the same release as the manager, such as `v1.4.2`. Your nodes
must still be able to pull those images.

### Set the node container runtime socket

The remover, collector, and scanner pods reach the container runtime on each node through the socket set in
`manager.runtime.address`. The upstream manifest and chart default to `unix:///run/containerd/containerd.sock`. If your
nodes put the containerd socket somewhere else, such as `unix:///run/k3s/containerd/containerd.sock` on k3s, set the
address when you deploy. Otherwise the remover pods wait for the runtime indefinitely, the `ImageList` never gets a
status, and no image is removed.

With the manifest, deploy with these commands instead of `kubectl apply -k eraser-dhi`, replacing `<runtime-address>`
with your nodes' socket:

```bash
kubectl kustomize eraser-dhi \
  | sed 's#unix:///run/containerd/containerd.sock#<runtime-address>#' \
  | kubectl apply -f -
kubectl -n eraser-system rollout status deployment/eraser-controller-manager
```

With the Helm chart, add `--set runtimeConfig.manager.runtime.address=<runtime-address>` to the `helm install` command.

## Common eraser-manager use cases

### Remove images on demand

To remove specific images from every eligible node, create a cluster-scoped `ImageList` named `imagelist`:

```bash
kubectl apply -f - <<'EOF'
apiVersion: eraser.sh/v1
kind: ImageList
metadata:
  name: imagelist
spec:
  images:
    - docker.io/library/alpine:3.7.3
EOF
```

The manager starts a remover pod on each eligible node, which deletes the listed images unless a running container uses
them. By default, `manager.nodeFilter` in the ConfigMap excludes nodes labeled `eraser.sh/cleanup.filter` and Windows
nodes (`kubernetes.io/os=windows`); see
[Excluding nodes](https://eraser-dev.github.io/eraser/docs/customization#excluding-nodes) to change it. When the pods
finish, check the result:

```bash
kubectl get imagelist imagelist -o jsonpath='{.status}'
```

The output looks like `{"failed":0,"skipped":0,"success":1,"timestamp":"..."}`. `success` and `failed` count the remover
pods on eligible nodes that succeeded or failed, and `skipped` counts the nodes that the node filter excluded. The
`ImageList` must be named `imagelist`. To remove a different set of images, edit its `spec.images`.

### Change collector and scanner settings

By default, scheduled cleanup removes unused images selected by the vulnerability scanner. If you disable only the
scanner and leave the collector and its schedule enabled, Eraser switches to garbage collection: it can remove any
unused image on an eligible node, including pre-pulled images, without an `ImageList`. See
[Eraser cleanup modes](https://eraser-dev.github.io/eraser/docs/architecture).

For on-demand cleanup only, disable both the collector and the scanner. In Helm, set both
`runtimeConfig.components.collector.enabled=false` and `runtimeConfig.components.scanner.enabled=false`. If you deploy
with the upstream manifest, set `components.collector.enabled` and `components.scanner.enabled` to `false` in the
`eraser-manager-config` ConfigMap. Submit an `ImageList` as shown above when you want to remove specific images.

The manager reloads its ConfigMap when it changes, but a change to `components.collector.enabled` or
`components.scanner.enabled` makes the manager exit, and Kubernetes restarts its container with the new setting. This is
upstream behavior. To switch a Helm install with the default collector and schedule to garbage collection:

```bash
helm upgrade eraser eraser/eraser --version 1.4.2 --namespace eraser-system --reuse-values \
  --set runtimeConfig.components.scanner.enabled=false
kubectl -n eraser-system get pods -l control-plane=controller-manager
```

Kubernetes updates the mounted ConfigMap after a delay, which can be a minute or more. When the manager sees the changed
setting, it exits and Kubernetes restarts its container. Run the `kubectl get pods` command again until the `RESTARTS`
count of the manager pod increases. The log of the container that exited then contains
`configurations differ in an irreconcileable way, restarting`:

```bash
kubectl -n eraser-system logs deployment/eraser-controller-manager --previous | grep 'restarting'
```

### Run the FIPS variants

In FIPS variants, the manager's TLS connections, such as the one to the Kubernetes API server, negotiate only cipher
suites that FIPS 140-3 approves. To deploy a FIPS variant,
[mirror the Eraser Manager repository](https://docs.docker.com/dhi/how-to/mirror/#mirror-to-your-organization) into your
entitled Docker Hub organization and pull from that mirror. The examples below use
`docker.io/my-org/dhi-eraser-manager`; replace `my-org` with your organization. Use `1.4-fips` for Debian or
`1.4-alpine-fips` for Alpine.

For either workflow, create the `eraser-system` namespace if it doesn't exist, then create a Docker Hub image pull
Secret in it. Set `DOCKER_HUB_USERNAME` and `DOCKER_HUB_TOKEN` to credentials with pull access to the mirror.

```bash
kubectl -n eraser-system create secret docker-registry dhi-mirror-pull-secret \
  --docker-server=docker.io \
  --docker-username="$DOCKER_HUB_USERNAME" --docker-password="$DOCKER_HUB_TOKEN"
```

For Kustomize, keep the upstream manifest under `resources` in `eraser-dhi/kustomization.yaml` and replace its `images`
and `patches` sections with the following. Apply with `kubectl apply -k eraser-dhi`.

```yaml
images:
  - name: ghcr.io/eraser-dev/eraser-manager
    newName: docker.io/my-org/dhi-eraser-manager
    newTag: "1.4-fips"
patches:
  - target:
      kind: Deployment
      name: eraser-controller-manager
    patch: |
      - op: add
        path: /spec/template/spec/imagePullSecrets
        value:
          - name: dhi-mirror-pull-secret
```

For Helm, add the upstream repository as shown above and set the mirrored repository, tag, and Docker Hub pull Secret:

```bash
helm install eraser eraser/eraser --version 1.4.2 --namespace eraser-system \
  --set-string deploy.image.repo=docker.io/my-org/dhi-eraser-manager \
  --set-string deploy.image.tag=1.4-fips \
  --set 'runtimeConfig.manager.pullSecrets[0]=dhi-mirror-pull-secret'
```

With either workflow, the remover, collector, and scanner image references stay unchanged. Check the manager rollout
with `kubectl -n eraser-system rollout status deployment/eraser-controller-manager`.

### Debug with a dev variant

The dev variants run as root and include `bash`, coreutils, findutils, and the package manager (`apk` on Alpine, `apt`
on Debian). Use them to inspect the image, not to run the manager:

```bash
docker run --rm --entrypoint bash dhi.io/eraser-manager:<tag>-dev -c 'id -u; readlink /manager'
```

## Non-hardened images vs. Docker Hardened Images

- **Image and tags.** The image is `dhi.io/eraser-manager` rather than `ghcr.io/eraser-dev/eraser-manager`, and its tags
  have no `v` prefix. With the Helm chart, set both `deploy.image.repo` and `deploy.image.tag`.
- **Entrypoint and user.** The entrypoint (`/manager`), working directory, and arguments that the upstream manifest and
  chart pass are unchanged. Runtime variants run as UID 65532, as upstream does.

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
