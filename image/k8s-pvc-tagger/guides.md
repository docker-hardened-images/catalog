## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/k8s-pvc-tagger:<tag>`
- Mirrored image: `<your-namespace>/dhi-k8s-pvc-tagger:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

k8s-pvc-tagger is a Kubernetes controller that watches PersistentVolumeClaims and copies tags onto the cloud volume
behind each claim: AWS EBS, EFS, and FSx volumes, Google Cloud persistent disk labels, or Azure disk tags. This image is
the catalog replacement for `ghcr.io/mtougeron/k8s-pvc-tagger`. Annotations, tag templates, and cloud permissions are
documented at https://github.com/mtougeron/k8s-pvc-tagger.

Debian 13 is the primary runtime tag: `dhi.io/k8s-pvc-tagger:1`. The Alpine runtime tag is
`dhi.io/k8s-pvc-tagger:1-alpine`. Both are also published with the `1.3` and full version tags of the current release.

## Start a k8s-pvc-tagger image

The entrypoint is `/k8s-pvc-tagger`, the same path as the upstream image. The image sets no default command. Runtime
images run as UID and GID `65532` and set `HOME` to `/home/k8s-pvc-tagger` on both Debian and Alpine.

### Basic usage

`--help` exits 0 and writes the flag list to standard error. Flags use Go's `flag` package, so the printed form is a
single dash (for example `-kubeconfig`). There is no version flag. Set `DEBUG=true` to log the application version when
the process starts.

```bash
docker run --rm dhi.io/k8s-pvc-tagger:1 --help
```

```bash
docker run --rm -e DEBUG=true dhi.io/k8s-pvc-tagger:1 --help
```

### Run against a cluster from your workstation

In a pod, the controller uses its service account to reach the Kubernetes API and to find the namespace for its leader
election Lease. Outside a cluster you must supply both: a kubeconfig, with `--kubeconfig` or at the default path
described below, and the Lease namespace with `--lease-lock-namespace`. In AWS mode, which is the default, the
controller also needs a region. It takes the region from `--region` or `AWS_REGION`, and otherwise asks the EC2 instance
metadata service. The process exits if it cannot determine the Lease namespace or a valid region.

```bash
docker run --rm -p 8000:8000 -p 8001:8001 \
  -v "$PWD/kubeconfig:/kubeconfig:ro" \
  dhi.io/k8s-pvc-tagger:1 \
  --kubeconfig=/kubeconfig --lease-lock-namespace=default --region=us-east-1
```

The kubeconfig file must be readable by user `65532`, and its server address must be reachable from inside the
container. An address of `127.0.0.1` refers to the container itself. Once the process is running,
`http://localhost:8000/healthz` returns `OK` and `http://localhost:8001/metrics` serves Prometheus metrics. Change the
ports with `--status-port` and `--metrics-port`.

Outside a cluster, without `--kubeconfig`, the controller reads `$HOME/.kube/config`. It does not read `KUBECONFIG`.
Existing mounts at `/home/k8s-pvc-tagger/.kube/config` work on both runtime variants. Dev images use `/root` as `HOME`.
You can set `HOME` to use a different directory or pass `--kubeconfig` to select a file explicitly.

```bash
docker run --rm -p 8000:8000 -p 8001:8001 \
  -v "$PWD/kubeconfig:/home/k8s-pvc-tagger/.kube/config:ro" \
  dhi.io/k8s-pvc-tagger:1 \
  --lease-lock-namespace=default --region=us-east-1
```

For AWS shared-file credentials, mount the credentials file read-only at `/home/k8s-pvc-tagger/.aws/credentials` (the
runtime default), or set `AWS_SHARED_CREDENTIALS_FILE` to its mounted path. Ensure UID `65532` can read the file.

The controller writes no files. Its state lives in the Lease and in the cloud tags, so it runs with a read-only root
filesystem and needs no writable volumes. To change tags on real volumes it also needs cloud credentials, as described
in [Deploy with the upstream Helm chart](#deploy-with-the-upstream-helm-chart).

### Environment variables

The image does not set these variables. The controller reads them when you pass them:

| Variable          | Description                                                                                          | Default                         |
| ----------------- | ---------------------------------------------------------------------------------------------------- | ------------------------------- |
| `DEBUG`           | `true` enables debug logging, including the application version at start.                            | `false`                         |
| `LOG_FORMAT`      | Unset, empty, or `json` in any letter case writes JSON logs. Any other value writes plain-text logs. | `json`                          |
| `AWS_REGION`      | Default for `--region` in AWS mode.                                                                  | EC2 instance metadata           |
| `NAMESPACE`       | Default for `--lease-lock-namespace`.                                                                | The service account's namespace |
| `WATCH_NAMESPACE` | Default for `--watch-namespace`. Accepts a comma-separated list of namespaces.                       | All namespaces                  |

The AWS, Google Cloud, and Azure SDKs also read their standard credential variables.

### Tag a volume

Add the `k8s-pvc-tagger/tags` annotation to a PVC. Its value is a JSON map of tags. The controller applies these tags
together with any `--default-tags`, and annotation values override default values with the same key:

```yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: app-data
  annotations:
    k8s-pvc-tagger/tags: '{"team": "storage", "environment": "prod"}'
spec:
  accessModes: [ReadWriteOnce]
  resources:
    requests:
      storage: 10Gi
```

A PVC with the `k8s-pvc-tagger/ignore` annotation is skipped. Use `--copy-labels` and `--copy-annotations` to copy PVC
labels and annotations to the volume, and `--cloud` to select `aws`, `gcp`, or `azure`. Tag templates, ignored tag keys,
and each cloud's tag constraints are described in the upstream README.

### Deploy with the upstream Helm chart

The upstream chart is `mtougeron/k8s-pvc-tagger` from `https://mtougeron.github.io/helm-charts/`. Its arguments
(`--lease-id=$(POD_NAME)`), its container ports `8000` and `8001`, and its `/healthz` probes on port `8000` match this
image, so leave the args unchanged. The chart sets no security context by default. These values select the DHI image,
run it as user `65532`, and harden the container:

```yaml
image:
  repository: dhi.io/k8s-pvc-tagger
  tag: "1"
imagePullSecrets:
  - name: dhi-pull-secret
serviceAccount:
  annotations:
    eks.amazonaws.com/role-arn: arn:aws:iam::<account-id>:role/<role-name>
podSecurityContext:
  runAsNonRoot: true
  runAsUser: 65532
  runAsGroup: 65532
  seccompProfile:
    type: RuntimeDefault
securityContext:
  allowPrivilegeEscalation: false
  readOnlyRootFilesystem: true
  capabilities:
    drop:
      - ALL
region: us-east-1
defaultTags:
  managed-by: k8s-pvc-tagger
```

Create the pull secret for `dhi.io` in the release namespace, then install the chart. Set `DHI_USERNAME` to the Docker
username you use with `docker login dhi.io`, and `DHI_TOKEN` to a Docker personal access token for that account:

```bash
kubectl create namespace k8s-pvc-tagger
kubectl create secret docker-registry dhi-pull-secret --namespace k8s-pvc-tagger \
  --docker-server=dhi.io --docker-username="$DHI_USERNAME" --docker-password="$DHI_TOKEN"
helm repo add mtougeron https://mtougeron.github.io/helm-charts/
helm install k8s-pvc-tagger mtougeron/k8s-pvc-tagger --namespace k8s-pvc-tagger -f values.yaml
```

The chart runs two replicas, and only the replica that holds the Lease tags volumes. It creates the RBAC the controller
needs: read access to PersistentVolumes and PersistentVolumeClaims, and access to Leases in the release namespace.

Cloud permissions come from your cloud provider, not from the chart:

- AWS: an IAM role, attached with IAM Roles for Service Accounts as in the `serviceAccount.annotations` example above.
  The upstream example policy allows `ec2:CreateTags` and `ec2:DeleteTags` on volumes, and
  `elasticfilesystem:TagResource` and `elasticfilesystem:UntagResource` on EFS access points. That policy grants nothing
  for FSx. For claims provisioned by the FSx CSI driver (`fsx.csi.aws.com`), the controller adds and updates tags on the
  file system with `fsx:DescribeFileSystems` and `fsx:TagResource`, so add those actions to the role. Removing a tag
  from the annotation does not remove it from an FSx file system. This is an upstream limitation: the controller looks
  up the file system ID (`fs-...`) with `fsx:DescribeVolumes`, which accepts only FSx volume IDs (`fsvol-...`), and
  stops before it calls `fsx:UntagResource`. Remove such tags in AWS directly.
- Google Cloud: a service account, ideally through Workload Identity, with `compute.disks.get`, `compute.disks.list`,
  and `compute.disks.setLabels`. Add `extraArgs: {cloud: gcp}` to the values.
- Azure: the `Tag Contributor` role. Add `extraArgs: {cloud: azure}` to the values.

For the Alpine runtime image, set `image.tag` to `1-alpine`.

### Dev variants

Dev images run as root and include a shell and a package manager. `dhi.io/k8s-pvc-tagger:1-dev` is Debian 13 with `bash`
and `apt-get`. `dhi.io/k8s-pvc-tagger:1-alpine-dev` is Alpine with `bash` and `apk`. The binary is on the `PATH` as
`k8s-pvc-tagger`:

```bash
docker run --rm --entrypoint bash dhi.io/k8s-pvc-tagger:1-dev -c 'command -v k8s-pvc-tagger && k8s-pvc-tagger --help'
```

### FIPS variants

`dhi.io/k8s-pvc-tagger:1-fips` is Debian 13 and `dhi.io/k8s-pvc-tagger:1-alpine-fips` is Alpine. The matching dev tags
are `1-fips-dev` and `1-alpine-fips-dev`. They take the same flags, environment variables, and mounts as the other tags,
so in the Helm values above you only change `image.tag`.

The controller in these tags is built with the Go Cryptographic Module and runs in FIPS mode by default. Its connections
to the Kubernetes API and to the AWS, Google Cloud, and Azure APIs use only TLS 1.2 or TLS 1.3 with FIPS-approved
algorithms. Kubernetes API servers and the cloud APIs negotiate AES-GCM by default, so a standard deployment needs no
change. An API server, or a proxy in front of it, that offers only non-approved cipher suites such as ChaCha20-Poly1305
cannot be reached. The controller then logs `Error retrieving lease lock` with `remote error: tls: handshake failure`
and does not tag volumes. The `/healthz` and `/metrics` endpoints are plain HTTP and work as in the other tags.

Two optional settings use cryptography outside the validated module, so don't use them with the FIPS tags. For Azure
client-certificate authentication, set `AZURE_CLIENT_CERTIFICATE_PATH` to an unencrypted PEM file containing both the
certificate and private key, and leave `AZURE_CLIENT_CERTIFICATE_PASSWORD` unset. A nonempty password forces PKCS#12
parsing even when the file contains PEM. For Google Cloud, leave `EXPERIMENTAL_GOOGLE_API_USE_S2A` unset.

The controller does not use OpenSSL. Under the image's default configuration, the shipped `openssl` CLI loads the FIPS
provider and rejects non-approved operations such as computing an MD5 digest. Linking to OpenSSL does not guarantee that
another application loads this configuration. Verify provider activation and behavior separately for each application.
To list the providers loaded by the shipped CLI:

```bash
docker run --rm --entrypoint openssl dhi.io/k8s-pvc-tagger:1-fips list -providers
```

## Non-hardened images vs. Docker Hardened Images

The upstream image runs as the named user `k8s-pvc-tagger` (uid 100, gid 101). Runtime tags of this image run as the
numeric user `65532` (`nonroot`, gid 65532). Kubernetes can verify `runAsNonRoot: true` against a numeric user without
`runAsUser`. With the upstream image, the same pod fails with `image has non-numeric user`. Files you mount, such as a
kubeconfig, must be readable by uid 65532.

Like the upstream image, runtime tags contain no shell. Use a dev tag, or Docker Debug, when you need one.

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
