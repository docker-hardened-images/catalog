## How to use this image

Run `docker login dhi.io` before pulling the standard image locally. If you use a mirror, replace
`dhi.io/prow-status-reconciler:2026` with its reference, for example `my-namespace/dhi-prow-status-reconciler:2026`.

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

Prow builds from `main` without releases. A date tag moves to the newest upstream commit on that UTC date. Month, date,
and distro-qualified tags are also available, such as `2026.12`, `2026.12.05`, `2026.12.05-debian13`, and
`2026.12.05-alpine3.24`. Each runtime tag has `-dev`, `-fips`, and `-fips-dev` counterparts.

## Start a prow-status-reconciler image

When Prow config changes, status-reconciler updates GitHub pull requests in previously configured repositories:

- It creates `ProwJob` objects for newly required presubmits (for example, `always_run` jobs) on open, non-draft PRs not
  marked unmergeable that match the branch and changed-file filters and whose authors the `trigger` plugin trusts.
- It marks removed presubmit contexts successful (`Context retired without replacement.`). Renaming a presubmit counts
  as a removal and an addition.
- It migrates context changes for same-name required presubmits on a best-effort basis, but not for optional ones.

To list the flags without a cluster:

```bash
docker run --rm dhi.io/prow-status-reconciler:2026 --help
```

The default configs are `/etc/config/config.yaml` and `/etc/plugins/plugins.yaml`. Pass `--dry-run=false`; otherwise
startup exits 1 with `Error getting kube client.` and `no dry-run prowjob client is supported in dry-run mode`.

### Deploy in Kubernetes

Install the ProwJob CRD with server-side apply (it is too large for client-side apply):

```bash
kubectl apply --server-side -f https://raw.githubusercontent.com/kubernetes-sigs/prow/main/config/prow/cluster/prowjob-crd/prowjob_customresourcedefinition.yaml
```

Create the `prow` namespace and the
[upstream starter RBAC](https://github.com/kubernetes-sigs/prow/tree/main/config/prow/cluster/starter) for a service
account that can only create ProwJobs:

```bash
kubectl create namespace prow
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: ServiceAccount
metadata:
  namespace: prow
  name: "statusreconciler"
---
kind: Role
apiVersion: rbac.authorization.k8s.io/v1
metadata:
  namespace: prow
  name: "statusreconciler"
rules:
  - apiGroups:
      - "prow.k8s.io"
    resources:
      - prowjobs
    verbs:
      - create
---
kind: RoleBinding
apiVersion: rbac.authorization.k8s.io/v1
metadata:
  namespace: prow
  name: "statusreconciler"
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: Role
  name: "statusreconciler"
subjects:
- kind: ServiceAccount
  name: "statusreconciler"
EOF
```

A local Docker login does not authenticate kubelets. In Bash, enter your Docker ID and a read-only Docker access token
for [pulling from `dhi.io`](https://docs.docker.com/dhi/how-to/use/#use-with-kubernetes):

```bash
read -rp 'Docker ID: ' DOCKER_ID
read -rsp 'Read-only Docker token: ' DHI_TOKEN; printf '\n'
kubectl create secret docker-registry dhi-pull-secret -n prow \
  --docker-server=dhi.io --docker-username="$DOCKER_ID" --docker-password="$DHI_TOKEN"
unset DHI_TOKEN
```

Save the GitHub bot token to `github-token`; set `my-org/my-repo` and `my-org` to your repository and organization.

```bash
kubectl create secret generic github-token -n prow --from-file=token=github-token
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: ConfigMap
metadata:
  namespace: prow
  name: config
data:
  config.yaml: |
    prowjob_namespace: prow
    presubmits:
      my-org/my-repo:
        - name: unit-test
          always_run: true
          spec:
            containers:
              - image: busybox
                command: ["true"]
---
apiVersion: v1
kind: ConfigMap
metadata:
  namespace: prow
  name: plugins
data:
  plugins.yaml: |
    triggers:
      - repos:
          - my-org
    plugins:
      my-org:
        plugins:
          - trigger
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  namespace: prow
  name: statusreconciler
spec:
  accessModes:
    - ReadWriteOnce
  resources:
    requests:
      storage: 10Mi
---
apiVersion: apps/v1
kind: Deployment
metadata:
  namespace: prow
  name: statusreconciler
  labels:
    app: statusreconciler
spec:
  replicas: 1
  strategy:
    type: Recreate
  selector:
    matchLabels:
      app: statusreconciler
  template:
    metadata:
      labels:
        app: statusreconciler
    spec:
      serviceAccountName: statusreconciler
      imagePullSecrets:
        - name: dhi-pull-secret
      terminationGracePeriodSeconds: 180
      securityContext:
        runAsUser: 65532
        runAsGroup: 65532
        fsGroup: 65532
      containers:
        - name: statusreconciler
          image: dhi.io/prow-status-reconciler:2026
          args:
            - --dry-run=false
            - --continue-on-error=true
            - --config-path=/etc/config/config.yaml
            - --plugin-config=/etc/plugins/plugins.yaml
            - --github-token-path=/etc/github/token
            - --status-path=/var/lib/status-reconciler/status.yaml
          volumeMounts:
            - name: github-token
              mountPath: /etc/github
              readOnly: true
            - name: config
              mountPath: /etc/config
              readOnly: true
            - name: plugins
              mountPath: /etc/plugins
              readOnly: true
            - name: state
              mountPath: /var/lib/status-reconciler
      volumes:
        - name: github-token
          secret:
            secretName: github-token
        - name: config
          configMap:
            name: config
        - name: plugins
          configMap:
            name: plugins
        - name: state
          persistentVolumeClaim:
            claimName: statusreconciler
EOF
kubectl rollout status -n prow deployment/statusreconciler
```

Each pass logs `Statuses reconciled` even on failure. Check warnings and errors:

```bash
kubectl logs -n prow deployment/statusreconciler | grep -E 'Statuses reconciled|"level":"(warning|error|fatal)"'
```

`Cannot open stored state` is expected on first start. `Error reconciling statuses.` means the pass partly failed.
`Cannot marshal state`, `Cannot open state writer`, `Cannot write state`, or `Failed to close written state` means the
save failed; a successful save logs nothing. Add an `always_run` presubmit to the `config` ConfigMap and allow a minute
or two for the mount to update. Then run `kubectl get prowjobs -n prow`; expect a ProwJob per eligible PR. Jobs stay
`triggered` without prow-controller-manager.

- **One replica.** There is no leader election. `Recreate` prevents concurrent use of the state volume.
- **State.** `--status-path` lets reconciliation catch up after restarts. A save is attempted even after a failed pass;
  saved state doesn't prove the jobs were created or the contexts retired. For a local file, use a volume writable by
  UID 65532 (`fsGroup: 65532` on supported storage). Bucket storage needs no writable volume: use
  `--status-path=gs://<bucket>/<object>` with `--gcs-credentials-file`, or `s3://<bucket>/<object>` with
  `--s3-credentials-file`.
- **GitHub credentials.** To use a GitHub App, replace `--github-token-path` with `--github-app-id` and
  `--github-app-private-key-path`. Upstream uses `--github-endpoint=http://ghproxy` then
  `--github-endpoint=https://api.github.com`; without ghproxy, expect a warning.
- **Read-only root.** `readOnlyRootFilesystem: true` works with the state volume. With `--profile-memory-usage`, also
  mount an `emptyDir` at `/tmp`.
- **Endpoints.** `/debug/pprof/` on 6060 is unauthenticated. `--metrics-port` and `--health-port` accept values but
  serve nothing; don't configure probes on 9090 or 8081.

## Common prow-status-reconciler use cases

### Run status-reconciler outside the cluster

To try status-reconciler against a cluster you reach with `kubectl`, apply the CRD and create the `prow` namespace as
shown above, save a GitHub token in a file named `github-token`, and write the configuration to local files:

```bash
mkdir -p config plugins state
cat > config/config.yaml <<'EOF'
prowjob_namespace: prow
presubmits:
  my-org/my-repo:
    - name: unit-test
      always_run: true
      spec:
        containers:
          - image: busybox
            command: ["true"]
EOF
cat > plugins/plugins.yaml <<'EOF'
triggers:
  - repos:
      - my-org
plugins:
  my-org:
    plugins:
      - trigger
EOF
```

Then start status-reconciler with your kubeconfig:

```bash
docker run -d --name status-reconciler --network host --user "$(id -u):$(id -g)" \
  -v "$HOME/.kube/config:/kubeconfig:ro" \
  -v "$PWD/github-token:/etc/github/token:ro" \
  -v "$PWD/config:/etc/config:ro" \
  -v "$PWD/plugins:/etc/plugins:ro" \
  -v "$PWD/state:/var/lib/status-reconciler" \
  dhi.io/prow-status-reconciler:2026 \
  --dry-run=false --kubeconfig=/kubeconfig --github-token-path=/etc/github/token \
  --status-path=/var/lib/status-reconciler/status.yaml
```

Read the first pass with
`docker logs status-reconciler 2>&1 | grep -E 'Statuses reconciled|"level":"(warning|error|fatal)"'`. To check
persistence separately, confirm there were no save warnings and `ls -lt config/config.yaml state/status.yaml` lists the
state first; matching state contents alone may be stale.

- `--user` gives the container your access to the kubeconfig and state directory. Otherwise UID 65532 may fail to read
  the kubeconfig or log `Cannot open state writer` with `permission denied`.
- `--network host` reaches a loopback API server but exposes pprof on all interfaces. Use only on a trusted network.
- The current kubeconfig context needs embedded credentials; exec plugins such as `gke-gcloud-auth-plugin` aren't
  installed. The ghproxy, first-start state, and `Could not create in-cluster config` warnings are expected here.

Remove the container with `docker rm -f status-reconciler`.

### Run the FIPS images

Status-reconciler uses the Go Cryptographic Module v1.0.0 (FIPS 140-3, CMVP #5247) with FIPS mode on by default,
including TLS to GitHub, Kubernetes, GCS and S3. Peers must offer FIPS-approved TLS versions, cipher suites and key
exchanges.

With Docker Hardened Images Select or Enterprise,
[mirror the FIPS image](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant) to your Docker
Hub namespace. Set `MIRROR_IMAGE` to that repository and tag (`2026-fips` for Debian or `2026-alpine-fips` for Alpine).
Enter a Docker ID and read-only token with pull access to the mirror:

```bash
read -rp 'Docker ID: ' DOCKER_ID
read -rsp 'Read-only mirror token: ' MIRROR_TOKEN; printf '\n'
kubectl create secret docker-registry dhi-mirror-pull-secret -n prow \
  --docker-server=https://index.docker.io/v1/ \
  --docker-username="$DOCKER_ID" --docker-password="$MIRROR_TOKEN"
unset MIRROR_TOKEN
```

Once the mirror secret exists, switch the image and its pull secret in one patch. The container's arguments, PVC, and
any unrelated pull secrets stay in place.

```bash
MIRROR_IMAGE='docker.io/my-namespace/dhi-prow-status-reconciler:2026-fips'
kubectl patch deployment statusreconciler -n prow --type=strategic --patch "$(cat <<EOF
spec:
  template:
    spec:
      imagePullSecrets:
        - name: dhi-pull-secret
          \$patch: delete
        - name: dhi-mirror-pull-secret
      containers:
        - name: statusreconciler
          image: "$MIRROR_IMAGE"
EOF
)" && kubectl rollout status -n prow deployment/statusreconciler
```

OpenSSL FIPS Provider 3.1.2 (FIPS 140-3, CMVP #4985) is for other software, not status-reconciler. Its tested Linux
environments are Ubuntu 22.04.1 and Debian 11.5 on x86_64, not Alpine 3.24 or Debian 13. Both distros are
vendor-affirmed for the Go module on `linux/amd64` and `linux/arm64`.

### Debug with a dev variant

The dev variants run as root with Bash, coreutils, findutils, and the distro's package manager (`apt` or `apk`). Use
`2026-dev` or `2026-alpine-dev` for shell-based debugging:

```bash
docker run --rm --entrypoint bash dhi.io/prow-status-reconciler:2026-dev -c 'id -u; readlink /ko-app/status-reconciler'
```

## Non-hardened images vs. Docker Hardened Images

Upstream's `/ko-app/status-reconciler` entrypoint and arguments still work. When migrating the starter Deployment,
update the image and pull secret, and make any local state volume writable by UID 65532 (upstream runs as root). Unlike
upstream, runtime images omit BusyBox and `apk` and `docker run -P` publishes unauthenticated pprof on 6060. Use `-p`
for explicit port mapping. DHI publishes `linux/arm64` alongside `linux/amd64` and offers FIPS variants. DHI uses date
tags such as `2026.12.05` in place of upstream's `v20261205-89d1184d0` format.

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
