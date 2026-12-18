## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kubeflow-jupyter-web-app:<tag>`
- Mirrored image: `<your-namespace>/dhi-kubeflow-jupyter-web-app:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start a Kubeflow Jupyter Web App image

The Jupyter Web App serves its UI and REST API on port `5000`. It needs two things from its environment:

- **Access to the Kubernetes API.** Inside a cluster, the app uses its Pod's service account. Outside a cluster, it
  reads the kubeconfig at `KUBECONFIG`, or at `$HOME/.kube/config`. With neither, the gunicorn workers fail to boot with
  `Invalid kube-config file. No configuration found.`
- **A user identity on every request.** The app reads the user name from the `kubeflow-userid` request header. In a
  Kubeflow deployment, the Istio gateway and oauth2-proxy set this header after the user logs in. Requests without it
  get `401 Unauthorized`. Only `/healthz/liveness`, `/healthz/readiness`, and `/metrics` are open without it.

Replace `<tag>` with a published tag, such as `1.11.1-debian13` or `1.11.1-alpine3.24`.

### Basic usage

The following command runs the app against the cluster in your kubeconfig:

```bash
docker run -d --name jupyter-web-app -p 127.0.0.1:5000:5000 \
  --user "$(id -u):$(id -g)" \
  -v "$HOME/.kube/config:/kubeconfig:ro" \
  -e KUBECONFIG=/kubeconfig \
  dhi.io/kubeflow-jupyter-web-app:<tag>
```

The port is published on `127.0.0.1` only, because the app trusts the user header of every request it receives.

The image runs as uid 65532 by default. A kubeconfig is usually readable only by its owner (mode `0600`), and uid 65532
cannot open it, so the workers exit with `PermissionError: [Errno 13] Permission denied: '/kubeconfig'`. The `--user`
flag runs the app as your own uid so it can read the file. That uid has no home directory in the image, so gunicorn logs
`Control server error: [Errno 13] Permission denied: '/.gunicorn'` at startup. The control socket is optional and the
app keeps serving.

The kubeconfig must embed its credentials and point at an API server address that the container can reach. A server
address of `127.0.0.1` refers to the container itself, not to your host.

Check that the app is ready, then request the UI with a user header:

```bash
curl http://localhost:5000/healthz/readiness
curl -H "kubeflow-userid: user@example.com" http://localhost:5000/
```

Before each Kubernetes API call, the app checks the user in the header with a `SubjectAccessReview`. That user needs
RBAC permissions on Notebooks and related resources in the namespace it works in. In Kubeflow, user profiles grant these
permissions.

### Environment variables

The app reads the following variables. The upstream manifests set them through a ConfigMap named `parameters`. For the
full list, see the
[upstream source](https://github.com/kubeflow/notebooks/tree/v1.11.1/components/crud-web-apps/jupyter).

| Variable             | Description                                                                                                    | Default              | Required |
| -------------------- | -------------------------------------------------------------------------------------------------------------- | -------------------- | -------- |
| `KUBECONFIG`         | Path to the kubeconfig. Used only when the app does not run in a cluster.                                      | `$HOME/.kube/config` | No       |
| `APP_PREFIX`         | URL path the UI is served under. Written into the page's `<base href>`. The upstream manifests use `/jupyter`. | `/`                  | No       |
| `USERID_HEADER`      | Request header that carries the user name.                                                                     | `kubeflow-userid`    | No       |
| `USERID_PREFIX`      | Text removed from the header value to get the user name. The upstream manifests set it to an empty value.      | `:`                  | No       |
| `APP_SECURE_COOKIES` | Sets the `Secure` flag on the `XSRF-TOKEN` cookie. Set it to `false` when you serve the UI over plain HTTP.    | `true`               | No       |
| `APP_DISABLE_AUTH`   | Skips the user header check and the `SubjectAccessReview` calls. Use it only for local testing.                | `false`              | No       |

A browser does not send the `kubeflow-userid` header. To open the UI in a browser on your machine, turn off the user
check and the `Secure` cookie flag:

```bash
docker run -d --name jupyter-web-app -p 127.0.0.1:5000:5000 \
  --user "$(id -u):$(id -g)" \
  -v "$HOME/.kube/config:/kubeconfig:ro" \
  -e KUBECONFIG=/kubeconfig \
  -e APP_DISABLE_AUTH=true \
  -e APP_SECURE_COOKIES=false \
  dhi.io/kubeflow-jupyter-web-app:<tag>
```

Then open http://localhost:5000. With `APP_DISABLE_AUTH=true`, every request runs with the permissions of the kubeconfig
user, so do not use it in a shared deployment, and never publish the port on an address other hosts can reach.

### Run in Kubernetes

The following overlay uses the upstream `manifests/base` kustomization at the `v1.11.1` tag. It installs the app's
service account, RBAC rules, ConfigMaps, Service, and Deployment in the `kubeflow` namespace. The overlay replaces the
upstream image with this image and runs the app as uid and gid 65532, the image's numeric user and group:

```yaml
# kustomization.yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - github.com/kubeflow/notebooks/components/crud-web-apps/jupyter/manifests/base?ref=v1.11.1
images:
  - name: ghcr.io/kubeflow/notebooks/jupyter-web-app
    newName: dhi.io/kubeflow-jupyter-web-app
    newTag: 1.11.1-debian13
patches:
  - target:
      kind: Deployment
      name: jupyter-web-app-deployment
    patch: |-
      - op: replace
        path: /spec/template/spec/containers/0/securityContext/runAsUser
        value: 65532
      - op: add
        path: /spec/template/spec/containers/0/securityContext/runAsGroup
        value: 65532
```

Create the namespace if it does not exist, then apply the overlay:

```bash
kubectl create namespace kubeflow
kubectl apply -k .
```

Your cluster must be able to pull from `dhi.io`, for example through an image pull secret.

The upstream Deployment sets `runAsUser: 1000`, and that also works with this image. The only files the app must write
are gunicorn's worker heartbeat files in `/tmp`, which any uid can write. The upstream Deployment mounts the spawner
form configuration at `/etc/config` and the logo images at `/src/apps/default/static/assets/logos`. Both paths work
unchanged.

To reach the app without a Kubeflow gateway, forward the Service port and send the user header yourself:

```bash
kubectl -n kubeflow port-forward svc/jupyter-web-app-service 8080:80
```

```bash
curl -H "kubeflow-userid: user@example.com" http://localhost:8080/api/config
```

The upstream manifests set `APP_PREFIX=/jupyter`, so the UI expects the Kubeflow gateway to route `/jupyter/` to the
Service. To list and create notebook servers, the cluster also needs the `Notebook` CRD and a controller that reconciles
it, such as `dhi.io/kubeflow-notebook-controller:1.11.1-debian13`. For the full Kubeflow deployment, see the
[Kubeflow Notebooks documentation](https://www.kubeflow.org/docs/components/notebooks/).

## Common Kubeflow Jupyter Web App use cases

### Customize the notebook server form

The spawner form defaults, such as the notebook images, CPU, memory, GPUs, and volumes, come from
`/etc/config/spawner_ui_config.yaml`. The upstream manifests generate it from a ConfigMap named `config`. To change it,
download the upstream file next to your `kustomization.yaml`:

```bash
curl -fsSLo spawner_ui_config.yaml https://raw.githubusercontent.com/kubeflow/notebooks/v1.11.1/components/crud-web-apps/jupyter/manifests/base/configs/spawner_ui_config.yaml
```

Edit the file, then add this generator to the overlay from [Run in Kubernetes](#run-in-kubernetes) and apply it again
with `kubectl apply -k .`:

```yaml
configMapGenerator:
  - name: config
    behavior: replace
    files:
      - spawner_ui_config.yaml
```

The ConfigMap name changes with its content, so the Deployment rolls out new Pods that read the new file. The
`/api/config` request from the previous section returns the new values.

## Non-hardened images vs. Docker Hardened Images

- **Entrypoint.** The entrypoint runs gunicorn directly with the upstream options:
  `gunicorn -w 3 --bind 0.0.0.0:5000 --access-logfile - entrypoint:app`. The upstream image runs the same command
  through `/bin/bash -c`, which ignores any arguments after the image name. This image passes those arguments, or the
  `args` of a Kubernetes container, to gunicorn. An option that takes one value replaces the default, so `--workers 1`
  after the image name runs one worker. `--bind` adds a listener next to `0.0.0.0:5000` instead of replacing it, so to
  serve on another port only, override the whole command. The `GUNICORN_CMD_ARGS` variable works as it does upstream: it
  can add options such as `--worker-class gevent` or `--timeout 120`, but it cannot change `-w`, `--bind`, or
  `--access-logfile`.
- **No shell.** The runtime images have no `/bin/bash`, so a `command` override that starts with `/bin/bash -c` fails.
  The application's virtual environment is first on `PATH`, so a `command` can call `gunicorn` or `python` directly.
  `/usr/local/bin/gunicorn`, the path upstream's image uses, links to the same gunicorn.
- **Platforms.** The image is built for `linux/amd64` and `linux/arm64`. The upstream image is also built for
  `linux/ppc64le`.
- **FIPS environment.** The FIPS variants also set `OPENSSL_CONF`, `OPENSSL_MODULES`, and `SSL_CERT_FILE`, so that
  Python and the `cryptography` package load the FIPS provider and the system CA bundle.
- **User.** The runtime images run as `nonroot` (uid and gid 65532). The upstream image runs as root, and its Deployment
  manifest sets uid 1000. Files that you mount, such as a kubeconfig, must be readable by the uid the container runs as.
- **No pip.** The application's Python virtual environment does not include `pip`, in any variant. The upstream image
  ships pip in its system site-packages, so a Dockerfile that runs `pip install` on top of the upstream image does not
  work on this image.
- **Dev variants.** The `dev` variants run as root and include a shell, `coreutils`, `findutils`, and the system package
  manager: `apt` on Debian and `apk` on Alpine.

## FIPS variants

The `-fips` and `-fips-dev` tags, such as `1.11.1-debian13-fips` and `1.11.1-alpine3.24-fips`, include the OpenSSL FIPS
provider and configure OpenSSL to use it. Python's `ssl` and `hashlib` modules and the `cryptography` package all use
this OpenSSL, so they refuse algorithms that FIPS 140 does not approve. For example, this command fails with
`UnsupportedDigestmodError` on a FIPS tag:

```bash
docker run --rm --entrypoint python dhi.io/kubeflow-jupyter-web-app:<tag> -c "import hashlib; hashlib.md5(b'test')"
```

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
