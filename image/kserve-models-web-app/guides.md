## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kserve-models-web-app:<tag>`
- Mirrored image: `<your-namespace>/dhi-kserve-models-web-app:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start a KServe Models Web App image

This image is the KServe Models Web App from the [kserve/models-web-app](https://github.com/kserve/models-web-app)
project. It is a Flask backend and an Angular UI for creating, inspecting, editing, and deleting KServe
`InferenceService` and `InferenceGraph` resources in Kubernetes namespaces. See the upstream README for the full feature
set.

The entrypoint starts gunicorn with three gevent workers on port `5000`. Runtime tags, such as `1.1.1-debian13` and
`1.1.1-alpine3.24`, run as uid and gid `65532`. When the app starts, it loads a Kubernetes configuration. In a cluster,
it uses the pod's service account. Outside a cluster, it reads the file named by `KUBECONFIG`, or `.kube/config` in the
home directory of the user it runs as when `KUBECONFIG` is unset (`/home/nonroot/.kube/config` on runtime tags). If it
finds no usable configuration, the gunicorn worker fails to boot and the container exits.

### Deploy in Kubernetes

The following overlay uses the upstream `manifests/kustomize/base` kustomization at the `v1.1.1` tag. It creates the
service account, the cluster role and binding, the `kserve-models-web-application-config` ConfigMap, the Service (port
`80` to `5000`), and the Deployment in the `kserve` namespace. The overlay replaces the upstream image with this image
and runs the container as uid and gid 65532, the image's numeric user and group:

```yaml
# kustomization.yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - github.com/kserve/models-web-app/manifests/kustomize/base?ref=v1.1.1
images:
  - name: ghcr.io/kserve/models-web-app
    newName: dhi.io/kserve-models-web-app
    newTag: 1.1.1-debian13
patches:
  - target:
      kind: Deployment
      name: kserve-models-web-application
    patch: |-
      - op: replace
        path: /spec/template/spec/containers/0/securityContext/runAsUser
        value: 65532
      - op: add
        path: /spec/template/spec/containers/0/securityContext/runAsGroup
        value: 65532
```

The base does not create the `kserve` namespace; create it first if it does not exist. The app manages KServe resources,
so the cluster also needs the KServe CustomResourceDefinitions. Then apply the overlay:

```bash
kubectl apply -k .
```

Your cluster must be able to pull from `dhi.io`, for example through an image pull secret.

The upstream Deployment sets `runAsUser: 1000`, `runAsNonRoot: true`, `allowPrivilegeEscalation: false`, and drops all
capabilities. The image also starts under uid 1000, but use 65532: gunicorn opens a control socket under the user's home
directory, which is `/home/nonroot` for 65532. Under uid 1000 the home directory is `/`, and gunicorn logs
`Control server error: [Errno 13] Permission denied: '/.gunicorn'` at startup. The app still serves requests. The
upstream image logs the same error under uid 1000.

The base ConfigMap sets `APP_DISABLE_AUTH="True"`, so the app checks no user: anyone who can reach the Service acts with
the app's cluster-wide permissions. In a Kubeflow installation, replace `manifests/kustomize/base` with
`manifests/kustomize/overlays/kubeflow` in `resources`. That overlay deploys to the `kubeflow` namespace, turns user
checks on with the `kubeflow-userid` header, serves the app under `/kserve-endpoints`, and adds the Istio VirtualService
and AuthorizationPolicy. The `images` and `patches` entries stay the same. With that overlay, open the app through the
Kubeflow central dashboard or your Istio ingress at `/kserve-endpoints/`; the port-forward checks and the UI override
below apply to the base deployment only.

To check the base deployment, forward the Service port:

```bash
kubectl -n kserve port-forward svc/kserve-models-web-application 8080:80
```

Then, in another terminal, list the InferenceServices in a namespace. Replace `default` with your namespace:

```bash
curl http://localhost:8080/api/namespaces/default/inferenceservices
```

### Open the UI through a port-forward

This section applies to the base deployment, not the Kubeflow overlay. The image serves the UI under `APP_PREFIX`,
`/models` by default, and expects a proxy to strip that prefix. Through a plain port-forward, the browser requests the
UI's scripts under `/models/static/`, and the app answers with its index page instead of the scripts. To open the UI at
`http://localhost:8080/`, add the following to the overlay. `APP_SECURE_COOKIES=false` lets the browser keep the CSRF
cookie over plain HTTP:

```yaml
configMapGenerator:
  - name: kserve-models-web-application-config
    behavior: merge
    literals:
      - APP_PREFIX=/
      - APP_SECURE_COOKIES=false
```

The page loads `/dashboard_lib.bundle.js`, which the Kubeflow central dashboard serves. The web app does not include
that script. When you open the web app directly, that request returns the app's own index page instead of the script.
The upstream image behaves the same way.

### Run with a read-only root filesystem

To set `readOnlyRootFilesystem: true`, add the following entry to the `patches` list of the overlay. gunicorn writes
worker temporary files to `/tmp`, so the patch mounts an `emptyDir` there. Without it, gunicorn fails with
`No usable temporary directory found` and the container exits. The patch also passes `--no-control-socket` to gunicorn,
because the read-only `/home/nonroot` cannot hold the control socket:

```yaml
- target:
    kind: Deployment
    name: kserve-models-web-application
  patch: |-
    - op: add
      path: /spec/template/spec/containers/0/securityContext/readOnlyRootFilesystem
      value: true
    - op: add
      path: /spec/template/spec/containers/0/args
      value: ["--no-control-socket"]
    - op: add
      path: /spec/template/spec/containers/0/volumeMounts
      value: [{name: tmp, mountPath: /tmp}]
    - op: add
      path: /spec/template/spec/volumes
      value: [{name: tmp, emptyDir: {}}]
```

### Run locally with Docker

To try the app outside a cluster, save a kubeconfig as `kubeconfig` in the current directory. The file must be readable
by uid 65532, and its server address must be reachable from inside the container (`127.0.0.1` refers to the container,
not your host). The following command turns user checks off, so the app acts with the kubeconfig's credentials, and
publishes the port on `127.0.0.1` only, so other hosts cannot reach it. Use it only for local testing:

```bash
docker run -d --name models-web-app -p 127.0.0.1:5000:5000 \
  -v "$PWD/kubeconfig:/kube/config:ro" \
  -e KUBECONFIG=/kube/config \
  -e APP_PREFIX=/ \
  -e APP_DISABLE_AUTH=true \
  -e APP_SECURE_COOKIES=false \
  dhi.io/kserve-models-web-app:<tag>
```

Open `http://127.0.0.1:5000/` in a browser. The health probes and the configuration endpoint answer without a cluster
connection:

```bash
curl http://127.0.0.1:5000/healthz/readiness
curl http://127.0.0.1:5000/api/config
```

Without `APP_DISABLE_AUTH=true`, the UI and the API answer `401` unless the request carries the user header
(`kubeflow-userid` by default). The health probes and `/metrics` do not need it.

Remove the container when you are done:

```bash
docker rm -f models-web-app
```

### Pass options to gunicorn

Arguments after the image name are appended to the gunicorn command line, as in the upstream image. gunicorn uses the
last value of a repeated option, so `--workers 1` replaces the default `-w 3`:

```bash
docker run -d --name models-web-app -p 127.0.0.1:5000:5000 \
  -v "$PWD/kubeconfig:/kube/config:ro" \
  -e KUBECONFIG=/kube/config \
  dhi.io/kserve-models-web-app:<tag> --workers 1 --timeout 120
```

In Kubernetes, set the same options in the container's `args`. To replace the whole command line instead, set `command`
to `/usr/lib/kserve-models-web-app/venv/bin/gunicorn` with the full argument list, ending in `entrypoint:app`.

gunicorn also reads options from `GUNICORN_CMD_ARGS`. The upstream Deployment sets
`GUNICORN_CMD_ARGS=--limit-request-field_size 32000`, so the app accepts large cookies from an authenticating proxy.
Without it, gunicorn answers `431` to a request header line longer than 8190 bytes. Set the same variable when you run
the image outside that Deployment.

### Environment variables

The app reads these variables. The image sets `APP_PREFIX` and `APP_VERSION`.

| Variable                   | Description                                                                                                                                                                                                                                | Default                                            |
| -------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | -------------------------------------------------- |
| `APP_PREFIX`               | Path the UI is served under. Sets the page's `<base href>` and the CSRF cookie path.                                                                                                                                                       | `/models`                                          |
| `APP_VERSION`              | App the entrypoint loads. `v1beta1` is the only one shipped; with any other value, every worker exits and none serves.                                                                                                                     | `v1beta1`                                          |
| `APP_DISABLE_AUTH`         | `true` skips the user header check and the SubjectAccessReviews for each request.                                                                                                                                                          | `false`                                            |
| `APP_SECURE_COOKIES`       | Marks the CSRF cookie `Secure`. Set to `false` only for plain-HTTP access.                                                                                                                                                                 | `true`                                             |
| `CSRF_SAMESITE`            | `SameSite` attribute of the CSRF cookie: `Strict`, `Lax`, or `None`.                                                                                                                                                                       | `Strict`                                           |
| `USERID_HEADER`            | Request header that carries the user name.                                                                                                                                                                                                 | `kubeflow-userid`                                  |
| `USERID_PREFIX`            | String removed from the header value to get the user name.                                                                                                                                                                                 | `:`                                                |
| `ALLOWED_NAMESPACES`       | Comma-separated namespaces the UI's namespace list offers. Names that do not exist are ignored; if none exist, or the variable is unset, the list offers all namespaces. It limits what the UI lists, not which namespaces the API serves. | not set                                            |
| `GRAFANA_PREFIX`           | Path of the Grafana instance that the UI links metrics dashboards to.                                                                                                                                                                      | `/grafana`                                         |
| `GRAFANA_CPU_MEMORY_DB`    | Grafana dashboard for CPU and memory metrics.                                                                                                                                                                                              | `db/knative-serving-revision-cpu-and-memory-usage` |
| `GRAFANA_HTTP_REQUESTS_DB` | Grafana dashboard for HTTP request metrics.                                                                                                                                                                                                | `db/knative-serving-revision-http-requests`        |
| `KUBECONFIG`               | Kubeconfig file to use when the app runs outside a cluster.                                                                                                                                                                                | not set                                            |
| `GUNICORN_CMD_ARGS`        | Extra gunicorn options. See [Pass options to gunicorn](#pass-options-to-gunicorn).                                                                                                                                                         | not set                                            |

### Use a dev variant

The `-dev` tags, such as `1.1.1-debian13-dev` and `1.1.1-alpine3.24-dev`, keep the same entrypoint but run as root and
add `bash`, `coreutils`, and `findutils`, with `apt` on Debian or `apk` on Alpine. To open a shell instead of starting
the app, override the entrypoint and use a `-dev` tag:

```bash
docker run --rm -it --entrypoint bash dhi.io/kserve-models-web-app:<tag>
```

## Non-hardened images vs. Docker Hardened Images

- **User.** The upstream image runs as root, and the upstream Deployment sets uid 1000. Runtime tags run as the
  `nonroot` user, uid and gid 65532. See [Deploy in Kubernetes](#deploy-in-kubernetes) for the security context to use.
- **Kubeconfig outside a cluster.** Without `KUBECONFIG`, the app reads `.kube/config` in the home directory of the user
  it runs as. The upstream image runs as root, so a kubeconfig mounted at `/root/.kube/config` works there. Runtime tags
  look in `/home/nonroot/.kube/config` instead, so a file mounted at the upstream path is not found and the worker fails
  with `Invalid kube-config file. No configuration found.` Mount the file at `/home/nonroot/.kube/config`, or at another
  path with `KUBECONFIG` set to it, as in [Run locally with Docker](#run-locally-with-docker).
- **Shell and package manager.** Runtime tags include neither, so a Kubernetes `command` that starts a shell fails. Use
  a `-dev` tag for shell access. See [Use a dev variant](#use-a-dev-variant).
- **Python.** Python 3.12 and the app's dependencies are in a virtual environment at
  `/usr/lib/kserve-models-web-app/venv`, whose `bin` directory is first on `PATH`, so `python` and `gunicorn` resolve
  there. `gunicorn`, `flask`, and the other scripts the upstream image installs in `/usr/local/bin` are linked there
  from the virtual environment, but `/usr/local/bin/python` is not: use `python` from `PATH`. `/src`, the working
  directory, links to the app at `/usr/lib/kserve-models-web-app/src`. pip is not included in any variant. The upstream
  image's `PYTHON_VERSION`, `PYTHON_SHA256`, and `GPG_KEY` variables are not set; run `python --version` instead.
- **TLS certificates.** `SSL_CERT_FILE` is set to `/etc/ssl/certs/ca-certificates.crt`. The upstream image does not set
  it.
- **Files not included.** `/package` (a wheel build directory left in the upstream image), `/src/requirements.txt`, and
  `/src/Makefile` are not in this image.
- **Platforms.** The image is built for `linux/amd64` and `linux/arm64`. The upstream image is also built for
  `linux/ppc64le`.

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

- The `fips` and `fips-dev` variants use a FIPS 140-validated OpenSSL module. Python's `ssl` and `hashlib` and the
  `cryptography` package use the provider. MD5, Ed25519 and X25519 are refused, and TLS cannot negotiate
  ChaCha20-Poly1305. The app uses the FIPS RNG for CSRF cookies without changing its cookie or header behavior. In
  custom Python code, BLAKE2, `hashlib.md5(usedforsecurity=False)` and `secrets` run outside the provider.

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
