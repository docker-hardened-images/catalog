## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/prow-entrypoint:<tag>`
- Mirrored image: `<your-namespace>/dhi-prow-entrypoint:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

Entrypoint is the Prow pod utility that wraps a job's test command. Prow runs this image as the `place-entrypoint` init
container of every decorated job pod, with the single argument `--copy-mode-only`. The init container copies the
entrypoint binary to `/tools/entrypoint` on a shared `emptyDir` volume and exits. Prow then replaces the command of each
test container with `/tools/entrypoint`, and passes the original command and the job's settings in the
`ENTRYPOINT_OPTIONS` environment variable. Configuration is documented upstream at
https://docs.prow.k8s.io/docs/components/pod-utilities/entrypoint/. This image is the hardened stand-in for
`us-docker.pkg.dev/k8s-infra-prow/images/entrypoint`.

Upstream publishes no releases. It builds commits to Prow's main branch and tags the image `v<YYYYMMDD>-<commit>`. This
image is versioned by the date of the upstream commit, as `YYYY.MM.DD`, and the `YYYY.MM` and `YYYY` tags follow the
newest build. Debian 13 tags have no distribution suffix or end in a suffix such as `-debian13` or `-debian`, and Alpine
3.24 tags end in a suffix such as `-alpine3.24` or `-alpine`. Variants add `-dev`, `-fips`, or `-fips-dev` at the end of
the tag. Images are published for `linux/amd64` and `linux/arm64`. The copied binary is statically linked, so it runs in
job images of any distribution on the same architecture, whichever tag you choose.

## Start a Prow Entrypoint image

The entrypoint is `/ko-app/entrypoint`, the same path as in the upstream image, and the image sets no command. Runtime
tags, including `-fips` tags, run as uid and gid 65532 and contain no shell. `-dev` tags run as root and include a shell
and a package manager.

### Show the available flags

Entrypoint has no version flag. To list its flags, run:

```bash
docker run --rm dhi.io/prow-entrypoint:<tag> --help
```

### Copy the binary into a volume

This is what Prow's `place-entrypoint` init container does. Create a volume and run copy mode:

```bash
docker volume create prow-tools
docker run --rm -v prow-tools:/tools dhi.io/prow-entrypoint:<tag> --copy-mode-only
```

The container logs `src is /ko-app/entrypoint` and exits with code 0. The volume now holds `/tools/entrypoint`, mode
`0755`. Use `--copy-destination` to write the binary to another path.

### Wrap a command

In the job's test container, `/tools/entrypoint` reads its settings from `ENTRYPOINT_OPTIONS`. The following example
runs the copied binary in `dhi.io/busybox:1` as your own user, and writes the results to a `logs` directory on the host:

```bash
mkdir -p logs
docker run --rm --user "$(id -u):$(id -g)" \
  -v prow-tools:/tools -v "$PWD/logs:/logs" \
  --entrypoint /tools/entrypoint \
  -e ENTRYPOINT_OPTIONS='{"args":["sh","-c","echo running tests; exit 3"],"process_log":"/logs/process-log.txt","marker_file":"/logs/marker-file.txt"}' \
  dhi.io/busybox:1
echo "exit code: $?"
```

Entrypoint prints the command's output, `running tests`, and exits with the command's exit code, 3. It also writes the
output to `logs/process-log.txt` and the exit code to `logs/marker-file.txt`. Prow's `sidecar` utility reads these files
and uploads them.

The main fields of `ENTRYPOINT_OPTIONS` are:

| Field             | Description                                                                                           |
| ----------------- | ----------------------------------------------------------------------------------------------------- |
| `args`            | The command and its arguments. Required.                                                              |
| `process_log`     | File that receives the command's output and entrypoint's own log messages. Required.                  |
| `marker_file`     | File that receives the exit code when the command ends. Required.                                     |
| `timeout`         | Nanoseconds before entrypoint sends `SIGINT` to the command. Defaults to two hours.                   |
| `grace_period`    | Nanoseconds after `SIGINT` before entrypoint sends `SIGKILL`. Defaults to 15 seconds.                 |
| `artifact_dir`    | Directory that entrypoint creates before it starts the command.                                       |
| `previous_marker` | Marker file of an earlier step. Entrypoint waits for it and runs the command only if it contains `0`. |
| `always_zero`     | Exit with code 0, whatever exit code is written to the marker file.                                   |

When a previous marker holds a non-zero code, entrypoint doesn't run the command and writes `1130` to its own marker
file. With the default settings (`propagate_error_code` unset), the exit code is `127` when the command can't start or
exceeds its timeout. When entrypoint receives `SIGINT` or `SIGTERM` while the command is running, it passes the signal
on to the command and the exit code is `130`. A signal that arrives before the command starts, for example while
entrypoint waits for a previous marker, gives `127`. For the other options and exit-code settings, see the upstream
documentation linked above. If `ENTRYPOINT_OPTIONS` isn't set, entrypoint reads its settings from the flags that
`--help` lists, followed by the command. Flags take durations such as `5s`, and `previous_marker` and `always_zero` have
no flag.

### Set a timeout

`timeout` and `grace_period` are integers in nanoseconds. A string such as `"5s"` is rejected: entrypoint exits with
code 1 and logs `json: cannot unmarshal string into Go struct field Options.timeout of type time.Duration`. The
following command stops `sleep 60` after 5 seconds and allows a 2-second grace period:

```bash
docker run --rm --user "$(id -u):$(id -g)" \
  -v prow-tools:/tools -v "$PWD/logs:/logs" \
  --entrypoint /tools/entrypoint \
  -e ENTRYPOINT_OPTIONS='{"args":["sleep","60"],"process_log":"/logs/process-log.txt","marker_file":"/logs/marker-file.txt","timeout":5000000000,"grace_period":2000000000}' \
  dhi.io/busybox:1
echo "exit code: $?"
```

Entrypoint logs `Process did not finish before 5s timeout` and exits with code 127. In Prow you don't write these values
yourself: Prow converts the `timeout` and `grace_period` of the job's `decoration_config`, which take duration strings
such as `2h`, into nanoseconds.

## Common Prow Entrypoint use cases

### Use this image in Prow

Set `utility_images.entrypoint` in Prow's `config.yaml`. Keep your current images for the other pod utilities.

```yaml
plank:
  default_decoration_config_entries:
    - config:
        utility_images:
          clonerefs: <clonerefs-image>
          initupload: <initupload-image>
          entrypoint: dhi.io/prow-entrypoint:<tag>
          sidecar: <sidecar-image>
```

To change only some jobs, set the same field in the job's `decoration_config`. Fields that the job leaves empty come
from `default_decoration_config_entries`.

```yaml
decoration_config:
  utility_images:
    entrypoint: dhi.io/prow-entrypoint:<tag>
```

Job pods pull the image with the pod's image pull secrets. Add a pull secret for `dhi.io` to the job's
`spec.imagePullSecrets`, or to the service account that the job pods run as. As with the upstream image, each decorated
test container must set `command`; entrypoint runs `command` followed by `args`.

### Run as a different user

Runtime and `-fips` tags run as uid and gid 65532. The user is numeric, so it satisfies `runAsNonRoot: true`. Prow
mounts the `tools` volume as a fresh `emptyDir`, which every user can write to, so the copy succeeds as any user without
any change to your configuration. The copied binary has mode `0755`, so test containers can run it as any user.

Three `decoration_config` fields set the pod's security context, each only when the job's own pod spec doesn't set that
field. They apply to every container in the pod that doesn't set its own value, including the `place-entrypoint` init
container:

- `run_as_user` sets `runAsUser`, the uid. It is the only one of the three that replaces the image's user.
- `run_as_group` sets `runAsGroup`, the primary gid.
- `fs_group` sets `fsGroup`, a supplementary group. On volume types that support ownership management, Kubernetes also
  gives that group ownership of the volume. It doesn't do that for every type, `hostPath` included.

If you need root in the init container, set `utility_images.entrypoint` to a `-dev` tag, or set `run_as_user: 0`. A
`-dev` tag runs as root only when nothing in the pod sets another uid, and a `runAsNonRoot: true` policy rejects it.

If you mount your own volume at `/tools` instead of a fresh `emptyDir`, the init container's user must be able to write
to it. A volume owned by root with mode `0755` fails with `permission denied` for a nonroot user. If the mount is
writable by the primary group, set both `run_as_user` and `run_as_group` in the job's `decoration_config`: the container
runtime can reject `runAsGroup` without `runAsUser` before Entrypoint starts. For example, if the job is meant to run as
uid 1000 and the mount has group 2000 and mode `0775`, use:

```yaml
decoration_config:
  run_as_user: 1000
  run_as_group: 2000
```

Keep the job's intended UID when adapting the example. For supplementary group access without changing the primary
group, set `fs_group` (or `fsGroup` in the pod spec) on volume types that support it.

### Debug with a dev tag

`-dev` tags run as root and include `bash`, `coreutils`, `findutils`, and the distribution's package manager (`apt` on
Debian, `apk` on Alpine). The entrypoint is the same, so override it to get a shell:

```bash
docker run --rm --entrypoint bash dhi.io/prow-entrypoint:<tag>-dev -c '/ko-app/entrypoint --copy-mode-only && ls -l /tools'
```

## Non-hardened images vs. Docker Hardened Images

### User and the `/tools` directory

The upstream image runs as root and has no `/tools` directory; copy mode creates it. This image runs as uid 65532 and
ships `/tools` owned by uid and gid 65532 with mode `0755`. Copy mode therefore works with no volume mounted, and into a
new Docker named volume, which Docker creates with the ownership of the image's directory. The mode is `0755`, not
`0770`, so that a container running as another user can reach `/tools/entrypoint`. A Kubernetes `emptyDir` mounted at
`/tools` replaces the directory and works the same way.

### Image contents

Runtime tags contain no shell, `git` or busybox; the upstream image is built on a ko base image that includes busybox
and `git`. Entrypoint doesn't use any program from its own image: in the test container it runs the job's command with
the tools of the job's image. The image doesn't set the ko metadata variables `IMAGE` and `KO_DATA_PATH`, doesn't add
`/ko-app` to `PATH`, and has no `/var/run/ko` directory. Entrypoint reads none of them.

### Tags

Upstream also publishes `latest`, `latest-root` and `ko-*` tags. This image has no equivalent tags. To run as root, use
a `-dev` tag or set the user to 0.

### Platforms

Upstream publishes `linux/amd64`, `linux/arm64`, `linux/ppc64le`, `linux/s390x` and `linux/riscv64` images. This image
is published for `linux/amd64` and `linux/arm64` only. Jobs that run on `ppc64le`, `s390x` or `riscv64` nodes can't use
this image as their entrypoint utility image.

### FIPS variants

In `-fips` tags, entrypoint is built with the Go Cryptographic Module, which is validated under FIPS 140-3. The module
is compiled into the binary, so the copy at `/tools/entrypoint` takes it into the job's test container, whatever the job
image is. The OpenSSL FIPS provider in `-fips` images is for operating system tools in this image only. It isn't copied
to `/tools`, and entrypoint doesn't use OpenSSL. The job's own command uses the cryptography of the job image. To use a
FIPS build in Prow, set `utility_images.entrypoint` to `dhi.io/prow-entrypoint:<tag>-fips`.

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
