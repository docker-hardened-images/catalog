## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/sandbox-device-plugin:<tag>`
- Mirrored image: `<your-namespace>/dhi-sandbox-device-plugin:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

Replace `<tag>` with a published tag, for example `0.0.7` (runtime), `0.0.7-dev`, `0.0.7-fips`, or `0.0.7-fips-dev`.

### What's included in this NVIDIA Sandbox Device Plugin image

This Docker Hardened NVIDIA Sandbox Device Plugin image includes:

- `nvidia-sandbox-device-plugin` - The device plugin daemon and the image entry point
  (`/usr/bin/nvidia-sandbox-device-plugin`). It registers VFIO-bound GPUs and NVSwitches with the kubelet and writes
  their CDI specs.
- `gpu-feature-discovery` - GPU Feature Discovery (`/usr/bin/gpu-feature-discovery`). The plugin runs it in a one-shot
  pod inside a Kata sandbox to label the node when `ENABLE_GFD=true`.

## Start a sandbox-device-plugin instance

The plugin is designed to run as a Kubernetes DaemonSet on GPU nodes, normally deployed by the NVIDIA GPU Operator. It
has no command-line flags and ignores any arguments; it is configured only through environment variables.

### Run the image locally

On a host with no NVIDIA devices bound to `vfio-pci`, the plugin finds nothing to advertise, logs its device map, and
keeps running until you stop it (Ctrl+C):

```bash
docker run --rm dhi.io/sandbox-device-plugin:<tag>
```

```text
No devices discovered, skipping CDI spec generation
iommufd supported: false
Device map: map[]
```

To check the bundled GPU Feature Discovery binary:

```bash
docker run --rm --entrypoint /usr/bin/gpu-feature-discovery dhi.io/sandbox-device-plugin:<tag> --version
```

```text
GPU Feature Discovery version 0.20.2
commit: 17ab9a55d400ecc8d5a6c781a35f2744907fdd60
```

### Deploy through the NVIDIA GPU Operator

The following steps run against a Kubernetes cluster with NVIDIA GPUs, the NVIDIA GPU Operator Helm chart, and Kata
Containers installed. The GPU Operator deploys this plugin when sandbox workloads are enabled in `kata` mode. For
ordinary Kata GPU passthrough, set `ccManager.defaultMode` to `off` and point `kataSandboxDevicePlugin` at the hardened
image:

```bash
helm repo add nvidia https://helm.ngc.nvidia.com/nvidia && helm repo update
helm upgrade --install gpu-operator nvidia/gpu-operator \
  --namespace gpu-operator --create-namespace \
  --set sandboxWorkloads.enabled=true \
  --set sandboxWorkloads.mode=kata \
  --set ccManager.defaultMode=off \
  --set kataSandboxDevicePlugin.repository=dhi.io \
  --set kataSandboxDevicePlugin.image=sandbox-device-plugin \
  --set kataSandboxDevicePlugin.version=<tag>
```

The operator builds the image reference as `<repository>/<image>:<version>`, so `version` is a DHI tag such as `0.0.7`,
without the upstream `v` prefix.

If your nodes need credentials to pull from `dhi.io`, create a `docker-registry` secret in the `gpu-operator` namespace
and add `--set kataSandboxDevicePlugin.imagePullSecrets[0]=<secret-name>`. That setting reaches only the plugin
DaemonSet. With `ENABLE_GFD=true`, the plugin creates a separate GPU Feature Discovery pod from the same image (see
[GPU Feature Discovery](#gpu-feature-discovery)), and that pod gets no pull secret from the DaemonSet. It does reuse the
plugin's service account, so attach the secret to that account as well:

```bash
kubectl -n gpu-operator patch serviceaccount nvidia-kata-sandbox-device-plugin \
  -p '{"imagePullSecrets":[{"name":"<secret-name>"}]}'
```

The operator creates this service account once and doesn't overwrite it, so the patch persists. It's removed with the
account if you disable sandbox workloads, so apply it again after you re-enable them. A kubelet image credential
provider, or a registry that needs no credentials set through `GFD_IMAGE`, also gives the GPU Feature Discovery pod pull
access.

The operator schedules the plugin only on nodes whose GPU workload type is `vm-passthrough`:

```bash
kubectl label node <node-name> nvidia.com/gpu.workload.config=vm-passthrough --overwrite
```

Confirm that the DaemonSet runs the hardened image and that the node advertises the passthrough resources:

```bash
kubectl -n gpu-operator get daemonset nvidia-kata-sandbox-device-plugin-daemonset \
  -o jsonpath='{.spec.template.spec.containers[0].image}'
kubectl get node <node-name> -o jsonpath='{.status.allocatable}'
```

### Root and privileged requirement

Like the upstream image, this image runs as **root** (`0:0`) on every variant, and the container must run
**privileged**. The plugin reads the host PCI bus under `/sys/bus/pci/devices`, hands `/dev/vfio` device nodes to the
kubelet, and serves a gRPC socket in the kubelet's device-plugin directory. The GPU Operator's DaemonSet provides:

- `securityContext.privileged: true` on the plugin container.
- A `hostPath` mount of `/var/lib/kubelet/device-plugins`. The plugin serves `sandbox-<alias>.sock` there (for example
  `sandbox-pgpu.sock`) and registers with the kubelet through `kubelet.sock`.
- A `hostPath` mount of `/var/run/cdi` (`DirectoryOrCreate`). The plugin writes one CDI spec per device class there, for
  example `nvidia.com-pgpu.yaml`.
- `NODE_NAME`, `POD_NAMESPACE`, and `POD_SERVICE_ACCOUNT` from the Downward API.

The operator replaces the image of the DaemonSet's `vfio-pci-validation` init container with its own validator image, so
no shell commands run in this image. Because the image already runs as root, there is no `-compat` variant.

### Environment variables

The plugin reads the following variables. The image does not set them, so the defaults come from the application. Set
them in the pod spec or, with the GPU Operator, through `kataSandboxDevicePlugin.env`.

| Variable              | Description                                                                                                                                                       | Default                    | Required           |
| --------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------- | ------------------ |
| `P_GPU_ALIAS`         | Resource name for passthrough GPUs (`nvidia.com/<alias>`) and the CDI kind. An empty value advertises each GPU model under its own name from the PCI ID database. | `pgpu`                     | No                 |
| `NVSWITCH_ALIAS`      | Resource name for passthrough NVSwitches (`nvidia.com/<alias>`).                                                                                                  | `nvswitch`                 | No                 |
| `ENABLE_GFD`          | Launch a one-shot GPU Feature Discovery pod inside a Kata sandbox to label the node.                                                                              | `false`                    | No                 |
| `GFD_IMAGE`           | Image for the GPU Feature Discovery pod.                                                                                                                          | The plugin pod's own image | No                 |
| `NODE_NAME`           | Node the plugin runs on.                                                                                                                                          | - (set by the operator)    | Only when GFD runs |
| `POD_NAMESPACE`       | Namespace in which the GPU Feature Discovery pod is created.                                                                                                      | - (set by the operator)    | Only when GFD runs |
| `POD_SERVICE_ACCOUNT` | Service account for the GPU Feature Discovery pod.                                                                                                                | - (set by the operator)    | Only when GFD runs |

Values in the ClusterPolicy `env` list are strings, so set them in a values file rather than with `--set`:

```yaml
# sandbox-device-plugin-values.yaml
sandboxWorkloads:
  enabled: true
  mode: kata
ccManager:
  defaultMode: "off"
kataSandboxDevicePlugin:
  repository: dhi.io
  image: sandbox-device-plugin
  version: "<tag>"
  # Only if your nodes need credentials for dhi.io; also patch the service account as shown above.
  imagePullSecrets:
    - <secret-name>
  env:
    - name: ENABLE_GFD
      value: "true"
```

```bash
helm upgrade --install gpu-operator nvidia/gpu-operator \
  --namespace gpu-operator --create-namespace \
  -f sandbox-device-plugin-values.yaml
```

### GPU Feature Discovery

With `ENABLE_GFD=true`, the plugin waits until the node has the label `katacontainers.io/kata-runtime=true`, then
creates a pod named `gfd-<node-name>` that runs `/usr/bin/gpu-feature-discovery` once inside a Kata sandbox with one
passthrough GPU. The pod uses the `kata-qemu-nvidia-gpu` runtime class, or `kata-qemu-nvidia-gpu-snp` /
`kata-qemu-nvidia-gpu-tdx` on confidential-computing nodes.

Because this image ships `gpu-feature-discovery`, you don't need to set `GFD_IMAGE`: the default, the plugin pod's own
image, already contains it. The pod still depends on the cluster for the following:

- **NVIDIA driver and NVML in the Kata guest.** GPU Feature Discovery discovers the GPU through `libnvidia-ml.so.1` and
  the NVIDIA driver inside the sandbox VM. The Kata guest image behind the NVIDIA GPU runtime classes must provide them;
  this image doesn't ship them. Without them, the pod exits with
  `failed to create resource manager: unsupported strategy auto`, which is also what you see if you run
  `gpu-feature-discovery` from this image with plain `docker run`.
- **The Node Feature Discovery `NodeFeature` API.** The pod runs with `GFD_USE_NODE_FEATURE_API=true` and writes its
  labels as a `NodeFeature` object (`nfd.k8s-sigs.io/v1alpha1`) in the plugin's namespace, which Node Feature Discovery
  turns into node labels. Keep the GPU Operator's `nfd.enabled=true` (the default) or run Node Feature Discovery with
  its CRDs yourself. The operator's role for the plugin's service account already allows writing `nodefeatures`.
- **Pull access.** See the pull secret note in
  [Deploy through the NVIDIA GPU Operator](#deploy-through-the-nvidia-gpu-operator).

The plugin deletes the pod only after it reaches `Succeeded`. The pod's restart policy is `OnFailure`, so a pod that
fails keeps restarting and stays in place. Inspect it with `kubectl -n gpu-operator logs gfd-<node-name>`. If the plugin
logs `NODE_NAME environment variable is required for running GFD`, its pod is missing the Downward API variables listed
above.

## Common sandbox-device-plugin use cases

- **GPU passthrough to Kata Containers**: give a whole GPU to a workload that runs in its own VM sandbox. Request the
  advertised resource and select the Kata GPU runtime class:

  ```yaml
  spec:
    runtimeClassName: kata-qemu-nvidia-gpu
    containers:
      - name: cuda
        image: <your-cuda-image>
        resources:
          limits:
            nvidia.com/pgpu: 1
  ```

- **Confidential computing**: pass GPUs into confidential Kata sandboxes on AMD SEV-SNP or Intel TDX nodes managed by
  the GPU Operator.

- **Multi-GPU systems with NVSwitch**: advertise NVSwitches as `nvidia.com/nvswitch` alongside the GPUs.

For configuration details, refer to the [upstream documentation](https://github.com/NVIDIA/sandbox-device-plugin).

## Non-hardened images vs. Docker Hardened Images

When migrating from the upstream NVIDIA image:

| Feature         | Upstream NVIDIA image                                                                                    | Docker Hardened sandbox-device-plugin                                                                  |
| --------------- | -------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------ |
| Image reference | `nvcr.io/nvidia/cloud-native/nvidia-sandbox-device-plugin:v0.0.7`                                        | `dhi.io/sandbox-device-plugin:0.0.7`                                                                   |
| Tag format      | `v0.0.7` (with `v` prefix)                                                                               | `0.0.7` (no `v` prefix)                                                                                |
| User            | root (`0:0`)                                                                                             | root (`0:0`) - unchanged, required                                                                     |
| Entry point     | `/usr/bin/nvidia-sandbox-device-plugin`                                                                  | `/usr/bin/nvidia-sandbox-device-plugin` - unchanged                                                    |
| Shell           | busybox (`/bin/sh` and applets under `/busybox`)                                                         | None in runtime variants; `-dev` variants include `bash`, `coreutils`, `findutils`, and `apt`          |
| Environment     | Sets `PATH` (with `/busybox`), `OPENSSL_CONF`, `OPENSSL_MODULES`, `LD_LIBRARY_PATH`, and `SSL_CERT_FILE` | Runtime variants set only `PATH`; FIPS variants set `OPENSSL_CONF`, `OPENSSL_MODULES`, `SSL_CERT_FILE` |
| PCI ID database | Ships `/usr/pci.ids`                                                                                     | Not shipped; the plugin uses its built-in PCI ID database, as upstream's plugin also does              |
| Distribution    | Debian-based distroless                                                                                  | Debian 13 only (no Alpine variant)                                                                     |

If you added your own startup hooks or debugging commands that rely on the upstream busybox shell, use a development
tag, which includes `bash`. Replace `<dev-tag>` with a full development tag, `0.0.7-dev` or `0.0.7-fips-dev`:

```bash
docker run --rm -it --entrypoint bash dhi.io/sandbox-device-plugin:<dev-tag>
```

### FIPS variants

In the FIPS variants, both Go binaries are built with the Go FIPS 140-3 cryptographic module enabled by default
(`fips140=on`), and the OpenSSL FIPS provider is installed and configured. TLS connections to the Kubernetes API server,
including those made by GPU Feature Discovery, are restricted to FIPS-approved TLS versions and cipher suites. When
`GFD_IMAGE` is unset, the GPU Feature Discovery pod uses the same FIPS image as the plugin.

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
