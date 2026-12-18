## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/hcp-terraform-operator:<tag>`
- Mirrored image: `<your-namespace>/dhi-hcp-terraform-operator:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

This image runs the HCP Terraform Operator, which reconciles `app.terraform.io` custom resources (agent pools, agent
tokens, modules, projects, runs collectors, and workspaces) with HCP Terraform or Terraform Enterprise. For the resource
reference, see the
[HCP Terraform Operator documentation](https://developer.hashicorp.com/terraform/cloud-docs/integrations/kubernetes).

## Install the operator with Helm

HashiCorp's `hcp-terraform-operator` Helm chart installs the CRDs, the operator Deployment, and its RBAC. Use a chart
version that matches the operator version of the image, for example `2.12.1`. The chart's pod security context sets
`runAsNonRoot: true`, and the `-dev` variants run as root, so install a tag without `-dev` with the chart.

1. Create the namespace and a pull secret for `dhi.io`:

   ```bash
   kubectl create namespace hcp-terraform-operator
   kubectl -n hcp-terraform-operator create secret docker-registry dhi-pull-secret \
     --docker-server=dhi.io --docker-username=<username> --docker-password=<access-token>
   ```

1. Install the chart with the image swapped:

   ```bash
   helm repo add hashicorp https://helm.releases.hashicorp.com
   helm install hcp-terraform-operator hashicorp/hcp-terraform-operator \
     --namespace hcp-terraform-operator --version <version> \
     --set operator.image.repository=dhi.io/hcp-terraform-operator \
     --set operator.image.tag=<tag> \
     --set "imagePullSecrets[0].name=dhi-pull-secret"
   kubectl -n hcp-terraform-operator rollout status deployment/hcp-terraform-operator --timeout=2m
   ```

The chart always adds a `kube-rbac-proxy` sidecar that serves the operator's metrics on port 8443. It pulls
`quay.io/brancz/kube-rbac-proxy:v0.20.1` unless you override it. To run the sidecar from a Docker Hardened Image too,
upgrade the release with the following options; use the `0-fips` tag with FIPS variants of the operator:

```bash
helm upgrade hcp-terraform-operator hashicorp/hcp-terraform-operator \
  --namespace hcp-terraform-operator --version <version> --reuse-values \
  --set kubeRbacProxy.image.repository=dhi.io/kube-rbac-proxy \
  --set kubeRbacProxy.image.tag=0
```

To manage objects in Terraform Enterprise instead of HCP Terraform, set `operator.tfeAddress` to its URL. If its
certificate is signed by a private CA, pass that CA's PEM bundle, here `ca.crt`, in `customCAcertificates`:

```bash
helm upgrade hcp-terraform-operator hashicorp/hcp-terraform-operator \
  --namespace hcp-terraform-operator --version <version> --reuse-values \
  --set operator.tfeAddress=https://tfe.example.com \
  --set customCAcertificates="$(base64 < ca.crt | tr -d '\n')"
```

If you can't provide the CA, `--set operator.skipTLSVerify=true` sets `TFC_TLS_SKIP_VERIFY`, and the operator then
doesn't verify the endpoint's certificate. To reach HCP Terraform or Terraform Enterprise through an HTTP proxy, pass
the proxy in the chart's `operator.env`, and list the Kubernetes API server, the cluster's `kubernetes` Service IP, in
`NO_PROXY`, because the operator's Kubernetes client also honors the proxy variables:

```bash
api_ip=$(kubectl -n default get service kubernetes -o jsonpath='{.spec.clusterIP}')
helm upgrade hcp-terraform-operator hashicorp/hcp-terraform-operator \
  --namespace hcp-terraform-operator --version <version> --reuse-values \
  --set operator.env.HTTPS_PROXY=http://proxy.example.com:3128 \
  --set operator.env.NO_PROXY="${api_ip}\,.svc\,.cluster.local"
```

## Manage an agent pool

The operator authenticates with an HCP Terraform team or organization token stored in a Kubernetes secret. The following
example creates an agent pool in your organization:

```bash
kubectl -n hcp-terraform-operator create secret generic tfc-operator --from-literal=token=<token>
kubectl -n hcp-terraform-operator apply -f - <<'YAML'
apiVersion: app.terraform.io/v1alpha2
kind: AgentPool
metadata:
  name: agent-pool
spec:
  name: dhi-agent-pool
  organization: <organization>
  token:
    secretKeyRef:
      name: tfc-operator
      key: token
  deletionPolicy: destroy
YAML
kubectl -n hcp-terraform-operator wait agentpool/agent-pool --for=jsonpath='{.status.agentPoolID}' --timeout=2m
kubectl -n hcp-terraform-operator get agentpool agent-pool -o jsonpath='{.status.agentPoolID}'
```

The operator records the ID of the new agent pool in `status.agentPoolID`. With `deletionPolicy: destroy`, deleting the
resource also deletes the agent pool in HCP Terraform; the default, `retain`, leaves it in place.

## Run with a read-only root filesystem

The operator starts and reconciles agent pools with `readOnlyRootFilesystem: true` and no writable volume. A `Module`
needs a writable `/tmp`: the module controller writes the module's configuration there before it uploads it, and without
a writable `/tmp` it records a `ReconcileModule` warning event and uploads nothing. If you manage modules, keep the root
filesystem writable, as the chart's default security context does, or mount a writable volume, such as an `emptyDir`, at
`/tmp`.

## Non-hardened images vs. Docker Hardened Images

- **Entrypoint:** The upstream image's entrypoint is `sh -c "/$BIN_NAME"`, which needs a shell that its base image
  doesn't include, so the chart overrides it with `command: [/manager]`. This image's entrypoint is `/manager` in exec
  form and doesn't read `BIN_NAME`, so it starts without the override, and arguments after the image name reach the
  operator, for example `docker run --rm dhi.io/hcp-terraform-operator:<tag> --version`.

- **FIPS variants:** FIPS variants run the operator with the Go FIPS 140-3 module, so its TLS connections to HCP
  Terraform, Terraform Enterprise, and the Kubernetes API use only FIPS-approved algorithms. An endpoint that offers
  only non-approved TLS, such as ChaCha20-Poly1305, fails the handshake, and the operator records a `TerraformClient`
  warning event on the resource.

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
  cryptographic operations. For example, usage of MD5 fails in FIPS variants.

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
