## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/open-feature-operator:<tag>`
- Mirrored image: `<your-namespace>/dhi-open-feature-operator:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

This image replaces `ghcr.io/open-feature/open-feature-operator`. See the
[upstream tutorial](https://openfeature.dev/docs/tutorials/ofo) for the operator's custom resources and flagd injection.

Debian 13 tags include `0.9.4`, `0.9`, and `0`. Alpine 3.24 adds `-alpine3.24`. Variants append `-dev`, `-fips`, or
`-fips-dev`.

## Start an OpenFeature Operator image

The operator needs Kubernetes. To list its flags without a cluster:

```bash
docker run --rm dhi.io/open-feature-operator:0.9.4 --help
```

The upstream chart or release manifest installs the CRDs, RBAC, and webhook configuration. The operator pulls flagd
separately.

### Install with the upstream Helm chart

You need Kubernetes 1.29+ for native sidecars, `kubectl`, Helm, and
[`cmctl`](https://cert-manager.io/docs/reference/cmctl/). Choose a
[cert-manager release](https://cert-manager.io/docs/releases/) that supports your Kubernetes version. Use a tested
cert-manager and cmctl pair:

- Kubernetes 1.34–1.38: use cert-manager `v1.22.0` and cmctl `v2.7.0`.
- Kubernetes 1.33: set `CERT_MANAGER_VERSION=v1.21.4` below and use cmctl `v2.6.2`. With cert-manager `v1.21.4`, cmctl
  `v2.7.0` times out because the webhook rejects the probe's key usages even when ready.

Install cert-manager for webhook and metrics certificates. Continue only after its API accepts requests:

```bash
CERT_MANAGER_VERSION=v1.22.0
kubectl apply -f "https://github.com/cert-manager/cert-manager/releases/download/${CERT_MANAGER_VERSION}/cert-manager.yaml" &&
  kubectl -n cert-manager wait --for=condition=Available deployment --all --timeout=5m &&
  cmctl check api --wait=2m
```

Install the upstream chart with the DHI manager image and keep `command: [/manager]`. In Helm 3, the chart's namespace
creation conflicts with `--create-namespace`, so set `namespace.create=false`:

```bash
helm install openfeature oci://ghcr.io/open-feature/charts/open-feature-operator --version v0.9.4 \
  --namespace open-feature-operator-system --create-namespace \
  --set namespace.create=false \
  --set controllerManager.manager.image.repository=dhi.io/open-feature-operator \
  --set controllerManager.manager.image.tag=0.9.4 \
  --wait --timeout 5m
```

Use any runtime tag, such as `0.9.4-alpine3.24`, with this repository. The `-dev` tags run as root and the chart sets
`runAsNonRoot: true`, so they don't start.

If your cluster needs credentials to pull from `dhi.io`, create the namespace first with
`kubectl create namespace open-feature-operator-system`, then create a `docker-registry` secret in it and add
`--set 'imagePullSecrets[0].name=<secret-name>'` to the `helm install` command. The chart also passes these secrets to
the flagd and flagd-proxy deployments that the operator creates.

For a [FIPS installation](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant), you need a
Docker Hardened Images Select or Enterprise subscription. Mirror the image repository to your Docker Hub organization.
Create the `open-feature-operator-system` namespace and
[create an image pull secret](https://docs.docker.com/dhi/how-to/use/#create-an-image-pull-secret) in that namespace
using `--docker-server=docker.io` and an access token with pull access to the mirror.

Replace `<your-namespace>` with your Docker Hub organization namespace and `<secret-name>` with the pull secret name,
then install the chart:

```bash
helm install openfeature oci://ghcr.io/open-feature/charts/open-feature-operator --version v0.9.4 \
  --namespace open-feature-operator-system \
  --set namespace.create=false \
  --set 'controllerManager.manager.image.repository=<your-namespace>/dhi-open-feature-operator' \
  --set controllerManager.manager.image.tag=0.9.4-fips \
  --set 'imagePullSecrets[0].name=<secret-name>' \
  --wait --timeout 5m
```

Check that the operator is running:

```bash
kubectl -n open-feature-operator-system get pods
```

The `open-feature-operator-controller-manager-...` pod shows `1/1 Running`.

### Install with the release manifest

After installing cert-manager and waiting for its API as above, apply the upstream release manifest:

```bash
kubectl apply -f https://github.com/open-feature/open-feature-operator/releases/download/v0.9.4/release.yaml
```

Set `DHI_USERNAME` and `DHI_TOKEN` to your `dhi.io` username and pull token, then create the pull secret below. If you
already have a secret with pull access to `dhi.io` in `open-feature-operator-system`, reuse it and substitute its name
for `dhi-pull` in the patch.

```bash
kubectl -n open-feature-operator-system create secret docker-registry dhi-pull \
  --docker-server=dhi.io --docker-username="$DHI_USERNAME" --docker-password="$DHI_TOKEN"
```

Add the secret to the Deployment's pod template before switching the `manager` image. The strategic merge patch
preserves any existing pull secret entries on the pod template.

```bash
kubectl -n open-feature-operator-system patch deployment/open-feature-operator-controller-manager --type=strategic \
  --patch '{"spec":{"template":{"spec":{"imagePullSecrets":[{"name":"dhi-pull"}]}}}}' &&
  kubectl -n open-feature-operator-system set image deployment/open-feature-operator-controller-manager \
    manager=dhi.io/open-feature-operator:0.9.4 &&
  kubectl -n open-feature-operator-system rollout status deployment/open-feature-operator-controller-manager --timeout=5m
```

### Ports

| Port | Purpose                                     | Flag                          |
| ---- | ------------------------------------------- | ----------------------------- |
| 8080 | Metrics at `/metrics`                       | `--metrics-bind-address`      |
| 8081 | Health probes at `/healthz` and `/readyz`   | `--health-probe-bind-address` |
| 9443 | Webhook server (HTTPS), fixed by the binary | None                          |

The chart serves metrics on `:8080`, and the release manifest moves them to `:8443`. The metrics endpoint serves plain
HTTP, even though `--metrics-secure` defaults to `true` and the release manifest passes `--metrics-cert-path`. This is
upstream behavior. Scrape it with the `http` scheme.

The webhook server reads `tls.crt` and `tls.key` from `/tmp/k8s-webhook-server/serving-certs`, or from the directory you
pass with `--webhook-cert-path`. Both the chart and the release manifest mount the cert-manager Secret there.

## Common OpenFeature Operator use cases

### Inject a flagd sidecar into a workload

Create the `demo` namespace and a pull secret for `dhi.io/busybox:1`. A secret in the operator namespace cannot be used
by pods in `demo`.

```bash
kubectl create namespace demo --dry-run=client -o yaml | kubectl apply -f -
```

Set `DHI_USERNAME` and `DHI_TOKEN` to your `dhi.io` username and pull token, or reuse an existing `dhi-pull` secret in
`demo` with access to `dhi.io`. If the secret has another name, update `imagePullSecrets` below.

```bash
kubectl -n demo create secret docker-registry dhi-pull \
  --docker-server=dhi.io --docker-username="$DHI_USERNAME" --docker-password="$DHI_TOKEN"
```

Save this as `demo.yaml`:

```yaml
apiVersion: core.openfeature.dev/v1beta1
kind: FeatureFlag
metadata:
  name: demo-flags
  namespace: demo
spec:
  flagSpec:
    flags:
      background-color:
        state: ENABLED
        variants:
          red: "#ff0000"
          green: "#00ff00"
        defaultVariant: red
---
apiVersion: core.openfeature.dev/v1beta1
kind: FeatureFlagSource
metadata:
  name: demo-source
  namespace: demo
spec:
  sources:
    - source: demo/demo-flags
      provider: kubernetes
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: demo-app
  namespace: demo
spec:
  replicas: 1
  selector:
    matchLabels:
      app: demo-app
  template:
    metadata:
      labels:
        app: demo-app
      annotations:
        openfeature.dev/enabled: "true"
        openfeature.dev/featureflagsource: demo-source
    spec:
      imagePullSecrets:
        - name: dhi-pull
      containers:
        - name: app
          image: dhi.io/busybox:1
          command: ["sleep", "infinity"]
```

Apply the file and wait for the workload:

```bash
kubectl apply -f demo.yaml
kubectl -n demo rollout status deployment/demo-app --timeout=5m
kubectl -n demo get pods
```

The pod shows `2/2 Running`: `flagd` is an init container with `restartPolicy: Always`. The webhook only injects it into
controller-owned pods; it rejects annotated bare pods with `static or orphaned pods cannot be mutated`.

Evaluate the flag from the application container through the sidecar on port 8013:

```console
$ kubectl -n demo exec deploy/demo-app -c app -- wget -qO- \
  --header 'Content-Type: application/json' --post-data '{"flagKey":"background-color"}' \
  http://localhost:8013/flagd.evaluation.v1.Service/ResolveString
{"value":"#ff0000","reason":"STATIC","variant":"red","metadata":{}}
```

Change the default variant and retry the request after a few seconds to see `"variant":"green"`:

```bash
kubectl -n demo patch featureflag demo-flags --type json \
  -p '[{"op":"replace","path":"/spec/flagSpec/flags/background-color/defaultVariant","value":"green"}]'
```

The validating webhook rejects flag definitions that don't match the flagd schema. For example, adding a numeric variant
to the string flag fails with `admission webhook "vfeatureflag.kb.io" denied the request`. To turn off this validation,
set the chart value `managerConfig.flagsValidationEnabled` to `"false"`.

### Use your own flagd images

The operator doesn't ship flagd. By default, it injects `ghcr.io/open-feature/flagd:v0.16.2` as the sidecar, deploys the
same image for `Flagd` resources, and deploys `ghcr.io/open-feature/flagd-proxy:v0.9.8` for the `flagd-proxy` sync
provider. This image keeps those upstream defaults, so an unconfigured installation pulls them from `ghcr.io`.

To use a mirror, replace `<your-registry>` and adjust the tags. Helm 4 needs `--server-side=false` to avoid a field
ownership conflict: the operator adds service accounts to the `open-feature-operator-flagd-kubernetes-sync`
ClusterRoleBinding. Omit the flag on Helm 3. The same `--set` flags work with `helm install`.

```bash
helm upgrade openfeature oci://ghcr.io/open-feature/charts/open-feature-operator --version v0.9.4 \
  --namespace open-feature-operator-system --reuse-values \
  --server-side=false \
  --set 'sidecarConfiguration.image.repository=<your-registry>/flagd' \
  --set sidecarConfiguration.image.tag=v0.16.2 \
  --set 'flagdConfiguration.image.repository=<your-registry>/flagd' \
  --set flagdConfiguration.image.tag=v0.16.2 \
  --set 'flagdProxyConfiguration.image.repository=<your-registry>/flagd-proxy' \
  --set flagdProxyConfiguration.image.tag=v0.9.8 \
  --wait --timeout 5m
```

For a release-manifest installation, set the equivalent operator environment variables:

```bash
kubectl -n open-feature-operator-system set env deployment/open-feature-operator-controller-manager \
  'SIDECAR_IMAGE=<your-registry>/flagd' SIDECAR_TAG=v0.16.2 \
  'FLAGD_IMAGE=<your-registry>/flagd' FLAGD_TAG=v0.16.2 \
  'FLAGD_PROXY_IMAGE=<your-registry>/flagd-proxy' FLAGD_PROXY_TAG=v0.9.8
```

Wait for the operator rollout after either update, then restart the demo. The webhook chooses the sidecar image when
each pod is created; restarting the demo too soon can still inject the old image.

```bash
kubectl -n open-feature-operator-system rollout status deployment/open-feature-operator-controller-manager --timeout=5m &&
  kubectl -n demo rollout restart deployment/demo-app &&
  kubectl -n demo rollout status deployment/demo-app --timeout=5m
```

Operator 0.9.4 starts the sidecar with command-line arguments written for flagd 0.16. Docker hasn't tested a
`dhi.io/flagd` tag as the sidecar for this operator version. If you change the flagd version, check that the injected
sidecar starts and serves your flags before you roll it out.

## Multi-tenant clusters

OpenFeature Operator 0.9.4 resolves `FeatureFlagSource` and `InProcessConfiguration` resources across namespaces. The
`openfeature.dev/featureflagsource` and `openfeature.dev/inprocessconfiguration` annotations accept the documented
`{NAMESPACE}/{NAME}` form, and the operator copies the referenced resource's spec, including inline `envVars` values,
`httpSyncBearerToken`, and sync URIs, into the annotated workload. On a cluster that uses namespaces as trust boundaries
between tenants, anyone who can create a Deployment or another workload controller in their own namespace can read those
fields from another tenant's resources. This is
[GHSA-398h-7f66-3h4p](https://github.com/open-feature/open-feature-operator/security/advisories/GHSA-398h-7f66-3h4p)
(CVE-2026-54495). Single-tenant clusters are not affected.

The behavior persists in 0.9.4, and no upstream release fixes it. Upstream tracks the fix, a breaking change that adds
cluster-scoped resources and removes implicit cross-namespace resolution, in
[issue #847](https://github.com/open-feature/open-feature-operator/issues/847). The draft
[pull request #871](https://github.com/open-feature/open-feature-operator/pull/871) that implements it isn't merged.
This image doesn't change the behavior.

The advisory gives the following guidance. Docker hasn't validated it as a mitigation:

- Don't put plaintext secrets in `FeatureFlagSource` or `InProcessConfiguration` spec fields, including credentials
  embedded in source URIs.
- For environment variables, use `valueFrom.secretKeyRef` instead of an inline `value`. The kubelet resolves the secret
  in the pod's own namespace, and the value isn't stored in the resource.
- If you treat namespaces as trust boundaries, restrict `create` on `featureflagsources` and `inprocessconfigurations`
  with RBAC where feasible.

## Non-hardened images vs. Docker Hardened Images

- **Unchanged:** The entrypoint `/manager`, the user `65532`, the working directory `/`, and the writable `/tmp` match
  upstream, so keep the existing command and security context when changing the image and configuring registry access.
- **Companion images:** The flagd sidecar, flagd, and flagd-proxy images are still the upstream `ghcr.io` images unless
  you override them. See *Use your own flagd images*.
- **Dev tags:** The `-dev` and `-fips-dev` tags run as root and include `bash`, coreutils, findutils, and a package
  manager (`apt` on Debian, `apk` on Alpine). A pod security context with `runAsNonRoot: true` rejects them.

## FIPS variants

- The `-fips` and `-fips-dev` tags build the operator with the Go Cryptographic Module (`GOFIPS140=v1.0.0`) and run in
  Go's default `fips140=on` mode. The operator's TLS connections use this module: its client connections to the
  Kubernetes API server and its webhook server on port 9443. The metrics and health endpoints serve plain HTTP.
- The FIPS images also include the OpenSSL FIPS provider 3.1.2 for the operating system's OpenSSL. The operator itself
  does not use OpenSSL.
- The FIPS runtime tags run as user `65532`, the same as the other runtime tags.
- The FIPS tags change only the operator. The flagd images it injects and deploys are separate images that you choose.

The Debian 13 FIPS tags are `0.9.4-fips` (runtime) and `0.9.4-fips-dev` (dev). The Alpine 3.24 FIPS tags are
`0.9.4-alpine3.24-fips` (runtime) and `0.9.4-alpine3.24-fips-dev` (dev).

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
