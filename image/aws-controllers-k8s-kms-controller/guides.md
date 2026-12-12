## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/aws-controllers-k8s-kms-controller:<tag>`
- Mirrored image: `<your-namespace>/dhi-aws-controllers-k8s-kms-controller:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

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

Each tag also has version-pinned forms, such as `1.8.0` and `1.8.0-debian13` for `1`, or `1.8.0-alpine3.24-fips` for
`1-alpine-fips`.

## Start an ACK KMS controller image

The controller reconciles KMS `Key`, `Alias`, and `Grant` custom resources against AWS, so in practice you run it inside
a Kubernetes cluster, installed with Helm (see [Install with Helm](#install-with-helm)). Use `docker run` to check the
image and its startup requirements.

At startup the controller needs, in this order:

1. An AWS region, from `AWS_REGION` or `--aws-region`. Without it, the controller exits with code 1.
1. AWS credentials. The controller calls AWS STS `GetCallerIdentity` to look up the account it runs in. Without
   credentials it exits with code 1.
1. A Kubernetes cluster. In a pod, the controller uses its service account. Elsewhere it reads `KUBECONFIG` or
   `$HOME/.kube/config`. It has no `--kubeconfig` flag.

Once running, the controller serves metrics on port 8080 and the `/healthz` and `/readyz` probes on port 8081
(`--metrics-addr` and `--healthz-addr`).

### Basic usage

List the flags the controller accepts:

```bash
docker run --rm dhi.io/aws-controllers-k8s-kms-controller:1 --help
```

Start the controller without a region. It exits with code 1 and logs
`unable to start service controller as AWS region is missing`:

```bash
docker run --rm dhi.io/aws-controllers-k8s-kms-controller:1
```

Set a region but no credentials. Outside AWS, the controller exits with code 1 and logs `no EC2 IMDS role found`:

```bash
docker run --rm -e AWS_REGION=us-east-1 dhi.io/aws-controllers-k8s-kms-controller:1
```

### Use a shared credentials file

The image sets `HOME=/`, so the AWS SDK looks for its shared files at `/.aws/credentials` and `/.aws/config`, the same
paths as the upstream image. To use your local AWS credentials, mount your `~/.aws` directory there. This example needs
valid AWS credentials:

```bash
docker run --rm --user "$(id -u)" -e AWS_REGION=us-east-1 -v "$HOME/.aws:/.aws:ro" \
  dhi.io/aws-controllers-k8s-kms-controller:1
```

`--user "$(id -u)"` runs the controller as your user, so it can read a credentials file with mode `0600`. The controller
doesn't report an unreadable credentials file. It skips the file and fails with `no EC2 IMDS role found`, the same as
when no credentials are present.

With valid credentials, the STS call succeeds and the controller exits with `unable to get kubeconfig`, because no
cluster is configured. To point a local run at a cluster, also mount a kubeconfig at `/.kube/config`.

## Common ACK KMS controller use cases

### Install with Helm

The upstream Helm chart runs the image from its `image.repository` and `image.tag` values. Set both to the DHI image.

If your cluster pulls from `dhi.io` with credentials, create the namespace and a pull secret first:

```bash
kubectl create namespace ack-system
kubectl create secret docker-registry dhi-pull-secret \
  --namespace ack-system \
  --docker-server=dhi.io \
  --docker-username="<your-docker-username>" \
  --docker-password="<your-access-token>"
```

Save this as `values.yaml`, replacing the placeholders with your AWS account ID and the IAM role that the controller
uses with IAM Roles for Service Accounts (IRSA):

```yaml
aws:
  region: us-east-1
image:
  repository: dhi.io/aws-controllers-k8s-kms-controller
  tag: "1"
  pullSecrets:
    - dhi-pull-secret
serviceAccount:
  annotations:
    eks.amazonaws.com/role-arn: "arn:aws:iam::<AWS_ACCOUNT_ID>:role/<IAM_ROLE_NAME>"
```

Install the chart:

```bash
helm install ack-kms-controller oci://public.ecr.aws/aws-controllers-k8s/kms-chart \
  --version 1.8.0 \
  --namespace ack-system \
  -f values.yaml
```

The chart names the deployment `ack-kms-controller-kms-chart` and the service account `ack-kms-controller`. The IAM role
must trust your cluster's OIDC provider for that service account in the `ack-system` namespace. To use EKS Pod Identity
instead, omit the annotation and associate the role with the same service account.

The chart starts the controller with `./bin/controller` from `/`, a read-only root filesystem, and `runAsNonRoot`
without a `runAsUser`. The image satisfies all three as is, so you don't need to change the chart's security context.

Check that the controller is ready:

```bash
kubectl --namespace ack-system rollout status deployment/ack-kms-controller-kms-chart
```

### Use a credentials Secret instead of IRSA

Outside EKS, store a shared credentials file in a Secret:

```bash
kubectl create secret generic aws-credentials \
  --namespace ack-system \
  --from-file=credentials="$HOME/.aws/credentials"
```

Add the Secret to your `values.yaml`:

```yaml
aws:
  region: us-east-1
  credentials:
    secretName: aws-credentials
    profile: default
```

The chart mounts the Secret at `/var/run/secrets/aws/credentials` and sets `AWS_SHARED_CREDENTIALS_FILE` and
`AWS_PROFILE`. Secret files are readable by UID 65532 by default. If you set a restrictive `defaultMode` on the volume,
keep the file readable by that UID. Apply the change to the existing release:

```bash
helm upgrade ack-kms-controller oci://public.ecr.aws/aws-controllers-k8s/kms-chart \
  --version 1.8.0 \
  --namespace ack-system \
  -f values.yaml
```

### Trust a private certificate authority

The image keeps its trust store at `/etc/ssl/certs/ca-certificates.crt`, the standard location on Debian and Alpine. The
upstream image is based on Amazon Linux, which keeps its bundle at `/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem`.
This image has no `/etc/pki/ca-trust` directory. A certificate mounted only at that path is ignored, and the AWS calls
fail with `x509: certificate signed by unknown authority`.

To add a private root and keep the public ones, mount it as an extra file in `/etc/ssl/certs/`. The controller loads
every file in that directory into its system roots:

```bash
docker run --rm -e AWS_REGION=us-east-1 \
  -v "$PWD/private-root.pem:/etc/ssl/certs/private-root.pem:ro" \
  dhi.io/aws-controllers-k8s-kms-controller:1
```

A file mounted at `/etc/pki/tls/certs/ca-bundle.crt` is also added. A file mounted over
`/etc/ssl/certs/ca-certificates.crt` replaces the public roots, so it must contain every root the controller needs.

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
  dhi.io/aws-controllers-k8s-kms-controller:1
```

`AWS_CA_BUNDLE` applies only to AWS API calls, and for them it replaces the system roots, so the bundle must contain
every root the AWS endpoints need. It doesn't change how the controller connects to the Kubernetes API server.

### Create a KMS key and alias

With the controller running, save this as `key.yaml`. The `Alias` refers to the `Key` by its Kubernetes name, so you
don't need the key ID:

```yaml
apiVersion: kms.services.k8s.aws/v1alpha1
kind: Key
metadata:
  name: app-key
spec:
  description: Encryption key for my app
  enableKeyRotation: true
---
apiVersion: kms.services.k8s.aws/v1alpha1
kind: Alias
metadata:
  name: app-key
spec:
  name: alias/my-app
  targetKeyRef:
    from:
      name: app-key
```

Apply it, wait until the controller has created both resources in KMS, and read the ID of the new KMS key. This step
makes real KMS calls in your AWS account:

```bash
kubectl apply -f key.yaml
kubectl wait --for=condition=ACK.ResourceSynced \
  keys.kms.services.k8s.aws/app-key aliases.kms.services.k8s.aws/app-key --timeout=2m
kubectl get keys.kms.services.k8s.aws app-key -o jsonpath='{.status.keyID}'
```

`kubectl apply` returns as soon as the resources exist in Kubernetes, before the controller calls KMS, so without the
wait the `keyID` field can still be empty.

When you delete a `Key` resource, the controller schedules the KMS key for deletion with a 7-day waiting period. To
change the period, set the `kms.services.k8s.aws/pending-window-in-days` annotation on the `Key`. To keep AWS resources
when you delete their Kubernetes resources, set `deletionPolicy: retain` in the chart values.

### Configure the controller

The chart maps its values to controller flags:

| Chart value           | Controller flag         | Notes                                                                      |
| --------------------- | ----------------------- | -------------------------------------------------------------------------- |
| `aws.region`          | `--aws-region`          | Required. Also sets `AWS_REGION`.                                          |
| `log.level`           | `--log-level`           | `debug`, `info` (default), `warn`, `error`, `dpanic`, `panic`, `fatal`.    |
| `deletionPolicy`      | `--deletion-policy`     | `delete` (default) or `retain`.                                            |
| `installScope`        | None                    | `cluster` (default) or `namespace`.                                        |
| `watchNamespace`      | `--watch-namespace`     | Only with `installScope: namespace`. Defaults to the release namespace.    |
| `reconcile.resources` | `--reconcile-resources` | Resource kinds to reconcile. The default is `Alias`, `Grant`, and `Key`.   |
| `aws.endpoint_url`    | `--aws-endpoint-url`    | Plain `http://` URLs also need `aws.allow_unsafe_aws_endpoint_urls: true`. |

The controller logs its version in the `initializing service controller` line. At `log.level: debug` it also logs a
`build details` line with the Git commit, build date, and Go version.

### Use the -dev variant for debugging only

The `-dev` variants run as root and include a shell and a package manager. Use them to inspect the controller binary or
debug a problem, not to run the controller:

```bash
docker run --rm --entrypoint bash dhi.io/aws-controllers-k8s-kms-controller:1-dev -c 'id; ls -l /bin/controller /usr/bin/controller'
```

Deploy a runtime tag, such as `1`, `1-fips`, or `1-alpine`, in production.

## Non-hardened images vs. Docker Hardened Images

The command path matches upstream: `/bin/controller` is still the entrypoint, and the chart's `./bin/controller` command
resolves to it. Both are symlinks to `/usr/bin/ack-kms-controller`. Three differences affect how you deploy the image:

- **User.** The upstream image runs as UID 1000. Docker Hardened runtime variants run as UID 65532 (`nonroot`). Any
  file, Secret, or volume that the controller reads must be readable by UID 65532. A credentials file that only UID 1000
  can read is skipped without an error. See [Use a shared credentials file](#use-a-shared-credentials-file). The runtime
  variants define no `root` account, so `docker run --user root` fails with `unable to find user root` before the
  controller starts. To override the user with root, give the numeric ID, `--user 0`.
- **Trust store.** Custom roots go in `/etc/ssl/certs/`, not in Amazon Linux's `/etc/pki/ca-trust`. See
  [Trust a private certificate authority](#trust-a-private-certificate-authority).
- **FIPS variants.** Upstream publishes no FIPS image. The `-fips` tags build the controller with the Go Cryptographic
  Module, with FIPS 140 mode on by default, so its TLS connections to AWS and to the Kubernetes API server use that
  module.

The image sets `HOME=/`, matching upstream, so credentials and kubeconfig files mounted at `/.aws` and `/.kube` keep
working.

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
