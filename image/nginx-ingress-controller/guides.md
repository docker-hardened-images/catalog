## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/nginx-ingress-controller:<tag>`
- Mirrored image: `<your-namespace>/dhi-nginx-ingress-controller:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

Ingress NGINX Controller is designed to run inside a Kubernetes cluster, driven by Kubernetes Ingress resources. Most
users deploy it via the upstream Helm chart or install manifests. Override the controller image repository/registry and
tag, and set both the controller UID and GID to 65532 as shown below. `docker run` is useful for a quick sanity check of
the image itself, but is not how the controller is normally deployed.

This image tracks the `rancher/ingress-nginx` fork rather than the canonical `kubernetes/ingress-nginx` project, which
posted a retirement notice ending best-effort maintenance in March 2026 with no further releases or security fixes. See
the image overview for details.

Upstream repository: https://github.com/rancher/ingress-nginx

### What's included in this nginx-ingress-controller image

The controller binaries come prebuilt from the `nginx-ingress-controller-1` package: the default
`/nginx-ingress-controller` binary, plus the `/dbg` and `/wait-shutdown` helper binaries, at the same root paths as the
upstream image. The package also carries the `/etc/nginx` Lua tree and template that the controller expects. NGINX and
its dynamic modules (Lua, Lua upstream, headers-more, set-misc, stream and stream-lua) are installed as packages rather
than compiled from source, and the Lua libraries that the controller's scripts load come from DHI packages. NGINX and
its modules come from the DHI package repositories on both distros.

## Run the nginx-ingress-controller container

The container's entry point is `catatonit` (an init process that supervises and forwards signals to the child process),
and its default command is `/nginx-ingress-controller`. To run the binary with extra flags, override the command with
the full binary path plus the flags you want, keeping the `catatonit` entry point intact.

### Basic usage

Print the version:

```bash
$ docker run --rm dhi.io/nginx-ingress-controller:<tag> /nginx-ingress-controller --version
```

Print help:

```bash
$ docker run --rm dhi.io/nginx-ingress-controller:<tag> /nginx-ingress-controller --help
```

### Deploy to Kubernetes

Brotli compression works: the image includes the nginx brotli filter and static modules on both variants, so
`enable-brotli: "true"` in the controller ConfigMap behaves as it does upstream.

This image does not include the nginx modules that upstream builds for ModSecurity, GeoIP2, OpenTelemetry, njs and
digest authentication, so these upstream options are not supported: `enable-modsecurity`,
`enable-owasp-modsecurity-crs`, `use-geoip2`, `enable-opentelemetry`, and digest authentication on an Ingress. Enabling
any of them makes the generated nginx configuration fail `nginx -t`, and the controller then stops applying
configuration. Leave them off in the controller ConfigMap and in the Ingress annotations.

Deploy using the upstream Helm chart or install manifests from the `rancher/ingress-nginx` repository, overriding the
controller image to point at the DHI image:

```bash
$ git clone --depth 1 --branch <release-tag> https://github.com/rancher/ingress-nginx.git
$ helm install nginx-ingress-controller ./ingress-nginx/charts/ingress-nginx \
  --namespace ingress-nginx --create-namespace \
  --set controller.image.registry=dhi.io \
  --set controller.image.image=nginx-ingress-controller \
  --set controller.image.tag=<tag> \
  --set controller.image.digest="" \
  --set controller.image.runAsUser=65532 \
  --set controller.image.runAsGroup=65532
```

Replace `<release-tag>` with the upstream tag that matches the image version, for example `v1.15.2-prime9`.

If your cluster can't pull directly from `dhi.io`, mirror the image to your own registry/namespace and set
`controller.image.registry` and `controller.image.image` accordingly.

The upstream chart always renders `runAsUser` and `runAsGroup` from `controller.image.runAsUser` and
`controller.image.runAsGroup`, and their defaults (`101` and `82`) assume upstream's own image, which runs as the
`www-data` user. This image runs as the nonroot user (UID/GID 65532) instead, and its writable directories are owned by
that UID/GID, so the command above sets both values to `65532`. Do the same when you substitute this image into the
upstream chart or manifests, otherwise the container fails to start.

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
