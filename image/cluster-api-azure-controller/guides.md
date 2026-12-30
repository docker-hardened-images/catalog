## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/cluster-api-azure-controller:<tag>`
- Mirrored image: `<your-namespace>/dhi-cluster-api-azure-controller:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

### What's included in this Cluster API Provider Azure image

This Docker Hardened Image contains the controller manager of [Cluster API Provider Azure](https://capz.sigs.k8s.io/)
(CAPZ), the component that upstream publishes as `registry.k8s.io/cluster-api-azure/cluster-api-azure-controller`. The
binary is the image's entrypoint, `/manager`, the same path that upstream's image and release manifests use.

A CAPZ installation runs this image in two places: the `manager` container of the `capz-controller-manager` Deployment,
and the `migrate-aso-crd-stored-versions` init container of the `azureserviceoperator-controller-manager` Deployment,
which runs `/manager migrate-aso-crds`. The core Cluster API controller, cert-manager, and the Azure Service Operator
controller are separate images that are not part of this image.

Each tag line follows a CAPZ minor release: `1.29` (also tagged `1`) ships CAPZ 1.29.x, and `1.28` ships CAPZ 1.28.x.
Debian-based images use plain tags, for example `1.28.2`, and Alpine-based images add `-alpine`, for example
`1.28.2-alpine`.

For configuration, identities, and cluster templates, see the [CAPZ documentation](https://capz.sigs.k8s.io/).

### Check the image

The controller manager runs inside a Cluster API management cluster. To verify that you can pull the image and to list
the manager's flags, run:

```bash
docker run --rm dhi.io/cluster-api-azure-controller:<tag> --help
```

The manager has no `--version` flag. Outside a cluster, without a kubeconfig, it exits with `unable to get kubeconfig`,
which is expected.

### Install CAPZ with clusterctl

`clusterctl init --infrastructure azure` installs CAPZ together with the core Cluster API provider, the kubeadm
bootstrap and control-plane providers, and cert-manager. To make it deploy this image, add an
[image override](https://cluster-api.sigs.k8s.io/reference/clusterctl/configuration#image-overrides) to
`$HOME/.config/cluster-api/clusterctl.yaml`:

```yaml
images:
  infrastructure-azure/cluster-api-azure-controller:
    repository: dhi.io
    tag: "<tag>"
```

Use the `infrastructure-azure/cluster-api-azure-controller` key, not `infrastructure-azure` alone. The CAPZ components
also contain the Azure Service Operator image, and an override on the whole `infrastructure-azure` component replaces
that image too. Quote the tag so that YAML does not read it as a number.

If you mirrored the repository, set `repository` to your registry and namespace, for example
`docker.io/<your-namespace>`, and add `name: dhi-cluster-api-azure-controller`.

The override pins the image tag but not the provider manifests: without a version, clusterctl installs the latest CAPZ
release, which can move ahead of the tag you pinned. Pass the CAPZ release that the tag ships, for example tag `1.28.2`
with `azure:v1.28.2`, so that the manifests and the controller stay on the same version. Pass the config file explicitly
to both commands so that clusterctl uses the override regardless of where it looks for configuration by default. To
check which images clusterctl will deploy, run:

```bash
clusterctl generate provider --config "$HOME/.config/cluster-api/clusterctl.yaml" --infrastructure azure:v<version> --describe
```

The `Images` list shows `dhi.io/cluster-api-azure-controller:<tag>` twice, for the manager and for the init container,
and the Azure Service Operator image unchanged. Then initialize the management cluster:

```bash
clusterctl init --config "$HOME/.config/cluster-api/clusterctl.yaml" --infrastructure azure:v<version>
```

The nodes of the management cluster must be able to pull from `dhi.io`, or from your mirror. Verify that CAPZ is
running:

```bash
kubectl -n capz-system get pods
```

You should see output similar to:

```
NAME                                                      READY   STATUS    RESTARTS   AGE
azureserviceoperator-controller-manager-844cf5995-29lxg   1/1     Running   1          4m43s
azureserviceoperator-controller-manager-844cf5995-gmjb5   1/1     Running   1          4m43s
capz-controller-manager-85cf5c5886-khgtr                  1/1     Running   0          4m43s
```

If you deploy CAPZ's `infrastructure-components.yaml` with another tool, set this image on the `manager` container of
`capz-controller-manager` and on the `migrate-aso-crd-stored-versions` init container of
`azureserviceoperator-controller-manager`. Leave the image of the Azure Service Operator `manager` container unchanged.

Keep the security context of the upstream manifests. They run both containers as UID and GID `65532`, the user of the
runtime images, with all capabilities dropped and, for the init container, a read-only root filesystem. The manager
listens on port 9443 for webhooks, 9440 for the `/healthz` and `/readyz` probes, and 8443 for diagnostics and metrics.
It reads its webhook serving certificate from `/tmp/k8s-webhook-server/serving-certs`, which the manifests mount
read-only from a cert-manager secret.

### Upgrade an existing CAPZ deployment

Read the “Urgent Upgrade Notes” for
[CAPZ v1.28.2](https://github.com/kubernetes-sigs/cluster-api-provider-azure/releases/tag/v1.28.2) or
[CAPZ v1.29.0](https://github.com/kubernetes-sigs/cluster-api-provider-azure/releases/tag/v1.29.0) before rolling out
the matching manifests and image. The manager needs `get` and `watch` on namespaces.

Before upgrading, check each `AzureClusterIdentity` with a cross-namespace credential Secret:

- For `ServicePrincipal`, `ManualServicePrincipal`, or `ServicePrincipalCertificate` without `certPath`, create or copy
  the Secret in the identity's namespace and explicitly set `spec.clientSecret.namespace` to that namespace before
  retiring the old Secret. If the new Secret has a different name, update `spec.clientSecret.name` as well. Keep the old
  Secret while any other identity still references it.
- If the identity type does not read a Secret, remove the unused `spec.clientSecret` reference instead.

Certificate file paths and file-backed user-assigned identity credentials are disabled by default; see the
[CAPZ identity upgrade guidance](https://capz.sigs.k8s.io/topics/identities) if you use either.

Before upgrading to v1.29.0, also check the following:

- CAPZ changes the preferred infrastructure API version to `v1beta2`. With Cluster API v1beta2, cluster-autoscaler
  versions older than v1.35.1 can lose scale-from-zero for `AzureMachineTemplate`. Upgrade cluster-autoscaler to v1.35.1
  or later, or set `CAPI_VERSION=v1beta1` on its Deployment while the management cluster still serves
  `cluster.x-k8s.io/v1beta1`.
- Cluster API v1.15 no longer recognizes `MachineWaitForVolumeDetachConsiderVolumeAttachments`. If you set it
  explicitly, remove it from `--feature-gates` before rollout. The Machine controller still checks `VolumeAttachment`
  objects.

### FIPS variants

FIPS tags add `-fips` to the tag, for example `1.29.0-fips` and `1.29.0-fips-dev` on Debian and `1.29.0-alpine-fips` on
Alpine. They require a Docker Hardened Images subscription that includes FIPS images: mirror the repository to your
namespace and pull the FIPS tags from that mirror. In the clusterctl override above, set `repository` to your registry
and namespace, `name: dhi-cluster-api-azure-controller`, and the FIPS tag. The FIPS tags take the same manifests, flags,
security context, and mounts as the other tags.

The manager in these tags is built with the Go Cryptographic Module and runs in FIPS mode by default. Its HTTPS
connections to the Kubernetes API and Azure, and HTTPS requests to its webhook server on port 9443, use TLS 1.2 or TLS
1.3 with FIPS-approved algorithms. The TLS handshake fails if the peer offers only non-approved cipher suites such as
ChaCha20-Poly1305.

On Azure VMs, `UserAssignedMSI` can obtain a token from the Azure Instance Metadata Service (IMDS) over link-local HTTP.
That separate token exchange is not encrypted by TLS; FIPS mode does not turn it into HTTPS.

The `AzureClusterIdentity` type decides whether CAPZ uses cryptography outside the validated module. With the FIPS tags,
you can use:

- `WorkloadIdentity`.
- `ServicePrincipal` and `ManualServicePrincipal`, which authenticate with a client secret.
- `ServicePrincipalCertificate` with an unencrypted PEM certificate and private key, and no password. Leave the
  `password` key out of the credential Secret.
- `UserAssignedMSI`.

Don't use the following with the FIPS tags, because CAPZ decrypts them with `golang.org/x/crypto/pkcs12`, whose RC2 and
3DES decryption is outside the validated module:

- `ServicePrincipalCertificate` with a PKCS#12 (`.pfx`) certificate, or with any certificate password.
- `UserAssignedIdentityCredential`, whose credential file always holds a PKCS#12 certificate.

The FIPS images don't block these inputs. If you configure one, CAPZ accepts it and decrypts the certificate with
cryptography outside the validated module.

The manager does not use OpenSSL. Under the image's default configuration, the shipped `openssl` CLI loads the FIPS
provider and rejects non-approved operations such as computing an MD5 digest. To list the providers loaded by the
shipped CLI:

```bash
docker run --rm --entrypoint openssl <your-namespace>/dhi-cluster-api-azure-controller:<tag>-fips list -providers
```

## Non-hardened images vs. Docker Hardened Images

- **Runtime contract:** the runtime images keep upstream's entrypoint (`/manager`), user (`65532`), working directory
  (`/`), and `SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt`. Like upstream's distroless image, they have no shell
  and no package manager.
- **Dev variants:** `-dev` images run as root and add `bash`, coreutils, findutils, and `apt` (Debian) or `apk`
  (Alpine).
- **Platforms:** the images are published for `linux/amd64` and `linux/arm64`. Upstream also publishes `linux/arm/v7`,
  `linux/ppc64le`, and `linux/s390x`.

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
