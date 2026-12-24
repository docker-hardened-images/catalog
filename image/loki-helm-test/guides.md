## Prerequisites

The standard examples use the public image. If you've mirrored the repository, update those commands to reference your
mirror. For FIPS images, use the [entitled mirror instructions](#use-a-fips-image).

For example:

- Public image: `dhi.io/<repository>:<tag>`
- Mirrored image: `<your-namespace>/dhi-<repository>:<tag>`

Use `docker login dhi.io` for public images or authenticate to your mirror's registry for mirrored images.

## About Loki Helm Test

Loki Helm Test is a specialized testing image that contains a compiled Go test binary designed to validate that a Loki
canary is running correctly. This image is primarily used to test Grafana Loki Helm chart deployments by querying
metrics from the Loki canary service.

**Key characteristics:**

- Contains a pre-compiled Go test binary (`helm-test`)
- Tests Loki canary functionality via Prometheus metrics
- Designed for Helm chart validation and CI/CD pipelines
- Requires a running Loki instance with canary enabled
- Can run standalone or as a Kubernetes Job

**Common use cases:**

- Validating Helm chart deployments of Loki
- CI/CD pipeline testing for Loki installations
- Health checks for Loki canary services
- Integration testing with Grafana Loki stacks

## Quick test - List available tests

The image contains a test binary that can list its available tests without requiring a live Loki instance:

```bash
docker run --rm dhi.io/loki-helm-test:<tag> -test.list .
```

Expected output:

```
TestCanary
```

This verifies the image is functional and contains the test binary.

## Running tests against a Loki canary

### Prerequisites for full test execution

To run the complete test suite, you need:

1. A running Loki instance
1. Loki canary service enabled and running
1. Canary activity producing metrics, either scraped by Prometheus or available on the canary's `/metrics` endpoint
1. Network connectivity from the test container to the selected metrics endpoint

### Run with Docker

If Prometheus already scrapes the Loki canary and is reachable on your Docker network, pass the Prometheus base URL. The
test binary adds the query API path:

```bash
docker run --rm \
  --network <your-network> \
  -e CANARY_PROMETHEUS_ADDRESS=http://prometheus:9090 \
  dhi.io/loki-helm-test:<tag> -test.v
```

On 3.6 and later, you can instead scrape the canary directly. Pass the full `/metrics` URL and leave
`CANARY_PROMETHEUS_ADDRESS` unset; Prometheus takes precedence when both variables are set.

```bash
docker run --rm \
  --network <your-network> \
  -e CANARY_SERVICE_ADDRESS=http://loki-canary:3500/metrics \
  dhi.io/loki-helm-test:3.6 -test.v
```

### Run as a Kubernetes Job

The primary use case for this image is running as a Kubernetes Job to validate Helm chart deployments:

```yaml
apiVersion: batch/v1
kind: Job
metadata:
  name: loki-helm-test
  namespace: monitoring
spec:
  template:
    spec:
      restartPolicy: Never
      containers:
        - name: helm-test
          image: dhi.io/loki-helm-test:<tag>
          args:
            - "-test.v"
          env:
            - name: CANARY_PROMETHEUS_ADDRESS
              value: "http://prometheus.monitoring.svc.cluster.local:9090"
```

Apply the Job:

```bash
kubectl apply -f loki-helm-test-job.yaml

# Watch the job status
kubectl get jobs -n monitoring -w

# View test results
kubectl logs -n monitoring job/loki-helm-test
```

### Integration with Loki Helm chart

In the Loki Helm chart, enable both `test.enabled` and `lokiCanary.enabled` to include the Helm test. Configure the
metrics endpoint in your Helm values:

- Set `test.prometheusAddress` to the Prometheus base URL to query Prometheus.
- With a 3.6 or later test image, leave `test.prometheusAddress` empty to scrape the canary directly. The chart defaults
  `test.canaryServiceAddress` to the canary Service's `/metrics` URL. Override it with a full URL if needed.

Run the test after the release and its canary are ready:

```bash
helm test loki -n monitoring --logs
```

## Common test scenarios

### Basic connectivity test

Run just the canary check against a reachable Prometheus instance:

```bash
docker run --rm \
  --network <your-network> \
  -e CANARY_PROMETHEUS_ADDRESS=http://prometheus:9090 \
  dhi.io/loki-helm-test:<tag> \
  -test.v -test.run '^TestCanary$'
```

### CI/CD pipeline integration

Use in a CI pipeline to validate Loki deployments. Set the job's `CANARY_PROMETHEUS_ADDRESS` to a Prometheus base URL
reachable from the CI runner's Docker containers:

```yaml
# Example GitLab CI job
test-loki-deployment:
  stage: test
  image: docker:latest
  services:
    - docker:dind
  script:
    - docker run --rm -e CANARY_PROMETHEUS_ADDRESS dhi.io/loki-helm-test:3.6 -test.v
  only:
    - main
```

### Docker Compose example

Run a one-off test against a canary already running as `loki-canary` on the `loki-net` Docker network:

```yaml
services:
  loki-helm-test:
    image: dhi.io/loki-helm-test:3.6
    command: ["-test.v"]
    environment:
      CANARY_SERVICE_ADDRESS: http://loki-canary:3500/metrics
    networks:
      - loki-net

networks:
  loki-net:
    external: true
```

Run the test:

```bash
docker compose run --rm loki-helm-test
```

## Test arguments and configuration

The helm-test binary accepts standard Go test flags. The endpoint is configured through the environment:

**Go test flags:**

- `-test.v` - Verbose output
- `-test.run <pattern>` - Run specific tests matching pattern
- `-test.timeout <duration>` - Test timeout (default: 10m)
- `-test.list <pattern>` - List tests without running them

**Canary settings:**

- `CANARY_PROMETHEUS_ADDRESS` - Prometheus base URL, without a query path.
- `CANARY_SERVICE_ADDRESS` - Full canary `/metrics` URL, on 3.6 and later when no Prometheus URL is set.

Example with custom timeout:

```bash
docker run --rm \
  --network <your-network> \
  -e CANARY_PROMETHEUS_ADDRESS=http://prometheus:9090 \
  dhi.io/loki-helm-test:<tag> \
  -test.v -test.timeout 5m
```

## Troubleshooting

### Test fails with connection error

**Symptom:** `connection refused` or `dial tcp` errors

**Solution:**

- Check DNS and network connectivity from the test container to Prometheus or the canary Service.
- Verify the Prometheus base URL or the full canary `/metrics` URL. A Loki gateway URL does not serve either endpoint.

### Test fails with "canary not found"

**Symptom:** Test fails looking for canary metrics

**Solution:**

- Verify Loki canary is running
- If using Prometheus, verify it is scraping the canary and has data for the `loki_canary_*` metrics.
- Allow time for canary to generate metrics (30-60 seconds)

### Test times out

**Symptom:** Test exceeds timeout before completing

**Solution:**

- Increase test timeout: `-test.timeout 15m`
- Check Loki performance and query response times
- Verify sufficient resources are allocated to Loki

### Cannot list tests

**Symptom:** `-test.list` command fails

**Solution:**

- Verify image version is correct
- Ensure container has execute permissions
- Check container logs for startup errors

## Non-hardened images vs Docker Hardened Images

### Key differences

## Non-hardened images vs Docker Hardened Images

### Key differences

| Feature         | Docker Official Loki                | Docker Hardened Loki                         |
| --------------- | ----------------------------------- | -------------------------------------------- |
| Security        | Standard base with common utilities | Minimal, hardened base with security patches |
| Shell access    | Full shell (bash/sh) available      | No shell in runtime variants                 |
| Package manager | apt/apk available                   | No package manager in runtime variants       |
| User            | Runs as user loki (UID 10001)       | Runs as nonroot user (UID 65532)             |
| Attack surface  | Larger due to additional utilities  | Minimal, only essential components           |
| Debugging       | Traditional shell debugging         | Use Docker Debug for troubleshooting         |

### Why no shell or package manager?

Docker Hardened Images prioritize security through minimalism:

- **Reduced attack surface**: Fewer binaries mean fewer potential vulnerabilities
- **Immutable infrastructure**: Runtime containers shouldn't be modified after deployment
- **Compliance ready**: Meets strict security requirements for regulated environments

The hardened images intended for runtime don't contain a shell nor any tools for debugging. Common debugging methods for
applications built with Docker Hardened Images include:

- [Docker Debug](https://docs.docker.com/reference/cli/docker/debug/) to attach to containers
- Ecosystem-specific debugging approaches

Docker Debug provides a shell, common debugging tools, and lets you install other tools in an ephemeral, writable layer
that only exists during the debugging session.

For example, you can use Docker Debug:

```
docker debug <image-name>
```

## Use a FIPS image

FIPS images require a Docker Hardened Images entitlement that includes FIPS. Follow
[Mirror a Docker Hardened Image](https://docs.docker.com/dhi/how-to/mirror/) to mirror the `loki-helm-test` repository
and its FIPS tags, then authenticate to the mirror's registry. For example, with a Docker Hub mirror:

```bash
docker login
docker pull <your-namespace>/dhi-loki-helm-test:3.7-debian13-fips
docker pull <your-namespace>/dhi-loki-helm-test:3.7-debian13-fips-dev
```

Use the runtime `-fips` tag for the Helm test and standalone checks. Use `-fips-dev` for development or debugging.
Select the tag for your Loki release line (`2.9`, `3.6`, or `3.7`).

For HTTPS, configure the Prometheus or canary endpoint to offer a FIPS-approved cipher suite and key exchange, such as
ECDHE with P-256 and AES-GCM. The test binary uses Go's default FIPS mode, not strict `fips140=only` mode. HTTP URLs
still use plaintext. For example, with the mirrored runtime image:

```bash
docker run --rm \
  -e CANARY_PROMETHEUS_ADDRESS=https://prometheus.example.com \
  <your-namespace>/dhi-loki-helm-test:3.7-debian13-fips -test.v

# On 3.6 and later, scrape the canary directly instead:
docker run --rm \
  -e CANARY_SERVICE_ADDRESS=https://loki-canary.example.com/metrics \
  <your-namespace>/dhi-loki-helm-test:3.7-debian13-fips -test.v
```

### Use the mirrored image for the Helm test

Add these overrides to your Loki release values. Set `test.image.digest` to `null` to select the tag instead of the
chart's pinned image digest. To pin by digest, use the digest of the FIPS image in your mirror.

```yaml
imagePullSecrets:
  - name: dhi-fips-pull
lokiCanary:
  enabled: true
test:
  enabled: true
  image:
    registry: docker.io
    repository: <your-namespace>/dhi-loki-helm-test
    tag: 3.7-debian13-fips
    digest: null
  prometheusAddress: https://prometheus.example.com
  # For a direct scrape on 3.6 and later, replace prometheusAddress above with:
  # prometheusAddress: ""
  # canaryServiceAddress: https://loki-canary.example.com/metrics
```

For a private mirror,
[create a registry pull secret](https://kubernetes.io/docs/tasks/configure-pod-container/pull-image-private-registry/)
named `dhi-fips-pull` in the release namespace with credentials that can read the mirrored repository. Keep any existing
chart `imagePullSecrets` entries. The DHI Loki 21.6.7 chart's test hook does not copy that list and uses the namespace's
`default` ServiceAccount. Add `dhi-fips-pull` to that ServiceAccount's `imagePullSecrets` as well, preserving any
existing entries. If your mirror is public, omit the pull-secret settings. Apply the updated values and run
`helm test <release> -n <namespace> --logs`.

The `-fips-dev` tags include the debug build of `helm-test`, a shell, and APT. APT uses the system OpenSSL policy for
HTTPS, but verifies repository signatures with Debian's `gpgv` and `libgcrypt`, outside the validated module boundary.
Repository authentication remains required. Use APT in these images for development and build steps that do not require
FIPS-validated repository signature verification, and keep those steps separate from the FIPS runtime. Software
installed with APT is not covered by the Go FIPS module used by `helm-test`.

## Image variants

Docker Hardened Images come in different variants depending on their intended use.

**Runtime variants** are designed to run your application in production. These images are intended to be used either
directly or as the `FROM` image in the final stage of a multi-stage build. These images typically:

- Run as the nonroot user (UID 65532)
- Do not include a shell or a package manager
- Contain only the minimal set of libraries needed to run the app

**Build-time variants** typically include `dev` in the variant name and are intended for use in the first stage of a
multi-stage Dockerfile. These images typically:

- Run as the root user
- Include a shell and package manager
- Are used to build or compile applications

### FIPS variants

FIPS variants include `fips` in the variant name and tag. They come in both runtime and build-time variants. These
variants use cryptographic modules that have been validated under FIPS 140, a U.S. government standard for secure
cryptographic operations.

## Migrate to a Docker Hardened Image

To migrate your application to a Docker Hardened Image, you must update your Dockerfile. At minimum, you must update the
base image in your existing Dockerfile to a Docker Hardened Image. This and a few other common changes are listed in the
following table of migration notes:

| Item               | Migration note                                                                                                                                                                                                       |
| ------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Base image         | Replace your base images in your Dockerfile with a Docker Hardened Image.                                                                                                                                            |
| Package management | Non-dev images, intended for runtime, don't contain package managers. Use package managers only in images with a dev tag.                                                                                            |
| Non-root user      | By default, non-dev images, intended for runtime, run as the nonroot user (UID 65532). Note that official Loki images use UID 10001. Ensure that necessary files and directories are accessible to the nonroot user. |
| Multi-stage build  | Utilize images with a dev tag for build stages and non-dev images for runtime. For binary executables, use a static image for runtime.                                                                               |
| TLS certificates   | Docker Hardened Images contain standard TLS certificates by default. There is no need to install TLS certificates.                                                                                                   |
| Ports              | Non-dev hardened images run as a nonroot user by default. Loki's default port 3100 is above 1024, so it works without issues.                                                                                        |
| Entry point        | Docker Hardened Images may have different entry points than images such as Docker Official Images. Inspect entry points for Docker Hardened Images and update your Dockerfile if necessary.                          |
| No shell           | By default, non-dev images, intended for runtime, don't contain a shell. Use dev images in build stages to run shell commands and then copy artifacts to the runtime stage.                                          |

The following steps outline the general migration process:

1. **Find hardened images for your app.**

   A hardened image may have several variants. Inspect the image tags and find the image variant that meets your needs.

1. **Update the base image in your Dockerfile.**

   Update the base image in your application's Dockerfile to the hardened image you found in the previous step. For
   framework images, this is typically going to be an image tagged as dev because it has the tools needed to install
   packages and dependencies.

1. **For multi-stage Dockerfiles, update the runtime image in your Dockerfile.**

   To ensure that your final image is as minimal as possible, you should use a multi-stage build. All stages in your
   Dockerfile should use a hardened image. While intermediary stages will typically use images tagged as dev, your final
   runtime stage should use a non-dev image variant.

1. **Install additional packages**

   Docker Hardened Images contain minimal packages in order to reduce the potential attack surface. You may need to
   install additional packages in your Dockerfile. Inspect the image variants to identify which packages are already
   installed.

   Only images tagged as dev typically have package managers. You should use a multi-stage Dockerfile to install the
   packages. Install the packages in the build stage that uses a dev image. Then, if needed, copy any necessary
   artifacts to the runtime stage that uses a non-dev image.

   For Alpine-based images, you can use apk to install packages. For Debian-based images, you can use apt-get to install
   packages.

## Troubleshoot migration

### General debugging

The hardened images intended for runtime don't contain a shell nor any tools for debugging. The recommended method for
debugging applications built with Docker Hardened Images is to use
[Docker Debug](https://docs.docker.com/engine/reference/commandline/debug/) to attach to these containers. Docker Debug
provides a shell, common debugging tools, and lets you install other tools in an ephemeral, writable layer that only
exists during the debugging session.

### Permissions

By default image variants intended for runtime, run as the nonroot user (UID 65532). Ensure that necessary files and
directories are accessible to the nonroot user. You may need to copy files to different directories or change
permissions so your application running as the nonroot user can access them.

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
