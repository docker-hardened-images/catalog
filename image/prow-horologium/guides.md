## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/prow-horologium:<tag>`
- Mirrored image: `<your-namespace>/dhi-prow-horologium:<tag>`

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

Prow publishes no releases; upstream builds an image from every commit to `main`. Tags here are the UTC date of the
upstream commit the image is built from, so `2026.12.05` and `2026.12` are also published, as are distro-qualified tags
such as `2026.12.05-debian13` and `2026.12.05-alpine3.24`. When upstream merges more commits on the same day, the date
tag moves to an image built from the newest one.

## Start a prow-horologium image

Horologium is Prow's periodic job scheduler. On every tick (one minute by default) it reads the Prow configuration and
the job configuration, and for each periodic whose interval has elapsed or whose cron schedule has fired, and whose
previous run has finished, it creates a `ProwJob` resource in the cluster. Other Prow components run the job; horologium
only creates it.

To list the flags without a cluster:

```bash
docker run --rm dhi.io/prow-horologium:2026 --help
```

`--config-path` is required. Without it, horologium exits with code 1 and logs `"msg":"Invalid options"` with
`"error":"--config-path is mandatory"`.

### Deploy in Kubernetes

Horologium needs the ProwJob custom resource definition (CRD) and permission to create, list, and watch ProwJobs. Apply
the CRD and upstream's horologium RBAC, which creates the `horologium` service account, role, and role binding in the
`default` namespace:

```bash
kubectl apply --server-side -f https://raw.githubusercontent.com/kubernetes-sigs/prow/main/config/prow/cluster/prowjob-crd/prowjob_customresourcedefinition.yaml
kubectl apply -f https://raw.githubusercontent.com/kubernetes-sigs/prow/main/test/integration/config/prow/cluster/horologium_rbac.yaml
```

The CRD is too large for a client-side `kubectl apply`, so it uses `--server-side`.

The cluster pulls `dhi.io` images with its own credentials, so `docker login dhi.io` on your workstation doesn't apply
to the Deployment. Create a pull secret in the `default` namespace with a read-only Docker Hub access token
([DHI Kubernetes pull setup](https://docs.docker.com/dhi/how-to/use/#create-an-image-pull-secret)):

```bash
kubectl create secret docker-registry dhi-pull-secret -n default \
  --docker-server=dhi.io \
  --docker-username="<your-docker-username>" \
  --docker-password="<read-only-access-token>"
```

The Deployment below references `dhi-pull-secret` in its Pod spec.

Then create the configuration and run horologium the way upstream does: a Deployment with one replica and the `Recreate`
strategy, the Prow configuration and the job configuration mounted read-only from ConfigMaps, and only `args`. This
example has one periodic that runs every 10 minutes:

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
  name: horologium
  labels:
    app: horologium
spec:
  replicas: 1
  strategy:
    type: Recreate
  selector:
    matchLabels:
      app: horologium
  template:
    metadata:
      labels:
        app: horologium
    spec:
      serviceAccountName: horologium
      imagePullSecrets:
        - name: dhi-pull-secret
      terminationGracePeriodSeconds: 30
      containers:
        - name: horologium
          image: dhi.io/prow-horologium:2026
          args:
            - --config-path=/etc/config/config.yaml
            - --job-config-path=/etc/job-config
            - --dry-run=false
          ports:
            - name: metrics
              containerPort: 9090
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
kubectl rollout status -n default deployment/horologium
```

Within a few seconds horologium creates the first ProwJob for the periodic:

```bash
kubectl get prowjobs -n default
kubectl logs -n default deployment/horologium | grep 'Synced periodic jobs'
```

The ProwJob has type `periodic` and job `hello-every-10m`, and the log line reports `"periodics-triggered":1`. Without
prow-controller-manager, the Prow component that runs ProwJobs, the job stays in the `triggered` state.

- **One replica.** Horologium has no leader election, so keep `replicas: 1` and the `Recreate` strategy, as upstream
  does, to avoid two instances creating the same periodic runs.
- **`--dry-run=false`.** Pass it as upstream's manifests do. The flag defaults to `true`, but in current Prow it doesn't
  stop horologium from creating ProwJobs, so don't use it as a preview mode.
- **Namespace.** Everything here is in `default`, and the commands pass `-n default`, so they work whatever namespace
  your kubectl context selects. ProwJobs go to `prowjob_namespace`. To use another namespace, change the ConfigMaps',
  the Deployment's and the RBAC's namespace, `prowjob_namespace` and the `-n` flags together.
- **User and files.** The runtime image runs as UID 65532, so the Deployment needs no `securityContext`. If you set one,
  use `runAsUser: 65532`. Horologium writes no files, so `readOnlyRootFilesystem: true` works. With
  `--profile-memory-usage` it writes heap profiles under `/tmp`; mount an `emptyDir` there in that case.
- **In-cluster credentials.** This Deployment uses the pod's service account. The image's automated tests run horologium
  with a kubeconfig, not with in-cluster configuration; the two differ only in how the Kubernetes client loads its
  credentials.

### Metrics and profiling

Horologium serves Prometheus metrics on port 9090 at `/metrics` and Go pprof on port 6060 at `/debug/pprof/`, and the
image declares both ports. The pprof endpoint has no authentication, so expose only the metrics port: with Docker,
publish it with `-p 9090:9090` rather than `-P`, which publishes every declared port. Forward the metrics port in one
terminal:

```bash
kubectl port-forward -n default deployment/horologium 9090:9090
```

In another terminal, read the version gauge:

```bash
curl -s http://localhost:9090/metrics | grep '^prow_version'
```

The output is `prow_version 1.7964288e+09` for the `2026.12.05` images: the gauge is the Unix time of the date in
horologium's version stamp, at 00:00 UTC.

## Common prow-horologium use cases

### Run horologium outside the cluster

To try horologium against a cluster you reach with `kubectl`, apply the CRD as shown above, and write the configuration
to local files:

```bash
mkdir -p job-config
cat > config.yaml <<'EOF'
prowjob_namespace: default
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

Then start horologium with your kubeconfig:

```bash
docker run -d --name horologium --network host --user "$(id -u):$(id -g)" \
  -v "$HOME/.kube/config:/kubeconfig:ro" \
  -v "$PWD/config.yaml:/etc/config/config.yaml:ro" \
  -v "$PWD/job-config:/etc/job-config:ro" \
  dhi.io/prow-horologium:2026 \
  --config-path=/etc/config/config.yaml --job-config-path=/etc/job-config \
  --kubeconfig=/kubeconfig --dry-run=false
```

After a few seconds, `kubectl get prowjobs -n default` lists the ProwJob it created for `hello-every-10m`.

- `--user` lets horologium read a kubeconfig that only your user can read.
- `--network host` lets horologium reach an API server on the host's loopback address, such as a local kind or k3d
  cluster. This needs Linux with Docker Engine, or Docker Desktop 4.34 or later with host networking enabled
  ([Docker host networking](https://docs.docker.com/engine/network/drivers/host/#docker-desktop)); with it disabled, the
  API server address on the loopback interface refuses connections. It also serves the metrics port, 9090, and the
  unauthenticated pprof port, 6060, on every host interface, so run this example only on a machine whose ports aren't
  reachable from untrusted networks.
- Horologium uses the kubeconfig's current context. The kubeconfig must carry its credentials, such as a client
  certificate or token: credential plugins such as `gke-gcloud-auth-plugin` aren't in the image.
- The log starts with a warning, `Could not create in-cluster config (expected when running outside the cluster).`,
  which you can ignore.

Remove the container with `docker rm -f horologium`.

### Run the FIPS images

The FIPS variants build horologium with the Go Cryptographic Module v1.0.0 (FIPS 140-3, CMVP certificate #5247), with
Go's FIPS 140-3 mode on by default. That module handles all of horologium's own cryptography: TLS to the Kubernetes API
server, and to a Prometheus Pushgateway if you configure one. In this mode Go's TLS client negotiates only FIPS-approved
protocol versions, cipher suites, and key exchanges, so the connection fails if the server offers none of them. When
that happens with the API server at startup, horologium logs `remote error: tls: handshake failure` in a fatal
`Failed to get a prowjob informer` line and exits.

FIPS tags aren't served from the public `dhi.io` registry. They need a Select or Enterprise mirror of the image, such as
`<your-namespace>/dhi-prow-horologium:2026-fips` in your Docker Hub namespace
([DHI FIPS pull instructions](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant)).

To switch the Deployment above to the FIPS mirror, attach a separate pull secret for the mirror before the rollout. Use
the Docker Hub username and read-only access token of an identity that is authorized to pull the mirror repository; that
identity is not necessarily the namespace name. Then add a periodic that the Deployment has never run:

```bash
(
  set -e
  kubectl create secret docker-registry dockerhub-pull-secret -n default \
    --docker-username="<your-docker-username>" \
    --docker-password="<read-only-access-token>"
  kubectl patch -n default deployment/horologium \
    -p '{"spec":{"template":{"spec":{"imagePullSecrets":[{"name":"dhi-pull-secret"},{"name":"dockerhub-pull-secret"}],"containers":[{"name":"horologium","image":"<your-namespace>/dhi-prow-horologium:2026-fips"}]}}}}'
  kubectl rollout status -n default deployment/horologium
  kubectl apply -f - <<'EOF'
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
      - name: hello-fips-check
        interval: 10m
        spec:
          containers:
            - image: busybox
              command: ["echo", "hello"]
EOF
  timeout 300 sh -c 'until kubectl get prowjobs -n default -l prow.k8s.io/job=hello-fips-check -o name | grep -q .; do sleep 5; done'
  kubectl get prowjobs -n default -l prow.k8s.io/job=hello-fips-check
)
```

The steps run in this order on purpose. The patch changes the image and the pull secrets in one update, so the
Deployment makes one replacement pod, and it uses the FIPS image. The Deployment uses the `Recreate` strategy, so the
old pod is gone before the FIPS pod starts, and `kubectl rollout status` returns only once that pod is ready. Horologium
reads its job config from the mounted ConfigMap, so `hello-fips-check` is applied only after the rollout: the FIPS pod
is then the only horologium that can see the new periodic. Horologium triggers an interval periodic at once when no
earlier ProwJob exists for it, so the wait loop returns the ProwJob that the FIPS pod created. The first sync can take
up to one tick (one minute by default), so the wait allows five minutes. Check
`kubectl logs -n default deployment/horologium` for `Synced periodic jobs` if the loop times out.

The block runs in a subshell with `set -e`, so it stops at the first failed command. If the secret, the patch or the
rollout fails, the ConfigMap is never applied and no `hello-fips-check` periodic reaches any horologium. If the wait
times out, the block exits before the final listing, and a failed wait is not reported as success.

The FIPS variants also include OpenSSL with the OpenSSL FIPS Provider 3.1.2 (FIPS 140-3, CMVP certificate #4985) for
other software in the image; horologium doesn't use OpenSSL. Neither Alpine 3.24 nor Debian 13 is among that
certificate's operational environments, on any architecture: its tested Linux environments are Ubuntu 22.04.1 and Debian
11.5 on x86_64. The Go module's security policy lists Alpine 3.24 and Debian 13 on `linux/amd64` and `linux/arm64` as
vendor-affirmed environments.

### Debug with a dev variant

The dev variants run as root and include `bash`, coreutils, findutils, and the package manager (`apk` on Alpine, `apt`
on Debian). Use them to inspect the image:

```bash
docker run --rm --entrypoint bash dhi.io/prow-horologium:2026-dev -c 'id -u; readlink /ko-app/horologium'
```

## Non-hardened images vs. Docker Hardened Images

Upstream's Kubernetes manifests work with this image unchanged. The differences from
`us-docker.pkg.dev/k8s-infra-prow/images/horologium` are:

- **User.** Runtime and FIPS variants run as UID 65532; upstream runs as root. Horologium writes no files and listens on
  ports above 1024, so it needs no extra permissions.
- **No shell or package manager.** Upstream's Alpine base has BusyBox and `apk`. The runtime and FIPS variants have
  neither; use a `-dev` tag when you need them.
- **Environment.** The entrypoint is upstream's, `/ko-app/horologium`, which links to `/usr/bin/horologium`. The image
  doesn't set the `IMAGE` and `KO_DATA_PATH` variables, and `PATH` has no `/ko-app` entry; horologium reads none of
  them, and `horologium` is on `PATH`.
- **Exposed ports.** The image declares `9090/tcp` (metrics) and `6060/tcp` (pprof); upstream declares none. Declaring a
  port publishes nothing by itself, but `docker run -P` publishes both, including the unauthenticated pprof port, so
  publish the metrics port alone with `-p 9090:9090`.
- **Platforms.** Upstream publishes `linux/amd64` only. These images are published for `linux/amd64` and `linux/arm64`.
- **Version stamp and tags.** Upstream stamps `v<build date>-<commit>` into the binary and uses it as the tag, for
  example `v20261205-3a6158888`. Here the date is the UTC commit date, so the `prow_version` metric reports the commit
  date rather than the build date, and the tag is that date: `2026.12.05`.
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
