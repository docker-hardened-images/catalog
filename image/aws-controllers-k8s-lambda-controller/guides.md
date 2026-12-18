## How to use this image

The standard runtime and dev examples use the public image. If you've mirrored the repository, update those commands to
reference your mirror. The FIPS example uses a mirrored image.

For example:

- Public image: `dhi.io/aws-controllers-k8s-lambda-controller:<tag>`
- Mirrored image: `<your-namespace>/dhi-aws-controllers-k8s-lambda-controller:<tag>`

Before pulling a public image, authenticate with `docker login dhi.io`.

### Image tags

| Tag                 | Base        | Variant                |
| ------------------- | ----------- | ---------------------- |
| `1`                 | Debian 13   | Runtime                |
| `1-dev`             | Debian 13   | Build-time (dev)       |
| `1-fips`            | Debian 13   | Runtime, FIPS          |
| `1-fips-dev`        | Debian 13   | Build-time (dev), FIPS |
| `1-alpine`          | Alpine 3.24 | Runtime                |
| `1-alpine-dev`      | Alpine 3.24 | Build-time (dev)       |
| `1-alpine-fips`     | Alpine 3.24 | Runtime, FIPS          |
| `1-alpine-fips-dev` | Alpine 3.24 | Build-time (dev), FIPS |

Each tag also has version-pinned forms, such as `1.21.0` and `1.21.0-debian13` for `1`, or `1.21.0-alpine3.24-fips` for
`1-alpine-fips`.

## Start an ACK Lambda controller image

The controller reconciles Lambda custom resources against AWS, so in practice you run it inside a Kubernetes cluster,
installed with the upstream Helm chart (see
[Install the controller with the upstream Helm chart](#install-the-controller-with-the-upstream-helm-chart)). Use
`docker run` to check the image and its startup requirements.

At startup the controller needs an AWS Region (`AWS_REGION` or `--aws-region`), AWS credentials for an AWS STS
`GetCallerIdentity` call, and a Kubernetes cluster. It exits with code 1 when any of them is missing.

List the flags the controller accepts:

```bash
$ docker run --rm dhi.io/aws-controllers-k8s-lambda-controller:1 --help
```

Start the controller without a Region. It exits with code 1 and logs
`unable to start service controller as AWS region is missing`:

```bash
$ docker run --rm dhi.io/aws-controllers-k8s-lambda-controller:1
```

The controller has no version flag. At startup it logs its version in the `initializing service controller` line. With
`--log-level=debug`, it also logs a `build details` line that carries the Git commit in `gitCommit`.

### Use a shared credentials file

The runtime and FIPS variants run as UID 65532, whose home directory is `/home/nonroot`. `/home/nonroot/.aws` is a
symlink to `/.aws`, so the AWS SDK finds shared files at `/.aws/credentials` and `/.aws/config`, the same paths as the
upstream image. To use your local AWS credentials, mount your `~/.aws` directory there. This example needs valid AWS
credentials:

```bash
$ docker run --rm --user "$(id -u)" -e AWS_REGION=us-east-1 -v "$HOME/.aws:/.aws:ro" \
  dhi.io/aws-controllers-k8s-lambda-controller:1
```

`--user "$(id -u)"` runs the controller as your user, so it can read a credentials file with mode `0600`. Without it,
the file must be readable by UID 65532 and its directory traversable. The controller doesn't report an unreadable
credentials file. It skips the file and fails with `no EC2 IMDS role found`, the same as when no credentials are
present.

With valid credentials, the STS call succeeds and the controller exits with
`invalid configuration: no configuration has been provided`, because no cluster is configured. To point a local run at a
cluster, mount a kubeconfig at `/.kube/config`, which `/home/nonroot/.kube` links to, as upstream reads it, or set
`KUBECONFIG` to another path.

The `-dev` variants run as root with `HOME=/root`, so mount the credentials directory at `/root/.aws` instead:

```bash
$ docker run --rm -e AWS_REGION=us-east-1 -v "$HOME/.aws:/root/.aws:ro" \
  dhi.io/aws-controllers-k8s-lambda-controller:1-dev
```

## Common ACK Lambda controller use cases

### Install the controller with the upstream Helm chart

You need a Kubernetes cluster, Helm 3.8.0 or later (OCI support enabled by default), `kubectl` access to the cluster,
and AWS credentials that allow the controller to manage Lambda resources in the target AWS Region. The upstream chart is
published as an OCI artifact at `oci://public.ecr.aws/aws-controllers-k8s/lambda-chart`. It installs the custom resource
definitions, the controller Deployment, the service account, and the RBAC rules. Override its image values to run this
image.

Create the `ack-system` namespace before installing either the runtime or FIPS variant. Skip this command if the
namespace already exists:

```bash
$ kubectl create namespace ack-system
```

If your cluster needs credentials to pull from `dhi.io`, create a pull secret in `ack-system`:

```bash
$ kubectl create secret docker-registry dhi-pull-secret \
  --namespace ack-system \
  --docker-server=dhi.io \
  --docker-username="<your-docker-username>" \
  --docker-password="<your-access-token>"
```

The following example uses the chart's credentials Secret. Replace `/secure/path/credentials` with a local AWS shared
credentials file containing a `[default]` profile. The chart mounts the Secret read-only at `/var/run/secrets/aws` and
sets `AWS_SHARED_CREDENTIALS_FILE` and `AWS_PROFILE`, so this path doesn't depend on the home directory. Secret files
are readable by UID 65532 by default. If you set a restrictive `defaultMode` on the volume, keep the file readable by
that UID.

```bash
$ kubectl --namespace ack-system create secret generic ack-aws-credentials \
  --from-file=credentials=/secure/path/credentials
$ helm install ack-lambda oci://public.ecr.aws/aws-controllers-k8s/lambda-chart \
  --version 1.21.0 \
  --namespace ack-system \
  --set image.repository=dhi.io/aws-controllers-k8s-lambda-controller \
  --set-string image.tag=1 \
  --set 'image.pullSecrets[0]=dhi-pull-secret' \
  --set aws.region=us-west-2 \
  --set aws.credentials.secretName=ack-aws-credentials
$ kubectl --namespace ack-system rollout status deployment/ack-lambda-lambda-chart --timeout=5m
```

Use `--set-string` for a numeric tag such as `1`. The chart's schema requires `image.tag` to be a string, and `--set`
passes `1` as a number. Use your target Region in `aws.region`. Omit the `image.pullSecrets` option if you skipped
creating the registry pull secret; the AWS credentials Secret is separate. For other chart settings, see the
[ACK Lambda controller repository](https://github.com/aws-controllers-k8s/lambda-controller).

On EKS, you can use IRSA or EKS Pod Identity for the controller's service account (`ack-lambda-controller`) instead of
the credentials Secret. For IRSA, set its `eks.amazonaws.com/role-arn` annotation through `serviceAccount.annotations`,
and omit the Secret and its Helm value.

The chart starts the controller with `./bin/controller` from `/`, a read-only root filesystem, and `runAsNonRoot`
without a `runAsUser`. The runtime and FIPS tags satisfy all three as is, so you don't need to change the chart's
security context.

### Ports

- `8080/tcp`: Prometheus metrics (`--metrics-addr`).
- `8081/tcp`: health probes on `/healthz` and `/readyz` (`--healthz-addr`). The chart's liveness and readiness probes
  use this port.

The webhook server listens on port 9433 only when `--enable-webhook-server` is set. It is off by default.

### Run a FIPS variant

In the `-fips` variants, the controller's own cryptography, including TLS to the AWS APIs and the Kubernetes API server,
uses the Go Cryptographic Module, which is compiled into the binary and enabled by default. No extra environment
variable is needed. The `openssl` command in these variants uses the OpenSSL FIPS provider.

To deploy a [FIPS variant](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant), use a DHI
Select or Enterprise subscription to [mirror the repository](https://docs.docker.com/dhi/how-to/mirror/). Set up
`ack-system` and the AWS credentials Secret as above. If the cluster needs credentials for the mirror, create a
`docker-registry` secret for the mirror in `ack-system`. Replace `your-namespace` with your Docker Hub namespace, and
omit the `image.pullSecrets` option if the cluster can pull from the mirror without it:

```bash
$ helm install ack-lambda oci://public.ecr.aws/aws-controllers-k8s/lambda-chart \
  --version 1.21.0 \
  --namespace ack-system \
  --set image.repository=your-namespace/dhi-aws-controllers-k8s-lambda-controller \
  --set image.tag=1-fips \
  --set 'image.pullSecrets[0]=dhi-pull-secret' \
  --set aws.region=us-west-2 \
  --set aws.credentials.secretName=ack-aws-credentials
```

### Debug with a dev variant

The `-dev` variants run as root and include `bash`, coreutils, findutils, and a package manager (`apt` on Debian, `apk`
on Alpine). To open a shell with Docker, override the entrypoint:

```bash
$ docker run --rm -it --entrypoint bash dhi.io/aws-controllers-k8s-lambda-controller:1-dev
```

Use the dev variants with Docker, not with the upstream chart. The chart sets `runAsNonRoot: true` in the container
security context and has no value to change it, so a pod with a `-dev` tag fails with
`container has runAsNonRoot and image will run as root`. In the cluster, deploy a runtime tag, such as `1`, `1-fips`, or
`1-alpine`, with the chart as is.

### Trusted CA bundle

The image keeps its trust store at `/etc/ssl/certs/ca-certificates.crt`, and `/etc/ssl/cert.pem` points to it on both
Debian and Alpine. A configuration that sets `AWS_CA_BUNDLE=/etc/ssl/cert.pem` for the upstream image keeps working. The
upstream image is based on Amazon Linux and keeps its bundle at `/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem`.
That path doesn't exist in this image, so an `AWS_CA_BUNDLE` that points to it stops the controller at startup with
`no such file or directory`.

### Create a Lambda function

A `Function` resource creates an AWS Lambda function. This example deploys a Python function from a ZIP archive in
Amazon S3. Before applying the example:

- Set `role` to an IAM execution role that trusts `lambda.amazonaws.com`. The controller's AWS identity needs
  `iam:PassRole` on that role. See
  [ACK IAM permissions](https://aws-controllers-k8s.github.io/docs/guides/permissions/#aws-iam-permissions).
- Set `s3Bucket` and `s3Key` to the bucket and object key of your ZIP archive. The bucket must be in the same AWS Region
  as the function (`aws.region` in this example). See the
  [Lambda FunctionCode API](https://docs.aws.amazon.com/lambda/latest/api/API_FunctionCode.html).

Save the manifest as `function.yaml`:

```yaml
apiVersion: lambda.services.k8s.aws/v1alpha1
kind: Function
metadata:
  name: hello-function
  namespace: default
spec:
  name: hello-function
  packageType: Zip
  runtime: python3.13
  handler: index.handler
  role: arn:aws:iam::123456789012:role/lambda-execution-role
  code:
    s3Bucket: my-lambda-artifacts
    s3Key: hello-function.zip
  memorySize: 128
  timeout: 10
  description: Managed by the ACK Lambda controller
```

Apply it, wait until the function is active in Lambda, and read its ARN. This step makes real Lambda calls in your AWS
account:

```bash
$ kubectl apply -f function.yaml
$ kubectl --namespace default wait --for=jsonpath='{.status.state}'=Active \
  functions.lambda.services.k8s.aws/hello-function --timeout=2m
$ kubectl --namespace default get functions.lambda.services.k8s.aws hello-function \
  -o jsonpath='{.status.ackResourceMetadata.arn}'
```

Aliases, versions, layers, event source mappings, function URLs, and code signing configs follow the same pattern. See
the upstream repository for each resource's fields.

## Non-hardened images vs. Docker Hardened Images

The command path matches upstream: `/bin/controller` is still the entrypoint, and the chart's `./bin/controller` command
resolves to it. These differences from the upstream image affect deployment:

- User: the runtime and FIPS variants run as UID 65532 instead of UID 1000. The chart sets `runAsNonRoot` and doesn't
  set `runAsUser`, so its default values work without change. If you set `runAsUser` yourself, use 65532. Any file,
  Secret, or volume that the controller reads must be readable by UID 65532. An upstream credentials file owned by
  `1000:1000` with mode `0600` is skipped without an error. The `-dev` variants run as root.
- Home directory: upstream runs with `HOME=/`. The runtime and FIPS variants use `/home/nonroot`, and the `-dev`
  variants use `/root`. Shared AWS files at `/.aws` and a kubeconfig at `/.kube/config` still work on the runtime and
  FIPS variants through the `/home/nonroot/.aws` and `/home/nonroot/.kube` symlinks. On the `-dev` variants, use
  `/root/.aws` and `/root/.kube`, or set `AWS_SHARED_CREDENTIALS_FILE` and `KUBECONFIG`.
- Base OS and trust store: the image is based on Debian 13 or Alpine 3.24 instead of Amazon Linux 2023. See
  [Trusted CA bundle](#trusted-ca-bundle) for the certificate paths.
- License files: the license and attribution files are in `/usr/share/licenses/aws-controllers-k8s-lambda-controller/`
  instead of `/usr/bin/LICENSE` and `/usr/bin/ATTRIBUTION.md`.
- Shell and package manager: the runtime variants include neither. Use the `-dev` variants when you need a shell or a
  package manager, as described above.
- FIPS variants: upstream publishes no FIPS image. See [Run a FIPS variant](#run-a-fips-variant).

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
