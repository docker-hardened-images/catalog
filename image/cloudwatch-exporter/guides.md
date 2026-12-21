## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/cloudwatch-exporter:<tag>`
- Mirrored image: `<your-namespace>/dhi-cloudwatch-exporter:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start a cloudwatch-exporter image

This image runs the [Prometheus CloudWatch Exporter](https://github.com/prometheus/cloudwatch_exporter) on the Eclipse
Temurin 25 JRE. It serves metrics on port 9106 and reads its configuration from `/config/config.yml`, with the same
entrypoint and default command as the upstream `prom/cloudwatch-exporter` image. Tags without a distro suffix, such as
`0` or `0.19.0`, are Debian 13; Alpine 3.24 tags contain `alpine`, such as `0-alpine`. FIPS tags contain `fips`, such as
`0-fips` or `0-alpine-fips`; see [Use the FIPS variants](#use-the-fips-variants).

The image already bundles the Java runtime, so you don't need to install one. If you copy the exporter JAR,
`/usr/share/cloudwatch-exporter/cloudwatch_exporter.jar`, out of the image to run it elsewhere, use Java 17 or later.
The JAR is compiled for Java 17, even though the upstream README still says Java 11.

The upstream project marks the repository as unmaintained. See the
[upstream README](https://github.com/prometheus/cloudwatch_exporter#configuration) for the configuration reference, the
required IAM permissions, and API cost guidance.

### Basic usage

Create a configuration file. The container runs as UID 65532, so the file must be readable by that user, for example
with mode `0644`:

```bash
$ cat > config.yml <<'EOF'
---
region: eu-west-1
metrics:
 - aws_namespace: AWS/ELB
   aws_metric_name: RequestCount
   aws_dimensions: [AvailabilityZone, LoadBalancerName]
   aws_statistics: [Sum]
EOF
$ chmod 0644 config.yml
```

Mount it at `/config/config.yml` and provide AWS credentials (see [Provide AWS credentials](#provide-aws-credentials)
for other methods):

```bash
$ docker run -d --name cloudwatch-exporter -p 9106:9106 \
  -v "$(pwd)/config.yml:/config/config.yml:ro" \
  -e AWS_ACCESS_KEY_ID=<access-key-id> \
  -e AWS_SECRET_ACCESS_KEY=<secret-access-key> \
  dhi.io/cloudwatch-exporter:0
```

Metrics are served at http://localhost:9106/metrics. Every scrape calls the CloudWatch API, which AWS bills per request
or per metric requested, so check the `cloudwatch_requests_total` counter after you change the configuration. When the
exporter cannot reach CloudWatch, the scrape still returns the exporter's own metrics, such as
`cloudwatch_exporter_build_info`, with `cloudwatch_exporter_scrape_error` set to `1`, and the error appears in
`docker logs cloudwatch-exporter`.

The health and readiness endpoints are `/-/healthy` and `/-/ready`:

```bash
$ curl http://localhost:9106/-/healthy
```

To use a file with a different name, mount it under `/config` and pass its path as the container command:

```bash
$ docker run -d --name cloudwatch-exporter -p 9106:9106 \
  -v "$(pwd)/us-west-1.yml:/config/us-west-1.yml:ro" \
  -e AWS_ACCESS_KEY_ID=<access-key-id> \
  -e AWS_SECRET_ACCESS_KEY=<secret-access-key> \
  dhi.io/cloudwatch-exporter:0 /config/us-west-1.yml
```

Without a readable configuration file, the exporter exits with a `java.io.FileNotFoundException` for the path.

### Validate a configuration file

The `--check-config` option validates a file without starting the server or contacting AWS. The entrypoint already
passes the port as the first argument, so override it:

```bash
$ docker run --rm -v "$(pwd)/config.yml:/config/config.yml:ro" \
  --entrypoint java dhi.io/cloudwatch-exporter:0 \
  -jar /cloudwatch_exporter.jar --check-config /config/config.yml
```

The command prints `OK` and exits with `0` for a valid file, and prints `Invalid configuration: ...` and exits with `1`
otherwise. On FIPS variants, the JVM first writes the `JDK_JAVA_OPTIONS` and `JAVA_TOOL_OPTIONS` it picked up to
standard error.

### Reload the configuration

Send a `POST` request to `/-/reload`, which returns `OK`, or send `SIGHUP` to the container:

```bash
$ curl -X POST http://localhost:9106/-/reload
$ docker kill --signal=HUP cloudwatch-exporter
```

A reload re-reads `metrics` and the other options, but keeps the AWS clients created at startup. Changes to `region` or
`role_arn` take effect only after a restart, such as `docker restart cloudwatch-exporter`.

## Common cloudwatch-exporter use cases

### Provide AWS credentials

The exporter uses the default credential provider chain of the AWS SDK for Java 2.x, so the usual AWS settings work
without changes to the image:

- **Environment variables**: `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` and, for temporary credentials,
  `AWS_SESSION_TOKEN`. When the configuration has no `region`, the exporter uses `AWS_REGION` or the region of the
  selected profile.
- **Shared credentials and config files**: the runtime user's home directory is `/home/nonroot`, so mount the files at
  `/home/nonroot/.aws`, and select a profile with `AWS_PROFILE`. The upstream image runs as `nobody`, whose home is
  `/nonexistent`. If you mounted the files at `/nonexistent/.aws` for the upstream image, this image doesn't read them
  there, and the exporter logs `Profile file contained no credentials for profile`. Change the mount target to
  `/home/nonroot/.aws`. Alternatively, keep the mount and set
  `AWS_SHARED_CREDENTIALS_FILE=/nonexistent/.aws/credentials` and `AWS_CONFIG_FILE=/nonexistent/.aws/config`.
- **IAM roles**: web identity tokens (IAM roles for service accounts on Amazon EKS), container credentials (Amazon ECS
  task roles and EKS Pod Identity), and the EC2 instance profile.
- **`role_arn` in the configuration file**: the exporter assumes this role through AWS STS. Set `region` in the same
  file, because the exporter does not start with `role_arn` and no `region`, even when `AWS_REGION` is set.

For example, to use a profile from your shared files:

```bash
$ docker run -d --name cloudwatch-exporter -p 9106:9106 \
  -v "$(pwd)/config.yml:/config/config.yml:ro" \
  -v "$HOME/.aws:/home/nonroot/.aws:ro" \
  -e AWS_PROFILE=<profile> \
  dhi.io/cloudwatch-exporter:0
```

The files must be readable by UID 65532. A credentials file with mode `0600`, which is common, can't be read by that
user and the exporter reports `Unable to load credentials from any of the providers in the chain`. On Linux, you can
make the directory and files group-readable (`0750` and `0640`) and add `--group-add "$(id -g)"` to the `docker run`
command, or pass the credentials as environment variables instead.

### Use AWS FIPS endpoints

The AWS SDK setting `AWS_USE_FIPS_ENDPOINT=true` makes the exporter call the AWS FIPS endpoint
`monitoring-fips.<region>.amazonaws.com`. It selects the endpoint only; the exporter's own TLS connection uses FIPS
validated cryptography only in the [FIPS variants](#use-the-fips-variants), so use both together. AWS offers this
endpoint only in some regions, such as `us-east-1`, so set `region` in the configuration file accordingly. In other
regions, such as `eu-west-1`, scrapes fail and the log shows an `UnknownHostException`.

```bash
$ docker run -d --name cloudwatch-exporter -p 9106:9106 \
  -v "$(pwd)/config.yml:/config/config.yml:ro" \
  -e AWS_ACCESS_KEY_ID=<access-key-id> \
  -e AWS_SECRET_ACCESS_KEY=<secret-access-key> \
  -e AWS_USE_FIPS_ENDPOINT=true \
  dhi.io/cloudwatch-exporter:0-fips
```

### Trust a private certificate authority

The exporter uses the Java runtime's trust store, `/usr/lib/jvm/temurin-25/lib/security/cacerts`. If the exporter's
connections to AWS are served with a certificate from a private certificate authority, for example by a TLS-inspecting
proxy, import the CA certificate with `keytool` in a dev stage and copy the updated trust store into the runtime image.
Use a dev and a runtime tag of the same distro, such as `0-dev` and `0`, or `0-alpine-dev` and `0-alpine`:

```dockerfile
FROM dhi.io/cloudwatch-exporter:0-dev AS truststore
COPY my-ca.crt /tmp/my-ca.crt
RUN keytool -importcert -noprompt -cacerts -storepass changeit \
      -alias my-private-ca -file /tmp/my-ca.crt

FROM dhi.io/cloudwatch-exporter:0
COPY --from=truststore /usr/lib/jvm/temurin-25/lib/security/cacerts /usr/lib/jvm/temurin-25/lib/security/cacerts
```

The public CA certificates stay in the trust store. Rebuild the image when you update to a new image tag.

FIPS variants read a BCFKS trust store instead: `/usr/lib/bouncycastle/cacerts.bcfks` on Debian and
`/usr/lib/jvm/temurin-25/lib/security/cacerts.bcfks` on Alpine, with the password `changeit`. Import into it with the
Bouncy Castle FIPS provider, from a `fips-dev` stage of the same distro, and copy it into the matching `fips` tag. For
Debian:

```dockerfile
FROM dhi.io/cloudwatch-exporter:0-fips-dev AS truststore
COPY my-ca.crt /tmp/my-ca.crt
RUN keytool -importcert -noprompt -alias my-private-ca -file /tmp/my-ca.crt \
      -keystore /usr/lib/bouncycastle/cacerts.bcfks -storetype BCFKS -storepass changeit \
      -providerclass org.bouncycastle.jcajce.provider.BouncyCastleFipsProvider \
      -providerpath /usr/lib/bouncycastle/current/bc-fips.jar

FROM dhi.io/cloudwatch-exporter:0-fips
COPY --from=truststore /usr/lib/bouncycastle/cacerts.bcfks /usr/lib/bouncycastle/cacerts.bcfks
```

For Alpine, use `0-alpine-fips-dev` and `0-alpine-fips`, and the Alpine store path in `-keystore` and `COPY`.

### Use the FIPS variants

FIPS variants run the exporter's JVM with the Bouncy Castle FIPS provider first, in approved-only mode, so the TLS
connections to AWS and the request signing use FIPS validated cryptography. The TLS client offers only approved cipher
suites: against an endpoint that accepts only a non-approved suite, such as ChaCha20-Poly1305, the scrape fails with
`cloudwatch_exporter_scrape_error` set to `1` and the log shows `handshake_failure(40)`. The `openssl` command in the
image uses the OpenSSL FIPS provider.

- Keep `JDK_JAVA_OPTIONS` as the image sets it: it puts the Bouncy Castle FIPS provider on the JVM's class path and
  names the BCFKS trust store. Replacing it, even with `-Xmx256m`, stops the exporter at startup with
  `TLS SSLContext not available`. Put JVM options in `JAVA_TOOL_OPTIONS` or on the `java` command line instead.
- With a read-only root file system, mount `/tmp` with execution allowed, for example `--read-only --tmpfs /tmp:exec`.
  With Docker's default `noexec` tmpfs, on linux/amd64 the exporter stops at startup with an `UnsatisfiedLinkError` for
  `libbc-probe.so`. On Debian, it also stops with `JENT RNG failed` when `/tmp` is not writable.
- To trust a private certificate authority, extend the BCFKS store as described in
  [Trust a private certificate authority](#trust-a-private-certificate-authority).

### Bake the configuration into an image

As with the upstream image, you can build an image that contains your configuration:

```dockerfile
FROM dhi.io/cloudwatch-exporter:0
COPY config.yml /config/config.yml
```

### Deploy to Kubernetes with the community Helm chart

The
[prometheus-community chart](https://github.com/prometheus-community/helm-charts/tree/main/charts/prometheus-cloudwatch-exporter)
mounts its `config` value at `/config/config.yml` and uses the image's entrypoint and command. Its liveness and
readiness probes use `/-/healthy` and `/-/ready`. Replace `<your-registry-secret>` with your
[Kubernetes image pull secret](https://docs.docker.com/dhi/how-to/k8s/):

```bash
$ helm install cloudwatch-exporter oci://ghcr.io/prometheus-community/charts/prometheus-cloudwatch-exporter \
  --set image.repository=dhi.io/cloudwatch-exporter \
  --set-string image.tag=0 \
  --set "image.pullSecrets[0].name=<your-registry-secret>" \
  --set securityContext.runAsUser=65532 \
  --set securityContext.runAsGroup=65532 \
  --set securityContext.fsGroup=65532 \
  --set-file config=config.yml
```

Use `--set-string` for the tag: with `--set image.tag=0`, Helm reads `0` as a number and the chart falls back to the
upstream image tag. The chart runs as UID 65534 by default; the example sets UID and `fsGroup` 65532 to match the image,
and `fsGroup` lets the exporter read a projected IAM roles for service accounts token. To use such a role, add
`--set serviceAccount.annotations."eks\.amazonaws\.com/role-arn"=<role-arn>`.

## Non-hardened images vs. Docker Hardened Images

- **User**: the upstream image runs as `nobody` (UID 65534). This image runs as the nonroot user, UID 65532, whose home
  directory is `/home/nonroot`. Mounted configuration and credential files must be readable by UID 65532. Shared AWS
  files mounted at `/nonexistent/.aws` for the upstream image must move to `/home/nonroot/.aws`, as described in
  [Provide AWS credentials](#provide-aws-credentials).
- **No shell**: the upstream image includes a shell; the runtime variants of this image don't. Reload the configuration
  with `POST /-/reload` or `docker kill --signal=HUP` instead of running `kill` inside the container, and use Docker
  Debug or a dev variant for troubleshooting.
- **Java runtime location**: `JAVA_HOME` is `/usr/lib/jvm/temurin-25` instead of `/opt/java/openjdk`. Update Dockerfiles
  that reference JRE paths, such as the trust store. `java` and `keytool` are on the `PATH`.

Dev tags, such as `0-dev`, `0-alpine-dev` or `0-fips-dev`, run as root and add `bash`, `coreutils`, `findutils` and the
system package manager (`apt` on Debian, `apk` on Alpine). They use the same entrypoint.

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
