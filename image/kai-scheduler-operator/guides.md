## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kai-scheduler-operator:<tag>`
- Mirrored image: `<your-namespace>/dhi-kai-scheduler-operator:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

The operator is the KAI Scheduler component that installs and manages the rest of KAI Scheduler. It watches the
cluster-wide `kai-config` Config resource and creates the scheduler, binder, admission webhook and the other components
from it. The KAI Scheduler Helm chart deploys the operator, so you normally run this image as part of a KAI Scheduler
installation. Upstream documentation is at https://github.com/kai-scheduler/KAI-scheduler.

Use the image line that matches your KAI Scheduler release, which is one of `0.22`, `0.19`, `0.18`, `0.16`, `0.14` or
`0.12`. The tags `<version>`, `0.22` and `0` are the Debian 13 runtime image. Alpine 3.24 tags carry `-alpine3.24`, for
example `<version>-alpine3.24`. Replace `<version>` with the version you want, such as the latest `0.22` release.

## Start a kai-scheduler-operator image

The entrypoint is `/workspace/app`, the same as upstream, and the image sets no command. Arguments that you pass to
`docker run` are flags for the operator. Runtime tags run as user `65532` and contain no shell. There is no version
flag.

### Basic usage

```bash
docker run --rm dhi.io/kai-scheduler-operator:<tag> --help
```

### Quick start in a cluster

Run the operator through the KAI Scheduler Helm chart, then switch the operator Deployment to this image. The steps are
in [Use this image in a KAI Scheduler installation](#use-this-image-in-a-kai-scheduler-installation).

### Running outside a cluster

A `docker run` against an existing cluster starts the operator, but it reconciles nothing unless the cluster already has
everything the chart sets up. That means the KAI Scheduler CRDs, the `kai-config` Config, and the `kai-scheduler`,
`kai-scale-adjust` and `kai-resource-reservation` namespaces. The kubeconfig must work inside the container as user
`65532`, so it can't rely on an exec credential plugin, and no other operator may run against the same cluster.

The operator serves Prometheus metrics on port `8080` at `/metrics` and health checks on port `8081` at `/healthz` and
`/readyz`. The image declares both ports. Always pass `--namespace`. It defaults to `kai-scheduler` on `0.16`, `0.18`,
`0.19` and `0.22`, but to `runai-engine` on `0.12` and `0.14`.

### Common flags

`--namespace` sets the namespace where the operator creates the KAI Scheduler components. `--metrics-bind-address` and
`--health-probe-bind-address` move the metrics and health listeners, which default to `:8080` and `:8081`.
`--leader-elect` turns on leader election when you run more than one replica. `--qps` and `--burst` limit requests to
the API server and default to `50` and `300`. `--image-pull-secret` names a pull secret for the component images.

The operator builds each component image from two environment variables. `MS_REPOSITORY` is the registry and `MS_TAG` is
the tag, so the binder image is `$MS_REPOSITORY/binder:$MS_TAG` unless `kai-config` sets another one.

## Common kai-scheduler-operator use cases

### Use this image in a KAI Scheduler installation

The KAI Scheduler Helm chart uses one registry, `global.registry`, for the operator image and for every image the
operator deploys. So chart values alone can't point only the operator at `dhi.io`. Install the chart as usual, then
switch the operator Deployment to this image. These steps use chart `v0.19.1`.

1. Create the namespace and a pull secret for `dhi.io`.

   ```bash
   kubectl create namespace kai-scheduler
   kubectl -n kai-scheduler create secret docker-registry dhi-pull-secret \
     --docker-server=dhi.io --docker-username=<username> --docker-password=<token>
   ```

1. Install KAI Scheduler with the pull secret.

   ```bash
   helm upgrade -i kai-scheduler oci://ghcr.io/kai-scheduler/kai-scheduler/kai-scheduler \
     --version v0.19.1 --namespace kai-scheduler \
     --set 'global.imagePullSecrets[0].name=dhi-pull-secret'
   ```

1. Point the operator at this image. Use a runtime tag. The `-dev` tags run as root.

   ```bash
   kubectl -n kai-scheduler set image deployment/kai-operator operator=dhi.io/kai-scheduler-operator:<version>
   kubectl -n kai-scheduler rollout status deployment/kai-operator
   ```

The chart keeps setting `MS_REPOSITORY` and `MS_TAG` from its own values, so the components the operator deploys keep
their upstream images. Each `helm upgrade` switches the operator back to the upstream image, so run the `set image` step
again after each upgrade.

To select a FIPS image, put the `-fips` tag in the `set image` step, for example `<version>-fips`. The chart's
`global.fipsMode=only` setting adds `GODEBUG=fips140=only,tlsmlkem=0` to the operator, and the FIPS tags run with it.

### Check that the operator reconciles

The operator creates the components once the `kai-config` Config exists. The chart creates it after the install.

```bash
kubectl get configs.kai.scheduler kai-config
kubectl -n kai-scheduler get deployments
```

The list shows `kai-operator` and the components it created, such as `binder` and `admission`.

### Read the metrics

```bash
kubectl -n kai-scheduler port-forward deployment/kai-operator 8080:8080
```

In a second terminal, `curl -s http://localhost:8080/metrics` lists the controller-runtime metrics, for example
`controller_runtime_reconcile_total`.

## Non-hardened images vs. Docker Hardened Images

- **Binary path:** `/workspace/app` is a symlink to `/usr/bin/kai-scheduler-operator`, which is also on `PATH` as
  `kai-scheduler-operator`. Upstream ships the binary itself at `/workspace/app`. To copy the binary into another image,
  copy `/usr/bin/kai-scheduler-operator`.
- **License files:** Upstream ships `COPYRIGHT` and `NOTICE` in `/workspace`. This image ships them with `LICENSE` under
  `/usr/share/licenses/`.
- **User:** Runtime and FIPS runtime tags run as user `65532`, the same as upstream. The `-dev` tags run as root.
- **Shell:** Like upstream, the runtime tags have no shell. The `-dev` tags add `bash`, coreutils, findutils, and the
  package manager (`apk` on Alpine, `apt` on Debian) for debugging and multi-stage builds.
- **Base:** The image is built on Debian 13 or Alpine 3.24 and includes CA certificates and time zone data.

## FIPS variants

- The `-fips` and `-fips-dev` tags build the operator with the Go FIPS 140-3 cryptographic module, with `fips140=on` as
  the default runtime setting. They also include the OpenSSL FIPS provider.
- FIPS tags exist on every line, including `0.12` and `0.14`, where upstream publishes no FIPS image. For example
  `<version>-fips` (Debian 13), `<version>-alpine3.24-fips`, and `<version>-alpine3.24-fips-dev`.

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
