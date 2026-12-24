## How to use this image

The examples use the public image. Run `docker login dhi.io` before pulling from `dhi.io`. If you have mirrored the
repository, use your mirrored image reference instead.

For example:

- Public image: `dhi.io/<repository>:<tag>`
- Mirrored image: `<your-namespace>/dhi-<repository>:<tag>`

The `1-fips` runtime and `1-fips-dev` build-time tags require a Docker Hardened Images Select or Enterprise subscription
and an [entitled mirror](https://docs.docker.com/dhi/how-to/mirror/). Use the mirrored reference, for example
`<your-namespace>/dhi-victoriametrics-vmauth:1-fips` or `<your-namespace>/dhi-victoriametrics-vmauth:1-fips-dev`,
instead of `dhi.io`. For Docker, sign in to the mirror registry if it requires authentication. For Helm, configure the
mirror registry and repository, and provide an image pull secret for that registry if needed.

### What's included in this VictoriaMetrics VMAuth Hardened Image

This Docker Hardened VictoriaMetrics VMAuth image includes the `vmauth` component of the VictoriaMetrics monitoring
stack. The `vmauth` service is an HTTP proxy to authorize, route, and load balance requests to VictoriaMetrics
components.

### Start a VictoriaMetrics VMAuth image

Save the following as `vmauth.yml`. Replace the demo token before exposing VMAuth to other users, and set `url_prefix`
to a VictoriaMetrics backend reachable from the container before sending proxy requests.

```yaml
users:
  - bearer_token: local-demo-token
    url_prefix: http://127.0.0.1:8428
```

Mount the config read-only and make sure the container's nonroot user can read it. To run the FIPS runtime, substitute
your mirrored `1-fips` image reference in the same command.

```bash
docker run -d --name victoriametrics-vmauth \
  -p 127.0.0.1:8427:8427 \
  --mount "type=bind,source=${PWD}/vmauth.yml,target=/vmauth.yml,readonly" \
  dhi.io/victoriametrics-vmauth:1-debian13 -auth.config=/vmauth.yml
```

Check startup with the following command. The backend does not need to be running for this check.

```bash
curl --fail http://localhost:8427/health
```

## Common use cases

### Install VictoriaMetrics using Helm

You can install VictoriaMetrics using the official Helm chart and replace the VMAuth image. Before installing, create
the release namespace (`victoriametrics` below) and a Secret named `vmauth-config` in it with an `auth.yml` key
containing your VMAuth configuration. For FIPS, set `vmauth.image.registry` to the mirror registry,
`vmauth.image.repository` to the mirrored repository path (including its namespace), and `vmauth.image.tag` to `1-fips`.
Use `1-fips-dev` only for development. If the registry requires authentication, create a
[Kubernetes image pull secret](https://docs.docker.com/dhi/how-to/k8s/) for that registry in the release namespace and
set `global.imagePullSecrets[0].name` to its name.

```bash
helm repo add victoriametrics https://victoriametrics.github.io/helm-charts
helm repo update

helm upgrade --install victoria-metrics-cluster victoriametrics/victoria-metrics-cluster \
  -n victoriametrics --wait \
  --set vmauth.enabled=true \
  --set vmauth.configSecretName=vmauth-config \
  --set vmauth.image.registry=dhi.io \
  --set vmauth.image.repository=victoriametrics-vmauth \
  --set vmauth.image.tag=1-debian13 \
  --set vmauth.podSecurityContext.enabled=true \
  --set vmauth.podSecurityContext.fsGroup=65532 \
  --set vmauth.securityContext.enabled=true \
  --set vmauth.securityContext.runAsNonRoot=true \
  --set vmauth.securityContext.runAsUser=65532 \
  --set vmauth.securityContext.runAsGroup=65532
```

## Non-hardened images vs Docker Hardened Images

### Key differences

| Feature         | Non-hardened VictoriaMetrics VMAuth | Docker Hardened VictoriaMetrics VMAuth              |
| --------------- | ----------------------------------- | --------------------------------------------------- |
| Security        | Standard base with common utilities | Minimal, hardened base with security patches        |
| Shell access    | Full shell (bash/sh) available      | No shell in runtime variants                        |
| Package manager | apt/apk available                   | No package manager in runtime variants              |
| User            | Runs as root by default             | Runs as nonroot user                                |
| Attack surface  | Larger due to additional utilities  | Minimal, only essential components                  |
| Debugging       | Traditional shell debugging         | Use Docker Debug or Image Mount for troubleshooting |

### Why no shell or package manager?

Docker Hardened Images prioritize security through minimalism:

- Reduced attack surface: Fewer binaries mean fewer potential vulnerabilities
- Immutable infrastructure: Runtime containers shouldn't be modified after deployment
- Compliance ready: Meets strict security requirements for regulated environments

The hardened images intended for runtime don't contain a shell nor any tools for debugging. Common debugging methods for
applications built with Docker Hardened Images include:

- [Docker Debug](https://docs.docker.com/reference/cli/docker/debug/) to attach to containers
- Docker's Image Mount feature to mount debugging tools
- Ecosystem-specific debugging approaches

Docker Debug provides a shell, common debugging tools, and lets you install other tools in an ephemeral, writable layer
that only exists during the debugging session.

For example, you can use Docker Debug:

```
docker debug <image-name>
```

or mount debugging tools with the Image Mount feature:

```
docker run --rm -it --pid container:my-container \
  --mount=type=image,source=dhi.io/busybox,destination=/dbg,ro \
  dhi.io/victoriametrics-vmauth:<tag> /dbg/bin/sh
```

## TLS in FIPS variants

The FIPS runtime and development variants use Go's FIPS cryptographic module for VMAuth. Configure both clients
connecting to VMAuth and HTTPS backends to support an approved TLS key exchange, such as P-256 with TLS 1.3. A peer that
offers only X25519 cannot negotiate TLS with VMAuth in either direction. This also applies to HTTPS identity providers
for OIDC or SSO and HTTPS destinations for optional metrics pushes. Configure `tls_ca_file` for backends that use a
private CA.

## Image variants

Docker Hardened Images come in different variants depending on their intended use.

Runtime variants are designed to run your application in production. These images are intended to be used either
directly or as the `FROM` image in the final stage of a multi-stage build. These images typically:

- Run as the nonroot user
- Do not include a shell or a package manager
- Contain only the minimal set of libraries needed to run the app

Build-time variants typically include `dev` in the variant name and are intended for use in the first stage of a
multi-stage Dockerfile. These images typically:

- Run as the root user

- Include a shell and package manager

- Are used to build or compile applications

- FIPS variants include `fips` in the variant name and tag. They come in both runtime and build-time variants. These
  variants use cryptographic modules that have been validated under FIPS 140, a U.S. government standard for secure
  cryptographic operations.

## Migrate to a Docker Hardened Image

Switching to the hardened VictoriaMetrics VMAuth image does not require any special changes. You can use it as a drop-in
replacement for the standard VictoriaMetrics VMAuth (`victoriametrics/vmauth`) image in your existing workflows and
configurations. Note that the entry point for the hardened image may differ from the standard image, so ensure that your
commands and arguments are compatible.

### Migration steps

1. Replace the image reference in your Docker run command or Compose file.

1. All your existing command-line arguments, environment variables, port mappings, and network settings remain the same.

1. Test your migration and use the troubleshooting tips below if you encounter any issues.

## Troubleshooting migration

### General debugging

The hardened images intended for runtime don't contain a shell nor any tools for debugging. The recommended method for
debugging applications built with Docker Hardened Images is to use
[Docker Debug](https://docs.docker.com/engine/reference/commandline/debug/) to attach to these containers. Docker Debug
provides a shell, common debugging tools, and lets you install other tools in an ephemeral, writable layer that only
exists during the debugging session.

### Permissions

By default image variants intended for runtime, run as the nonroot user. Ensure that necessary files and directories are
accessible to the nonroot user. You may need to copy files to different directories or change permissions so your
application running as the nonroot user can access them.

### Privileged ports

Non-dev hardened images run as a nonroot user by default. As a result, applications in these images can't bind to
privileged ports (below 1024) when running in Kubernetes or in Docker Engine versions older than 20.10.

### No shell

By default, image variants intended for runtime don't contain a shell. Use dev images in build stages to run shell
commands and then copy any necessary artifacts into the runtime stage. In addition, use Docker Debug to debug containers
with no shell.

### Entry point

Docker Hardened Images may have different entry points than images such as Docker Official Images. Use `docker inspect`
to inspect entry points for Docker Hardened Images and update your Dockerfile if necessary.
