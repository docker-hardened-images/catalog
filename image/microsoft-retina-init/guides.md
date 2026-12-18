## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/microsoft-retina-init:<tag>`
- Mirrored image: `<your-namespace>/dhi-microsoft-retina-init:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## What this image does

This image is the init container of [Microsoft Retina](https://retina.sh), an eBPF-based network observability platform
for Kubernetes. It replaces `ghcr.io/microsoft/retina/retina-init:v1.3.3`. It is not a standalone workload: the Retina
agent DaemonSet runs it once on each node, and it exits before the agent container starts. It does the following:

- Mounts the BPF filesystem at `/sys/fs/bpf`.
- Creates and pins the BPF maps that the agent uses, `retina_filter` and `retina_conntrack`. The `filterMapMaxEntries`
  setting of the Retina configuration sizes `retina_filter` (255 entries by default).
- Generates `/tmp/retina/include/vmlinux.h` from the node's kernel BTF, `/sys/kernel/btf/vmlinux`, with `bpftool`. On a
  node without BTF, it logs `failed to prepare runtime vmlinux.h in init container, falling back to static headers` and
  still exits with status 0. The agent then uses its built-in headers.

It reads the Retina configuration file named by `--config`, which defaults to `/retina/config/config.yaml`. In the
upstream Helm chart, that file comes from the `retina-config` ConfigMap.

## Run the init container with Docker

The container must run privileged and needs a Retina configuration file. To try it on a Linux host, create a minimal
configuration and run the image:

```bash
$ mkdir config
$ printf 'enableTelemetry: false\nlogLevel: info\n' > config/config.yaml
$ docker run --rm --privileged \
  -v "$PWD/config:/retina/config:ro" \
  dhi.io/microsoft-retina-init:1.3.3-debian13 \
  --config /retina/config/config.yaml
```

The container logs `BPF filesystem mounted successfully`, `Filter map initialized successfully`, and
`Conntrack map initialized successfully`, then exits with status 0. In this example, the BPF filesystem and the pinned
maps exist only in the container's own mount namespace and disappear with it. On a cluster node, the Helm chart mounts
the host's `/sys/fs/bpf` so that the agent finds the maps.

The container exits with status 1 in these cases:

- It runs without privilege: `failed to mount BPF filesystem: operation not permitted`.
- It runs as a user other than root, even with privilege.
- The configuration file is missing: `failed to get config`.

Every variant of this image, including the runtime variants, runs as root (uid 0), as the upstream image does. Mounting
the BPF filesystem and pinning maps need both uid 0 and a privileged container.

## Deploy with the upstream Retina Helm chart

The upstream chart, `oci://ghcr.io/microsoft/retina/charts/retina`, builds the init container's image reference by
joining `image.initRepository` and `image.tag`. The agent container uses the same `image.tag`.

The chart version does not select the image tag. The chart's `values.yaml` sets `image.tag` to `v0.0.2`, even in chart
`v1.3.3`, so always set `image.tag=v1.3.3` explicitly. Because the init container shares that tag, it needs a copy of
this image tagged `v1.3.3`. This image has tags such as `1.3.3-debian13` and no `v1.3.3` tag, so pointing
`image.initRepository` at `dhi.io/microsoft-retina-init` would reference `dhi.io/microsoft-retina-init:v1.3.3`, which
does not exist.

Before you install, check that your Linux nodes meet the chart's requirements:

- Pods in the release namespace may run privileged containers, for example because its Pod Security level is
  `privileged`.
- `/sys/fs/bpf` on each node is a BPF filesystem on a shared mount. The chart mounts it into the init container with
  `mountPropagation: Bidirectional`, and the container fails to start if the mount is private, with
  `path "/sys/fs/bpf" is mounted on "/sys" but it is not a shared mount`.

Check the mount on a node:

```bash
$ findmnt -o TARGET,FSTYPE,PROPAGATION /sys/fs/bpf
TARGET      FSTYPE PROPAGATION
/sys/fs/bpf bpf    shared
```

If the output differs, fix the node as root according to what the command printed, then make the same change in your
node provisioning so that it persists across reboots:

- `bpf` with a propagation other than `shared`: the BPF filesystem is already mounted. Make that mount shared in place.
  Do not mount another BPF filesystem over it, because the new mount hides the maps that other node workloads have
  pinned there.

  ```bash
  $ mount --make-shared /sys/fs/bpf
  ```

- Nothing: no filesystem is mounted at `/sys/fs/bpf`. Mount the BPF filesystem, then make it shared.

  ```bash
  $ mount -t bpf bpf /sys/fs/bpf
  $ mount --make-shared /sys/fs/bpf
  ```

- Any filesystem type other than `bpf`: do not mount over it. Find out what mounted it before you change the node.

Copy the image to a registry that your nodes can pull from, under the agent's tag. Copy the same Retina version that the
agent runs. `docker buildx imagetools create` copies every platform of the image:

```bash
$ docker buildx imagetools create \
  --tag <your-namespace>/dhi-microsoft-retina-init:v1.3.3 \
  dhi.io/microsoft-retina-init:1.3.3-debian13
```

Then install the chart with the copy as the init container repository, and set `image.tag` to the agent's version:

```bash
$ helm install retina oci://ghcr.io/microsoft/retina/charts/retina \
  --version v1.3.3 \
  --namespace kube-system \
  --set image.tag=v1.3.3 \
  --set image.initRepository=<your-namespace>/dhi-microsoft-retina-init
```

The chart already runs the init container the way this image needs, so keep its init container settings:

- The init container runs with `privileged: true`, and the chart sets no `runAsUser`, so the image's uid 0 applies. If a
  cluster policy sets `runAsNonRoot: true` or a non-zero `runAsUser` on the pod, exempt this init container.
- `/sys/fs/bpf` is mounted from the host with `mountPropagation: Bidirectional`, so the BPF filesystem and the pinned
  maps outlive the init container and are visible to the agent.
- `/retina/config` is mounted from the `retina-config` ConfigMap.
- `/tmp` is an `emptyDir` volume that the agent container also mounts. The agent reads `vmlinux.h` from it.

If your registry requires credentials, create a `docker-registry` secret in the `kube-system` namespace and add
`--set 'imagePullSecrets[0].name=<secret-name>'` to the install command. The chart adds the secret to the agent pod,
which pulls both images.

## Choose a variant

To deploy another variant, use its tag as the source of the copy. Tags without a distro, such as `1.3.3`, are the Debian
13 images.

| Variant  | Debian 13 tag             | Alpine 3.24 tag             |
| :------- | :------------------------ | :-------------------------- |
| Runtime  | `1.3.3-debian13`          | `1.3.3-alpine3.24`          |
| Dev      | `1.3.3-debian13-dev`      | `1.3.3-alpine3.24-dev`      |
| FIPS     | `1.3.3-debian13-fips`     | `1.3.3-alpine3.24-fips`     |
| FIPS dev | `1.3.3-debian13-fips-dev` | `1.3.3-alpine3.24-fips-dev` |

The runtime variants contain no shell and no package manager, as the upstream image does. The dev variants add a shell
and a package manager (`apk` on Alpine, `apt-get` on Debian), and their `initretina` binary keeps its debug information.
Use them to inspect a node's BPF filesystem or BTF, not as the init container in production.

The Alpine runtime and dev variants are much larger than the other variants, because their `bpftool` package brings in
LLVM and Python.

### FIPS variants

The FIPS claim of the `-fips` and `-fips-dev` variants covers the following:

- `initretina` is built with the Go FIPS 140-3 cryptographic module, selected at build time. Its init path performs no
  cryptographic operation: telemetry is compiled out, and it opens no TLS connection.
- The OpenSSL FIPS provider is active by default. `OPENSSL_CONF` is `/usr/lib/ssl/openssl.cnf` on Debian and
  `/etc/ssl/openssl.cnf.fips` on Alpine. That configuration activates only the default and FIPS providers and selects
  FIPS implementations by default, so `openssl dgst -md5` fails with `unsupported`.
- `bpftool` is built without signing support. Program signing (`-S`), its only cryptographic feature, fails with
  `bpftool was built without signing support`. The `btf dump` command that `initretina` uses works.

The following ship in the FIPS variants but are outside the FIPS claim:

- All FIPS variants: the OpenSSL engines and the OpenSSL legacy provider module (`legacy.so`). The shipped configuration
  does not load them.
- Alpine `-fips-dev`: the BusyBox checksum and password-hashing applets (`md5sum`, `sha1sum`, `sha256sum`, `sha512sum`,
  `sha3sum`, `cryptpw`, and `mkpasswd`), which use BusyBox's own implementations rather than OpenSSL, and `c_rehash`.
- Debian `-fips-dev`: the coreutils checksum tools (`md5sum`, `sha1sum`, `sha224sum`, `sha256sum`, `sha384sum`,
  `sha512sum`, and `cksum`), the `gpgv` and libgcrypt verification of apt archive signatures, and `crypt()` password
  hashing through `libcrypt1`, which Perl and the PAM modules use.

To list the active OpenSSL providers of a FIPS variant, run:

```bash
$ docker run --rm --entrypoint openssl dhi.io/microsoft-retina-init:1.3.3-debian13-fips list -providers
```

The output lists `OpenSSL Default Provider` and `OpenSSL FIPS Provider`, both with `status: active`.

## Non-hardened images vs. Docker Hardened Images

The entry point (`./retina/initretina`), the working directory (`/`), and the root user match the upstream image. The
following differences can affect you:

- `bpftool` is installed at `/usr/sbin/bpftool`. `/usr/bin/bpftool` and `/bin/bpftool` link to it, so the upstream paths
  still work:

  ```bash
  $ docker run --rm --entrypoint /usr/bin/bpftool dhi.io/microsoft-retina-init:1.3.3-debian13 version
  ```

- The upstream image ships `bpftool` v7.3.0 built with libbfd. The Alpine runtime and dev variants ship v7.8.0 built
  with LLVM. The Debian variants and the Alpine FIPS variants ship v7.8.1 without LLVM or libbfd, so
  `bpftool prog dump jited` fails with `No JIT disassembly support` in them.

- `initretina` is a statically linked binary at `/usr/bin/initretina`, and `/retina/initretina` links to it. The
  upstream binary is dynamically linked.

- Telemetry is compiled out, as in the upstream image, so `enableTelemetry: true` has no effect.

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
