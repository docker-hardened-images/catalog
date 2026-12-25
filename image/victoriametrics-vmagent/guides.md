## How to use this VictoriaMetrics VMAgent image

For the standard image, authenticate with `docker login dhi.io` and use `dhi.io/victoriametrics-vmagent:1-debian13`.

The FIPS tags require a DHI Select or DHI Enterprise subscription and an entitled
[mirrored repository](https://docs.docker.com/dhi/how-to/mirror/). For a Docker Hub mirror, use `docker login docker.io`
with credentials that can pull from your namespace. Replace `<your-namespace>` in these references:

- FIPS runtime: `<your-namespace>/dhi-victoriametrics-vmagent:1-debian13-fips`
- FIPS development: `<your-namespace>/dhi-victoriametrics-vmagent:1-debian13-fips-dev`

### What's included in this VictoriaMetrics VMAgent Hardened Image

This Docker Hardened VictoriaMetrics VMAgent image includes the VMAgent component of the VictoriaMetrics monitoring
stack. The `vmagent` service is a highly efficient agent for collecting metrics from various sources, relabeling and
filtering the collected metrics, and storing them in VictoriaMetrics.

### Start a VictoriaMetrics VMAgent image

Set `VMAGENT_IMAGE` to the image you want to run. This example uses the FIPS runtime; replace `your-namespace` with your
Docker Hub namespace. The same commands work with the FIPS development tag or the standard runtime reference above.

```bash
VMAGENT_IMAGE='your-namespace/dhi-victoriametrics-vmagent:1-debian13-fips'
docker run --rm "$VMAGENT_IMAGE" -help
```

To start vmagent, replace the example URL with a remote write endpoint reachable from the container. The example uses a
writable queue under `/tmp`; mount a writable volume for the queue if it needs to survive container replacement.

```bash
REMOTE_WRITE_URL='https://metrics.example.com/api/v1/write'
docker run -d --name victoriametrics-vmagent -p 127.0.0.1:8429:8429 \
  "$VMAGENT_IMAGE" \
  "-remoteWrite.url=$REMOTE_WRITE_URL" \
  -remoteWrite.tmpDataPath=/tmp/vmagent-remotewrite

curl --fail --silent --show-error --retry 5 --retry-connrefused http://127.0.0.1:8429/health
```

## Common use cases

### Install FIPS vmagent using Helm

Use version `0.55.0` of the VictoriaMetrics Agent chart. Before installing, create a
[Kubernetes image pull secret](https://kubernetes.io/docs/tasks/configure-pod-container/pull-image-private-registry/) in
the `victoriametrics` namespace with credentials for your Docker Hub mirror. Replace `your-namespace`, `dhi-fips-pull`,
and the remote write URL with your Docker Hub namespace, the secret name, and an endpoint reachable from the pod.

```bash
helm repo add victoriametrics https://victoriametrics.github.io/helm-charts
helm repo update

REMOTE_WRITE_URL='https://metrics.example.com/api/v1/write'
helm upgrade --install victoria-metrics-agent victoriametrics/victoria-metrics-agent \
  --version 0.55.0 --namespace victoriametrics --wait \
  --set-string image.registry=docker.io \
  --set-string image.repository=your-namespace/dhi-victoriametrics-vmagent \
  --set-string image.tag=1-debian13-fips \
  --set-string 'imagePullSecrets[0].name=dhi-fips-pull' \
  --set-string "remoteWrite[0].url=$REMOTE_WRITE_URL" \
  --set podSecurityContext.enabled=true \
  --set podSecurityContext.fsGroup=65532 \
  --set securityContext.enabled=true \
  --set securityContext.runAsNonRoot=true \
  --set securityContext.runAsUser=65532 \
  --set securityContext.runAsGroup=65532
```

## Non-hardened images vs Docker Hardened Images

### Key differences

| Feature         | Non-hardened VictoriaMetrics VMAgent | Docker Hardened VictoriaMetrics VMAgent             |
| --------------- | ------------------------------------ | --------------------------------------------------- |
| Security        | Standard base with common utilities  | Minimal, hardened base with security patches        |
| Shell access    | Full shell (bash/sh) available       | No shell in runtime variants                        |
| Package manager | apt/apk available                    | No package manager in runtime variants              |
| User            | Runs as root by default              | Runs as nonroot user                                |
| Attack surface  | Larger due to additional utilities   | Minimal, only essential components                  |
| Debugging       | Traditional shell debugging          | Use Docker Debug or Image Mount for troubleshooting |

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

### FIPS scope for Debian development images

The Debian `-fips-dev` image keeps APT repository signature verification enabled. APT verifies these signatures using
`gpgv` and libgcrypt, which are development tooling outside the FIPS scope of the vmagent workload and the system
OpenSSL provider.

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

FIPS variants include `fips` in the variant name and tag. They come in both runtime and build-time variants. These
variants use cryptographic modules that have been validated under FIPS 140, a U.S. government standard for secure
cryptographic operations.

## Migrate to a Docker Hardened Image

Switching to the hardened VictoriaMetrics VMAgent image does not require any special changes. You can use it as a
drop-in replacement for the standard VictoriaMetrics VMAgent (`victoriametrics/vmagent`) image in your existing
workflows and configurations. Note that the entry point for the hardened image may differ from the standard image, so
ensure that your commands and arguments are compatible.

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
