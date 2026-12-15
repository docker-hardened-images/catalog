## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kubeflow-trainer-controller-manager:<tag>`
- Mirrored image: `<your-namespace>/dhi-kubeflow-trainer-controller-manager:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## What's included in this Kubeflow Trainer Controller Manager image

This Docker Hardened Kubeflow Trainer Controller Manager image is the Kubernetes controller that reconciles `TrainJob`
resources into JobSets, using the `TrainingRuntime` and `ClusterTrainingRuntime` blueprints they refer to. It also
serves the validating and mutating admission webhooks for those resources. Upstream documents the project in the
[Kubeflow Trainer documentation](https://trainer.kubeflow.org/).

The Debian 13 runtime tag is `dhi.io/kubeflow-trainer-controller-manager:2.4.0-debian13` (also published as `2`, `2.4`,
and `2.4.0`), and the Alpine 3.24 runtime tag is `dhi.io/kubeflow-trainer-controller-manager:2.4.0-alpine3.24`. Use a
runtime tag in production.

## Start a Kubeflow Trainer Controller Manager image

The entrypoint is `/manager`, the same path as the upstream image, and the image has no default command. The controller
manager needs a Kubernetes cluster with its CRDs, RBAC rules, and webhook Service before it can reconcile anything, so
the local check is the flag listing:

```console
docker run --rm dhi.io/kubeflow-trainer-controller-manager:2.4.0-debian13 --help
```

## Install it on Kubernetes

The controller manager needs [JobSet](https://jobset.sigs.k8s.io/docs/installation/) in the cluster. Upstream installs
the controller manager, the CRDs, and a JobSet build from the `manifests/overlays/manager` kustomization into the
`kubeflow-system` namespace. The following kustomization uses that overlay at the `v2.4.0` tag and replaces the upstream
image with this image:

```yaml
# kustomization.yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization

resources:
  - github.com/kubeflow/trainer/manifests/overlays/manager?ref=v2.4.0

images:
  - name: ghcr.io/kubeflow/trainer/trainer-controller-manager
    newName: dhi.io/kubeflow-trainer-controller-manager
    newTag: 2.4.0-debian13
```

Apply it with `kubectl apply --server-side -k .`. Comment out the JobSet line in a copy of the overlay if JobSet is
already installed in the cluster.

To switch a controller manager that is already installed from the upstream manifests, replace the image of the `manager`
container in place:

```console
kubectl -n kubeflow-system set image deployment/kubeflow-trainer-controller-manager manager=dhi.io/kubeflow-trainer-controller-manager:2.4.0-debian13
```

The cluster must be able to pull from `dhi.io`. Add an [image pull secret](https://docs.docker.com/dhi/how-to/k8s/) on
the `kubeflow-trainer-controller-manager` ServiceAccount.

## Runtime behavior

The runtime image runs as the nonroot user (uid 65532) without any `securityContext` override, and the upstream
Deployment's `readOnlyRootFilesystem`, dropped capabilities, and `runtimeDefault` seccomp profile apply unchanged. The
controller manager serves the `/healthz` and `/readyz` probes on port 8081, Prometheus metrics over TLS on port 8443,
and the admission webhook on port 9443, which are the ports the upstream Deployment and Service use.

### Mount the webhook certificate for the nonroot user

The controller manager generates its own webhook certificate. It writes the certificate to the
`kubeflow-trainer-webhook-cert` Secret and the CA bundle to the `validator.trainer.kubeflow.org`
ValidatingWebhookConfiguration and the `defaulter.trainer.kubeflow.org` MutatingWebhookConfiguration, then reads the
certificate from `/tmp/k8s-webhook-server/serving-certs`, where the Deployment mounts that Secret read-only.

The upstream Deployment sets `defaultMode: 420` (0644) on that volume, so the nonroot user can read the files. With a
restrictive `defaultMode`, such as 256 (0400), and without an `fsGroup`, the files are readable only by root and the
webhook server cannot start. Keep `defaultMode: 420`, or set `fsGroup` to `65532` in the Pod `securityContext`.

## Differences from the upstream image

- **User.** Runtime images run as the nonroot user (uid 65532). The `dev` variants run as root.
- **Shell and package manager.** Runtime images include neither. The `dev` variants run as root and include `bash`,
  coreutils, findutils, and the distribution package manager (`apt` on Debian, `apk` on Alpine).
- **Entrypoint.** The same `/manager` path as upstream. It is a symlink to the packaged binary.

## FIPS variants

The `-fips` and `-fips-dev` tags, such as `2.4.0-fips` (Debian 13) and `2.4.0-alpine3.24-fips`, are FIPS builds. The
controller manager binary is built with the Go FIPS 140-3 cryptographic module, and the image includes an OpenSSL FIPS
provider. Use these tags when your environment requires FIPS-compliant builds.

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
