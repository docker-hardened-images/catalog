## How to use this image

The standard examples use the public image. If you've mirrored the repository for your own use (for example, to your
Docker Hub namespace), update your commands to reference the mirrored image instead. The FIPS Helm example requires an
entitled mirror.

For example:

- Public image: `dhi.io/security-profiles-operator:<tag>`
- Mirrored image: `<your-namespace>/dhi-security-profiles-operator:<tag>`

For local pulls from the public registry, first authenticate with `docker login dhi.io`.

### What's included in this Security Profiles Operator image

This Docker Hardened Security Profiles Operator image includes:

- `security-profiles-operator` - the entry point. Its first argument selects the role: `manager`, `webhook`, `daemon`,
  `non-root-enabler`, `log-enricher`, `json-enricher` or `bpf-recorder`. The manager deploys the webhook and the `spod`
  daemon with its own image, so one image runs the whole operator.
- `spoc` - the Security Profiles Operator CLI. It records, runs, converts, merges, pushes and pulls seccomp and AppArmor
  profiles.

Both binaries are at the same paths as in the upstream image, `/security-profiles-operator` and `/spoc`.
`/security-profiles-operator` is a regular file, a copy of `/usr/bin/security-profiles-operator`, and `/spoc` links to
`/usr/bin/spoc`.

## Start a Security Profiles Operator image

The operator roles need a Kubernetes cluster, so you don't run them with `docker run`. Run the image without arguments
to list the roles, or check its version:

```bash
$ docker run --rm dhi.io/security-profiles-operator:<tag> version
Version:        1.1.3
GitCommit:      unknown
GitCommitDate:  unknown
GitTreeState:   unknown
BuildDate:      1980-01-01T00:00:00Z
GoVersion:      go1.27.5
Compiler:       gc
Platform:       linux/amd64
Libseccomp:     2.6.0
Libbpf:         v1.5
BuildTags:      netgo,osusergo,seccomp,apparmor
...
```

### Install the operator with Helm

The
[operator](https://github.com/kubernetes-sigs/security-profiles-operator/blob/v1.1.3/doc/installation.md#requirements)
requires Kubernetes 1.30 or later. This Helm setup also needs cert-manager for webhook and metrics certificates. The
[cert-manager support matrix](https://cert-manager.io/docs/releases/#currently-supported-releases) lists cert-manager
1.21 for Kubernetes 1.33–1.36 and 1.22 for Kubernetes 1.34–1.38. Kubernetes 1.30–1.32 meet the operator's minimum, but
the matrix lists no currently maintained cert-manager release for them. Upgrade to a Kubernetes version covered by the
matrix before following this setup on those clusters.

Install the [`cmctl` CLI](https://cert-manager.io/docs/reference/cmctl/#installation) on the machine where you run
`kubectl` and Helm. This example installs cert-manager v1.22.0. If your cluster needs a different supported release,
substitute its version in the URL. If cert-manager is already installed, run the API check without reapplying the
manifest. Deployment availability alone doesn't mean the webhook serves requests; continue to Helm only after
`cmctl check api` succeeds:

```bash
$ kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/v1.22.0/cert-manager.yaml
$ kubectl --namespace cert-manager wait --for condition=available deployment --all --timeout=300s
$ cmctl check api --wait=2m
```

The `spod` daemon Pods mount host paths and start a root init container with added capabilities, so their namespace
needs the `privileged` Pod Security level. Create and label the namespace, then choose one of the Helm installs below.
Both use upstream chart `1.1.3`. Update the chart and image tag together. Don't use a `dev` tag: the chart sets
`runAsNonRoot: true`, and Kubernetes refuses to start the `dev` variants because they run as root.

```bash
$ kubectl create namespace security-profiles-operator
$ kubectl label namespace security-profiles-operator \
  pod-security.kubernetes.io/audit=privileged \
  pod-security.kubernetes.io/enforce=privileged \
  pod-security.kubernetes.io/warn=privileged \
  --overwrite=true
```

For the standard runtime, set `DHI_USERNAME` and `DHI_TOKEN` to your `dhi.io` credentials, then create a pull secret and
install the chart:

```bash
$ kubectl -n security-profiles-operator create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io --docker-username="$DHI_USERNAME" --docker-password="$DHI_TOKEN"
$ helm install security-profiles-operator --namespace security-profiles-operator \
  --set spoImage.registry=dhi.io \
  --set spoImage.repository=security-profiles-operator \
  --set-string spoImage.tag=1.1.3-debian13 \
  --set 'imagePullSecrets[0].name=dhi-pull-secret' \
  https://github.com/kubernetes-sigs/security-profiles-operator/releases/download/v1.1.3/security-profiles-operator-1.1.3.tgz
```

For the FIPS runtime,
[mirror the repository with a subscription that includes FIPS](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant).
Replace the example registry and repository below with your mirror's host and repository path, and set `MIRROR_USERNAME`
and `MIRROR_TOKEN` to credentials with pull access to that repository:

```bash
$ MIRROR_REGISTRY=registry.example.com
$ MIRROR_REPOSITORY=your-namespace/dhi-security-profiles-operator
$ kubectl -n security-profiles-operator create secret docker-registry dhi-fips-pull-secret \
  --docker-server="$MIRROR_REGISTRY" --docker-username="$MIRROR_USERNAME" --docker-password="$MIRROR_TOKEN"
$ helm install security-profiles-operator --namespace security-profiles-operator \
  --set-string spoImage.registry="$MIRROR_REGISTRY" \
  --set-string spoImage.repository="$MIRROR_REPOSITORY" \
  --set-string spoImage.tag=1.1.3-debian13-fips \
  --set 'imagePullSecrets[0].name=dhi-fips-pull-secret' \
  https://github.com/kubernetes-sigs/security-profiles-operator/releases/download/v1.1.3/security-profiles-operator-1.1.3.tgz
```

The chart passes the pull secret to the operator Deployment, and the operator passes it to the webhook and the `spod`
daemon. Wait until the daemon runs on every node and the `spod` reports `Running`:

```bash
$ kubectl -n security-profiles-operator wait --for=jsonpath='{.status.state}'=Running spod/spod --timeout=300s
securityprofilesoperatordaemon.security-profiles-operator.x-k8s.io/spod condition met
$ kubectl -n security-profiles-operator get spod spod
NAME   STATE     READY   AGE
spod   Running   True    62s
```

## Common Security Profiles Operator use cases

### Convert a seccomp profile with spoc

`spoc convert` turns a `SeccompProfile` resource into the raw seccomp JSON that container runtimes read. Save this
profile, which blocks the `mkdir` and `mkdirat` system calls, as `profile.yaml`:

```yaml
apiVersion: security-profiles-operator.x-k8s.io/v1
kind: SeccompProfile
metadata:
  name: deny-mkdir
spec:
  defaultAction: SCMP_ACT_ALLOW
  syscalls:
    - action: SCMP_ACT_ERRNO
      names:
        - mkdir
        - mkdirat
```

Then convert it. The image runs as UID `65532`, so run it as your own user to write the output file into the mounted
directory:

```bash
$ docker run --rm --entrypoint /spoc --user "$(id -u):$(id -g)" \
  -v "$PWD:/work" -w /work \
  dhi.io/security-profiles-operator:<tag> convert -o deny-mkdir.json profile.yaml
```

Without `-o`, `spoc convert` writes the profile to standard output. Docker can apply the converted profile directly:

```bash
$ docker run --rm --security-opt seccomp=deny-mkdir.json dhi.io/busybox:1 mkdir /tmp/test
mkdir: can't create directory '/tmp/test': Operation not permitted
```

The `dev` variants include GNU coreutils, so `spoc run` can also try the profile on a command inside the image. Use a
`dev` tag, such as `1-dev`:

```bash
$ docker run --rm --entrypoint /spoc -v "$PWD/profile.yaml:/profile.yaml:ro" \
  dhi.io/security-profiles-operator:<tag> run -p /profile.yaml mkdir /tmp/test
...
mkdir: cannot create directory '/tmp/test': Operation not permitted
... Command failed: wait for command: exit status 1
```

### Enforce a seccomp profile on a Pod

With the operator installed, apply the same `profile.yaml`. `SeccompProfile` is cluster-scoped, and the operator writes
it to the kubelet's seccomp directory on every node. Wait until it's `Installed` before a workload uses it:

```bash
$ kubectl apply -f profile.yaml
$ kubectl wait --for=jsonpath='{.status.status}'=Installed seccompprofile/deny-mkdir --timeout=120s
seccompprofile.security-profiles-operator.x-k8s.io/deny-mkdir condition met
$ kubectl get seccompprofile deny-mkdir -o jsonpath='{.status.localhostProfile}'
operator/deny-mkdir.json
```

Reference that path as a `Localhost` profile in a workload. This Pod runs `mkdir` from `dhi.io/busybox:1`, so create a
`dhi-pull-secret` for `dhi.io` in its namespace as well:

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: mkdir-test
spec:
  restartPolicy: Never
  imagePullSecrets:
    - name: dhi-pull-secret
  securityContext:
    seccompProfile:
      type: Localhost
      localhostProfile: operator/deny-mkdir.json
  containers:
    - name: busybox
      image: dhi.io/busybox:1
      command: ["mkdir", "/tmp/test"]
```

Save it as `pod.yaml` and apply it. The denied `mkdir` exits with an error, so wait for the Pod to reach the `Failed`
phase, then read its log:

```bash
$ kubectl apply -f pod.yaml
$ kubectl wait --for=jsonpath='{.status.phase}'=Failed pod/mkdir-test --timeout=120s
pod/mkdir-test condition met
$ kubectl logs mkdir-test
mkdir: can't create directory '/tmp/test': Operation not permitted
```

See the upstream [profiles](https://github.com/kubernetes-sigs/security-profiles-operator/blob/v1.1.3/doc/profiles.md)
and [recording](https://github.com/kubernetes-sigs/security-profiles-operator/blob/v1.1.3/doc/recording.md) guides for
profile bindings, SELinux and AppArmor profiles, and recording profiles from workloads.

## Non-hardened images vs. Docker Hardened Images

- The entry point `/security-profiles-operator`, the working directory `/` and the absence of a default command are the
  same as in the upstream image. The binaries are installed in `/usr/bin`, and `PATH` is the default Debian `PATH`
  instead of upstream's `/`.
- The runtime and FIPS images run as the nonroot user, `65532:65532`, instead of upstream's `65535:65535`. The upstream
  chart sets `runAsNonRoot: true` without a user, so the manager and the webhook run as `65532:65532`. Use a runtime or
  FIPS tag for them: the `dev` variants run as root, and Kubernetes refuses to start them under `runAsNonRoot`.
- The `spod` daemon doesn't run as the image user. The operator sets `runAsUser`, `runAsGroup` and `fsGroup` to `65535`
  for it, mounts writable volumes for its state, and prepares them with a root init container, `non-root-enabler`. Keep
  those settings. The namespace's `privileged` Pod Security level admits the daemon Pods; the daemon container itself
  drops all capabilities and doesn't allow privilege escalation.
- The binaries link the Debian system libraries dynamically instead of statically: libseccomp 2.6.0 and libbpf 1.5
  instead of upstream's 2.6.1 and 1.8.0. `version` reports the linked versions.
- The image is available for Debian 13 only, for `linux/amd64` and `linux/arm64`. Upstream also publishes
  `linux/ppc64le`.
- The runtime images have no shell and no `getent` or `id`, like the upstream image. `spoc` can therefore only look up
  `sudo` target users and groups in the container's local `/etc/passwd` and `/etc/group`, not in a directory service.
- Optional AppArmor mode (`enableAppArmor`) is not yet verified with this image. The image keeps the executable path
  `/security-profiles-operator` and the `/var/run` mount paths that upstream's AppArmor profiles for the daemon and the
  BPF recorder allow. Unlike upstream's static binaries, the binaries here load the system libraries, which those
  profiles allow only through the node's AppArmor base abstraction. The default seccomp mode is not affected.
- This image doesn't replace the `selinuxd` images. The operator still deploys them from the images that the chart's
  `selinuxdImage` values and the manifest's `RELATED_IMAGE_SELINUXD*` variables name.
- Before enabling the BPF recorder (`enableBpfRecorder`), verify on each node that kernel BTF is available at
  `/sys/kernel/btf/vmlinux` and that tracefs is mounted at `/sys/kernel/tracing`. The recorder needs to read
  `/sys/kernel/tracing/events/raw_syscalls/sys_enter/id` to attach to that tracepoint.
- FIPS variants build both binaries with the Go FIPS 140-3 cryptographic module, and `version` lists `fips140v1.0` in
  `BuildTags`. They also include the OpenSSL FIPS provider and set `OPENSSL_CONF=/usr/lib/ssl/openssl.cnf`.
- For debugging, the `dev` variants run as root and include `bash`, GNU coreutils and `apt-get`.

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
