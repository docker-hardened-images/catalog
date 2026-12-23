## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/aws-controllers-k8s-secretsmanager-controller:<tag>`
- Mirrored image: `<your-namespace>/dhi-aws-controllers-k8s-secretsmanager-controller:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

This image replaces `public.ecr.aws/aws-controllers-k8s/secretsmanager-controller` on the 1.x line. It keeps the
upstream entrypoint, working directory, and flags. The upstream project documents the custom resources, IAM permissions,
and Helm chart at https://github.com/aws-controllers-k8s/secretsmanager-controller.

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

Each tag also has version-pinned forms, such as `1.10.0` and `1.10.0-debian13` for `1`, or `1.10.0-alpine3.24-fips` for
`1-alpine-fips`.

## Start an ACK Secrets Manager controller image

The controller reconciles Secrets Manager `Secret` custom resources against AWS, so in practice you run it inside a
Kubernetes cluster, installed with Helm (see [Install with Helm](#install-with-helm)). Use `docker run` to check the
image and its startup requirements.

At startup the controller needs, in this order:

1. An AWS Region, from `AWS_REGION` or `--aws-region`. Without it, the controller exits with code 1.
1. AWS credentials. The controller calls AWS STS `GetCallerIdentity` to look up the account it runs in. Without
   credentials it exits with code 1.
1. A Kubernetes cluster. In a pod, the controller uses its service account. Elsewhere it reads `KUBECONFIG` or
   `$HOME/.kube/config`.

Once running, the controller serves metrics on port 8080 and the `/healthz` and `/readyz` probes on port 8081
(`--metrics-addr` and `--healthz-addr`).

### Basic usage

List the flags the controller accepts:

```bash
docker run --rm dhi.io/aws-controllers-k8s-secretsmanager-controller:1 --help
```

Start the controller without a Region. It exits with code 1 and logs
`unable to start service controller as AWS region is missing`:

```bash
docker run --rm dhi.io/aws-controllers-k8s-secretsmanager-controller:1
```

Set a Region but no credentials. Outside AWS, the controller exits with code 1 and logs `no EC2 IMDS role found`:

```bash
docker run --rm -e AWS_REGION=us-east-1 dhi.io/aws-controllers-k8s-secretsmanager-controller:1
```

### Use a shared credentials file

The image sets `HOME=/`, so the AWS SDK looks for its shared files at `/.aws/credentials` and `/.aws/config`, the same
paths as the upstream image. To use your local AWS credentials, mount your `~/.aws` directory there:

```bash
docker run --rm --user "$(id -u)" -e AWS_REGION=us-east-1 -v "$HOME/.aws:/.aws:ro" \
  dhi.io/aws-controllers-k8s-secretsmanager-controller:1
```

`--user "$(id -u)"` runs the controller as your user, so it can read a credentials file with mode `0600`. The controller
doesn't report an unreadable credentials file. It skips the file and fails with `no EC2 IMDS role found`, the same as
when no credentials are present.

With valid credentials, the STS call succeeds and the controller exits with `unable to get kubeconfig`, because no
cluster is configured. To point a local run at a cluster, also mount a kubeconfig at `/.kube/config`.

### Grant access to group-owned mounts

The upstream image runs as UID 1000 with primary GID 0 (`root`), because UID 1000 has no `passwd` entry. The runtime and
FIPS tags of this image run as UID 65532 and GID 65532 (`nonroot`). A mount that upstream read only through group `0`,
such as a `root:root` directory with mode `0770` holding a credentials file with mode `0640`, is unreadable here, and
the controller fails with `no EC2 IMDS role found`.

Grant UID or GID 65532 access to the mount instead of running the controller as root or adding it to group `0`. Every
directory on the path needs execute (search) permission for that user or group, and each file needs read permission. For
example, hand the files to group 65532:

```bash
sudo chgrp -R 65532 ./aws
sudo chmod 0750 ./aws
sudo chmod 0640 ./aws/credentials
docker run --rm -e AWS_REGION=us-east-1 -v "$PWD/aws:/.aws:ro" \
  dhi.io/aws-controllers-k8s-secretsmanager-controller:1
```

If other workloads also need the files, give them a dedicated group instead, and add only that group to the controller
with `docker run --group-add <gid>`. In Kubernetes, Secret and ConfigMap volumes are readable by UID 65532 by default,
as described in [Use a credentials Secret instead of IRSA](#use-a-credentials-secret-instead-of-irsa).

## Common ACK Secrets Manager controller use cases

### Install with Helm

The upstream Helm chart runs the image from its `image.repository` and `image.tag` values. Set both to the DHI image.

Create the `ack-system` namespace before setting up registry access or AWS credentials:

```bash
kubectl create namespace ack-system --dry-run=client -o yaml | kubectl apply -f -
```

Save these base settings as `values.yaml`, setting `aws.region` to your AWS Region:

```yaml
aws:
  region: us-east-1
image:
  repository: dhi.io/aws-controllers-k8s-secretsmanager-controller
  tag: "1.10.0"
```

If your cluster already has access to the image registry, skip this pull-secret setup. Otherwise, create a pull secret:

```bash
kubectl create secret docker-registry dhi-pull-secret \
  --namespace ack-system \
  --docker-server=dhi.io \
  --docker-username="<your-docker-username>" \
  --docker-password="<your-access-token>"
```

In that case, add `pullSecrets: [dhi-pull-secret]` under the existing `image:` key in `values.yaml`.

Choose and configure an AWS credential method before installing the chart.

#### Use IAM Roles for Service Accounts (IRSA)

On EKS, configure an IAM role that trusts your cluster's OIDC provider for the `ack-secretsmanager-controller` service
account in the `ack-system` namespace. Add the annotation to `values.yaml`, replacing the account and role placeholders:

```yaml
serviceAccount:
  annotations:
    eks.amazonaws.com/role-arn: "arn:aws:iam::<AWS_ACCOUNT_ID>:role/<IAM_ROLE_NAME>"
```

If your cluster uses EKS Pod Identity, associate the IAM role with the same service account before installing and omit
the IRSA annotation and shared credentials settings.

#### Use a credentials Secret instead of IRSA

Outside EKS, store a shared credentials file in a Secret:

```bash
kubectl create secret generic aws-credentials \
  --namespace ack-system \
  --from-file=credentials="$HOME/.aws/credentials"
```

Under the existing `aws:` key in `values.yaml`, add `credentials:` alongside `region:`. Set `profile` to a profile in
the shared credentials file:

```yaml
aws:
  region: us-east-1
  credentials:
    secretName: aws-credentials
    profile: default
```

The chart sets `AWS_SHARED_CREDENTIALS_FILE` to `/var/run/secrets/aws/credentials` and sets `AWS_PROFILE`. Secret files
are readable by UID 65532 by default. If you set a restrictive `defaultMode` on the volume, keep the file readable by
that UID.

#### Install and verify the release

Install the chart:

```bash
helm install ack-secretsmanager-controller \
  oci://public.ecr.aws/aws-controllers-k8s/secretsmanager-chart \
  --version 1.10.0 \
  --namespace ack-system \
  -f values.yaml
```

The chart names the deployment `ack-secretsmanager-controller-secretsmanager-chart` and the service account
`ack-secretsmanager-controller`.

The chart starts the controller with `./bin/controller` from `/`, a read-only root filesystem, and `runAsNonRoot`
without a `runAsUser`. The runtime tags satisfy all three as is, so you don't need to change the chart's security
context. The `-dev` tags run as root, so the chart's `runAsNonRoot` check rejects them.

Check that the controller is ready:

```bash
kubectl --namespace ack-system rollout status deployment/ack-secretsmanager-controller-secretsmanager-chart
```

### Create a Secrets Manager secret

The controller reads the secret value from a key in a Kubernetes Secret. Create the Kubernetes Secret in the namespace
where you create the custom resource:

```bash
kubectl create secret generic db-password \
  --namespace default \
  --from-literal=password='<your-password>'
```

Save this as `secret.yaml`. `spec.name` is the name of the secret in AWS Secrets Manager, and `spec.secretString` points
at the Kubernetes Secret and key that hold the value:

```yaml
apiVersion: secretsmanager.services.k8s.aws/v1alpha1
kind: Secret
metadata:
  name: app-db-password
  namespace: default
spec:
  name: app/db-password
  secretString:
    name: db-password
    namespace: default
    key: password
```

Apply it, wait until the controller has created the secret in AWS, and read its ARN. This step makes real Secrets
Manager calls in your AWS account:

```bash
kubectl apply -f secret.yaml
kubectl wait --for=condition=ACK.ResourceSynced \
  secrets.secretsmanager.services.k8s.aws/app-db-password --namespace default --timeout=2m
kubectl get secrets.secretsmanager.services.k8s.aws app-db-password --namespace default \
  -o jsonpath='{.status.ackResourceMetadata.arn}'
```

The custom resource's plural name is `secrets`, the same as the core Kubernetes Secret. Use the full name
`secrets.secretsmanager.services.k8s.aws` with `kubectl`, otherwise `kubectl get secrets` lists Kubernetes Secrets.

By default the controller rejects a `secretString` reference to a Kubernetes Secret in another namespace. To allow it,
set `enableCrossNamespace: true` in the chart values. When you delete the custom resource, the controller deletes the
secret in AWS. `spec.recoveryWindowInDays` sets the recovery window, from 7 to 30 days, or `0` to delete it immediately.
To keep AWS resources when you delete their Kubernetes resources, set `deletionPolicy: retain` in the chart values.

### Trust a private certificate authority

The image keeps its trust store at `/etc/ssl/certs/ca-certificates.crt`, the standard location on Debian and Alpine. The
upstream image is based on Amazon Linux, which keeps its bundle at `/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem`.
This image has no `/etc/pki/ca-trust` directory. A certificate mounted only at that path is ignored, and the AWS calls
fail with `x509: certificate signed by unknown authority`.

To add a private root, for example for a custom AWS endpoint or a TLS-inspecting proxy, and keep the public ones, mount
it as an extra file in `/etc/ssl/certs/`. The controller loads every file in that directory into its system roots. The
examples in this section show only the certificate options; add your credentials as in
[Use a shared credentials file](#use-a-shared-credentials-file):

```bash
docker run --rm -e AWS_REGION=us-east-1 \
  -v "$PWD/private-root.pem:/etc/ssl/certs/private-root.pem:ro" \
  dhi.io/aws-controllers-k8s-secretsmanager-controller:1
```

With the Helm chart, store the root in a ConfigMap:

```bash
kubectl create configmap private-root \
  --namespace ack-system \
  --from-file=private-root.pem="$PWD/private-root.pem"
```

Then mount it through the chart's extra volume values in your `values.yaml`:

```yaml
deployment:
  extraVolumes:
    - name: private-root
      configMap:
        name: private-root
  extraVolumeMounts:
    - name: private-root
      mountPath: /etc/ssl/certs/private-root.pem
      subPath: private-root.pem
      readOnly: true
```

If you can't move a bundle that you already mount at the Amazon Linux path, point the AWS SDK at it with
`AWS_CA_BUNDLE`:

```bash
docker run --rm -e AWS_REGION=us-east-1 \
  -e AWS_CA_BUNDLE=/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem \
  -v "$PWD/ca-bundle.pem:/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem:ro" \
  dhi.io/aws-controllers-k8s-secretsmanager-controller:1
```

For AWS API calls, `AWS_CA_BUNDLE` replaces the system roots, so the bundle must contain every root the AWS endpoints
need.

### Use the -dev variant for debugging only

The `-dev` variants run as root and include a shell and a package manager. Use them to inspect the controller binary or
debug a problem, not to run the controller:

```bash
docker run --rm --entrypoint bash dhi.io/aws-controllers-k8s-secretsmanager-controller:1-dev \
  -c 'id; ls -l /bin/controller /usr/bin/controller'
```

Deploy a runtime tag, such as `1`, `1-fips`, or `1-alpine`, in production.

## Non-hardened images vs. Docker Hardened Images

The command path matches upstream: `/bin/controller` is still the entrypoint, and the chart's `./bin/controller` command
resolves to it. Both are symlinks to `/usr/bin/ack-secretsmanager-controller`. Three differences affect how you deploy
the image:

- **User and group.** The upstream image runs as UID 1000 with GID 0. Docker Hardened runtime and FIPS variants run as
  UID 65532 and GID 65532 (`nonroot`). Any file, Secret, or volume that the controller reads must be readable by UID or
  GID 65532. A credentials file that only UID 1000 or group `0` can read is skipped without an error. See
  [Grant access to group-owned mounts](#grant-access-to-group-owned-mounts).
- **Trust store.** Custom roots go in `/etc/ssl/certs/`, not in Amazon Linux's `/etc/pki/ca-trust`. See
  [Trust a private certificate authority](#trust-a-private-certificate-authority).
- **FIPS variants.** Upstream publishes no FIPS image. The `-fips` tags build the controller with the Go Cryptographic
  Module, with FIPS 140 mode on by default, so its TLS connections to AWS and to the Kubernetes API server use that
  module.

The image sets `HOME=/`, matching upstream, so credentials and kubeconfig files mounted at `/.aws` and `/.kube` keep
working. Files under `/home/nonroot/.aws` are not read.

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
