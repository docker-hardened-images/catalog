## How to use this image

The standard examples use the public image. If you've mirrored the repository for your own use (for example, to your
Docker Hub namespace), update your commands to reference the mirrored image. For FIPS, use your entitled mirror as shown
in [FIPS variant](#fips-variant).

For example:

- Public image: `dhi.io/k8s-cluster-api-aws-controller:<tag>`
- Mirrored image: `<your-namespace>/dhi-k8s-cluster-api-aws-controller:<tag>`

To pull the public image, first authenticate with `docker login dhi.io`.

### What's included in this Cluster API Provider AWS Controller image

This Docker Hardened Image contains the controller manager of
[Cluster API Provider AWS](https://github.com/kubernetes-sigs/cluster-api-provider-aws) (CAPA), the component that
upstream publishes as `registry.k8s.io/cluster-api-aws/cluster-api-aws-controller`. The binary is installed at
`/usr/bin/cluster-api-aws-controller` and is also reachable at `/manager`, which is the image's entrypoint, as in the
upstream image. Upstream's release manifests pass only arguments to that entrypoint, so they work unchanged.

The `clusterctl` and `clusterawsadm` CLIs, the core Cluster API controller, and the kubeadm bootstrap and control-plane
providers are not part of this image.

Tags without a distribution name, such as `2.13.1`, are Debian-based. Alpine-based tags include `alpine`, such as
`2.13.1-alpine` and `2.13.1-alpine-fips`.

## Start a Cluster API Provider AWS Controller image

The controller runs inside a Kubernetes management cluster, with the Cluster API and CAPA custom resource definitions,
RBAC, webhook certificates, and AWS credentials that `clusterctl` installs. It is not meant to run as a standalone
`docker run` process.

To check that you can pull the image and to list the controller's flags, run:

```bash
docker run --rm dhi.io/k8s-cluster-api-aws-controller:2 --help
```

### Install with clusterctl

Follow the [CAPA quick start](https://cluster-api-aws.sigs.k8s.io/quick-start.html) to create the IAM resources with
`clusterawsadm` and to set `AWS_REGION` and your AWS credentials in your shell. Then add an
[image override](https://cluster-api.sigs.k8s.io/reference/clusterctl/configuration.html#image-overrides) for the
`infrastructure-aws` provider to your clusterctl configuration file, `$HOME/.config/cluster-api/clusterctl.yaml` by
default:

```yaml
images:
  infrastructure-aws:
    repository: dhi.io
    name: k8s-cluster-api-aws-controller
    tag: 2.13.1
```

clusterctl requires an explicit provider version when you use an image override. Keep the image tag the same as the
provider version that you install, `aws:v2.13.1` in these examples.

Check that the override is applied. The output lists `dhi.io/k8s-cluster-api-aws-controller:2.13.1` instead of the
upstream controller image:

```bash
clusterctl init list-images --infrastructure aws:v2.13.1
```

Encode your AWS credentials and initialize the management cluster:

```bash
export AWS_B64ENCODED_CREDENTIALS=$(clusterawsadm bootstrap credentials encode-as-profile)
clusterctl init --infrastructure aws:v2.13.1
```

clusterctl creates the `capa-system` namespace and the `capa-controller-manager` deployment. Wait for the rollout and
confirm the image in use:

```bash
kubectl -n capa-system rollout status deployment/capa-controller-manager
kubectl -n capa-system get deployment capa-controller-manager -o jsonpath='{.spec.template.spec.containers[0].image}'
```

### Switch an existing installation

Use this image-only switch only on an upstream CAPA **v2.13.1** installation with its matching release manifests.
Changing the image does not update CRDs, RBAC, or webhooks. For example, the v2.13.0 `ROSAControlPlane` CRD does not
have the `ec2MetadataHttpTokens` field added in v2.13.1.

If you're on an older release, follow the supported
[clusterctl upgrade workflow](https://cluster-api.sigs.k8s.io/reference/clusterctl/commands/upgrade.html) to install the
upstream CAPA v2.13.1 release manifests before switching the image. If you're on a newer release, use a DHI tag matching
that release when available; don't downgrade by swapping the image.

Once the v2.13.1 manifests are installed, replace the image of the `manager` container:

```bash
kubectl -n capa-system set image deployment/capa-controller-manager manager=dhi.io/k8s-cluster-api-aws-controller:2.13.1
```

After the switch, add the image override shown above to your clusterctl configuration so a reinstall of v2.13.1 uses the
DHI image. Update the override's tag to match the target provider version before future upgrades.

### Fix ImagePullBackOff with a pull secret

If the `capa-controller-manager` pod is stuck in `ImagePullBackOff` because the cluster cannot authenticate to the image
registry, create a pull secret in `capa-system` and attach it to the controller's service account. The commands use `jq`
locally. For `dhi.io`, set `REGISTRY_USERNAME` to your Docker ID and `REGISTRY_TOKEN` to the personal access token you
use with `docker login dhi.io`, then set:

```bash
PULL_REGISTRY=dhi.io
PULL_SECRET=dhi-pull-secret
```

For a mirror, use its registry hostname (and port if required), a separate secret name, and its own credentials. Create
the secret if you have not already created it:

```bash
kubectl -n capa-system create secret docker-registry "$PULL_SECRET" \
  --docker-server="$PULL_REGISTRY" \
  --docker-username="$REGISTRY_USERNAME" \
  --docker-password="$REGISTRY_TOKEN"
```

Attach the secret, preserving any existing entries, then restart the deployment:

```bash
pull_secret_patch=$(
  set -o pipefail
  kubectl -n capa-system get serviceaccount capa-controller-manager -o json |
    jq -ce --arg name "$PULL_SECRET" '
      [{op: "test", path: "/metadata/resourceVersion", value: .metadata.resourceVersion}] +
      (if any(.imagePullSecrets[]?; .name == $name) then []
       elif .imagePullSecrets == null then
         [{op: "add", path: "/imagePullSecrets", value: [{name: $name}]}]
       else
         [{op: "add", path: "/imagePullSecrets/-", value: {name: $name}}]
       end)'
) &&
kubectl -n capa-system patch serviceaccount capa-controller-manager --type=json --patch "$pull_secret_patch" &&
kubectl -n capa-system rollout restart deployment/capa-controller-manager &&
kubectl -n capa-system rollout status deployment/capa-controller-manager
```

If the service account changed while you were patching it, rerun the attach block to read the current list. Kubernetes
copies service account pull secrets into new pods whose spec doesn't already list pull secrets. The restart replaces the
stuck pod. If you've customized the pod template to list its own `imagePullSecrets`, append the new secret there too.

### Security context and mounted files

The runtime and FIPS images run as UID and GID `65532`, the same as the upstream image, so upstream's deployment works
without changes. Upstream's v2.13.1 manifest sets the following on the `capa-controller-manager` pod and its `manager`
container:

```yaml
securityContext:
  fsGroup: 1000
  runAsNonRoot: true
  seccompProfile:
    type: RuntimeDefault
containers:
  - name: manager
    securityContext:
      allowPrivilegeEscalation: false
      capabilities:
        drop:
          - ALL
      runAsUser: 65532
      runAsGroup: 65532
```

The manifest also mounts two Secrets. Keep both if you write your own manifests:

- `capa-manager-bootstrap-credentials`, created from `AWS_B64ENCODED_CREDENTIALS`, is mounted at `/home/.aws`. The
  container sets `AWS_SHARED_CREDENTIALS_FILE=/home/.aws/credentials` so the controller reads its AWS credentials from
  that file.
- `capa-webhook-service-cert`, issued by cert-manager, is mounted read-only at `/tmp/k8s-webhook-server/serving-certs`,
  the controller's default `--webhook-cert-dir`.

With this manifest, the dev variants also run as UID `65532` because `runAsUser` overrides the image's root user. They
include `bash`, so you can use `kubectl exec` with a dev tag to inspect the mounted files.

### Ports and endpoints

- Port `9443` serves the admission and conversion webhooks over TLS.
- Port `9440` serves the health probes at `/healthz` and `/readyz`.
- Port `8443` serves the diagnostics endpoint, which includes metrics at `/metrics`. By default it uses HTTPS with
  Kubernetes authentication and authorization, so unauthenticated requests are rejected. Upstream's manifest exposes
  `--insecure-diagnostics` through the `CAPA_INSECURE_DIAGNOSTICS` clusterctl variable to serve plain HTTP without
  authentication.

### Trusted CA certificates

Like the upstream image, this image sets `SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt`. The file in this image
contains a different set of root certificates:

- The upstream image ships 150 roots from Debian's `ca-certificates` package.
- The Debian-based tags ship 148 roots. `AAA Certificate Services` and `emSign ECC Root CA - G3` are not included.
- The Alpine-based tags ship 118 roots, following the Mozilla root store. Roots that Mozilla removed, such as
  `Baltimore CyberTrust Root`, `DigiCert Global Root CA`, `AAA Certificate Services`, and the Entrust roots, are not
  included.

All variants include `Amazon Root CA 1` to `Amazon Root CA 4` and the Starfield G2 roots that public AWS endpoints chain
to. If the controller connects through a proxy or to custom endpoints (`--service-endpoints`) whose certificates chain
to a root that is missing here, provide your organization's CA bundle.

The controller is a Go program. It trusts the certificates in `SSL_CERT_FILE` and also every file in `SSL_CERT_DIR`,
which defaults to `/etc/ssl/certs`, the directory that holds the image's bundle. Setting only `SSL_CERT_FILE` therefore
adds your roots to the image's roots. To trust only your organization's bundle, also point `SSL_CERT_DIR` at the mounted
directory, as the following example does; the bundle must then contain every root that the controller needs. For
example, with the bundle saved as `ca-bundle.crt`:

```bash
kubectl -n capa-system create configmap capa-ca-bundle --from-file=ca-bundle.crt=./ca-bundle.crt
kubectl -n capa-system patch deployment capa-controller-manager --type=json -p '[
  {"op": "add", "path": "/spec/template/spec/volumes/-",
   "value": {"name": "ca-bundle", "configMap": {"name": "capa-ca-bundle"}}},
  {"op": "add", "path": "/spec/template/spec/containers/0/volumeMounts/-",
   "value": {"name": "ca-bundle", "mountPath": "/etc/capa-ca", "readOnly": true}}]'
kubectl -n capa-system set env deployment/capa-controller-manager \
  SSL_CERT_FILE=/etc/capa-ca/ca-bundle.crt SSL_CERT_DIR=/etc/capa-ca
kubectl -n capa-system rollout status deployment/capa-controller-manager
```

clusterctl reapplies the release manifest on upgrade, so apply these changes again after `clusterctl upgrade`.

## FIPS variant

The FIPS variants (for example `2.13.1-fips` and `2.13.1-alpine-fips`) build the controller with the Go Cryptographic
Module v1.0.0 (`go version -m` on the binary shows `GOFIPS140=v1.0.0-c2097c7c`). The controller runs in Go's default
FIPS mode, `fips140=on`; the image does not set `GODEBUG`. The controller does not use OpenSSL; the image's OpenSSL is
configured with its FIPS provider for any other OpenSSL consumer.

To install with clusterctl, mirror the FIPS image using your entitlement and replace the standard `infrastructure-aws`
override in `clusterctl.yaml` with the following. Substitute your mirror's registry and namespace for
`registry.example.com/dhi`, and use the image name as published in that mirror:

```yaml
images:
  infrastructure-aws:
    repository: registry.example.com/dhi
    name: dhi-k8s-cluster-api-aws-controller
    tag: 2.13.1-fips
```

Verify that clusterctl lists `registry.example.com/dhi/dhi-k8s-cluster-api-aws-controller:2.13.1-fips` (with your own
mirror values) instead of the upstream image:

```bash
clusterctl init list-images --infrastructure aws:v2.13.1
```

Initialize with `clusterctl init --infrastructure aws:v2.13.1` as above. Once `capa-system` and its controller service
account exist, use the [pull secret commands](#fix-imagepullbackoff-with-a-pull-secret) to create and attach the mirror
secret. Set `REGISTRY_USERNAME` and `REGISTRY_TOKEN` to your mirror credentials and use these settings in place of the
public registry values. Use only the registry hostname for the secret, not the namespace:

```bash
PULL_REGISTRY=registry.example.com
PULL_SECRET=dhi-fips-pull-secret
```

The FIPS variants do not change which AWS endpoints the controller calls. If your environment requires AWS FIPS
endpoints, set `AWS_USE_FIPS_ENDPOINT=true` on the controller. The AWS SDK then uses endpoints such as
`ec2-fips.us-east-1.amazonaws.com`:

```bash
kubectl -n capa-system set env deployment/capa-controller-manager AWS_USE_FIPS_ENDPOINT=true
```

Not every AWS service offers a FIPS endpoint in every region; see
[AWS FIPS endpoints](https://aws.amazon.com/compliance/fips/). To set the endpoint URL for individual services instead,
use the controller's `--service-endpoints` flag. The `--help` output shows its format.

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
