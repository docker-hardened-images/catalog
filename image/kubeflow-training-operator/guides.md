## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kubeflow-training-operator:<tag>`
- Mirrored image: `<your-namespace>/dhi-kubeflow-training-operator:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

Kubeflow Training Operator v1 is the Kubernetes controller that runs TFJob, PyTorchJob, XGBoostJob, PaddleJob, JAXJob,
and MPIJob (v1) training jobs. It also serves a validating admission webhook for TFJob, PyTorchJob, XGBoostJob,
PaddleJob, and JAXJob. The upstream manifests register no webhook rule for MPIJob, so the operator reconciles MPIJob
resources without validating them at admission. Configuration and the job APIs are documented upstream in the
[Training Operator V1 guides](https://trainer.kubeflow.org/en/latest/legacy-v1/index.html). Upstream ends support for V1
on June 4, 2027; plan a move to Kubeflow Trainer v2 with the
[upstream migration guide](https://trainer.kubeflow.org/en/latest/operator-guides/migration.html).

The Debian 13 runtime tag is `dhi.io/kubeflow-training-operator:1.9.4-debian13` (also published as `1`, `1.9`, and
`1.9.4`), and the Alpine 3.24 runtime tag is `dhi.io/kubeflow-training-operator:1.9.4-alpine3.24`. Use a runtime tag in
a cluster. Dev tags, such as `1.9.4-dev`, run as root. FIPS tags add `fips`, for example `1.9.4-fips`.

## Start a Kubeflow Training Operator image

The entrypoint is `/manager`, the same path as the upstream image, and the image has no default command. The operator
needs a Kubernetes cluster with its CRDs, RBAC rules, and webhook Service before it can reconcile anything, so the local
check below prints the available flags:

```bash
docker run --rm dhi.io/kubeflow-training-operator:1.9.4-debian13 --help
```

The binary has no `--version` flag.

### Run in Kubernetes

Upstream installs the operator from the `manifests/overlays/standalone` kustomization into the `kubeflow` namespace. The
following kustomization uses that overlay at the `v1.9.4` tag and replaces the upstream operator image with this image:

```yaml
# kustomization.yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - github.com/kubeflow/trainer/manifests/overlays/standalone?ref=v1.9.4
images:
  - name: ghcr.io/kubeflow/training-v1/training-operator
    newName: dhi.io/kubeflow-training-operator
    newTag: 1.9.4-debian13
```

Apply it with server-side apply, as upstream does:

```bash
kubectl apply --server-side -k .
```

To switch an operator that is already installed from the upstream manifests, replace the image of the
`training-operator` container in place:

```bash
kubectl -n kubeflow set image deployment/training-operator training-operator=dhi.io/kubeflow-training-operator:1.9.4-debian13
```

Your cluster must be able to pull from `dhi.io`, for example through an
[image pull secret](https://docs.docker.com/dhi/how-to/k8s/) on the `training-operator` ServiceAccount.

The upstream Deployment starts the container with `command: [/manager]`, which this image keeps, so the command needs no
change. The Deployment also needs no `securityContext` change: the upstream image runs as root, and this image already
runs as the nonroot user (uid 65532) without one. The operator serves Prometheus metrics on port 8080, the `/healthz`
and `/readyz` probes on port 8081, and the admission webhook on port 9443, which are the ports the upstream Service and
probes use.

## Common use cases

### Replace the images the operator adds to training jobs

Two flags set images that the operator places in the Pods it creates for your jobs. This image keeps the upstream
defaults:

- `--pytorch-init-container-image` (default `alpine:3.10`) is the image of the init container on PyTorchJob Worker Pods.
  The init container runs a `sh -c` loop that uses `seq`, `nslookup`, and `sleep` to wait until the Master's Service
  name resolves.
- `--mpi-kubectl-delivery-image` (default `ghcr.io/kubeflow/training-v1/kubectl-delivery:latest`) is the image of the
  init container on MPIJob launcher Pods. It copies `kubectl` into the launcher with its own entrypoint, so the
  replacement must be the same upstream image. Pin the `v1-93c5489` tag, which matches the upstream operator build, or a
  copy in your own registry, instead of `latest`.

`dhi.io/busybox:1` provides `sh`, `seq`, `nslookup`, and `sleep`, but its `nslookup` exits with an error for the short
Master name when any DNS search domain returns `NXDOMAIN`, even after it resolves the name. The upstream init container
template looks up the short name, so with this image every lookup fails. The loop retries every two seconds up to
`--pytorch-init-container-max-tries` times (100 by default), then exits with an error, and the Worker never starts. The
operator reads a replacement template from `/etc/config/initContainer.yaml` (the
`--pytorch-init-container-template-file` default). Save this template, which looks up the fully qualified Service name
instead, as `initContainer.yaml` next to the kustomization:

```yaml
# initContainer.yaml
- name: init-pytorch
  image: {{.InitContainerImage}}
  imagePullPolicy: IfNotPresent
  env:
    - name: POD_NAMESPACE
      valueFrom:
        fieldRef:
          fieldPath: metadata.namespace
  resources:
    limits:
      cpu: 100m
      memory: 20Mi
    requests:
      cpu: 50m
      memory: 10Mi
  command: ['sh', '-c', 'err=1;for i in $(seq {{.MaxTries}}); do if nslookup {{.MasterAddr}}.$POD_NAMESPACE.svc.cluster.local; then err=0 && break; fi;echo waiting for master; sleep 2; done; exit $err']
```

The operator fills in `{{.InitContainerImage}}`, `{{.MasterAddr}}`, and `{{.MaxTries}}`. If your cluster domain is not
`cluster.local`, change it in the `command`. Then extend the kustomization from [Run in Kubernetes](#run-in-kubernetes)
to set both flags and mount the template:

```yaml
# kustomization.yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
namespace: kubeflow
resources:
  - github.com/kubeflow/trainer/manifests/overlays/standalone?ref=v1.9.4
images:
  - name: ghcr.io/kubeflow/training-v1/training-operator
    newName: dhi.io/kubeflow-training-operator
    newTag: 1.9.4-debian13
configMapGenerator:
  - name: pytorch-init-container
    files:
      - initContainer.yaml
patches:
  - patch: |-
      apiVersion: apps/v1
      kind: Deployment
      metadata:
        name: training-operator
      spec:
        template:
          spec:
            containers:
              - name: training-operator
                args:
                  - --pytorch-init-container-image=dhi.io/busybox:1
                  - --mpi-kubectl-delivery-image=ghcr.io/kubeflow/training-v1/kubectl-delivery:v1-93c5489
                volumeMounts:
                  - name: pytorch-init-container
                    mountPath: /etc/config
                    readOnly: true
            volumes:
              - name: pytorch-init-container
                configMap:
                  name: pytorch-init-container
```

The init container runs in the namespace of each PyTorchJob, so those Pods must be able to pull `dhi.io/busybox:1`. Add
an `imagePullSecrets` entry to the Worker Pod template of the job, or attach the pull secret to the ServiceAccount the
job's Pods use.

### Mount the webhook certificate for the nonroot user

The operator generates its own webhook certificate. It writes the certificate to the `training-operator-webhook-cert`
Secret and the CA bundle to the `validator.training-operator.kubeflow.org` ValidatingWebhookConfiguration, then reads
the certificate from `/tmp/k8s-webhook-server/serving-certs`, where the Deployment mounts that Secret read-only. The
operator writes no other files.

Upstream mounts the Secret with `defaultMode: 420` (0644), which uid 65532 can read. If you set a stricter mode, such as
`defaultMode: 256` (0400), without an `fsGroup`, the files are readable only by root: the operator stops right after
`Starting webhook server` and the Pod restarts in `CrashLoopBackOff`. Keep `defaultMode: 420`, or set `fsGroup` to the
image's group by adding this entry to the `patches` list of the kustomization:

```yaml
- patch: |-
    apiVersion: apps/v1
    kind: Deployment
    metadata:
      name: training-operator
    spec:
      template:
        spec:
          securityContext:
            fsGroup: 65532
```

## Non-hardened images vs. Docker Hardened Images

- **User.** The upstream image runs as root (uid 0). The runtime and FIPS images run as `nonroot` (uid and gid 65532),
  and the upstream Deployment runs them without changes. A restrictive mode on the webhook certificate Secret needs an
  `fsGroup`, as described in
  [Mount the webhook certificate for the nonroot user](#mount-the-webhook-certificate-for-the-nonroot-user).
- **Shell and package manager.** Runtime images include neither. The `dev` variants run as root and include `bash`,
  coreutils, findutils, and the distribution package manager (`apt` on Debian, `apk` on Alpine).
- **Injected images.** The flag defaults are the same as upstream, so PyTorchJob and MPIJob Pods still pull
  `alpine:3.10` and `kubectl-delivery:latest` unless you override them, as described in
  [Replace the images the operator adds to training jobs](#replace-the-images-the-operator-adds-to-training-jobs).

## FIPS variants

The `-fips` and `-fips-dev` tags, such as `1.9.4-fips` (Debian 13) and `1.9.4-alpine3.24-fips`, are FIPS builds. The
operator binary is built with the Go FIPS 140-3 cryptographic module, and the image includes an OpenSSL FIPS provider.
Use these tags when your environment requires FIPS-compliant builds.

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
