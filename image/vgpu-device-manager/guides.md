## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/vgpu-device-manager:<tag>`
- Mirrored image: `<your-namespace>/dhi-vgpu-device-manager:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

### What's included in this vgpu-device-manager image

This Docker Hardened vgpu-device-manager image includes:

- `nvidia-k8s-vgpu-dm` - Kubernetes controller and the image entry point. It applies the vGPU configuration selected by
  the `nvidia.com/vgpu.config` node label and reports the result on `nvidia.com/vgpu.config.state`.
- `nvidia-vgpu-dm` - Applies (`apply`) and checks (`assert`) a named vGPU device configuration from a configuration
  file.
- `nvidia-mig-parted` - MIG partitioning tool that the controller uses for MIG-backed vGPU configurations.

All three binaries are in `/usr/bin`. The image sets `NVIDIA_VISIBLE_DEVICES=void`, as upstream does, so the NVIDIA
container runtime does not inject GPUs into this management container.

### Root and privileged requirement

Unlike most Docker Hardened runtime images, this image runs as root (`0`), the same as the upstream image. The
controller writes the vGPU device configuration to the host's `/sys`. To stop and restart host systemd services or
reboot the node, it runs `chroot` into the host root filesystem mounted at `/host`. A non-root user can't do this.
Deploy it with `securityContext.privileged: true`, as the NVIDIA GPU Operator's own `nvidia-vgpu-device-manager`
DaemonSet does.

## Start a vgpu-device-manager image

The vGPU Device Manager is a node agent. The NVIDIA GPU Operator deploys it as a DaemonSet on vGPU host nodes, and it
needs a Kubernetes API server, a node name, a namespace, and a vGPU configuration file. The controller checks its
required inputs one at a time and exits `1` on the first missing one: without `NODE_NAME` it reports
`invalid <node-name> flag: must not be empty string`, and with only `NODE_NAME` set it reports
`invalid <namespace> flag: must not be empty string`. The required inputs are listed under
[Environment variables](#environment-variables). Replace `<tag>` with the image variant you want to run.

### Check the image

Print the controller and bundled MIG tool versions:

```console
$ docker run --rm dhi.io/vgpu-device-manager:<tag> --version
$ docker run --rm --entrypoint nvidia-mig-parted dhi.io/vgpu-device-manager:<tag> --version
```

### Validate a vGPU configuration file

The controller reads its configuration from a YAML file that maps configuration names to vGPU device types. Before you
publish a configuration to a cluster, use `nvidia-vgpu-dm` to check that the file parses and contains the configuration
you plan to select. Save the following as `config.yaml`:

```yaml
version: v1
vgpu-configs:
  A10-4Q:
    - devices: all
      vgpu-devices:
        A10-4Q: 6
  A10-12Q:
    - devices: all
      vgpu-devices:
        A10-12Q: 2
```

Then run:

```console
$ docker run --rm -v "$PWD/config.yaml:/vgpu-config/config.yaml:ro" \
  --entrypoint nvidia-vgpu-dm dhi.io/vgpu-device-manager:<tag> \
  assert --valid-config -f /vgpu-config/config.yaml -c A10-12Q
```

The command prints `Selected vGPU device configuration is valid` and exits `0`. If the name passed to `-c` isn't in the
file, it exits `1` with `selected vgpu-config not present`. Upstream publishes an example covering supported vGPU types
in [config-example.yaml](https://github.com/NVIDIA/vgpu-device-manager/blob/v0.5.2/examples/config-example.yaml).

### Deploy through the NVIDIA GPU Operator

The hardened image replaces the vGPU **Device Manager**, not the NVIDIA vGPU Manager driver. On nodes without a
preinstalled vGPU driver, enable `vgpuManager` so the GPU Operator installs the driver. Until the driver is ready, the
Operator's validator blocks Device Manager startup.

For a fresh install on those nodes, follow NVIDIA's
[vGPU installation instructions](https://docs.nvidia.com/datacenter/cloud-native/gpu-operator/26.7/gpu-operator-kubevirt.html#install-the-gpu-operator-with-nvidia-vgpu)
to build and publish a compatible NVIDIA vGPU Manager image to your private registry. Create a pull secret for that
registry and a separate one for `dhi.io`. Store your device configuration under the `config.yaml` key of a ConfigMap in
the same namespace:

```console
$ kubectl create namespace gpu-operator
$ kubectl -n gpu-operator create configmap custom-vgpu-config --from-file=config.yaml
$ kubectl -n gpu-operator create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<access-token>
$ kubectl -n gpu-operator create secret docker-registry vgpu-driver-pull-secret \
  --docker-server=<private-registry> --docker-username=<registry-username> --docker-password=<registry-password>
```

Save these values as `values.yaml`. Set `vgpuManager.repository`, `image`, and `version` to match the private driver
image you published, and replace `<tag>` with the DHI Device Manager tag:

```yaml
sandboxWorkloads:
  enabled: true
vgpuManager:
  enabled: true
  repository: "<private-registry>/<repository-path>"
  image: vgpu-manager
  version: "<driver-version>"
  imagePullSecrets:
    - vgpu-driver-pull-secret
vgpuDeviceManager:
  enabled: true
  repository: dhi.io
  image: vgpu-device-manager
  version: "<tag>"
  imagePullSecrets:
    - dhi-pull-secret
  config:
    name: custom-vgpu-config
    default: A10-4Q
```

Then add NVIDIA's Helm repository and install the chart:

```console
$ helm repo add nvidia https://helm.ngc.nvidia.com/nvidia
$ helm repo update nvidia
$ helm upgrade --install gpu-operator nvidia/gpu-operator \
  --namespace gpu-operator -f values.yaml
```

The operator runs the container privileged as root and leaves `command` unset, so the image entry point starts the
controller. The operator mounts the ConfigMap at `/vgpu-config`, the host's `/sys`, the host root at `/host`, and the
driver root at `/driver-root`. It also sets `NAMESPACE`, `NODE_NAME`, `CONFIG_FILE=/vgpu-config/config.yaml`, and
`DEFAULT_VGPU_CONFIG` (from `config.default`).

If you add your own hardening to the DaemonSet, keep what the controller writes to writable: the host's `/sys` (vGPU
device creation), the host state under `/host` (the systemd MIG manager state file), and `/tmp`, where the controller
writes a generated MIG configuration file before it runs `nvidia-mig-parted`. A read-only root filesystem therefore
needs a writable volume at `/tmp`. Keep the NVIDIA driver installation, including the NVML library, readable under
`/driver-root`.

If the GPU Operator is already configured for vGPU and the driver is ready on the target nodes, you can switch the
Device Manager image by patching the `ClusterPolicy`. Create the ConfigMap and `dhi-pull-secret` in the operator
namespace (replace `gpu-operator` in those commands if it differs). This patch leaves the existing `vgpuManager` driver
settings unchanged:

```console
$ kubectl patch clusterpolicies.nvidia.com/cluster-policy --type merge -p '{"spec":{
    "sandboxWorkloads":{"enabled":true},
    "vgpuDeviceManager":{"enabled":true,"repository":"dhi.io","image":"vgpu-device-manager","version":"<tag>",
      "imagePullSecrets":["dhi-pull-secret"],
      "config":{"name":"custom-vgpu-config","default":"A10-4Q"}}}}'
```

The operator only schedules the vGPU Device Manager on nodes that run vGPU VM workloads. Label each vGPU host node, and
then select a configuration from the configuration file:

```console
$ kubectl label node <node-name> nvidia.com/gpu.workload.config=vm-vgpu --overwrite
$ kubectl label node <node-name> nvidia.com/vgpu.config=A10-12Q --overwrite
$ kubectl get node <node-name> -L nvidia.com/vgpu.config,nvidia.com/vgpu.config.state
```

`nvidia.com/vgpu.config.state` is `pending` while the controller applies a change, and then `success` or `failed`. It
shows `rebooting` while the node reboots to finish a MIG mode change. If a node has no `nvidia.com/vgpu.config` label,
the controller applies `DEFAULT_VGPU_CONFIG`. For the full workflow, see the
[GPU Operator documentation](https://docs.nvidia.com/datacenter/cloud-native/gpu-operator/latest/gpu-operator-kubevirt.html).

### Environment variables

The image doesn't set any of these variables. The controller reads them, and each one has an equivalent command-line
flag (run the image with `--help` to list them). The GPU Operator sets the required ones.

| Variable                         | Description                                                                        | Default                                                          | Required |
| -------------------------------- | ---------------------------------------------------------------------------------- | ---------------------------------------------------------------- | -------- |
| `NODE_NAME`                      | Name of the node to watch for vGPU configuration label changes                     | None                                                             | Yes      |
| `NAMESPACE`                      | Namespace where the GPU Operator components are deployed                           | None                                                             | Yes      |
| `CONFIG_FILE`                    | Path to the vGPU configuration file                                                | None                                                             | Yes      |
| `DEFAULT_VGPU_CONFIG`            | Configuration to apply when the node has no `nvidia.com/vgpu.config` label         | None                                                             | Yes      |
| `KUBECONFIG`                     | Path to a kubeconfig file. When unset, the in-cluster configuration is used        | None                                                             | No       |
| `HOST_ROOT_MOUNT`                | Container path where the host root filesystem is mounted                           | `/host`                                                          | No       |
| `DRIVER_ROOT_CTR_PATH`           | Container path where the NVIDIA driver installation is mounted                     | `/driver-root`                                                   | No       |
| `HOST_MIG_MANAGER_STATE_FILE`    | Host path of the systemd MIG manager state file to update with the selected config | `/etc/systemd/system/nvidia-mig-manager.service.d/override.conf` | No       |
| `HOST_KUBELET_SYSTEMD_SERVICE`   | Host kubelet systemd service to stop and restart across a MIG mode change          | `kubelet.service`                                                | No       |
| `GPU_CLIENTS_FILE`               | File listing host GPU client systemd services to stop across a MIG change          | None                                                             | No       |
| `WITH_REBOOT`                    | Reboot the node if a MIG mode change fails                                         | `false`                                                          | No       |
| `WITH_SHUTDOWN_HOST_GPU_CLIENTS` | Stop and restart host GPU clients across a MIG change                              | `false`                                                          | No       |

## Non-hardened images vs. Docker Hardened Images

The hardened image keeps the upstream entry point (`nvidia-k8s-vgpu-dm`, no default arguments), working directory
(`/app`), and root user (`0`). Deployments that run the upstream image with the GPU Operator work unchanged after you
switch the image reference from `nvcr.io/nvidia/cloud-native/vgpu-device-manager:v0.5.2` to
`dhi.io/vgpu-device-manager:<tag>`. The material differences are:

- **No shell.** The upstream image ships busybox, with `/usr/bin/sh` linked to `/busybox/sh`. The hardened runtime image
  has no shell and no busybox utilities. The controller and the GPU Operator don't need a shell. For interactive
  debugging, use the `-dev` variant, which includes `bash` and `apt`, or use
  [Docker Debug](https://docs.docker.com/reference/cli/docker/debug/). For example:

  ```console
  $ docker run --rm --entrypoint bash dhi.io/vgpu-device-manager:<tag>-dev -c 'command -v nvidia-k8s-vgpu-dm nvidia-vgpu-dm nvidia-mig-parted'
  ```

- **No `nvidia-smi`, as in upstream.** Neither image includes `nvidia-smi`. A MIG-backed vGPU configuration can need a
  MIG mode change that only takes effect after a GPU reset. In that case, the controller sets
  `nvidia.com/vgpu.config.state=failed` unless `WITH_REBOOT=true` is set. With `WITH_REBOOT=true`, it sets `rebooting`
  and reboots the node instead. Upstream v0.5.2 behaves the same way.

- **Version string.** `--version` prints `v0.5.2` as the version instead of upstream's short commit (`ac006c95`). The
  full commit hash is the same in both images.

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
