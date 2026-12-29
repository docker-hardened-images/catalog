## How to use this image

The standard examples use the public image. If you've mirrored the repository for your own use (for example, to your
Docker Hub namespace), update those commands to reference your mirror. FIPS deployments require an entitled mirror.

For example:

- Public image: `dhi.io/k8s-mig-manager:<tag>`
- Mirrored image: `<your-namespace>/dhi-k8s-mig-manager:<tag>`

To pull the public image, first authenticate with `docker login dhi.io`.

### What's included in this K8s MIG Manager image

This Docker Hardened K8s MIG Manager image includes:

- `nvidia-mig-manager` - the entry point. It watches the node's `nvidia.com/mig.config` label and reconfigures the
  node's GPUs to the selected MIG layout, pausing and restarting the GPU Operator operands around the change.
- `nvidia-mig-parted` - the declarative MIG partitioning CLI that applies, asserts and exports MIG configurations from a
  config file.
- `nvidia-ctk` - the NVIDIA Container Toolkit CLI, version 1.20.3. The manager runs it to regenerate CDI specs and
  device nodes when `CDI_ENABLED=true`.

The runtime image also includes `/bin/sh` (`dash`) and GNU coreutils such as `cat`, `sleep` and `chroot`, but no package
manager. The license texts, including the NVML header notice reproduced below, are under
`/usr/share/licenses/k8s-mig-manager-0/`.

### Root and privileged requirement

Unlike most Docker Hardened Images, this image runs as root (`0`) and its runtime variant includes a shell. Both match
the upstream image and are required by the way the GPU Operator runs it:

- The manager changes GPU MIG modes, calls `chroot` into the host's root filesystem to run `nvidia-smi` and, when
  enabled, `reboot`, and stops and restarts host GPU clients. The GPU Operator's `nvidia-mig-manager` DaemonSet runs it
  with `securityContext.privileged: true`, `hostPID` and `hostIPC`, and mounts the host's `/` at `/host` and `/sys`.
- The DaemonSet overrides the command with `/bin/sh -c /bin/entrypoint.sh` and mounts that script from a ConfigMap. The
  script waits for the driver validation, exports the variables it reads, and then runs `exec nvidia-mig-manager`.
- Without a custom configuration, the manager creates `/etc/nvidia-mig-manager/` at startup and writes the configuration
  it generates to `generated-config.yaml` there. The GPU Operator mounts no volume at that path, so it's written to the
  container's root filesystem. Keep that filesystem writable, or mount a writable volume at `/etc/nvidia-mig-manager` if
  you make the root filesystem read-only. With a read-only root filesystem and no such volume, the `mkdir` fails.

## Start a K8s MIG Manager image

The manager needs a Kubernetes node, its GPUs, and the host mounts that the GPU Operator supplies, so you don't run it
with `docker run`. To check the image and its version:

```bash
$ docker run --rm dhi.io/k8s-mig-manager:<tag> --version
nvidia-mig-manager version v0.15.2
commit: e5488456142d04d27bf32520ee8e88d2e07d49c3
```

Started without a node name, the manager exits with `invalid -n <node-name> flag: must not be empty string`.

### Deploy with the NVIDIA GPU Operator

The GPU Operator Helm chart builds the MIG manager image as `<migManager.repository>/<migManager.image>:<version>`.
Chart `v26.7.3` defaults to `nvcr.io/nvidia/cloud-native/k8s-mig-manager:v0.15.2`. Docker Hardened Images tags have no
`v` prefix, so set `migManager.version` to a tag such as `0.15.2-debian13`, not the chart's default.

The operator's pods, including `nvidia-mig-manager`, run privileged with `hostPID`, `hostIPC` and `hostPath` volumes. If
your cluster enforces Pod Security Admission, label the operator's namespace with the `privileged` level as the
[GPU Operator prerequisites](https://docs.nvidia.com/datacenter/cloud-native/gpu-operator/26.7/getting-started.html)
describe; the `baseline` and `restricted` levels reject these pods. Create a pull secret for `dhi.io` in the namespace,
then point the `migManager` values at the standard image:

```bash
$ helm repo add nvidia https://helm.ngc.nvidia.com/nvidia && helm repo update
$ kubectl create namespace gpu-operator
$ kubectl label --overwrite namespace gpu-operator pod-security.kubernetes.io/enforce=privileged
$ kubectl -n gpu-operator create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<token>
$ helm upgrade --install gpu-operator nvidia/gpu-operator --version v26.7.3 \
  --namespace gpu-operator \
  --set mig.strategy=mixed \
  --set migManager.repository=dhi.io \
  --set migManager.image=k8s-mig-manager \
  --set migManager.version=0.15.2-debian13 \
  --set 'migManager.imagePullSecrets[0]=dhi-pull-secret'
```

For a mirrored standard image, set `migManager.repository` to `<your-namespace>`, `migManager.image` to
`dhi-k8s-mig-manager`, and create and reference a pull secret for your registry. For FIPS, use the separate example
below. The operator runs the `nvidia-mig-manager` DaemonSet on MIG-capable GPU nodes. Check that it uses this image:

```bash
$ kubectl -n gpu-operator get daemonset nvidia-mig-manager \
  -o jsonpath='{.spec.template.spec.containers[?(@.name=="nvidia-mig-manager")].image}'
```

## Common K8s MIG Manager use cases

### Select a MIG layout for a node

Without a custom configuration, the manager generates one from the node's GPUs at startup, with layouts such as
`all-disabled`, `all-enabled`, `all-balanced` and `all-<profile>` (for example `all-1g.10gb`). It writes that file to
`/etc/nvidia-mig-manager/generated-config.yaml` and copies it to a `<node-name>-mig-config` ConfigMap owned by its pod.
If the manager discovers no MIG profiles, it uses the default configuration that the operator mounts from the
`default-mig-parted-config` ConfigMap at `/mig-parted-config/config-default.yaml` instead. A custom configuration,
described in the next section, replaces both.

Before selecting `all-balanced` on an existing GPU Operator installation, set `mig.strategy=mixed` in the Helm release
or ensure the ClusterPolicy already has `spec.mig.strategy: mixed`. The `all-balanced` layout can create multiple MIG
profile sizes, which the device plugin can only expose with the `mixed` strategy. See NVIDIA's
[mixed MIG strategy example](https://docs.nvidia.com/datacenter/cloud-native/gpu-operator/26.7/gpu-operator-mig.html#example-mixed-mig-strategy).

MIG Manager requires that no user workloads are running on the GPUs being configured, so stop those workloads or move
them to other nodes first. Then label the node with the layout name:

```bash
$ kubectl label node <node-name> nvidia.com/mig.config=all-balanced --overwrite
$ kubectl get node <node-name> -L nvidia.com/mig.config,nvidia.com/mig.config.state
```

The manager sets `nvidia.com/mig.config.state` to `pending` while it applies the layout, and then to `success` or
`failed`. A layout that isn't in the configuration goes straight to `failed`. When `WITH_REBOOT=true` and a MIG mode
change can't be applied without a reboot, the state becomes `rebooting` and the manager reboots the node.

### Validate and use a custom MIG configuration

Write the configuration in the `nvidia-mig-parted` format. The upstream
[example configuration](https://github.com/NVIDIA/mig-parted/blob/v0.15.2/examples/config.yaml) is a starting point.
Check that the file parses and contains the layout you plan to select. This check needs no GPU:

```bash
$ docker run --rm --entrypoint nvidia-mig-parted \
  -v "$PWD/config.yaml:/config.yaml:ro" \
  dhi.io/k8s-mig-manager:<tag> assert --valid-config -f /config.yaml -c all-balanced
Selected MIG configuration is valid
```

A missing layout fails with `selected mig-config not present`. Store the file under the `config.yaml` key of a ConfigMap
and point the chart at it:

```bash
$ kubectl -n gpu-operator create configmap custom-mig-parted-config --from-file=config.yaml
$ helm upgrade gpu-operator nvidia/gpu-operator --version v26.7.3 --namespace gpu-operator --reuse-values \
  --set migManager.config.name=custom-mig-parted-config
```

The operator then mounts this ConfigMap at `/mig-parted-config` and sets `CONFIG_FILE=/mig-parted-config/config.yaml`.
The manager uses that file and doesn't generate a configuration.

## Non-hardened images vs. Docker Hardened Images

- The entry point `nvidia-mig-manager`, the root user, the working directory `/app` and the `NVIDIA_DISABLE_REQUIRE`,
  `NVIDIA_VISIBLE_DEVICES`, `NVIDIA_MIG_CONFIG_DEVICES` and `NVIDIA_DRIVER_CAPABILITIES` variables are the same as in
  the upstream image.
- There is no BusyBox. Upstream puts BusyBox at `/busybox`, adds it to `PATH` and links `/usr/bin/sh` to it. In this
  image `/bin/sh` is `dash` with GNU coreutils, which runs the GPU Operator's entrypoint script unchanged. Tools such as
  `grep`, `sed`, `awk`, `find`, `ps`, `wget` and `vi` are not available. The `dev` variant adds `grep`, `sed`, `awk`,
  `find` and `apt-get` for interactive troubleshooting, but not `ps`, `wget` or `vi`.
- `nvidia-ctk` is NVIDIA Container Toolkit 1.20.3 and reports its version and commit. Upstream's build reports
  `version unknown`.
- `nvidia-mig-manager --version` and `nvidia-mig-parted --version` print `v0.15.2`. Upstream prints the short commit
  `e5488456`. The full commit line is the same.
- On nodes where the NVIDIA driver is installed on the host rather than by the GPU Operator, the operator sets
  `WITH_SHUTDOWN_HOST_GPU_CLIENTS=true`. The manager then copies `nvidia-mig-parted` to `/usr/local/nvidia/mig-manager/`
  on the host and runs it there with `chroot`. This binary needs glibc 2.34 or later on the host, such as RHEL 9, Ubuntu
  22.04 or Debian 12. Upstream's binary also runs on older hosts such as RHEL 8. Nodes where the GPU Operator installs
  the driver are not affected.
- Upstream sets `SSL_CERT_FILE`, `OPENSSL_CONF`, `OPENSSL_MODULES` and `LD_LIBRARY_PATH=/lib/distroless/` from its base
  image. The FIPS variants set the first three for their OpenSSL FIPS provider. The other variants don't set them and
  don't need them by default: the CA bundle is at `/etc/ssl/certs/ca-certificates.crt`, the first path Go checks,
  `/lib/distroless/` doesn't exist in either image, and NVML is loaded from the driver that the NVIDIA container runtime
  injects. A value that you set yourself still applies. For example, the dynamic loader searches an `LD_LIBRARY_PATH`
  that you pass to the container.

## FIPS workload scope

To deploy the FIPS variant with the GPU Operator, you must mirror the image using your Docker Hardened Images
entitlement. Create a pull secret for the mirror in the `gpu-operator` namespace. Use this command in place of the
standard Helm command above, replacing `<mirror-repository>` with the mirror's registry and namespace (for example,
`docker.io/<your-namespace>`) and `<mirror-pull-secret>` with that secret's name. Changing only the tag leaves the chart
pointing at `dhi.io` with the public registry's pull secret.

```bash
$ helm upgrade --install gpu-operator nvidia/gpu-operator --version v26.7.3 \
  --namespace gpu-operator \
  --set mig.strategy=mixed \
  --set-string 'migManager.repository=<mirror-repository>' \
  --set-string migManager.image=dhi-k8s-mig-manager \
  --set-string migManager.version=0.15.2-debian13-fips \
  --set-string 'migManager.imagePullSecrets[0]=<mirror-pull-secret>'
```

The manager, `nvidia-mig-parted` and `nvidia-ctk` use the Go FIPS module in its default FIPS mode, and OpenSSL loads its
FIPS provider. The manager's Kubernetes API client negotiates FIPS-approved TLS cipher suites such as AES-GCM. It cannot
connect to an API server that offers only ChaCha20-Poly1305.

The FIPS workload includes the manager's CDI workflow (`CDI_ENABLED=true`), which uses `nvidia-ctk` to regenerate CDI
specs and device nodes. The shipped legacy OCI `prestart` hook (`nvidia-container-runtime-hook`) is outside this scope:
it can invoke `nvidia-container-cli`, which loads a non-FIPS build of `libnvidia-container`. Do not use the legacy hook
path for workloads that require FIPS.

The `fips-dev` variant's APT sources do not include the authenticated repository for the installed `-fips` packages, so
`apt-get` in that variant cannot reinstall or upgrade them.

## Third-party notices

The NVML API header compiled into the NVML Go bindings requires its Disclaimer and U.S. Government End Users Notice in
user documentation. The image ships the notice at
`/usr/share/licenses/k8s-mig-manager-0/third_party/github.com/NVIDIA/go-nvml/NVML-HEADER-NOTICE`:

```text
/*** NVML VERSION: 13.4.92 ***/
/*
 * Copyright 1993-2026 NVIDIA Corporation.  All rights reserved.
 *
 * NOTICE TO USER:
 *
 * This source code is subject to NVIDIA ownership rights under U.S. and
 * international Copyright laws.  Users and possessors of this source code
 * are hereby granted a nonexclusive, royalty-free license to use this code
 * in individual and commercial software.
 *
 * NVIDIA MAKES NO REPRESENTATION ABOUT THE SUITABILITY OF THIS SOURCE
 * CODE FOR ANY PURPOSE.  IT IS PROVIDED "AS IS" WITHOUT EXPRESS OR
 * IMPLIED WARRANTY OF ANY KIND.  NVIDIA DISCLAIMS ALL WARRANTIES WITH
 * REGARD TO THIS SOURCE CODE, INCLUDING ALL IMPLIED WARRANTIES OF
 * MERCHANTABILITY, NONINFRINGEMENT, AND FITNESS FOR A PARTICULAR PURPOSE.
 * IN NO EVENT SHALL NVIDIA BE LIABLE FOR ANY SPECIAL, INDIRECT, INCIDENTAL,
 * OR CONSEQUENTIAL DAMAGES, OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS
 * OF USE, DATA OR PROFITS,  WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE
 * OR OTHER TORTIOUS ACTION,  ARISING OUT OF OR IN CONNECTION WITH THE USE
 * OR PERFORMANCE OF THIS SOURCE CODE.
 *
 * U.S. Government End Users.   This source code is a "commercial item" as
 * that term is defined at  48 C.F.R. 2.101 (OCT 1995), consisting  of
 * "commercial computer  software"  and "commercial computer software
 * documentation" as such terms are  used in 48 C.F.R. 12.212 (SEPT 1995)
 * and is provided to the U.S. Government only as a commercial end item.
 * Consistent with 48 C.F.R.12.212 and 48 C.F.R. 227.7202-1 through
 * 227.7202-4 (JUNE 1995), all U.S. Government End Users acquire the
 * source code with only those rights set forth herein.
 *
 * Any use of this source code in individual and commercial software must
 * include, in the user documentation and internal comments to the code,
 * the above Disclaimer and U.S. Government End Users Notice.
 */
```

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
