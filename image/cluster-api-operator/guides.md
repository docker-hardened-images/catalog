## How to use this image

The Community examples in this guide use the public image. If you've mirrored the repository for your own use (for
example, to your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/cluster-api-operator:<tag>`
- Mirrored image: `<your-namespace>/dhi-cluster-api-operator:<tag>`

For the Community examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

Cluster API Operator is a Kubernetes operator that installs, upgrades, and deletes Cluster API providers. You declare
each provider as a custom resource in the `operator.cluster.x-k8s.io/v1alpha2` API group: `CoreProvider`,
`BootstrapProvider`, `ControlPlaneProvider`, `InfrastructureProvider`, `AddonProvider`, `IPAMProvider`, or
`RuntimeExtensionProvider`. This image replaces `registry.k8s.io/capi-operator/cluster-api-operator`. The full upstream
documentation is at https://cluster-api-operator.sigs.k8s.io/.

The Debian 13 images use the tags `0.30.1`, `0.30`, and `0`. The Alpine 3.24 images add an `-alpine3.24` suffix, for
example `0.30.1-alpine3.24`. The other variants append `-dev`, `-fips`, or `-fips-dev`, for example `0.30.1-fips` or
`0.30.1-alpine3.24-fips`.

## Start a Cluster API Operator image

The entrypoint is `/manager`, the same path as the upstream image, and the image sets no command, so the arguments you
pass are operator flags. The runtime and FIPS tags run as the numeric user `65532`, which is the same user as upstream.

The operator needs a Kubernetes API server. Outside a cluster, you can list its flags:

```bash
docker run --rm dhi.io/cluster-api-operator:0.30.1 --help
```

The binary has no `--version` flag. Without in-cluster configuration or a kubeconfig, it exits with
`unable to get kubeconfig`.

### Install with the upstream Helm chart

You need a Kubernetes cluster, `kubectl`, and Helm 3. The chart requests its webhook serving certificate from
cert-manager, so install cert-manager first. See https://cert-manager.io/docs/installation/ for other methods.

```bash
kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/v1.21.3/cert-manager.yaml
kubectl -n cert-manager wait --for=condition=Available deployment --all --timeout=5m
```

Install version `0.30.1` of the upstream `cluster-api-operator` chart and replace the manager image. The chart already
starts the container with `command: [/manager]`, so you don't need to change anything else:

```bash
helm install capi-operator cluster-api-operator \
  --repo https://kubernetes-sigs.github.io/cluster-api-operator --version 0.30.1 \
  --namespace capi-operator-system --create-namespace \
  --set image.manager.repository=dhi.io/cluster-api-operator \
  --set image.manager.tag=0.30.1 \
  --wait --timeout 5m
```

Use a Community runtime tag such as `0.30.1-alpine3.24` with this repository. The `-dev` tags run as root.

If your cluster needs credentials to pull from `dhi.io`, create the namespace before you install, with
`kubectl create namespace capi-operator-system`, then create a `docker-registry` secret in it and add
`--set 'imagePullSecrets[0].name=<secret-name>'` to the `helm install` command. The later `helm upgrade` commands in
this guide pass a values file, and Helm then starts again from the chart defaults and drops the values you set at
install. Keep the secret in each values file: uncomment the `imagePullSecrets` lines in the examples and set your secret
name, or pass the same `--set` to every upgrade.

For a [FIPS installation](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant), you need a
Docker Hardened Images Select or Enterprise subscription. Mirror the image repository to your Docker Hub organization.
Create the `capi-operator-system` namespace if needed and
[create an image pull secret](https://docs.docker.com/dhi/how-to/use/#create-an-image-pull-secret) in that namespace
using `--docker-server=docker.io` and an access token with pull access to the mirror.

Replace `<your-namespace>` with your Docker Hub organization namespace and `<secret-name>` with the pull secret name,
then install the chart.

```bash
helm install capi-operator cluster-api-operator \
  --repo https://kubernetes-sigs.github.io/cluster-api-operator --version 0.30.1 \
  --namespace capi-operator-system \
  --set 'image.manager.repository=<your-namespace>/dhi-cluster-api-operator' \
  --set image.manager.tag=0.30.1-fips \
  --set 'imagePullSecrets[0].name=<secret-name>' \
  --wait --timeout 5m
```

For a FIPS release, keep the mirror repository and FIPS tag in `image.manager.repository` and `image.manager.tag` when
you use either `values.yaml` example below. Uncomment `imagePullSecrets` and use the same pull secret name.

Check that the operator is running:

```bash
kubectl -n capi-operator-system get pods
```

The `capi-operator-cluster-api-operator-...` pod shows `1/1 Running`.

## Common Cluster API Operator use cases

### Install the core provider

The operator installs a provider when you create its custom resource. Save the following as `core-provider.yaml`. It
installs Cluster API core `v1.14.4`:

```yaml
apiVersion: v1
kind: Namespace
metadata:
  name: capi-system
---
apiVersion: operator.cluster.x-k8s.io/v1alpha2
kind: CoreProvider
metadata:
  name: cluster-api
  namespace: capi-system
spec:
  version: v1.14.4
```

Apply it and wait for the provider to become ready:

```bash
kubectl apply -f core-provider.yaml
kubectl -n capi-system wait --for=condition=Ready coreprovider/cluster-api --timeout=5m
kubectl -n capi-system get coreprovider,deployments
```

The `CoreProvider` reports `INSTALLEDVERSION v1.14.4` and `READY True`, and the `capi-controller-manager` deployment is
available. By default, the operator downloads provider components from the provider's GitHub release, so the operator
pod needs outbound HTTPS access. To fetch components from another source, set `spec.fetchConfig` as described in the
upstream documentation. Bootstrap, control-plane, and infrastructure providers work the same way through their own
kinds.

### Run with a read-only root filesystem

The upstream chart sets no security context. When you set `readOnlyRootFilesystem: true`, mount a writable volume at
`/home/nonroot`, as you would for the upstream image. The operator creates `$HOME/.config` (`/home/nonroot/.config`)
each time it reconciles a provider. Without the volume, the operator pod still becomes ready, but every provider
reconcile fails with `could not create any of the following paths: [/home/nonroot/.config /etc/xdg]`.

The chart's `volumes` and `volumeMounts.manager` values are lists that replace the defaults, so the following
`values.yaml` declares the chart's webhook certificate volume again next to the new `emptyDir`:

```yaml
# imagePullSecrets:
#   - name: <secret-name>
image:
  manager:
    repository: dhi.io/cluster-api-operator
    tag: 0.30.1
containerSecurityContext:
  manager:
    runAsNonRoot: true
    runAsUser: 65532
    runAsGroup: 65532
    allowPrivilegeEscalation: false
    readOnlyRootFilesystem: true
    capabilities:
      drop:
        - ALL
    seccompProfile:
      type: RuntimeDefault
volumes:
  - name: cert
    secret:
      defaultMode: 420
      secretName: capi-operator-webhook-service-cert
  - name: home
    emptyDir: {}
volumeMounts:
  manager:
    - name: cert
      mountPath: /tmp/k8s-webhook-server/serving-certs
      readOnly: true
    - name: home
      mountPath: /home/nonroot
```

Install or upgrade the release with these values:

```bash
helm upgrade --install capi-operator cluster-api-operator \
  --repo https://kubernetes-sigs.github.io/cluster-api-operator --version 0.30.1 \
  --namespace capi-operator-system --create-namespace \
  -f values.yaml \
  --wait --timeout 5m
```

### Trust an additional certificate authority

The operator verifies the provider sources it downloads from against the CA bundle in the image. The Debian 13 tags ship
the same bundle as the upstream image. The Alpine 3.24 tags ship Alpine's bundle, which comes from a newer snapshot of
the Mozilla root store: it leaves out some older roots that the upstream image trusts, such as DigiCert Global Root CA
and GlobalSign Root CA, and adds newer ones. GitHub, GitLab.com, `ghcr.io`, and `registry.k8s.io` work with every tag.
If your provider source uses a private CA, or its certificate chain ends at a root that the bundle leaves out, provider
downloads fail with `x509: certificate signed by unknown authority`.

To add a root without replacing the bundle, mount it in a directory and set `SSL_CERT_DIR` to that directory. The
operator trusts the certificates in that directory in addition to the bundle. Save the root certificate in PEM format as
`extra-ca.pem` and store it in a ConfigMap:

```bash
kubectl -n capi-operator-system create configmap extra-ca-certs --from-file=extra-ca.pem
```

Add the CA to the values file you already use for the release, and don't pass it as a separate `-f` file. Helm replaces
list values instead of merging them, so a second file with its own `volumes` and `volumeMounts.manager` lists removes
the mounts in the first file. Add the `SSL_CERT_DIR` entry under `env.manager`, and append the `extra-ca` volume and
mount to the existing lists, keeping the webhook certificate volume and any other entries. The following `values.yaml`
is the file from the previous section with these additions. It also switches to an Alpine 3.24 tag:

```yaml
# imagePullSecrets:
#   - name: <secret-name>
image:
  manager:
    repository: dhi.io/cluster-api-operator
    tag: 0.30.1-alpine3.24
env:
  manager:
    - name: SSL_CERT_DIR
      value: /etc/ssl/extra-ca
containerSecurityContext:
  manager:
    runAsNonRoot: true
    runAsUser: 65532
    runAsGroup: 65532
    allowPrivilegeEscalation: false
    readOnlyRootFilesystem: true
    capabilities:
      drop:
        - ALL
    seccompProfile:
      type: RuntimeDefault
volumes:
  - name: cert
    secret:
      defaultMode: 420
      secretName: capi-operator-webhook-service-cert
  - name: home
    emptyDir: {}
  - name: extra-ca
    configMap:
      name: extra-ca-certs
volumeMounts:
  manager:
    - name: cert
      mountPath: /tmp/k8s-webhook-server/serving-certs
      readOnly: true
    - name: home
      mountPath: /home/nonroot
    - name: extra-ca
      mountPath: /etc/ssl/extra-ca
      readOnly: true
```

If your release uses the chart defaults, start from `image`, `imagePullSecrets` if you use one, the `env` entry, and the
`cert` and `extra-ca` volumes and mounts only. Upgrade the release with the updated file:

```bash
helm upgrade --install capi-operator cluster-api-operator \
  --repo https://kubernetes-sigs.github.io/cluster-api-operator --version 0.30.1 \
  --namespace capi-operator-system --create-namespace \
  -f values.yaml \
  --wait --timeout 5m
```

## Non-hardened images vs. Docker Hardened Images

- **Platforms:** The image is published for `linux/amd64` and `linux/arm64`. The upstream image also covers
  `linux/arm/v7`, `linux/ppc64le`, and `linux/s390x`. The chart's default node affinity also admits `ppc64le` nodes, so
  on a cluster that has them, override `affinity` to keep the pod on `amd64` or `arm64` nodes.
- **Unchanged:** The entrypoint `/manager`, the user `65532`, the home directory `/home/nonroot`, and the working
  directory `/` match upstream, so manifests written for the upstream image work without changes.
- **CA certificates:** The Alpine 3.24 tags trust a different set of root CAs than the upstream image. See *Trust an
  additional certificate authority*.
- **Dev tags:** The `-dev` and `-fips-dev` tags run as root and include `bash` and a package manager (`apt` on Debian,
  `apk` on Alpine). A pod security context with `runAsNonRoot: true` rejects them.

## FIPS variants

- The `-fips` and `-fips-dev` tags build the operator with the Go Cryptographic Module (`GOFIPS140=v1.0.0`) and run in
  Go's default `fips140=on` mode. The operator's TLS connections use this module: to the Kubernetes API server, to
  GitHub and other sources when it downloads provider components, and on its webhook and diagnostics endpoints.
- The FIPS images also include the OpenSSL FIPS provider 3.1.2 for the operating system's OpenSSL. The operator itself
  does not use OpenSSL.
- The FIPS runtime tags run as user `65532`, the same as the other runtime tags.

The Debian 13 FIPS tags are `0.30.1-fips` (runtime) and `0.30.1-fips-dev` (dev). The Alpine 3.24 FIPS tags are
`0.30.1-alpine3.24-fips` (runtime) and `0.30.1-alpine3.24-fips-dev` (dev).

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
