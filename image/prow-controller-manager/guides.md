## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/prow-controller-manager:<tag>`
- Mirrored image: `<your-namespace>/dhi-prow-controller-manager:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

Prow's `plank` controller runs ProwJobs as Pods, and its `scheduler` assigns jobs to build clusters. See the
[upstream deployment docs](https://docs.prow.k8s.io/docs/components/core/prow-controller-manager/). This image keeps the
upstream entrypoint and flags, but runtime credential mounts must work for the nonroot user.

Upstream publishes no releases. It builds every commit to Prow's main branch and tags the image `v<YYYYMMDD>-<commit>`.
This image is versioned by the date of the upstream commit, as `YYYY.MM.DD`, and the `YYYY.MM` and `YYYY` tags follow
the newest build. Debian 13 tags have no distribution suffix or end in `-debian13` or `-debian`, and Alpine 3.24 tags
end in `-alpine3.24` or `-alpine`. Variants add `-dev`, `-fips`, or `-fips-dev` at the end of the tag.

### What's included in this Prow Controller Manager image

This Docker Hardened Prow Controller Manager image includes:

- **prow-controller-manager**: the controller, at `/ko-app/prow-controller-manager`, the same path as in the upstream
  image.
- **aws-iam-authenticator**: the Kubernetes exec credential helper for Amazon EKS build clusters.
- **gke-gcloud-auth-plugin**: the Kubernetes exec credential helper for Google Kubernetes Engine build clusters.
- **kubelogin**: the Kubernetes exec credential helper for Azure Kubernetes Service build clusters that use Microsoft
  Entra ID.

The three helpers are on `PATH` and at their upstream `/usr/local/bin` paths, so kubeconfig `exec.command` entries can
stay the same. See [AWS profiles](#aws-profiles) if you mount credentials under `/root/.aws`. Except on Debian 13 FIPS
tags, the image includes `gcloud` for the GKE plugin's default mode.

## Start a Prow Controller Manager image

The entrypoint is `/ko-app/prow-controller-manager` and the image sets no command, so arguments that you pass to the
container are controller flags. Runtime tags, including `-fips` tags, run as uid and gid 65532 (`nonroot`, home
directory `/home/nonroot`). `-dev` tags run as root and include a shell and a package manager.

### Show the available flags

prow-controller-manager has no version flag. To list its flags, run:

```bash
docker run --rm dhi.io/prow-controller-manager:<tag> --help
```

Without `--config-path`, the controller exits with `--config-path is mandatory`.

### Basic usage

The controller needs a Kubernetes cluster with Prow's ProwJob custom resource definition, a namespace for ProwJobs and a
namespace for the Pods it creates:

```bash
kubectl apply --server-side -f https://raw.githubusercontent.com/kubernetes-sigs/prow/main/config/prow/cluster/prowjob-crd/prowjob_customresourcedefinition.yaml
kubectl create namespace prow
kubectl create namespace test-pods
```

Write a minimal Prow configuration, and copy a kubeconfig for the cluster to `prow/kubeconfig`. The kubeconfig's current
context is the cluster that holds the ProwJobs, and its server address must be reachable from inside the container:
`127.0.0.1` is the container itself. The controller runs as uid and gid 65532, and a kubeconfig with mode `0600` fails
with `permission denied`. Make the copy readable by group 65532, not by every user; this assumes Docker Engine without
user namespace remapping.

```bash
mkdir -p prow
cat > prow/config.yaml <<'EOF'
prowjob_namespace: prow
pod_namespace: test-pods
EOF
chmod 640 prow/kubeconfig
sudo chgrp 65532 prow/kubeconfig
```

Start the controller:

```bash
docker run -d --name prow-controller-manager -p 8081:8081 -p 9090:9090 \
  -v "$PWD/prow/config.yaml:/etc/config/config.yaml:ro" \
  -v "$PWD/prow/kubeconfig:/etc/kubeconfig/config:ro" \
  dhi.io/prow-controller-manager:<tag> \
  --dry-run=false --config-path=/etc/config/config.yaml --kubeconfig=/etc/kubeconfig/config
```

Always pass `--dry-run=false`, as upstream's deployment does. The flag defaults to `true`, and in dry-run mode the
controller creates no Pods: ProwJobs stay `triggered`, and the log repeats
`failed waiting for new pod ... appear in cache`.

The controller listens on these ports by default:

- `8081`: liveness at `/healthz` and readiness at `/healthz/ready` (`--health-port`)
- `9090`: Prometheus metrics at `/metrics` (`--metrics-port`)
- `6060`: Go pprof profiling (`--pprof-port`). Keep this port private, as described below.

Check readiness and metrics:

```bash
curl -fsS --retry 30 --retry-delay 1 --retry-all-errors http://localhost:8081/healthz/ready
curl -s http://localhost:9090/metrics | grep '^prow_version'
```

Readiness returns `OK`; `prow_version` is the upstream commit date in Unix seconds.

### Run a ProwJob

In production, Prow's hook and horologium components create ProwJobs. To see plank at work, create one by hand in the
`triggered` state. Its Pod pulls `dhi.io/busybox:1`, so the `test-pods` namespace needs a pull secret for `dhi.io`:

```bash
kubectl -n test-pods create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<access-token>
cat > prowjob.yaml <<'EOF'
apiVersion: prow.k8s.io/v1
kind: ProwJob
metadata:
  name: hello
  namespace: prow
spec:
  type: periodic
  job: hello
  agent: kubernetes
  cluster: default
  namespace: test-pods
  pod_spec:
    imagePullSecrets:
      - name: dhi-pull-secret
    containers:
      - name: test
        image: dhi.io/busybox:1
        command: ["echo", "hello from prow"]
status:
  state: triggered
EOF
kubectl create -f prowjob.yaml
```

plank creates a Pod named `hello` in `test-pods`, moves the ProwJob to `pending`, and to `success` when the Pod
completes:

```bash
kubectl -n prow get prowjob hello -o jsonpath='{.status.state}{"\n"}'
kubectl -n test-pods logs hello
```

### Keep the pprof port private

Prow serves unauthenticated profiles and process arguments on port 6060. `--pprof-port` moves the listener; it does not
disable it. `docker run -P` publishes only health and metrics. For local profiling, add `-p 127.0.0.1:6060:6060`. On
Kubernetes, use an authorized
`kubectl -n prow port-forward --address 127.0.0.1 deployment/prow-controller-manager 6060:6060`. Keep 6060 out of
Services and restrict ingress with a NetworkPolicy.

### Run either prow-controller-manager or plank

prow-controller-manager replaces Prow's deprecated standalone `plank` deployment. Upstream's documentation says the two
are mutually exclusive: only one of them may have more than zero replicas at the same time. If your Prow still runs
`plank`, scale it to zero before you start prow-controller-manager:

```bash
kubectl -n prow scale deployment plank --replicas=0
```

## Common Prow Controller Manager use cases

### Deploy on Kubernetes

The controller needs the ServiceAccount, Roles and RoleBindings named `prow-controller-manager` from Prow's starter
manifest,
[`config/prow/cluster/starter/starter-gcs.yaml`](https://github.com/kubernetes-sigs/prow/blob/main/config/prow/cluster/starter/starter-gcs.yaml).
Then create the configuration, the GitHub App secret that upstream's manifest passes, and an image pull secret:

```bash
kubectl -n prow create configmap config --from-file=config.yaml=prow/config.yaml
kubectl -n prow create secret generic github-token \
  --from-literal=appid=<app-id> --from-file=cert=<path-to-private-key.pem>
kubectl -n prow create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<access-token>
```

The following manifest is upstream's starter Deployment with the image's user and a read-only root filesystem. Inside
the cluster, the controller uses its ServiceAccount, so it needs no kubeconfig.

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  namespace: prow
  name: prow-controller-manager
  labels:
    app: prow-controller-manager
spec:
  replicas: 1
  selector:
    matchLabels:
      app: prow-controller-manager
  template:
    metadata:
      labels:
        app: prow-controller-manager
    spec:
      serviceAccountName: prow-controller-manager
      imagePullSecrets:
        - name: dhi-pull-secret
      securityContext:
        runAsNonRoot: true
        runAsUser: 65532
        runAsGroup: 65532
      containers:
        - name: prow-controller-manager
          image: dhi.io/prow-controller-manager:<tag>
          args:
            - --dry-run=false
            - --config-path=/etc/config/config.yaml
            - --github-endpoint=http://ghproxy
            - --github-endpoint=https://api.github.com
            - --enable-controller=plank
            - --github-app-id=$(GITHUB_APP_ID)
            - --github-app-private-key-path=/etc/github/cert
          env:
            - name: GITHUB_APP_ID
              valueFrom:
                secretKeyRef:
                  name: github-token
                  key: appid
          ports:
            - name: metrics
              containerPort: 9090
          readinessProbe:
            httpGet:
              path: /healthz/ready
              port: 8081
          livenessProbe:
            httpGet:
              path: /healthz
              port: 8081
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop:
                - ALL
          volumeMounts:
            - name: github-token
              mountPath: /etc/github
              readOnly: true
            - name: config
              mountPath: /etc/config
              readOnly: true
            - name: home
              mountPath: /home/nonroot
      volumes:
        - name: github-token
          secret:
            secretName: github-token
        - name: config
          configMap:
            name: config
        - name: home
          emptyDir: {}
---
apiVersion: v1
kind: Service
metadata:
  namespace: prow
  name: prow-controller-manager
  labels:
    app: prow-controller-manager
spec:
  selector:
    app: prow-controller-manager
  ports:
    - name: metrics
      port: 9090
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  namespace: prow
  name: prow-controller-manager
spec:
  podSelector:
    matchLabels:
      app: prow-controller-manager
  policyTypes:
    - Ingress
  ingress:
    - from:
        - podSelector: {}
      ports:
        - port: 9090
```

- Secret and ConfigMap volumes default to mode `0644`, so uid 65532 can read them.
- The controller writes nothing to disk. The `emptyDir` at `/home/nonroot` is for the credential helpers' token caches
  (see below). If you add `--profile-memory-usage`, which writes heap profiles to `/tmp`, also mount an `emptyDir` at
  `/tmp`.
- The NetworkPolicy admits only the metrics port, and only from pods in the `prow` namespace. It protects pprof only if
  the cluster's network plugin enforces NetworkPolicy; otherwise it blocks nothing. Change `from` to match where
  Prometheus runs. Most network plugins let the kubelet's probes on port 8081 through without a rule; if yours doesn't,
  add port 8081 for the node addresses.
- To run the scheduler controller too, pass `--enable-controller=scheduler` in addition to `--enable-controller=plank`.

### Connect to build clusters

Each kubeconfig context is a build cluster, named after the context, and a ProwJob's `spec.cluster` selects one. The
cluster named `default` is the cluster that holds the ProwJobs, unless a context is named `default`. Give the controller
build-cluster kubeconfigs in any of these ways:

- `--kubeconfig` with one file.
- `--kubeconfig-dir` with a directory; every file in it is loaded, and a context name may appear in only one file. A
  Secret mounted as a volume works: add `--kubeconfig-dir=/etc/build-clusters` to `args`, mount the Secret read-only at
  `/etc/build-clusters`, and create it with one key per kubeconfig, for example
  `kubectl -n prow create secret generic build-clusters --from-file=build-b=<kubeconfig>`.
- A colon-separated `KUBECONFIG` list, as upstream's reference deployment uses. Outside Kubernetes, the first file's
  current context is the cluster that holds the ProwJobs. Give each file mode `640` and group 65532, as above:

```bash
docker run -d --name prow-controller-manager -p 8081:8081 -p 9090:9090 \
  -v "$PWD/prow/config.yaml:/etc/config/config.yaml:ro" \
  -v "$PWD/prow/kubeconfigs:/etc/kubeconfig:ro" \
  -e KUBECONFIG=/etc/kubeconfig/config:/etc/kubeconfig/build-b \
  dhi.io/prow-controller-manager:<tag> \
  --dry-run=false --config-path=/etc/config/config.yaml
```

A ProwJob with `cluster: build-b` then runs its Pod on the cluster of the `build-b` context. The controller connects to
every build cluster at startup and logs `Failed to construct build clusters` for one it can't reach.

On runtime tags, kubelogin and gcloud cache tokens under `/home/nonroot`. With `readOnlyRootFilesystem: true`, mount an
`emptyDir` there.

#### AWS profiles

Replace a `/root/.aws` mount with a read-only mount at `/home/nonroot/.aws`. For Docker, add
`--mount "type=bind,src=$PWD/prow/aws,dst=/home/nonroot/.aws,readonly"`. Give the dedicated profile directory group
65532 and mode `0750`, and its `config` and `credentials` files group 65532 and mode `0640`. If Docker remaps user
namespaces, use the mapped host IDs.

On Kubernetes, set pod `fsGroup: 65532` and mount a Secret with `config` and `credentials` keys at `/home/nonroot/.aws`
with `readOnly: true` and Secret volume `defaultMode: 0440`. Mount it separately from the writable home volume. Keep
setting `AWS_PROFILE` if you use a named profile.

## Non-hardened images vs. Docker Hardened Images

| Upstream                         | This image                                                                        |
| -------------------------------- | --------------------------------------------------------------------------------- |
| Runs as root                     | Runtime tags run as uid 65532; `-dev` tags run as root                            |
| git, OpenSSH, their config files | Not shipped                                                                       |
| `apk`                            | Only on `-dev` tags                                                               |
| BusyBox `sh`                     | Alpine: BusyBox `sh` and bash; Debian: bash, none on `-fips`, bash on `-fips-dev` |
| GKE plugin without gcloud        | With gcloud and Python 3.13, except on the Debian 13 FIPS tags                    |
| Helpers as files in `/usr/local` | Newer releases, under `/usr`, linked from `/usr/local/bin`                        |
| `linux/amd64`                    | `linux/amd64` and `linux/arm64`                                                   |

To debug a runtime container, `docker exec -it <container> sh` works on all tags except the Debian 13 FIPS runtime tags,
which have no shell; use Docker Debug or `docker cp` there. prow-controller-manager doesn't run git or ssh, so they
aren't shipped. bash and Python are there because gcloud, which the plugin's default mode calls, needs them.

### FIPS variants

In FIPS variants, prow-controller-manager and the three credential helpers are built with the Go Cryptographic Module
and run with `fips140=on`, the Go default for these builds; the image sets no `GODEBUG`. The image also includes the
OpenSSL FIPS provider and sets `OPENSSL_CONF` to load it.

How gke-gcloud-auth-plugin authenticates differs by distribution:

- Alpine FIPS tags include gcloud, and gcloud signs service account credentials through the image's OpenSSL and its FIPS
  provider. The image sets `CLOUDSDK_PYTHON_SITEPACKAGES=1` so that gcloud can load that signing module; don't unset it.
- Debian 13 FIPS tags include the standalone plugin without gcloud or Python, as the upstream image does. Use the
  plugin's gcloud-free modes: `--use_application_default_credentials` in the kubeconfig's `exec` arguments (for example
  with GKE Workload Identity), or an access token in the `CLOUDSDK_AUTH_ACCESS_TOKEN` variable. The default mode fails
  with `exec: "gcloud": executable file not found in $PATH`.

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
