## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/virt-template-apiserver:<tag>`
- Mirrored image: `<your-namespace>/dhi-virt-template-apiserver:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

### What's included in this Virt Template API Server image

This Docker Hardened Image contains the API server of [virt-template](https://github.com/kubevirt/virt-template), the
KubeVirt add-on for VirtualMachineTemplates. Upstream publishes it as `quay.io/kubevirt/virt-template-apiserver`. The
server is a Kubernetes aggregated API server for the `subresources.template.kubevirt.io` API group. It serves the
`process` and `create` subresources of VirtualMachineTemplates: `process` returns the VirtualMachine that a template
renders with your parameters, and `create` also creates that VirtualMachine.

The binary is the image's entrypoint, `/apiserver`, the same path that the upstream image, the virt-template release
manifest, and KubeVirt's virt-operator use. The same binary is also available as `/usr/bin/virt-template-apiserver`. The
virt-template controller, which validates templates and handles VirtualMachineTemplateRequests, is a separate image that
is not part of this image.

For template authoring and the full API, see the
[virt-template documentation](https://github.com/kubevirt/virt-template).

### Choose a tag

Each KubeVirt minor release deploys one virt-template release line. Use the tag line that matches your KubeVirt release:

| KubeVirt release | Virt Template patch in DHI | Tag line       |
| ---------------- | -------------------------- | -------------- |
| 1.10             | v0.3.1                     | `0.3` (or `0`) |
| 1.9              | v0.2.5                     | `0.2`          |
| 1.8              | v0.1.10                    | `0.1`          |

The bare `0` tag follows the newest line. Pin `0.3`, `0.2`, or `0.1` so that a new line doesn't replace the one that
matches your KubeVirt release. Debian-based images use plain tags, for example `0.3.1`, and Alpine-based images add
`-alpine`, for example `0.3.1-alpine`. Variants add `-dev`, `-fips`, or `-fips-dev`, for example `0.3-fips`.

### Check the image

The API server needs a Kubernetes cluster. To verify that you can pull the image and to list the server's flags, run:

```bash
docker run --rm dhi.io/virt-template-apiserver:<tag> --help
```

The `--help` command exits successfully without cluster access. Normal startup without `--help` outside a cluster exits
with `Failed to get virtClient` if no kubeconfig is provided.

### Cluster prerequisites

For either deployment method, install KubeVirt and
[Containerized Data Importer (CDI)](https://kubevirt.io/user-guide/storage/containerized_data_importer/#install-cdi).
The virt-template controller needs the `cdi.kubevirt.io/v1beta1` DataVolume API, even for templates without data
volumes. After installing CDI, wait for the DataVolume CRD before proceeding to the deployment and template steps:

```bash
kubectl wait --for=create crd/datavolumes.cdi.kubevirt.io --timeout=120s
kubectl wait --for=condition=Established crd/datavolumes.cdi.kubevirt.io --timeout=120s
```

For the full VM templates workflow on KubeVirt 1.8, add both `Snapshot` and `Template` to
`spec.configuration.developerConfiguration.featureGates` in the KubeVirt custom resource, keeping all existing entries.
`Template` alone is enough for the diskless `process` example, but creating a template from an existing VM with a
snapshot-backed `VirtualMachineTemplateRequest` also requires `Snapshot`. This applies to both deployment methods.
`Template` is enabled by default in KubeVirt 1.9 and 1.10. See the upstream
[VM templates prerequisites](https://kubevirt.io/user-guide/user_workloads/vm_templates/#enabling-the-feature).

### Deploy with KubeVirt

KubeVirt's virt-operator deploys virt-template, including this API server, when the `Template` feature gate is enabled
and the operator-managed deployment is not disabled.

The KubeVirt custom resource has no field for this image. virt-operator reads it from the
`VIRT_TEMPLATE_APISERVER_IMAGE` environment variable of its own Deployment. Set the variable to the tag line that
matches your KubeVirt release, for example `0.3` for KubeVirt 1.10:

```bash
kubectl -n kubevirt set env deployment/virt-operator VIRT_TEMPLATE_APISERVER_IMAGE=dhi.io/virt-template-apiserver:0.3
```

virt-operator restarts and then rolls out the `virt-template-apiserver` Deployment with the new image, which can take a
few minutes. The variable changes only the API server; the virt-template controller keeps its upstream image. To check
which image the Deployment uses, run:

```bash
kubectl -n kubevirt get deployment virt-template-apiserver -o jsonpath='{.spec.template.spec.containers[0].image}'
```

Don't use the `imageRegistry` or `imagePrefix` fields of the KubeVirt custom resource to switch to this image. For
virt-template components, virt-operator replaces only the registry and prefix, and keeps the image name and the upstream
tag from the manifest bundled with KubeVirt, for example `virt-template-apiserver:v0.3.0` in KubeVirt 1.10.0. Docker
Hardened Images tags don't start with `v`, so that reference doesn't exist.

The nodes must be able to pull from `dhi.io` or from your mirror. See
[Authentication for Docker Hardened Images in Kubernetes](https://docs.docker.com/dhi/how-to/k8s/).

### Deploy with the virt-template release manifest

For a standalone installation, set `spec.configuration.virtTemplateDeployment.enabled` to `false` on the KubeVirt custom
resource so virt-operator doesn't deploy virt-template. Keep the feature gates described above enabled for
snapshot-backed requests. The upstream release manifest creates its objects in the `kubevirt` namespace and needs
[cert-manager](https://cert-manager.io/docs/installation/) installed. Replace the API server image while you apply it,
using the manifest of the same release as the tag:

```bash
curl -fsSL https://github.com/kubevirt/virt-template/releases/download/v0.3.1/install.yaml \
  | sed 's|quay.io/kubevirt/virt-template-apiserver:v0.3.1|dhi.io/virt-template-apiserver:0.3.1|' \
  | kubectl apply -f -
```

For the other lines, use release `v0.2.5` with tag `0.2.5`, or release `v0.1.10` with tag `0.1.10`.

To switch an existing installation from the release manifest, update the `apiserver` container:

```bash
kubectl -n kubevirt set image deployment/virt-template-apiserver apiserver=dhi.io/virt-template-apiserver:0.3.1
kubectl -n kubevirt rollout status deployment/virt-template-apiserver
```

If virt-operator manages the Deployment, change the image with the environment variable from the previous section
instead. Use one method per cluster: virt-operator doesn't adopt the objects that the release manifest creates, and the
KubeVirt custom resource then reports `DeploymentFailed` with
`serviceaccounts "virt-template-apiserver" already exists`.

Keep the rest of the upstream Deployment. Its arguments serve HTTPS on port 9443 with the certificate from the
`virt-template-api-server-cert` Secret, mounted read-only at `/tmp/k8s-api-server/api-cert`. Without the
`--tls-cert-file` and `--tls-private-key-file` arguments, the server falls back to an in-memory self-signed certificate
for `apiserver-loopback-client`, which doesn't match the `virt-template-api-service` Service. The server writes nothing
to the filesystem, so the upstream security context works unchanged: `runAsNonRoot: true`,
`readOnlyRootFilesystem: true`, all capabilities dropped, and the `RuntimeDefault` seccomp profile.

### Process a template

With either deployment method, the API service is available when the API server is ready:

```bash
kubectl get apiservice v1beta1.subresources.template.kubevirt.io
```

The `AVAILABLE` column shows `True`. The 0.1 line serves only `v1alpha1.subresources.template.kubevirt.io`.

Creating a template also needs the virt-template controller, whose webhook validates VirtualMachineTemplates. The API
service can be available before the controller is ready, and `kubectl apply` then fails with
`no endpoints available for service "virt-template-webhook-service"`. Wait for the controller as well:

```bash
kubectl -n kubevirt rollout status deployment/virt-template-controller
```

The following example creates a VirtualMachineTemplate with one required parameter in the `default` namespace and asks
the API server to render it. To use another namespace, change `-n default` and the `namespaces/default` segment of the
`process` path together. The example uses the `v1beta1` API of the 0.2 and 0.3 lines. On the 0.1 line, replace `v1beta1`
with `v1alpha1` in both places.

```bash
kubectl -n default apply -f - <<'EOF'
apiVersion: template.kubevirt.io/v1beta1
kind: VirtualMachineTemplate
metadata:
  name: small-vm
spec:
  parameters:
    - name: NAME
      required: true
  virtualMachine:
    metadata:
      name: ${NAME}
    spec:
      runStrategy: Halted
      template:
        spec:
          domain:
            devices: {}
            memory:
              guest: 128Mi
EOF
kubectl -n default wait vmt small-vm --for=condition=Ready
```

`kubectl apply` warns that processing validation was skipped because the required parameter `NAME` has no value. That's
expected: the value comes with each request. Then post the parameters to the template's `process` subresource:

```bash
echo '{"parameters":{"NAME":"my-vm"}}' | kubectl create --raw /apis/subresources.template.kubevirt.io/v1beta1/namespaces/default/virtualmachinetemplates/small-vm/process -f -
```

The response is a `ProcessedVirtualMachineTemplate` whose `virtualMachine` field holds the rendered VirtualMachine,
named `my-vm`. The `process` subresource doesn't create anything in the cluster.

## Non-hardened images vs. Docker Hardened Images

- **Runtime contract:** the images keep upstream's entrypoint (`/apiserver`), no default command, and working directory
  `/`. Runtime and FIPS images run as the numeric user `65532`, whose primary group is `65532`; upstream declares
  `65532:65532`. The numeric user satisfies the `runAsNonRoot: true` check of the upstream manifests. Like upstream's
  distroless image, the runtime images have no shell and no package manager.
- **Exposed port:** the images declare `9443/tcp`, the secure port that the upstream manifests and virt-operator pass
  with `--secure-port=9443`. Upstream's image declares no port. The server's built-in default, port 443, is a privileged
  port that the nonroot user can't bind.
- **Base image:** the images are based on Debian 13 or Alpine 3.24 instead of distroless. The upstream Deployments run
  unchanged on both. Two Alpine differences matter only outside that setup:
  - **CA bundle:** the Alpine images trust Alpine's CA bundle (118 roots). Upstream's image and the Debian-based images
    ship the same Debian bundle (148 roots), and some roots exist in only one of them. In a cluster the API server
    trusts only the Kubernetes service account CA, so the bundle isn't used. It's used only when a file passed with
    `--kubeconfig`, `--authentication-kubeconfig`, or `--authorization-kubeconfig` names a server without a
    `certificate-authority`. If that server's certificate chains to a root that Alpine doesn't ship, set
    `certificate-authority` or `certificate-authority-data` in that kubeconfig, or use a Debian-based tag.
  - **`/var/tmp`:** the Alpine images have no `/var/tmp`. Upstream's image and the Debian-based images have a
    world-writable one. The API server doesn't use it, and the upstream Deployments mount a read-only root filesystem.
    If you run with a writable root filesystem and a tool needs `/var/tmp`, use `/tmp`, which exists on both
    distributions, or mount an `emptyDir` volume at `/var/tmp`.
- **CA certificates:** upstream sets `SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt`. The runtime and dev images
  don't set the variable, but they ship the CA bundle at that path, which Go reads by default. FIPS images set the
  variable.
- **Platforms:** the images are published for `linux/amd64` and `linux/arm64`. Upstream also publishes `linux/s390x`.

### Dev variants

Dev variants, such as `dhi.io/virt-template-apiserver:0.3-dev`, run as root and include `bash` and `findutils`. Debian
variants include `coreutils` and `apt`; Alpine variants provide basic utilities through BusyBox and use `apk`. The
upstream manifests set `runAsNonRoot: true`, so a dev image in those Deployments fails to start with
`container has runAsNonRoot and image will run as root`. Use dev images to inspect the image with a shell:

```bash
docker run --rm --entrypoint bash dhi.io/virt-template-apiserver:0.3-dev -c 'ls -l /apiserver /usr/bin/virt-template-apiserver'
```

### FIPS variants

To [use a FIPS variant](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant), mirror the
repository to your Docker Hub namespace and use `<your-namespace>/dhi-virt-template-apiserver:0.3-fips` for KubeVirt
1.10. Create a [Docker Hub image pull secret](https://docs.docker.com/dhi/how-to/k8s/) in `kubevirt` with credentials
that can pull from the mirror. The examples below use `dhi-pull-secret` as the secret name; keep any existing entries
when adding it.

- **Operator-managed:** Add the secret to `spec.imagePullSecrets` on the KubeVirt resource:

  ```yaml
  spec:
    imagePullSecrets:
      - name: dhi-pull-secret
  ```

  Then set `VIRT_TEMPLATE_APISERVER_IMAGE` on the operator Deployment:

  ```bash
  kubectl -n kubevirt set env deployment/virt-operator \
    'VIRT_TEMPLATE_APISERVER_IMAGE=<your-namespace>/dhi-virt-template-apiserver:0.3-fips'
  ```

- **Standalone:** In the release manifest's `virt-template-apiserver` Deployment, add the secret to the pod spec
  (`spec.template.spec.imagePullSecrets`) and set the `apiserver` container's image to the mirrored FIPS tag before
  applying the manifest. For an existing standalone install, make the same changes to the Deployment:

  ```bash
  kubectl -n kubevirt patch deployment virt-template-apiserver --type=strategic --patch \
    '{"spec":{"template":{"spec":{"imagePullSecrets":[{"name":"dhi-pull-secret"}],"containers":[{"name":"apiserver","image":"<your-namespace>/dhi-virt-template-apiserver:0.3-fips"}]}}}}'
  ```

The API server's HTTPS endpoint and connections to the Kubernetes API use the Go FIPS 140-3 module, with FIPS mode on by
default. The image also includes the OpenSSL FIPS provider, which the statically linked API server does not use.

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
