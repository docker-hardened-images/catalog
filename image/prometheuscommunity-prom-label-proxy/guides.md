## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/prometheuscommunity-prom-label-proxy:<tag>`
- Mirrored image: `<your-namespace>/dhi-prometheuscommunity-prom-label-proxy:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start a prom-label-proxy image

prom-label-proxy sits in front of the Prometheus, Thanos or Alertmanager HTTP API and enforces one label value per
request. It injects the label matcher into PromQL queries and series selectors, filters the rules and alerts responses,
restricts the Alertmanager silence and alert operations it supports, and refuses API paths it cannot enforce.

The proxy does not authenticate or authorize anyone. It enforces whatever label value the request carries, so on its own
it does not isolate tenants. For multi-tenant use, put a front end in front of it that authenticates each caller,
authorizes or sets the tenant value the caller sends, and is the only thing that can reach the proxy's listener.

This image runs the same `prom-label-proxy` binary and flags as `quay.io/prometheuscommunity/prom-label-proxy`, with the
same entrypoint, `/bin/prom-label-proxy`, and no default arguments, so pass the flags you pass to that image as the
container command. It runs as a different user and has no shell; see
[Non-hardened images vs. Docker Hardened Images](#non-hardened-images-vs-docker-hardened-images). Three flags are needed
for a working proxy:

- `-label` names the label to enforce. Without it the proxy exits with status 1 and logs `-label flag cannot be empty`.
- `-upstream` is the URL of the Prometheus-compatible API to forward to.
- `-insecure-listen-address` is the address of the proxy's plain HTTP listener. There is no default port.

`-h` prints every flag. There is no `--version` flag.

### Basic usage

Start a Prometheus server and the proxy on a shared network:

```bash
docker network create monitoring
docker run -d --name prometheus --network monitoring dhi.io/prometheus:3
docker run -d --name prom-label-proxy --network monitoring \
  -p 127.0.0.1:8080:8080 \
  dhi.io/prometheuscommunity-prom-label-proxy:<tag> \
  -label=job \
  -upstream=http://prometheus:9090 \
  -insecure-listen-address=0.0.0.0:8080
```

This example enforces the `job` label because a default Prometheus server already has it on every series. By default the
proxy reads the value from a query parameter with the same name as the label, and rewrites `up` to
`up{job="prometheus"}` before forwarding it:

```bash
curl -fsS -G http://127.0.0.1:8080/api/v1/query --data-urlencode 'query=up' --data-urlencode 'job=prometheus'
```

A request without the `job` parameter gets `400 Bad Request` with
`{"error":"The \"job\" query parameter must be provided.", ...}`. The health endpoint returns `{"ok":true}`:

```bash
curl -fsS http://127.0.0.1:8080/healthz
```

Prometheus APIs that the proxy cannot filter, such as `/api/v1/status/config`, return `404 Not Found` through the proxy.

Remove the containers and network before the next example:

```bash
docker rm -f prom-label-proxy prometheus
docker network rm monitoring
```

### With Docker Compose

This example gives each Prometheus scrape job a `tenant` label and enforces it. Save the following as `prometheus.yml`:

```yaml
global:
  scrape_interval: 15s
scrape_configs:
  - job_name: prometheus
    static_configs:
      - targets: ["localhost:9090"]
        labels:
          tenant: team-a
  - job_name: prom-label-proxy
    static_configs:
      - targets: ["prom-label-proxy:9091"]
        labels:
          tenant: team-b
```

Save the following as `compose.yaml` next to it:

```yaml
services:
  prometheus:
    image: dhi.io/prometheus:3
    volumes:
      - ./prometheus.yml:/etc/prometheus/prometheus.yml:ro
  prom-label-proxy:
    image: dhi.io/prometheuscommunity-prom-label-proxy:<tag>
    command:
      - -label=tenant
      - -upstream=http://prometheus:9090
      - -insecure-listen-address=0.0.0.0:8080
      - -internal-listen-address=0.0.0.0:9091
      - -enable-label-apis
      - -error-on-replace
    ports:
      - "127.0.0.1:8080:8080"
```

```bash
docker compose up -d
```

After the first scrape, `team-a` sees only the `prometheus` job and `team-b` sees only the `prom-label-proxy` job:

```bash
curl -fsS -G http://127.0.0.1:8080/api/v1/query --data-urlencode 'query=up' --data-urlencode 'tenant=team-a'
curl -fsS -G http://127.0.0.1:8080/api/v1/query --data-urlencode 'query=up' --data-urlencode 'tenant=team-b'
```

`-enable-label-apis` also filters the label APIs, for example
`curl -fsS 'http://127.0.0.1:8080/api/v1/label/job/values?tenant=team-a'` returns only `prometheus`. With
`-error-on-replace`, a query that already selects another tenant, such as `up{tenant="team-b"}` sent with
`tenant=team-a`, gets `400 Bad Request` instead of being silently rewritten.

```bash
docker compose down
```

## Common prom-label-proxy use cases

### Take the tenant from a header or a fixed value

Use `-header-name` when the front end that authenticates callers sets the tenant in a request header. The front end must
replace any value of that header the caller sent. Set `UPSTREAM_URL` to the address of your Prometheus, Thanos or
Alertmanager API, then start the proxy:

```bash
UPSTREAM_URL=http://prometheus.example.internal:9090
docker run -d --name prom-label-proxy -p 127.0.0.1:8080:8080 \
  dhi.io/prometheuscommunity-prom-label-proxy:<tag> \
  -label=tenant \
  -header-name=X-Tenant \
  -upstream="$UPSTREAM_URL" \
  -insecure-listen-address=0.0.0.0:8080
```

Requests without the header get `400 Bad Request`. To pin a proxy instance to one or more tenants instead, replace
`-header-name` with `-label-value=team-a`, repeated once per value.

### Proxy to an HTTPS upstream

The proxy verifies the upstream certificate against the system CA bundle. For a private CA, save the CA certificate as
`upstream-ca.crt` in the current directory, mount it, and pass it with `-upstream-ca-cert`. The runtime user is uid
65532, so the file must be readable by that uid, for example mode 0644. Set `UPSTREAM_URL` to the HTTPS address of your
upstream, whose certificate that CA signed:

```bash
UPSTREAM_URL=https://prometheus.example.internal:9090
docker run -d --name prom-label-proxy -p 127.0.0.1:8080:8080 \
  -v "$(pwd)/upstream-ca.crt:/etc/prom-label-proxy/upstream-ca.crt:ro" \
  dhi.io/prometheuscommunity-prom-label-proxy:<tag> \
  -label=tenant \
  -upstream="$UPSTREAM_URL" \
  -upstream-ca-cert=/etc/prom-label-proxy/upstream-ca.crt \
  -insecure-listen-address=0.0.0.0:8080
```

`-upstream-client-cert` and `-upstream-client-key` add a client certificate for mutual TLS, and `-upstream-server-name`
sets the name to verify when it differs from the upstream host. The connection to the upstream honors the `HTTP_PROXY`,
`HTTPS_PROXY` and `NO_PROXY` environment variables.

In FIPS variants, the proxy uses the Go Cryptographic Module in FIPS mode by default, so the upstream TLS connection
negotiates only FIPS-approved algorithms. An upstream that offers only X25519 key exchange fails the handshake: the
request gets `502 Bad Gateway` and the proxy logs `remote error: tls: handshake failure`. Enable a NIST curve such as
P-256 on the upstream.

### Expose the proxy's own metrics

`-internal-listen-address` starts a second listener that serves the proxy's request metrics at `/metrics` and Go pprof
profiles at `/debug/pprof/`, both without authentication. The Compose example above starts it on port 9091 without
publishing it, and Prometheus scrapes it as the `prom-label-proxy` job. Keep this port reachable only from your
monitoring system.

### Deploy with the upstream Helm chart

The `prometheus-community/prom-label-proxy` chart runs this image when you override its image values. The commands below
deploy the proxy without any authorization in front of it, so use them only on a trusted network or as a smoke test.

Set the values for your cluster. `IMAGE_TAG` must be a runtime tag, not a `dev` tag. Chart `0.25.2` is the release whose
app version is `v0.16.2`. `UPSTREAM_URL` is the in-cluster URL of your Prometheus or Thanos Service, which
`kubectl get service --all-namespaces` lists. `DHI_USERNAME` and `DHI_TOKEN` are the Docker Hub credentials you use for
`docker login dhi.io`.

```bash
NAMESPACE=monitoring
IMAGE_TAG=0.16.2
CHART_VERSION=0.25.2
UPSTREAM_URL=http://prometheus-server.monitoring.svc:9090
```

The pull secret must be in the namespace the proxy runs in:

```bash
kubectl create namespace "$NAMESPACE"
kubectl create secret docker-registry dhi-pull-secret --namespace "$NAMESPACE" \
  --docker-server=dhi.io --docker-username="$DHI_USERNAME" --docker-password="$DHI_TOKEN"
```

Install the chart with the image's own user, uid and gid 65532:

```bash
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm install prom-label-proxy prometheus-community/prom-label-proxy \
  --namespace "$NAMESPACE" \
  --version "$CHART_VERSION" \
  --set image.repository=dhi.io/prometheuscommunity-prom-label-proxy \
  --set image.tag="$IMAGE_TAG" \
  --set 'imagePullSecrets[0].name=dhi-pull-secret' \
  --set securityContext.runAsUser=65532 \
  --set securityContext.runAsGroup=65532 \
  --set config.upstream="$UPSTREAM_URL" \
  --set config.label=namespace
```

The chart passes only `args`, which this image accepts because its entrypoint is the proxy binary. It keeps the chart's
read-only root filesystem; the proxy writes nothing to disk.

Before tenants use the proxy, put an authorizing front end in front of it and make sure clients cannot reach the proxy
container's port directly. With `kubeRBACProxy.enabled=true` the chart adds a
[kube-rbac-proxy](https://github.com/brancz/kube-rbac-proxy) sidecar and points the Service at it. You still have to
supply its authorization configuration in `kubeRBACProxy.config`, and prom-label-proxy keeps listening on
`config.listenAddress` (`0.0.0.0:8080` by default) inside the pod, so restrict access to that port as well. By default,
prom-label-proxy also reads the tenant parameter from a POST form body and enforces it alongside the URL value. If your
authorization proxy checks only URL query values, add `-query-param-only` to `config.extraArgs` so those requests are
rejected with `400 Bad Request`. See the
[prom-label-proxy README](https://github.com/prometheus-community/prom-label-proxy#how-does-this-project-work) for the
authorization setup.

## Non-hardened images vs. Docker Hardened Images

- The runtime variants run as `nonroot`, uid and gid 65532, while the upstream image runs as `nobody`, 65534. Files you
  mount, such as `-upstream-ca-cert`, `-upstream-client-cert` and `-upstream-client-key`, must be readable by uid 65532.
  The proxy also runs as 65534 if you pass `--user 65534:65534`, because it writes nothing to disk.
- The runtime variants have no shell or BusyBox tools, while the upstream image has `/bin/sh`. A command that overrides
  the entrypoint with a shell, or a `docker exec` into the container for debugging, does not work. Use a `dev` variant
  for those workflows, or debug with Docker Debug or a separate init or debug container.
- The Debian 13 FIPS variants set `SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt`, the system CA bundle the other
  variants already use, so upstream certificate verification is unchanged.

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
