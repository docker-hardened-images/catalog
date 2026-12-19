## How to use this image

The standard runtime and dev examples use the public image. If you've mirrored the repository, update those commands to
reference your mirror. The FIPS example uses a mirrored image.

For example:

- Public image: `dhi.io/aws-controllers-k8s-s3-controller:<tag>`
- Mirrored image: `<your-namespace>/dhi-aws-controllers-k8s-s3-controller:<tag>`

Before pulling a public image, authenticate with `docker login dhi.io`.

The controller is a Kubernetes operator, so the image is meant to run inside a cluster. To list its command-line flags,
run the image with `--help`:

```bash
$ docker run --rm dhi.io/aws-controllers-k8s-s3-controller:1.17.0-debian13 --help
```

Started without an AWS Region, the controller exits with code 1 and logs
`unable to start service controller as AWS region is missing`. Set the Region with `--aws-region` or `AWS_REGION`; the
Helm chart below sets both from its `aws.region` value.

## Install the controller with the upstream Helm chart

You need a Kubernetes cluster, Helm 3, `kubectl` access to the cluster, and AWS credentials that allow the controller to
manage S3 buckets in the target AWS Region. The upstream chart is published as an OCI artifact at
`oci://public.ecr.aws/aws-controllers-k8s/s3-chart`. It installs the custom resource definitions, the controller
Deployment, the service account, and the RBAC rules. Override its image values to run this image.

For the public image, cluster nodes must be able to pull from `dhi.io`. If they need credentials, create a
`docker-registry` secret for `dhi.io` in the install namespace and list its name in the chart's `image.pullSecrets`
value.

### Choose credentials before installing

The controller calls AWS STS at startup and exits if the AWS SDK credential chain finds no usable credentials. On EKS,
prefer IRSA or EKS Pod Identity for the controller's service account (`ack-s3-controller` by default). For IRSA, set its
`eks.amazonaws.com/role-arn` annotation through `serviceAccount.annotations`. Omit the credentials Secret and its Helm
value when using either identity option.

The identity needs S3 permissions. The upstream project recommends the AWS managed policy `AmazonS3FullAccess`, plus
`iam:PassRole` for `s3.amazonaws.com` if you configure bucket replication. See the
[upstream IAM configuration](https://github.com/aws-controllers-k8s/s3-controller/tree/main/config/iam).

The following example uses the chart's credentials Secret. Replace `/secure/path/credentials` with a local AWS shared
credentials file containing a `[default]` profile. The chart mounts the Secret read-only and sets
`AWS_SHARED_CREDENTIALS_FILE` to `/var/run/secrets/aws/credentials`.

```bash
$ kubectl create namespace ack-system
$ kubectl --namespace ack-system create secret generic ack-aws-credentials \
  --from-file=credentials=/secure/path/credentials
$ helm install ack-s3 oci://public.ecr.aws/aws-controllers-k8s/s3-chart \
  --version 1.17.0 \
  --namespace ack-system \
  --set image.repository=dhi.io/aws-controllers-k8s-s3-controller \
  --set image.tag=1.17.0-debian13 \
  --set aws.region=us-west-2 \
  --set aws.credentials.secretName=ack-aws-credentials
$ kubectl --namespace ack-system rollout status deployment/ack-s3-s3-chart --timeout=5m
```

Use your target Region in `aws.region`. If you already created the namespace for a registry pull secret, skip the
namespace creation command. Wait for rollout to succeed before applying the bucket below. For other chart settings, see
the [ACK S3 controller repository](https://github.com/aws-controllers-k8s/s3-controller).

### Ports

- `8080/tcp`: Prometheus metrics (`--metrics-addr`).
- `8081/tcp`: health probes on `/healthz` and `/readyz` (`--healthz-addr`). The chart's liveness and readiness probes
  use this port.

The webhook server listens on port 9433 only when `--enable-webhook-server` is set. It is off by default, so the image
does not declare that port.

### Select a FIPS or dev variant

Image variants are identified by their tag. The runtime variants run the controller in production. The variants for each
distro are listed below:

| Variant  | Debian 13 tag              | Alpine 3.24 tag              |
| :------- | :------------------------- | :--------------------------- |
| Runtime  | `1.17.0-debian13`          | `1.17.0-alpine3.24`          |
| FIPS     | `1.17.0-debian13-fips`     | `1.17.0-alpine3.24-fips`     |
| Dev      | `1.17.0-debian13-dev`      | `1.17.0-alpine3.24-dev`      |
| FIPS dev | `1.17.0-debian13-fips-dev` | `1.17.0-alpine3.24-fips-dev` |

Tags without a distro name, such as `1`, `1.17`, `1.17.0`, `1-fips`, and `1-dev`, point to the Debian 13 variants.
Alpine tags always include `-alpine` or `-alpine3.24`.

In the `-fips` variants, the controller's own cryptography, including TLS to the AWS APIs, uses the Go Cryptographic
Module, which is compiled into the binary and enabled by default. No extra environment variable is needed. The
controller's TLS client offers only FIPS-approved cipher suites, so it can't connect to an endpoint, for example one set
with `aws.endpoint_url`, that accepts only non-approved suites such as ChaCha20-Poly1305.

To deploy a [FIPS variant](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant), use a DHI
Select or Enterprise subscription to [mirror the repository](https://docs.docker.com/dhi/how-to/mirror/). Create the
install namespace and configure AWS credentials as above. If the cluster needs credentials for the mirror, create a
`docker-registry` secret for the mirror in `ack-system` and list its name in `image.pullSecrets`.

For a fresh installation with the Debian 13 FIPS variant, use the following Helm command. Replace `your-namespace` with
your Docker Hub namespace or set `image.repository` to your mirror's repository path. Replace `dhi-pull-secret` with
your registry secret name or omit the `image.pullSecrets` option if the cluster can pull from the mirror without it.

```bash
$ helm install ack-s3 oci://public.ecr.aws/aws-controllers-k8s/s3-chart \
  --version 1.17.0 \
  --namespace ack-system \
  --set image.repository=your-namespace/dhi-aws-controllers-k8s-s3-controller \
  --set image.tag=1.17.0-debian13-fips \
  --set 'image.pullSecrets={dhi-pull-secret}' \
  --set aws.region=us-west-2 \
  --set aws.credentials.secretName=ack-aws-credentials
```

The `-dev` variants run as root and include `bash` and a package manager (`apt` on Debian, `apk` on Alpine). Use them
for debugging with Docker, not in the cluster: the chart sets `runAsNonRoot: true` in the container security context and
has no value to change it, so Kubernetes refuses to start a container that runs as root. To open a shell in a dev
variant, override the entrypoint:

```bash
$ docker run --rm -it --entrypoint bash dhi.io/aws-controllers-k8s-s3-controller:1.17.0-debian13-dev
```

## Common ACK S3 controller use cases

### Create a bucket

A `Bucket` resource creates an Amazon S3 bucket in the controller's Region. Set `spec.name` to a globally unique bucket
name; it can't be changed after creation. This example also enables versioning, blocks public access, turns on default
SSE-S3 encryption, and tags the bucket.

```yaml
apiVersion: s3.services.k8s.aws/v1alpha1
kind: Bucket
metadata:
  name: demo-bucket
  namespace: default
spec:
  name: demo-bucket-123456789012-us-west-2
  versioning:
    status: Enabled
  publicAccessBlock:
    blockPublicACLs: true
    blockPublicPolicy: true
    ignorePublicACLs: true
    restrictPublicBuckets: true
  encryption:
    rules:
      - applyServerSideEncryptionByDefault:
          sseAlgorithm: AES256
  tagging:
    tagSet:
      - key: team
        value: platform
```

Apply the resource and check its status. Once the controller has created the bucket, `status.ackResourceMetadata.arn`
holds the bucket ARN and the `ACK.ResourceSynced` condition is `True`.

```bash
$ kubectl apply -f bucket.yaml
$ kubectl --namespace default get buckets.s3.services.k8s.aws demo-bucket -o yaml
```

By default, deleting the `Bucket` resource also deletes the S3 bucket. To keep AWS resources when their Kubernetes
resources are deleted, set the chart's `deletionPolicy` value to `retain`. Lifecycle rules, CORS, logging, replication,
bucket policies, and website hosting use other `spec` fields; see the upstream repository for each field.

## Non-hardened images vs. Docker Hardened Images

These differences from the upstream image affect deployment:

- User: the runtime and FIPS variants run as uid 65532 instead of uid 1000. The chart sets `runAsNonRoot` and does not
  set `runAsUser`, so its default values work without change. If you set `runAsUser` yourself, use 65532. The chart's
  `readOnlyRootFilesystem: true` setting needs no extra volume mounts.
- Shared credentials mount: the SDK still finds `/.aws/credentials` through the `/home/nonroot/.aws` symlink. The file
  must be readable and its parent directories traversable by the default DHI UID/GID `65532:65532`. An upstream file
  owned by `1000:1000` with mode `0600` will not work unchanged. For example, put a dedicated copy in its own directory,
  set the group on both to `65532`, use mode `0640` on the file and `0750` on the directory, and mount the directory
  read-only at `/.aws`. You can also use the [chart's credentials Secret](#choose-credentials-before-installing) above.
  The `-dev` variants run as root and read `/root/.aws` instead.
- Shell and package manager: the runtime variants include neither. Use the `-dev` variants when you need a shell or a
  package manager, as described above.
- Base OS: the image is built on Debian 13 or Alpine 3.24 instead of Amazon Linux 2023. The Alpine variants have no
  `/var/tmp` directory, so don't set `TMPDIR=/var/tmp` with them; the controller uses `/tmp` by default.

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
