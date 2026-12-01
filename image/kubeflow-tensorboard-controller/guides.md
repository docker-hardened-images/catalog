## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kubeflow-tensorboard-controller:<tag>`
- Mirrored image: `<your-namespace>/dhi-kubeflow-tensorboard-controller:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start a Kubeflow Tensorboard Controller image

The controller runs as a controller-manager. The entrypoint is `/manager`, the image has no default command, and the
working directory is `/`. The controller needs a Kubernetes cluster with the `Tensorboard` CRD and RBAC rules before it
can reconcile anything, so the local check below prints the available flags with `--help`:

```bash
docker run --rm dhi.io/kubeflow-tensorboard-controller:<tag> --help
```

Replace `<tag>` with a published tag, such as `1.11.1-debian13` or `1.11.1-alpine3.24`.

The controller serves Prometheus metrics on `--metrics-bind-address` (default `:8080`) and the `/healthz` and `/readyz`
probes on `--health-probe-bind-address` (default `:8081`). `--leader-elect` turns on leader election, and `--kubeconfig`
is only needed when the controller runs outside a cluster. Started without access to a Kubernetes API server, the
controller exits with status `1` and logs `unable to get kubeconfig`.

### Run in Kubernetes

The following overlay uses the upstream `config/overlays/standalone` kustomization at the `v1.11.1` tag. It installs the
`tensorboards.tensorboard.kubeflow.org` CRD, the RBAC rules, the `tensorboard-controller-config` ConfigMap, and the
controller Deployment in the `tensorboard-controller-system` namespace. The overlay replaces the upstream controller
image with this image, and runs the controller as uid and gid 65532, the image's numeric user and group:

```yaml
# kustomization.yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - github.com/kubeflow/notebooks/components/tensorboard-controller/config/overlays/standalone?ref=v1.11.1
images:
  - name: ghcr.io/kubeflow/notebooks/tensorboard-controller
    newName: dhi.io/kubeflow-tensorboard-controller
    newTag: 1.11.1-debian13
patches:
  - target:
      kind: Deployment
      name: tensorboard-controller-deployment
    patch: |-
      - op: replace
        path: /spec/template/spec/securityContext/runAsUser
        value: 65532
      - op: add
        path: /spec/template/spec/securityContext/runAsGroup
        value: 65532
```

Apply it with:

```bash
kubectl apply -k .
```

Your cluster must be able to pull from `dhi.io`, for example through an image pull secret.

The cluster also needs Istio, or at least the `virtualservices.networking.istio.io` CRD. The controller creates a
VirtualService for every `Tensorboard`, and the reconcile fails until that kind exists.

The upstream Deployment sets `runAsUser: 999` and no group. This image runs as uid and gid 65532, so the overlay sets
both to 65532 and keeps the upstream `runAsNonRoot: true`. The upstream manifests also add a `kube-rbac-proxy` sidecar
that serves metrics with authentication on port `8443`, and they bind the controller's metrics endpoint to
`127.0.0.1:8080`. That sidecar is not part of this image. For the full deployment flow, see the
[upstream component](https://github.com/kubeflow/notebooks/tree/v1.11.1/components/tensorboard-controller).

### Environment variables

The controller reads its settings from environment variables. The image does not set them; the upstream manifests load
them from the `tensorboard-controller-config` ConfigMap.

| Variable             | Description                                                                                                       | Upstream default              | Required |
| -------------------- | ----------------------------------------------------------------------------------------------------------------- | ----------------------------- | -------- |
| `TENSORBOARD_IMAGE`  | Image that each TensorBoard Deployment runs. The controller starts `/usr/local/bin/tensorboard` from this image.  | `tensorflow/tensorflow:2.5.1` | Yes      |
| `ISTIO_GATEWAY`      | Istio gateway that each VirtualService binds to.                                                                  | `kubeflow/kubeflow-gateway`   | Yes      |
| `ISTIO_HOST`         | Host that each VirtualService matches.                                                                            | `*`                           | Yes      |
| `RWO_PVC_SCHEDULING` | When `true`, schedules a TensorBoard pod on the node that already mounts its ReadWriteOnce PersistentVolumeClaim. | `True`                        | No       |

Keep `ISTIO_GATEWAY` and `ISTIO_HOST` set. If either is missing, the controller creates the Deployment and the Service,
then crashes with a nil pointer dereference while it builds the VirtualService.

## Common use cases

### Serve training logs from a PersistentVolumeClaim

Create a `Tensorboard` in the namespace that holds the PersistentVolumeClaim with your logs. A `spec.logspath` of the
form `pvc://<claim>/<subpath>` mounts that subpath of the claim read-only at `/tensorboard_logs/` in the TensorBoard
pod:

```yaml
apiVersion: tensorboard.kubeflow.org/v1alpha1
kind: Tensorboard
metadata:
  name: mnist
  namespace: ml-team
spec:
  logspath: pvc://training-logs/mnist
```

The controller creates a Deployment and a Service named `mnist`, and a VirtualService that routes
`/tensorboard/ml-team/mnist/` on the Istio gateway to the Service. The Service listens on port 80 and forwards to
TensorBoard on port 6006. For a quick check without the gateway, forward the Service port and open
`http://localhost:8080/`:

```bash
kubectl -n ml-team port-forward svc/mnist 8080:80
```

`spec.logspath` can also be an object store path, such as `gs://<bucket>/<path>` or `s3://<bucket>/<path>`. For `gs://`
paths, the controller mounts the Secret `user-gcp-sa` at `/secret/gcp` in the TensorBoard pod. The controller copies the
`Tensorboard` labels to the pod.

### Change the TensorBoard image or the Istio settings

Merge new values into the `tensorboard-controller-config` ConfigMap. Add this to the overlay from
[Run in Kubernetes](#run-in-kubernetes), and set the values for your cluster:

```yaml
configMapGenerator:
  - name: tensorboard-controller-config
    behavior: merge
    literals:
      - TENSORBOARD_IMAGE=tensorflow/tensorflow:2.19.0
      - ISTIO_GATEWAY=kubeflow/kubeflow-gateway
      - ISTIO_HOST=*
```

The controller only applies `TENSORBOARD_IMAGE` when it creates a TensorBoard Deployment. Existing `Tensorboard`
resources keep their image until you delete and recreate them.

### Run with leader election

Leader election ensures that only one controller manager is active at a time. Enable it if you run more than one
replica. Add this entry to the `patches` list of the overlay from [Run in Kubernetes](#run-in-kubernetes):

```yaml
- target:
    kind: Deployment
    name: tensorboard-controller-deployment
  patch: |-
    apiVersion: apps/v1
    kind: Deployment
    metadata:
      name: tensorboard-controller-deployment
    spec:
      replicas: 2
      template:
        spec:
          containers:
            - name: manager
              args:
                - --health-probe-bind-address=:8081
                - --metrics-bind-address=127.0.0.1:8080
                - --leader-elect
```

The patch replaces the manager's argument list, so it repeats the two upstream arguments. The upstream leader-election
Role already grants the Lease permissions, and the active replica holds the `kubeflow-tensorboard-controller` Lease in
the controller's namespace.

## FIPS variants

The `-fips` and `-fips-dev` tags, such as `1.11.1-debian13-fips` and `1.11.1-alpine3.24-fips`, are FIPS builds. They use
the Go FIPS 140-3 module and an OpenSSL FIPS provider on the operating system. The image metadata declares
`fips-compliant: true` and `stig-certified: true`. Use these tags when your environment requires FIPS-compliant builds.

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
