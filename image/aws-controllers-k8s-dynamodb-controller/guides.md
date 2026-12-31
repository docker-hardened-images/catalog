## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/aws-controllers-k8s-dynamodb-controller:1`
- Mirrored image: `<your-namespace>/dhi-aws-controllers-k8s-dynamodb-controller:1`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

FIPS variants require an entitled mirror; see [FIPS variants](#fips-variants).

The AWS Controllers for Kubernetes (ACK) DynamoDB controller is a Kubernetes operator. It runs inside a cluster,
reconciles Amazon DynamoDB `Table`, `GlobalTable`, and `Backup` custom resources (`dynamodb.services.k8s.aws/v1alpha1`)
with AWS, and calls AWS with the credentials you provide. Upstream documentation for the custom resources and the IAM
setup is at https://github.com/aws-controllers-k8s/dynamodb-controller.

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

Version tags such as `1.17` and `1.17.1` point to the same Debian 13 runtime image as `1`. To pin both the version and
the base, use `1.17.1-debian13` or `1.17.1-alpine3.24`.

## Start an AWS Controllers for Kubernetes DynamoDB controller image

The entrypoint is `/bin/controller`, the same as upstream, and the image sets no command. Arguments that you pass to
`docker run` are flags for the controller. Runtime tags run as UID 65532 (`nonroot`) and contain no shell.

The controller reconciles custom resources against AWS, so in practice you run it inside a Kubernetes cluster, installed
with Helm (see [Deploy with Helm](#deploy-with-helm)). Use `docker run` to check the image and its startup requirements.

### Basic usage

List the flags the controller accepts:

```bash
docker run --rm dhi.io/aws-controllers-k8s-dynamodb-controller:1 --help
```

At startup the controller needs an AWS region, AWS credentials, and Kubernetes access:

- The region comes from `AWS_REGION` or `--aws-region`. Without it, the controller exits with code 1 and logs
  `unable to start service controller as AWS region is missing`:

  ```bash
  docker run --rm dhi.io/aws-controllers-k8s-dynamodb-controller:1
  ```

- With a region set, the controller calls AWS STS to look up the account it runs in, so it also needs credentials from
  the AWS SDK default chain. Outside AWS and without credentials, it exits with code 1 and logs
  `no EC2 IMDS role found`:

  ```bash
  docker run --rm -e AWS_REGION=us-east-1 dhi.io/aws-controllers-k8s-dynamodb-controller:1
  ```

- Kubernetes access comes from the in-cluster service account when it runs in a pod, or from a kubeconfig when it runs
  outside the cluster.

Credentials come from `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY`, a shared credentials file, or, on Amazon EKS, IAM
Roles for Service Accounts (IRSA). Set the credentials file path with `AWS_SHARED_CREDENTIALS_FILE`. The default is
`/.aws/credentials`, the same path as upstream, because the image sets `HOME=/`.

### Common flags

| Flag                    | Purpose                                                                                          |
| ----------------------- | ------------------------------------------------------------------------------------------------ |
| `--aws-region`          | AWS Region where the controller manages DynamoDB resources. Same as `AWS_REGION`.                |
| `--watch-namespace`     | Comma-separated namespaces to watch. Unset means all namespaces.                                 |
| `--reconcile-resources` | Comma-separated resource kinds to reconcile, for example `Table,Backup`. Unset means all.        |
| `--deletion-policy`     | `delete` removes the AWS resource with the custom resource. `retain` keeps it.                   |
| `--aws-endpoint-url`    | Overrides the DynamoDB endpoint. An `http://` URL also needs `--allow-unsafe-aws-endpoint-urls`. |
| `--log-level`           | One of `debug`, `info` (default), `warn`, `error`, `dpanic`, `panic`, `fatal`.                   |
| `--metrics-addr`        | Address for the Prometheus metrics endpoint. Default `0.0.0.0:8080`.                             |
| `--healthz-addr`        | Address for the health probes, served at `/healthz` and `/readyz`. Default `0.0.0.0:8081`.       |

## Common AWS Controllers for Kubernetes DynamoDB controller use cases

### Deploy with Helm

This quick start installs the upstream chart, `oci://public.ecr.aws/aws-controllers-k8s/dynamodb-chart` version
`1.17.1`, and points its image at this image. Prerequisites: a Kubernetes cluster, Helm 3.8 or later, and AWS
credentials with DynamoDB permissions for the resources you manage.

1. Create the namespace and the AWS credentials secret. The chart reads the `credentials` key of the secret and mounts
   it at `/var/run/secrets/aws/credentials`. Write your access key to a shared credentials file first, in the standard
   `[default]` profile format.

   ```bash
   kubectl create namespace ack-system
   kubectl -n ack-system create secret generic aws-credentials --from-file=credentials=./credentials
   ```

1. Create a registry pull secret in the same namespace. Set `DHI_USERNAME` and `DHI_TOKEN` to the username and access
   token you use for `docker login dhi.io`.

   ```bash
   kubectl -n ack-system create secret docker-registry dhi-pull-secret \
     --docker-server=dhi.io --docker-username="$DHI_USERNAME" --docker-password="$DHI_TOKEN"
   ```

1. Install the chart with this image. Use a runtime tag. The chart sets `runAsNonRoot` and a read-only root filesystem,
   and the `-dev` tags run as root, so a pod with a `-dev` tag is rejected with
   `container has runAsNonRoot and image will run as root`. The chart doesn't set `runAsUser`, so the pod runs as the
   image's numeric nonroot user, 65532.

   ```bash
   helm install dynamodb-chart oci://public.ecr.aws/aws-controllers-k8s/dynamodb-chart \
     --version 1.17.1 \
     --namespace ack-system \
     --set image.repository=dhi.io/aws-controllers-k8s-dynamodb-controller \
     --set image.tag=1.17.1-debian13 \
     --set 'image.pullSecrets[0]=dhi-pull-secret' \
     --set aws.region=us-east-1 \
     --set aws.credentials.secretName=aws-credentials
   ```

   Use `image.tag=1.17.1-alpine3.24` for the standard Alpine runtime. For FIPS, follow the
   [mirrored Helm install](#deploy-a-fips-runtime-with-helm); changing only the tag won't work.

   On Amazon EKS with IRSA, skip the credentials secret and omit `aws.credentials.secretName`. Instead, set your IAM
   role's ARN in `ROLE_ARN` and annotate the `ack-dynamodb-controller` service account that the chart creates. The
   role's trust policy must allow that service account in the `ack-system` namespace. The backslashes keep the dots in
   `eks.amazonaws.com` inside one key.

   ```bash
   ROLE_ARN='arn:aws:iam::111122223333:role/ack-dynamodb-controller'
   helm install dynamodb-chart oci://public.ecr.aws/aws-controllers-k8s/dynamodb-chart \
     --version 1.17.1 \
     --namespace ack-system \
     --set image.repository=dhi.io/aws-controllers-k8s-dynamodb-controller \
     --set image.tag=1.17.1-debian13 \
     --set 'image.pullSecrets[0]=dhi-pull-secret' \
     --set aws.region=us-east-1 \
     --set-string "serviceAccount.annotations.eks\.amazonaws\.com/role-arn=${ROLE_ARN}"
   ```

1. Check that the controller is running and healthy.

   ```bash
   kubectl -n ack-system rollout status deployment/dynamodb-chart
   kubectl -n ack-system port-forward deployment/dynamodb-chart 8081:8081
   ```

   In a second terminal, `curl -s http://localhost:8081/healthz` prints `ok`.

1. Optional: reconcile a resource. Save this as `table.yaml`. It creates an on-demand table named `dhi-example-table`
   with a string partition key, `id`.

   ```yaml
   apiVersion: dynamodb.services.k8s.aws/v1alpha1
   kind: Table
   metadata:
     name: dhi-example-table
     namespace: ack-system
   spec:
     tableName: dhi-example-table
     billingMode: PAY_PER_REQUEST
     attributeDefinitions:
       - attributeName: id
         attributeType: S
     keySchema:
       - attributeName: id
         keyType: HASH
   ```

   DynamoDB creates the table asynchronously, so wait until the controller reports it as `ACTIVE`:

   ```bash
   kubectl apply -f table.yaml
   kubectl -n ack-system wait --for=jsonpath='{.status.tableStatus}'=ACTIVE --timeout=5m \
     tables.dynamodb.services.k8s.aws/dhi-example-table
   kubectl -n ack-system get tables.dynamodb.services.k8s.aws dhi-example-table
   ```

   When you no longer need the table, delete the custom resource. With the default `delete` deletion policy, this also
   deletes the table in AWS.

   ```bash
   kubectl -n ack-system delete tables.dynamodb.services.k8s.aws dhi-example-table
   ```

### Configure the controller

The chart maps its values to controller flags and settings:

| Chart value           | Controller setting      | Notes                                                                         |
| --------------------- | ----------------------- | ----------------------------------------------------------------------------- |
| `aws.region`          | `--aws-region`          | Required. Also sets `AWS_REGION`.                                             |
| `aws.credentials.*`   | Shared credentials file | `secretName`, `secretKey` (default `credentials`), and `profile` (`default`). |
| `reconcile.resources` | `--reconcile-resources` | Defaults to `Backup`, `GlobalTable`, and `Table`.                             |
| `deletionPolicy`      | `--deletion-policy`     | `delete` (default) or `retain`.                                               |
| `watchNamespace`      | `--watch-namespace`     | Only with `installScope: namespace`. Defaults to the release namespace.       |
| `aws.endpoint_url`    | `--aws-endpoint-url`    | Plain `http://` URLs also need `aws.allow_unsafe_aws_endpoint_urls: true`.    |

### Use the -dev variant for debugging only

The `-dev` variants run as root and include a shell, coreutils, findutils, and the package manager (`apt` on Debian,
`apk` on Alpine). Use them to inspect the controller or debug a problem, not to run the controller:

```bash
docker run --rm --entrypoint bash dhi.io/aws-controllers-k8s-dynamodb-controller:1-dev -c 'id && controller --help 2>&1 | head -n 2'
```

Deploy a runtime tag, such as `1`, `1-fips`, or `1-alpine`, in production.

## Non-hardened images vs. Docker Hardened Images

The command path matches upstream: `/bin/controller` is still the entrypoint, and the chart's `./bin/controller` command
resolves to it. These differences can affect how you deploy the image:

- **User and group.** The upstream image runs as UID 1000 in group 0 (`root`). Docker Hardened runtime variants run as
  UID 65532 in group 65532 (`nonroot`). Change any `runAsUser: 1000` in your manifests to `65532`, and make sure that
  any file, Secret, or volume that the controller reads is readable by UID or GID 65532. A credentials file that the
  controller can't read produces no permission error: the controller skips it, tries the next credential source, and
  fails with `no EC2 IMDS role found`. The chart's credentials Secret uses the Kubernetes default mode `0644` and needs
  no change. The `-dev` tags run as root.
- **Private CA certificates.** The upstream image keeps its CA bundle at
  `/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem`. These images have no `/etc/pki` and use
  `/etc/ssl/certs/ca-certificates.crt`, so a bundle mounted over the upstream file is ignored. To trust a private CA,
  for example for an endpoint set with `--aws-endpoint-url`, mount your CA file and set `SSL_CERT_FILE` to its path. The
  controller still trusts the public CAs in `/etc/ssl/certs`.
- **License files.** Upstream ships `/usr/bin/LICENSE` and `/usr/bin/ATTRIBUTION.md`. These images keep the license and
  attribution files in `/usr/share/licenses/aws-controllers-k8s-dynamodb-controller/`.

## FIPS variants

With a Docker Hardened Images subscription that includes FIPS access,
[mirror this repository to your Docker Hub namespace](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant).
Replace `your-namespace` with the namespace of your mirror. If you chose a different repository name when mirroring, use
that name in `MIRROR_REPOSITORY`.

```bash
MIRROR_REPOSITORY='docker.io/your-namespace/dhi-aws-controllers-k8s-dynamodb-controller'
FIPS_TAG='1.17.1-debian13-fips'
```

For the Alpine 3.24 runtime, set `FIPS_TAG='1.17.1-alpine3.24-fips'` instead. For development, the corresponding tags
are `1.17.1-debian13-fips-dev` and `1.17.1-alpine3.24-fips-dev`.

The controller's outbound TLS connections to AWS STS, DynamoDB, and the Kubernetes API server use the Go Cryptographic
Module v1.0.0, with `fips140=on` by default. To check the separate system OpenSSL provider, log in to Docker Hub with
`docker login` using credentials that can pull from the mirror, then run:

```bash
docker run --rm --entrypoint openssl "${MIRROR_REPOSITORY}:${FIPS_TAG}" list -providers
```

The output lists `OpenSSL FIPS Provider` with `status: active`.

### Deploy a FIPS runtime with Helm

Follow [Deploy with Helm](#deploy-with-helm) to create the `ack-system` namespace and configure AWS credentials. For
FIPS, use the commands below in place of the public registry pull secret and Helm install. Enter a Docker ID and
read-only token with pull access to the mirrored repository:

```bash
read -rp 'Docker ID: ' DOCKER_ID
read -rsp 'Read-only mirror token: ' MIRROR_TOKEN; printf '\n'
kubectl -n ack-system create secret docker-registry dhi-mirror-pull-secret \
  --docker-server=https://index.docker.io/v1/ \
  --docker-username="$DOCKER_ID" --docker-password="$MIRROR_TOKEN"
unset MIRROR_TOKEN
```

Install the same chart with the mirrored repository, the FIPS runtime tag, and the new pull secret. Use a runtime tag
because the chart requires a nonroot user; the FIPS runtime runs as UID 65532.

```bash
helm install dynamodb-chart oci://public.ecr.aws/aws-controllers-k8s/dynamodb-chart \
  --version 1.17.1 \
  --namespace ack-system \
  --set-string "image.repository=${MIRROR_REPOSITORY}" \
  --set-string "image.tag=${FIPS_TAG}" \
  --set 'image.pullSecrets[0]=dhi-mirror-pull-secret' \
  --set aws.region=us-east-1 \
  --set aws.credentials.secretName=aws-credentials
```

For IRSA, use the same three `image.*` settings with the service account annotation shown in
[Deploy with Helm](#deploy-with-helm), and omit `aws.credentials.secretName`.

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
