## How to use this image

The Community examples in this guide use the public image. If you've mirrored the repository for your own use (for
example, to your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/aws-controllers-k8s-elasticache-controller:<tag>`
- Mirrored image: `<your-namespace>/dhi-aws-controllers-k8s-elasticache-controller:<tag>`

For the Community examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.
The [FIPS variant](#use-a-fips-variant) examples pull from your entitled mirror instead, so authenticate to that
registry for your own namespace before you pull them.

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

Version tags such as `1.14` and `1.14.0` point to the same Debian 13 image as `1`. Each tag is also published with an
explicit base, for example `1.14.0-debian13` or `1.14.0-alpine3.24-fips`.

## Start an ACK ElastiCache controller image

The controller reconciles ElastiCache custom resources against AWS, so in practice you run it inside a Kubernetes
cluster, installed with Helm (see [Install with Helm](#install-with-helm)). Use `docker run` to check the image and its
startup requirements.

At startup the controller needs an AWS region and AWS credentials:

- The region comes from `AWS_REGION` or `--aws-region`. Without it, the controller exits with code 1.
- With a region set, the controller calls AWS STS to look up the account it runs in, so it also needs credentials.
  Without credentials it exits with code 1.

### Basic usage

List the flags the controller accepts:

```bash
docker run --rm dhi.io/aws-controllers-k8s-elasticache-controller:1 --help
```

Start the controller without a region. It exits with code 1 and logs
`unable to start service controller as AWS region is missing`:

```bash
docker run --rm dhi.io/aws-controllers-k8s-elasticache-controller:1
```

Set a region but no credentials. Outside AWS, the controller exits with code 1 and logs `no EC2 IMDS role found`:

```bash
docker run --rm -e AWS_REGION=us-east-1 dhi.io/aws-controllers-k8s-elasticache-controller:1
```

The controller reads credentials the standard AWS SDK way: `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY`, a shared
credentials file (`AWS_SHARED_CREDENTIALS_FILE`, default `/.aws/credentials`), or IAM Roles for Service Accounts (IRSA)
in Amazon EKS.

By default, metrics are served on port 8080 (`/metrics`) and health probes on port 8081 (`/healthz` and `/readyz`). Use
`--metrics-addr` and `--healthz-addr` to change them.

## Common ACK ElastiCache controller use cases

### Install with Helm

The upstream Helm chart runs the image from its `image.repository` and `image.tag` values. Set both to the DHI image.
This example passes AWS credentials to the controller as a shared credentials file stored in a Secret.

Create a file named `credentials` with the access key of an IAM identity that can manage ElastiCache:

```ini
[default]
aws_access_key_id = <AWS_ACCESS_KEY_ID>
aws_secret_access_key = <AWS_SECRET_ACCESS_KEY>
```

Create the namespace, store the file in a Secret, and create a pull Secret for `dhi.io`. The cluster's kubelet pulls the
image with this Secret, so your workstation's `docker login dhi.io` does not apply to the Pod:

```bash
kubectl create namespace ack-system
kubectl create secret generic aws-credentials \
  --namespace ack-system \
  --from-file=credentials=./credentials
kubectl create secret docker-registry dhi-registry \
  --namespace ack-system \
  --docker-server=dhi.io \
  --docker-username=<DHI_USERNAME> \
  --docker-password=<DHI_ACCESS_TOKEN>
```

Save this as `values.yaml`:

```yaml
aws:
  region: us-east-1
  credentials:
    secretName: aws-credentials
image:
  repository: dhi.io/aws-controllers-k8s-elasticache-controller
  tag: "1"
  pullSecrets: [dhi-registry]
```

Install the chart and wait for the controller to become ready:

```bash
helm install ack-elasticache-controller oci://public.ecr.aws/aws-controllers-k8s/elasticache-chart \
  --version 1.13.0 \
  --namespace ack-system \
  -f values.yaml
kubectl --namespace ack-system rollout status deployment/ack-elasticache-controller-elasticache-chart
```

The chart mounts the Secret at `/var/run/secrets/aws` and points `AWS_SHARED_CREDENTIALS_FILE` at it. The install notes
that Helm prints always name the upstream image; the Deployment runs the image set in `image.repository` and
`image.tag`. Use a tag such as `1-alpine` for Alpine 3.24.

On Amazon EKS, you can use IRSA instead of a Secret: leave `aws.credentials.secretName` unset and set the
`eks.amazonaws.com/role-arn` annotation in `serviceAccount.annotations`. The chart creates the
`ack-elasticache-controller` service account.

### Create a cache parameter group

With the controller running, manage ElastiCache resources as Kubernetes objects. Save this as `parameter-group.yaml`:

```yaml
apiVersion: elasticache.services.k8s.aws/v1alpha1
kind: CacheParameterGroup
metadata:
  name: my-valkey8-params
spec:
  cacheParameterGroupName: my-valkey8-params
  cacheParameterGroupFamily: valkey8
  description: Managed by the ACK ElastiCache controller
  parameterNameValues:
    - parameterName: maxmemory-policy
      parameterValue: allkeys-lru
```

Apply it and wait until the controller has created the parameter group in ElastiCache:

```bash
kubectl apply -f parameter-group.yaml
kubectl wait --for=condition=ACK.ResourceSynced cacheparametergroup/my-valkey8-params --timeout=2m
```

With the chart's default `deletionPolicy: delete`, deleting the object also deletes the parameter group in ElastiCache:

```bash
kubectl delete -f parameter-group.yaml
```

The chart also installs CRDs for `CacheCluster`, `CacheSubnetGroup`, `ReplicationGroup`, `ServerlessCache`,
`ServerlessCacheSnapshot`, `Snapshot`, `User`, and `UserGroup`. See the
[ACK API reference](https://aws-controllers-k8s.github.io/community/reference/) for their fields.

### Use a FIPS variant

The `-fips` tags build the controller with the Go Cryptographic Module (`GOFIPS140=v1.0.0`) and run it with the default
`fips140=on` setting, so the controller's TLS connections to AWS use that module. The FIPS images also include the
OpenSSL FIPS provider for OpenSSL in the operating system. FIPS runtime tags run as UID 65532, like the other runtime
tags.

To switch an existing release to FIPS, set both the image repository and the FIPS tag: `1-fips` for Debian 13 or
`1-alpine-fips` for Alpine 3.24. Setting the repository too matters for a release that still runs the upstream image,
because `--reuse-values` would otherwise keep the upstream repository, which has no `-fips` tags. `--reuse-values` keeps
your other values. FIPS tags come from an entitled mirror, so the examples pull
`<your-namespace>/dhi-aws-controllers-k8s-elasticache-controller` instead of `dhi.io`. Create a pull Secret for that
mirror in `ack-system` first:

```bash
kubectl create secret docker-registry dhi-fips-pull \
  --namespace ack-system \
  --docker-server=https://index.docker.io/v1/ \
  --docker-username=<DOCKER_USERNAME> \
  --docker-password=<DOCKER_ACCESS_TOKEN>
```

This example moves to the Debian FIPS variant:

```bash
helm upgrade ack-elasticache-controller oci://public.ecr.aws/aws-controllers-k8s/elasticache-chart \
  --version 1.13.0 \
  --namespace ack-system \
  --reuse-values \
  --set image.repository=<your-namespace>/dhi-aws-controllers-k8s-elasticache-controller \
  --set image.tag=1-fips \
  --set 'image.pullSecrets={dhi-fips-pull}'
kubectl --namespace ack-system rollout status deployment/ack-elasticache-controller-elasticache-chart
```

To confirm that the OpenSSL FIPS provider is active, run `openssl` from the same mirrored image:

```bash
docker run --rm --entrypoint openssl <your-namespace>/dhi-aws-controllers-k8s-elasticache-controller:1-fips list -providers
```

The output lists `OpenSSL FIPS Provider` with `status: active`. OpenSSL in the FIPS images selects FIPS-approved
algorithms by default, so `openssl dgst -md5` fails there.

### Use a dev variant for debugging

The `-dev` variants run as root and include `bash`, coreutils, findutils, and a package manager (`apt-get` on Debian,
`apk` on Alpine). Their entrypoint is still the controller, so override it to get a shell:

```bash
docker run --rm --entrypoint bash dhi.io/aws-controllers-k8s-elasticache-controller:1-dev -c 'id; ls -l /bin/controller /usr/bin/controller'
```

Deploy a runtime tag, such as `1`, `1-fips`, or `1-alpine`, in production.

## Non-hardened images vs. Docker Hardened Images

The command path matches upstream: `/bin/controller` is still the entrypoint, and the chart's `./bin/controller` command
resolves to it. These differences affect how you deploy the image:

- **User.** The upstream image runs as UID 1000. Docker Hardened runtime and FIPS runtime tags run as UID 65532
  (`nonroot`); `-dev` tags run as root. Any file, Secret, or volume that the controller reads must be readable by the
  nonroot user. The chart's credentials Secret works without changes.
- **Home directory.** `HOME` is `/`, as in upstream, so a credentials file mounted at `/.aws/credentials` is still
  found.
- **No shell.** Runtime tags have no shell or package manager, so `docker run --entrypoint sh` fails. Use a `-dev` tag
  or Docker Debug to inspect the image.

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
