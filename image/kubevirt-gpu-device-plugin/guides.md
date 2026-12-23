## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kubevirt-gpu-device-plugin:<tag>`
- Mirrored image: `<your-namespace>/dhi-kubevirt-gpu-device-plugin:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start a kubevirt-gpu-device-plugin instance

The plugin runs as a DaemonSet on KubeVirt nodes. Before you deploy it, bind the node's GPUs to the `vfio-pci` driver
for passthrough, or create NVIDIA vGPU mediated devices on them. The
[upstream README](https://github.com/NVIDIA/kubevirt-gpu-device-plugin) describes the host preparation. KubeVirt also
needs the resources listed as `permittedHostDevices`, as described after the deployment steps. From KubeVirt v1.4 the
`GPU` feature gate is generally available and needs no configuration; older releases, such as v1.3, also need it
enabled.

The plugin takes no command-line flags or environment variables. It reads PCI devices from `/sys/bus/pci/devices` and
vGPUs from `/sys/bus/mdev/devices`, registers one resource per GPU model or vGPU type with the kubelet through sockets
in `/var/lib/kubelet/device-plugins`, and watches `/dev/vfio` for device health.

### Deploy as a DaemonSet

Run this standalone DaemonSet only on GPU nodes prepared as described above. If your cluster also has other nodes, add a
node selector for your prepared GPU nodes. If NVIDIA GPU Operator already runs the sandbox device plugin on a node, use
the Operator to switch that deployment to the DHI image. Running both plugins on the same node makes them compete for
the same kubelet sockets.

The kubelets on your nodes pull the image, so they need registry credentials of their own; your `docker login` doesn't
reach them. Create an image pull secret in the `kube-system` namespace:

```console
$ kubectl create secret docker-registry dhi-pull-secret \
  --namespace kube-system \
  --docker-server=dhi.io \
  --docker-username=<Docker username> \
  --docker-password=<Docker token>
```

If your nodes already have credentials for the registry configured in their container runtime, you can skip the secret
and drop `imagePullSecrets` from the manifest.

This manifest is the upstream one with the image replaced and the pull secret added. The image's default command starts
the plugin, so the container needs no `command` or `args`:

```yaml
apiVersion: apps/v1
kind: DaemonSet
metadata:
  name: nvidia-kubevirt-gpu-dp-daemonset
  namespace: kube-system
spec:
  selector:
    matchLabels:
      name: nvidia-kubevirt-gpu-dp-ds
  template:
    metadata:
      labels:
        name: nvidia-kubevirt-gpu-dp-ds
    spec:
      priorityClassName: system-node-critical
      imagePullSecrets:
        - name: dhi-pull-secret
      tolerations:
        - key: CriticalAddonsOnly
          operator: Exists
      containers:
        - name: nvidia-kubevirt-gpu-dp-ctr
          image: dhi.io/kubevirt-gpu-device-plugin:<tag>
          securityContext:
            runAsUser: 0
            allowPrivilegeEscalation: false
            capabilities:
              drop: ["ALL"]
          volumeMounts:
            - name: device-plugin
              mountPath: /var/lib/kubelet/device-plugins
            - name: vfio
              mountPath: /dev/vfio
      volumes:
        - name: device-plugin
          hostPath:
            path: /var/lib/kubelet/device-plugins
        - name: vfio
          hostPath:
            path: /dev/vfio
```

Save it as `nvidia-kubevirt-gpu-device-plugin.yaml`, apply it, and check that the GPU resources appear on the node:

```console
$ kubectl apply -f nvidia-kubevirt-gpu-device-plugin.yaml
$ kubectl get node <node-name> -o jsonpath='{.status.allocatable}'
```

Passthrough GPUs are named after the PCI device name, for example `nvidia.com/GA100_A100_PCIE_80GB` for an A100 PCIe
80GB (`10de:20b5`). vGPUs are named after the mediated device type, for example `nvidia.com/GRID_A100-4C`. Use these
names as the `resourceName` of the `permittedHostDevices` entries in the KubeVirt custom resource, with
`externalResourceProvider: true`. See the
[KubeVirt host devices documentation](https://kubevirt.io/user-guide/compute/host-devices/).

To see what a deployed plugin discovered, read the logs of its Pod on that node:

```console
$ kubectl get pods -n kube-system -l name=nvidia-kubevirt-gpu-dp-ds -o wide
$ kubectl logs -n kube-system <pod-name>
```

### Run on a single node with Docker

On a node where no other instance of this plugin runs, you can run it with Docker instead, with the same two host
directories mounted. Don't do this on a node where the DaemonSet runs: on startup the plugin removes and recreates the
`kubevirt-<resource>.sock` sockets in `/var/lib/kubelet/device-plugins`, replacing those of the running instance.

```console
$ docker run -d --name kubevirt-gpu-device-plugin \
  -v /var/lib/kubelet/device-plugins:/var/lib/kubelet/device-plugins \
  -v /dev/vfio:/dev/vfio \
  dhi.io/kubevirt-gpu-device-plugin:<tag>
$ docker logs kubevirt-gpu-device-plugin
```

The log lists the GPUs and vGPUs found, and prints
`Successfully registered with kubelet for resource: nvidia.com/<name>` for each passthrough GPU model. On a node with no
GPUs bound to `vfio-pci` and no vGPUs, the maps in the log are empty and the plugin waits.

## Non-hardened images vs. Docker Hardened Images

### Runs as root

Like the upstream image, every variant of this image runs as root (UID 0). The kubelet's
`/var/lib/kubelet/device-plugins` directory is owned by root, and the plugin creates its sockets there. Run as any other
user and the plugin logs `bind: permission denied` and keeps running without registering anything, so don't set
`runAsNonRoot: true` or a non-zero `runAsUser`. The plugin needs no capabilities, so you can keep dropping them all.

### No `shelless_ulimit` wrapper

The upstream image starts the plugin through NVIDIA's `/usr/bin/shelless_ulimit` wrapper, with the plugin as the default
command. The wrapper raises the soft open-files limit to the hard limit when the `ULIMIT_FLAG` environment variable is
set, and then runs its arguments as the program. This image has no entrypoint and runs
`/usr/bin/nvidia-kubevirt-gpu-device-plugin` as its default command, so:

- A command you pass to `docker run`, or container `args` in Kubernetes, replaces the plugin and runs as its own
  program, as it does with the upstream wrapper. Kubernetes `command` overrides behave the same way in both images. If
  your manifest sets `command` to call `shelless_ulimit`, remove it. `command: [nvidia-kubevirt-gpu-device-plugin]`,
  `/usr/bin/nvidia-kubevirt-gpu-device-plugin` and `/bin/nvidia-kubevirt-gpu-device-plugin` all still work.
- `ULIMIT_FLAG` has no effect. Without it, the plugin, in either image, raises its soft open-files limit to one below
  the hard limit, for example 524287 for a 524288 hard limit. The upstream wrapper raises the soft limit to the hard
  limit when you set `ULIMIT_FLAG=1`. To get the same result with this image, set the soft limit equal to the hard limit
  in the container runtime, for example by adding `--ulimit nofile=524288:524288` to the `docker run` command above, or
  in the container runtime configuration of your Kubernetes nodes. The plugin keeps a soft limit that already equals the
  hard limit.

### vGPU health reporting

The standalone examples support device discovery, registration, and file-based health checks on both Alpine and Debian.
Their mounts do not expose the host's NVIDIA Management Library (NVML) or the NVIDIA driver devices it needs for vGPU
error (XID) reporting.

For XID reporting, use a Debian variant and configure your container runtime to expose the host's NVIDIA driver devices
and NVML library (`libnvidia-ml.so.1`) to the plugin. Debian uses glibc, like the upstream image. Alpine uses musl and
cannot load the host's glibc NVML library. On Alpine, the plugin logs
`Failed to initialize NVML: could not load NVML library` for each vGPU type and does not report XID events.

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
