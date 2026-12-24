## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/prow-sinker:<tag>`
- Mirrored image: `<your-namespace>/dhi-prow-sinker:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

### Image tags

| Tag                    | Base        | Variant                |
| ---------------------- | ----------- | ---------------------- |
| `2026`                 | Debian 13   | Runtime                |
| `2026-dev`             | Debian 13   | Build-time (dev)       |
| `2026-fips`            | Debian 13   | Runtime, FIPS          |
| `2026-fips-dev`        | Debian 13   | Build-time (dev), FIPS |
| `2026-alpine`          | Alpine 3.24 | Runtime                |
| `2026-alpine-dev`      | Alpine 3.24 | Build-time (dev)       |
| `2026-alpine-fips`     | Alpine 3.24 | Runtime, FIPS          |
| `2026-alpine-fips-dev` | Alpine 3.24 | Build-time (dev), FIPS |

Prow publishes no releases; upstream builds an image from every commit to `main` and tags it `v<YYYYMMDD>-<commit>`.
This image is tagged with the UTC date of the upstream commit it is built from, so `2026.12.23` and `2026.12` are also
published, as are distribution-qualified tags such as `2026.12.23-debian13` and `2026.12.23-alpine3.24`.

### What's included in this Prow Sinker image

This Docker Hardened Prow Sinker image includes:

- **sinker**: the garbage collector, at `/ko-app/sinker`, the same path as in the upstream image.
- **aws-iam-authenticator**: the Kubernetes exec credential helper for Amazon EKS build clusters.
- **gke-gcloud-auth-plugin**: the Kubernetes exec credential helper for Google Kubernetes Engine build clusters.
- **kubelogin**: the Kubernetes exec credential helper for Azure Kubernetes Service build clusters that use Microsoft
  Entra ID.

The three helpers are on `PATH` and at their upstream `/usr/local/bin` paths, so kubeconfig `exec.command` entries can
stay the same. Every tag also includes `gcloud`, which the GKE plugin calls in its default mode.

## Start a Prow Sinker image

Sinker is Prow's garbage collector. On every sync (one hour by default, `sinker.resync_period`) it deletes completed
ProwJobs older than `sinker.max_prowjob_age` (one week by default), except the newest run of each periodic in the job
configuration. Then, on every build cluster, it deletes the Pods of completed ProwJobs that are older than
`sinker.max_pod_age` or have outlived `sinker.terminated_pod_ttl` since their ProwJob completed, and the Pods whose
ProwJob is gone. See the [upstream documentation](https://docs.prow.k8s.io/docs/components/core/sinker/).

The entrypoint is `/ko-app/sinker` and the image sets no command, so arguments that you pass to the container are sinker
flags. Runtime tags, including `-fips` tags, run as UID and GID 65532 (`nonroot`, home directory `/home/nonroot`).
`-dev` tags run as root and include a package manager.

sinker has no version flag. To list its flags, run:

```bash
docker run --rm dhi.io/prow-sinker:2026 --help
```

`--config-path` is required. Without it, sinker exits with code 1 and logs `"msg":"Invalid options"` with
`"error":"--config-path is mandatory"`.

### Always pass `--dry-run=false`

The `--dry-run` flag defaults to `true`, and dry-run mode is not a preview. Sinker still deletes aged ProwJobs for real.
Only its calls to build clusters, Pod deletions and finalizer removals, are sent as server-side dry runs, so the Pods
stay, although the log reports `Deleted old completed pod.` for each one. Pass `--dry-run=false`, as upstream's
deployments do.

### Deploy in Kubernetes

Sinker needs the ProwJob custom resource definition (CRD), a namespace for test Pods, and permission to delete ProwJobs
and Pods. Apply the CRD, create the `test-pods` namespace, and apply upstream's sinker RBAC, which creates the `sinker`
service account in `default` and its roles in `default` and `test-pods`:

```bash
kubectl apply --server-side -f https://raw.githubusercontent.com/kubernetes-sigs/prow/main/config/prow/cluster/prowjob-crd/prowjob_customresourcedefinition.yaml
kubectl create namespace test-pods
kubectl apply -f https://raw.githubusercontent.com/kubernetes-sigs/prow/main/test/integration/config/prow/cluster/sinker_rbac.yaml
```

The cluster pulls `dhi.io` images with its own credentials, so `docker login dhi.io` on your workstation doesn't apply
to the Deployment. Create a pull secret with a read-only Docker Hub access token
([DHI Kubernetes pull setup](https://docs.docker.com/dhi/how-to/use/#create-an-image-pull-secret)):

```bash
kubectl create secret docker-registry dhi-pull-secret -n default \
  --docker-server=dhi.io \
  --docker-username="<your-docker-username>" \
  --docker-password="<read-only-access-token>"
```

Then create the Prow configuration, the job configuration, and the Deployment. `resync_period: 1m` makes the example
quick to observe:

```bash
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: ConfigMap
metadata:
  namespace: default
  name: config
data:
  config.yaml: |
    prowjob_namespace: default
    pod_namespace: test-pods
    sinker:
      resync_period: 1m
---
apiVersion: v1
kind: ConfigMap
metadata:
  namespace: default
  name: job-config
data:
  periodics.yaml: |
    periodics:
      - name: hello-every-10m
        interval: 10m
        spec:
          containers:
            - image: busybox
              command: ["echo", "hello"]
---
apiVersion: apps/v1
kind: Deployment
metadata:
  namespace: default
  name: sinker
  labels:
    app: sinker
spec:
  replicas: 1
  selector:
    matchLabels:
      app: sinker
  template:
    metadata:
      labels:
        app: sinker
    spec:
      serviceAccountName: sinker
      imagePullSecrets:
        - name: dhi-pull-secret
      containers:
        - name: sinker
          image: dhi.io/prow-sinker:2026
          args:
            - --config-path=/etc/config/config.yaml
            - --job-config-path=/etc/job-config
            - --dry-run=false
          ports:
            - name: metrics
              containerPort: 9090
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop:
                - ALL
          volumeMounts:
            - name: config
              mountPath: /etc/config
              readOnly: true
            - name: job-config
              mountPath: /etc/job-config
              readOnly: true
      volumes:
        - name: config
          configMap:
            name: config
        - name: job-config
          configMap:
            name: job-config
EOF
kubectl rollout status -n default deployment/sinker
```

To see sinker at work, create two completed runs of the periodic that started long ago, and a Pod labelled as created by
Prow that has no ProwJob:

```bash
kubectl create -f - <<'EOF'
apiVersion: prow.k8s.io/v1
kind: ProwJob
metadata:
  namespace: default
  name: hello-old
spec:
  type: periodic
  job: hello-every-10m
  agent: kubernetes
  cluster: default
  namespace: test-pods
status:
  state: success
  startTime: "2026-01-01T00:00:00Z"
  completionTime: "2026-01-01T00:01:00Z"
---
apiVersion: prow.k8s.io/v1
kind: ProwJob
metadata:
  namespace: default
  name: hello-latest
spec:
  type: periodic
  job: hello-every-10m
  agent: kubernetes
  cluster: default
  namespace: test-pods
status:
  state: success
  startTime: "2026-01-02T00:00:00Z"
  completionTime: "2026-01-02T00:01:00Z"
---
apiVersion: v1
kind: Pod
metadata:
  namespace: test-pods
  name: orphan
  labels:
    created-by-prow: "true"
spec:
  containers:
    - name: pause
      image: registry.k8s.io/pause:3.10
EOF
```

Within two minutes, sinker deletes `hello-old`, keeps `hello-latest` as the newest run of `hello-every-10m`, and deletes
the `orphan` Pod, which it treats as orphaned once it is 30 seconds old:

```bash
kubectl get prowjobs -n default
kubectl get pods -n test-pods
kubectl logs -n default deployment/sinker | grep Deleted
```

- **One active instance.** Sinker uses leader election with the `prow-sinker-leaderlock` lease in `prowjob_namespace`.
  Extra replicas, or a second sinker against the same cluster, log `Attempting to acquire leader lease...` and wait.
- **Job configuration.** Pass the same `--job-config-path` as the rest of Prow. Without it, no periodic counts as
  active, and sinker also deletes the newest run of each periodic once it ages.
- **User and files.** The runtime image runs as UID 65532, so the Deployment needs no `runAsUser`; if you set one, use
  `65532`. Sinker writes no files, so `readOnlyRootFilesystem: true` works. With `--profile-memory-usage` it writes heap
  profiles under `/tmp`, so mount an `emptyDir` there. Credential helpers cache tokens under `/home/nonroot`; mount an
  `emptyDir` there when a build-cluster kubeconfig uses one.
- **Build clusters.** In the cluster, sinker uses its service account, and the cluster that holds the ProwJobs is also
  the build cluster named `default`. Upstream's RBAC grants Pod permissions in `test-pods` only.

### Metrics and profiling

Sinker serves Prometheus metrics on port 9090 at `/metrics` (`--metrics-port`). Forward the port in one terminal:

```bash
kubectl port-forward -n default deployment/sinker 9090:9090
```

In another terminal, read sinker's gauges:

```bash
curl -s http://localhost:9090/metrics | grep '^sinker_'
```

`sinker_prow_jobs_existing` and `sinker_pods_existing` count what the latest sync listed before it deleted anything, so
`sinker_prow_jobs_existing` reads `2` after the sync that deletes `hello-old`, and `1` after the next sync, a minute
later. Series with a `reason` label, such as `sinker_prow_jobs_cleaned{reason="aged-periodic"}` and
`sinker_pods_removed{reason="orphaned"}`, change only in a sync that deletes something for that reason, and keep their
last value afterwards. `sinker_pods_removed` counts delete calls on each build-cluster client, so it can exceed the
number of Pods deleted.

Sinker also serves unauthenticated Go pprof profiles on port 6060 (`--pprof-port`). The image declares only `9090/tcp`,
so `docker run -P` publishes metrics alone. For local profiling, add `-p 127.0.0.1:6060:6060`; on Kubernetes, keep 6060
out of Services. Sinker serves no health endpoint: `--health-port` is accepted, but nothing listens on it, so don't add
HTTP probes.

## Common Prow Sinker use cases

### Run sinker outside the cluster

To run sinker against a cluster you reach with `kubectl`, apply the CRD and RBAC as shown above, write the configuration
to local files, and export only the context for the cluster that holds the ProwJobs. Its API address must be reachable
from the container (`127.0.0.1` refers to the container). Flattening embeds file-backed CA and client certificates and
keys. The copy contains credentials: delete it when done. These commands assume rootful Docker without user namespace
remapping and grant read access to Sinker's GID 65532. Replace the context name and proceed only after a successful
export.

```bash
prow_context='<prowjob-context>'
flatten_kubeconfig() (
  umask 077
  kubectl --context="$1" config view --raw --minify --flatten > "$2" ||
    { rm -f -- "$2"; return 1; }
  sudo chgrp 65532 "$2" && chmod 640 "$2"
)
kubeconfigs=$(mktemp -d) &&
  flatten_kubeconfig "$prow_context" "$kubeconfigs/config"
```

Keep the shipped `exec.command` names or `/usr/local/bin` paths. Mount any separate credentials the helper needs at
paths it can read inside the container; flattening does not copy those files.

```bash
mkdir -p job-config
cat > config.yaml <<'EOF'
prowjob_namespace: default
pod_namespace: test-pods
sinker:
  resync_period: 1m
EOF
cat > job-config/periodics.yaml <<'EOF'
periodics:
  - name: hello-every-10m
    interval: 10m
    spec:
      containers:
        - image: busybox
          command: ["echo", "hello"]
EOF
```

If the earlier Deployment is running, scale it to zero to release the lease. Stop the metrics port forward (Ctrl+C) to
free port 9090:

```bash
kubectl --context="$prow_context" scale -n default deployment/sinker --replicas=0
```

Start sinker:

```bash
docker run -d --name sinker -p 9090:9090 \
  -v "$kubeconfigs/config:/etc/kubeconfig/config:ro" \
  -v "$PWD/config.yaml:/etc/config/config.yaml:ro" \
  -v "$PWD/job-config:/etc/job-config:ro" \
  dhi.io/prow-sinker:2026 \
  --config-path=/etc/config/config.yaml --job-config-path=/etc/job-config \
  --kubeconfig=/etc/kubeconfig/config --dry-run=false
```

`docker logs sinker` shows `Sinker reconciliation complete.` after each sync. The warning
`Could not create in-cluster config (expected when running outside the cluster).` is normal here. Remove the container
with `docker rm -f sinker`.

`--run-once` runs a single sync, but the process keeps running until it is stopped, so don't use it as a one-shot job.

### Connect to build clusters

Each context names a build cluster. Sinker cleans Pods in `pod_namespace` unless the context is in
`sinker.exclude_clusters`. Use `--kubeconfig`, `--kubeconfig-dir` (loads every file), or a colon-separated `KUBECONFIG`.
Reuse the first flattened copy and export the build context. Use distinct names for different contexts, clusters and
users. Remove any previous `sinker` container before running this example.

```bash
flatten_kubeconfig '<build-cluster-context>' "$kubeconfigs/build-b"
```

```bash
docker run -d --name sinker -p 9090:9090 \
  -v "$kubeconfigs/config:/etc/kubeconfig/config:ro" \
  -v "$kubeconfigs/build-b:/etc/kubeconfig/build-b:ro" \
  -v "$PWD/config.yaml:/etc/config/config.yaml:ro" \
  -v "$PWD/job-config:/etc/job-config:ro" \
  -e KUBECONFIG=/etc/kubeconfig/config:/etc/kubeconfig/build-b \
  dhi.io/prow-sinker:2026 \
  --config-path=/etc/config/config.yaml --job-config-path=/etc/job-config --dry-run=false
```

At startup, `Failed to construct build clusters` indicates an unreachable cluster or missing Pod permissions. Helpers
run as UID 65532 and cache tokens under `/home/nonroot`.

### Run the FIPS images

In FIPS variants, sinker and the three credential helpers are built with the Go Cryptographic Module v1.0.0 (FIPS 140-3,
CMVP certificate #5247), with Go's FIPS 140-3 mode on by default; the image sets no `GODEBUG`. That module handles
sinker's own TLS to the Kubernetes API servers. The image also includes the OpenSSL FIPS Provider 3.1.2 (FIPS 140-3,
CMVP certificate #4985) and sets `OPENSSL_CONF` to load it. gcloud signs service account credentials through Python's
`cryptography` module and that OpenSSL; the image sets `CLOUDSDK_PYTHON_SITEPACKAGES=1` so that gcloud can load the
module, so don't unset it.

To use a FIPS tag, mirror the repository and pull from the mirror, such as `<your-namespace>/dhi-prow-sinker:2026-fips`
([DHI FIPS pull instructions](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant)).

### Debug with a dev variant

The dev variants run as root and include `bash`, coreutils, findutils, and the package manager (`apk` on Alpine, `apt`
on Debian):

```bash
docker run --rm --entrypoint bash dhi.io/prow-sinker:2026-dev -c 'id -u; readlink /ko-app/sinker'
```

## Non-hardened images vs. Docker Hardened Images

The differences from `us-docker.pkg.dev/k8s-infra-prow/images/sinker` are:

- **User.** Runtime and FIPS tags run as UID 65532; upstream runs as root. Files you mount, such as kubeconfigs and AWS
  profiles, must be readable by UID or GID 65532. Mount AWS profiles at `/home/nonroot/.aws` instead of `/root/.aws`.
- **Shell and tools.** Runtime tags have no `apk` or `apt`. They include gcloud with Python 3.13, which the GKE plugin's
  default mode calls, and the shell that gcloud needs: BusyBox `sh` and bash on Alpine, bash on Debian. Upstream ships
  the standalone plugin without gcloud. git and OpenSSH aren't shipped; sinker doesn't use them.
- **Credential helpers.** Newer releases, at upstream's `/usr/local/bin` paths.
- **Platforms.** Upstream publishes `linux/amd64` only. These images are published for `linux/amd64` and `linux/arm64`.
- **Version.** The `prow_version` metric reports the upstream commit date, as Unix seconds at 00:00 UTC.
- **FIPS variants.** Upstream publishes none.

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
