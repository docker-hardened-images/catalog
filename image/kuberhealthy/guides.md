## How to use this image

The community example uses the public image. If you've mirrored it to your Docker Hub namespace, use your mirrored image
and Docker Hub credentials. The FIPS example requires a subscription mirror.

For example:

- Public image: `dhi.io/<repository>:<tag>`
- Mirrored image: `<your-namespace>/dhi-<repository>:<tag>`

For command-line pulls from the public registry, first run `docker login dhi.io`. In Kubernetes, use the pull secrets
shown below.

## Start a Kuberhealthy image

Kuberhealthy runs as an operator inside a Kubernetes cluster. It needs its `HealthCheck` CustomResourceDefinition (CRD),
a service account, and RBAC rules, which the upstream Helm chart installs. Kuberhealthy has no command-line flags; you
configure it with `KH_*` environment variables, listed in the
[v3.2.5 configuration reference](https://github.com/kuberhealthy/kuberhealthy/blob/v3.2.5/docs/FLAGS.md).

The examples use the Debian 13 tag `dhi.io/kuberhealthy:3.2.5`. The Alpine variants use the same version with
`-alpine3.24`, for example `dhi.io/kuberhealthy:3.2.5-alpine3.24`.

### Install with Helm

Use the Helm chart from the Kuberhealthy source tree at the same version as the image. Version 1.2.0 of the chart
published in the separate `kuberhealthy-helm` repository ships an older `HealthCheck` CRD without the built-in HTTP and
TCP checks.

```console
$ git clone --depth 1 --branch v3.2.5 https://github.com/kuberhealthy/kuberhealthy.git
```

If the cluster already has the older `HealthCheck` CRD from `kuberhealthy-helm` v1.2.0, update it from this checkout
before installing either variant. Helm can fail with a server-side apply conflict on `.spec.versions`; if it instead
skips the existing CRD, built-in HTTP checks fail with `unknown field "spec.http"`.

```console
$ kubectl apply -f kuberhealthy/deploy/helm/kuberhealthy/crds/healthchecks.kuberhealthy.github.io.yaml
```

Create the namespace and a pull secret for `dhi.io`:

```console
$ kubectl create namespace kuberhealthy
$ kubectl -n kuberhealthy create secret docker-registry dhi-pull --docker-server=dhi.io \
    --docker-username=<your-docker-username> --docker-password=<your-access-token>
```

Put the image, the pull secret, and the user in a values file named `values.yaml`:

```yaml
image:
  registry: dhi.io
  repository: kuberhealthy
  tag: 3.2.5
imagePullSecrets:
  - name: dhi-pull
securityContext:
  runAsUser: 65532
```

The chart runs two replicas and by default requires them to be on different nodes. On a single-node cluster, add
`--set deployment.podAntiAffinity=soft` to the install command so that both replicas, and later rolling updates, can
schedule.

Install the chart with that file, then wait until the Deployment is ready:

```console
$ helm install kuberhealthy kuberhealthy/deploy/helm/kuberhealthy --namespace kuberhealthy -f values.yaml
$ kubectl -n kuberhealthy rollout status deployment/kuberhealthy
```

`helm install` returns before the pods are ready. A check that runs earlier cannot reach the Kuberhealthy Service and
fails its first run with `connection refused`.

`runAsUser: 65532` is the numeric non-root user of the runtime image. The chart keeps its other defaults, including
`runAsNonRoot: true`, `readOnlyRootFilesystem: true`, and dropping all capabilities. Kuberhealthy writes no files, so it
needs no extra volumes. Use a runtime or FIPS tag in the cluster. The dev variants are build-time images that run as
root by default.

### Install the FIPS variant with Helm

The FIPS tag is not served from `dhi.io` with the community settings above. Pulling `3.2.5-debian13-fips` needs a Docker
Hub mirror of the image from a Select or Enterprise subscription
([DHI compliance variants](https://docs.docker.com/dhi/how-to/use/#use-compliance-and-els-variants)). Create the
`kuberhealthy` namespace if it does not already exist. Before installing, create a pull secret for Docker Hub in that
namespace. The `dhi-pull` secret above is for `dhi.io` and cannot authenticate this pull.

```console
$ kubectl -n kuberhealthy create secret docker-registry dockerhub-pull --docker-server=docker.io \
    --docker-username=<your-docker-username> --docker-password=<your-access-token>
```

Save these values in `values-fips.yaml`:

```yaml
image:
  registry: docker.io
  repository: <your-namespace>/dhi-kuberhealthy
  tag: 3.2.5-debian13-fips
imagePullSecrets:
  - name: dockerhub-pull
securityContext:
  runAsUser: 65532
```

Install and wait for the Deployment. On a single-node cluster, add `--set deployment.podAntiAffinity=soft` as above.

```console
$ helm install kuberhealthy kuberhealthy/deploy/helm/kuberhealthy --namespace kuberhealthy -f values-fips.yaml
$ kubectl -n kuberhealthy rollout status deployment/kuberhealthy
```

### Add a health check

A `HealthCheck` with an `http` block is a built-in check: Kuberhealthy sends the request itself and needs no checker
image. This one checks Kuberhealthy's own Service every minute. Save it as `healthcheck.yaml`:

```yaml
apiVersion: kuberhealthy.github.io/v2
kind: HealthCheck
metadata:
  name: kuberhealthy-healthz
  namespace: kuberhealthy
spec:
  runInterval: 1m
  timeout: 30s
  http:
    url: http://kuberhealthy.kuberhealthy.svc.cluster.local/healthz
    expectedStatusCodes: [200]
```

Apply it and check its status:

```console
$ kubectl apply -f healthcheck.yaml
$ kubectl -n kuberhealthy get healthcheck
```

After the first run, the `OK` column shows `true`. When a check fails, the `ERRORMESSAGE` column shows why.

For checks that need more than one request, write a checker pod that reports its result to Kuberhealthy. The
[check creation guide](https://github.com/kuberhealthy/kuberhealthy/blob/v3.2.5/docs/CHECK_CREATION.md) describes the
reporting protocol.

### View the results

Forward the Kuberhealthy Service to your machine:

```console
$ kubectl -n kuberhealthy port-forward svc/kuberhealthy 8080:80
```

Kuberhealthy serves these endpoints on port `8080` in the container:

- `http://localhost:8080/` is the status web UI.
- `http://localhost:8080/json` returns the status of every check as JSON.
- `http://localhost:8080/metrics` serves Prometheus metrics, such as `kuberhealthy_check`.
- `http://localhost:8080/healthz` is the liveness and readiness endpoint that the chart's probes use.

## Non-hardened images vs. Docker Hardened Images

Compared with the upstream image `docker.io/kuberhealthy/kuberhealthy:v3.2.5`, these differences affect how you run the
image.

### Non-root numeric user

The upstream image runs as root, and the upstream Helm chart sets UID `999`. The runtime and FIPS runtime variants of
this image run as UID `65532`. Set `runAsUser: 65532` in your security context, as in the Helm example above.

### TLS listener port

When `KH_TLS_CERT_FILE` and `KH_TLS_KEY_FILE` are set, Kuberhealthy also starts an HTTPS listener on
`KH_LISTEN_ADDRESS_TLS`, which defaults to `:443`. Port 443 is a privileged port. If the container runtime does not let
non-root processes bind ports below 1024, Kuberhealthy logs
`TLS listener failed to setup with error: listen tcp :443: bind: permission denied` and serves only HTTP on port `8080`.
Set the listener to a port above 1023 in the Kuberhealthy container's `env`:

```yaml
- name: KH_LISTEN_ADDRESS_TLS
  value: ":8443"
```

Use the same port for the `containerPort` and the Service's `targetPort`. Upstream's TLS example in
`deploy/kustomize/overlays/tls` uses port 443 for both.

### FIPS variants

The FIPS variants build Kuberhealthy with the Go FIPS 140-3 cryptographic module, so its HTTPS listener and its built-in
HTTPS and TLS checks negotiate only FIPS-approved TLS parameters. A client or a check target that offers only
non-approved options, such as the ChaCha20-Poly1305 cipher or the X25519 key exchange, fails the handshake, and a
built-in check reports `remote error: tls: handshake failure`. The FIPS variants cover Kuberhealthy itself, not the
images that your checker pods run.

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
