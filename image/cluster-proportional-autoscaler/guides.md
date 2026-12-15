## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/cluster-proportional-autoscaler:<tag>`
- Mirrored image: `<your-namespace>/dhi-cluster-proportional-autoscaler:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

### Image tags

| Tag                 | Base        | Variant                |
| ------------------- | ----------- | ---------------------- |
| `1`                 | Debian 13   | Runtime                |
| `1-dev`             | Debian 13   | Build-time (dev)       |
| `1-fips`            | Debian 13   | Runtime, FIPS          |
| `1-fips-dev`        | Debian 13   | Build-time (dev), FIPS |
| `1-alpine`          | Alpine 3.24 | Runtime                |
| `1-alpine-dev`      | Alpine 3.24 | Build-time (dev)       |
| `1-alpine-fips`     | Alpine 3.24 | Runtime, FIPS          |
| `1-alpine-fips-dev` | Alpine 3.24 | Build-time (dev), FIPS |

The same variants are published with minor and full versions, such as `1.11` and `1.11.0-alpine-fips`, and with the
distribution release in the tag, such as `1.11.0-debian13` and `1.11.0-alpine3.24`.

## Start a cluster-proportional-autoscaler image

Cluster Proportional Autoscaler is a Kubernetes controller. It counts the nodes and CPU cores in the cluster, works out
a replica count from parameters in a ConfigMap, and sets that count on the scale subresource of a target Deployment,
ReplicaSet, or ReplicationController. It re-reads the ConfigMap on every poll, every 10 seconds by default, so you can
change the parameters without restarting it.

### Check the image

This command doesn't need a cluster:

```bash
docker run --rm dhi.io/cluster-proportional-autoscaler:1 --version
```

It prints `v1.11.0`. Run the binary with `--help` to list every flag.

### Autoscale cluster DNS

The most common use is to scale the cluster DNS server with the cluster. The following manifest runs the autoscaler in
`kube-system` against the `coredns` Deployment, which kubeadm, k3s, and many other distributions create. If your DNS
Deployment has another name, change `--target`. Save the manifest as `dns-autoscaler.yaml`:

```yaml
apiVersion: v1
kind: ServiceAccount
metadata:
  name: dns-autoscaler
  namespace: kube-system
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: dns-autoscaler
rules:
  - apiGroups: [""]
    resources: ["nodes"]
    verbs: ["list", "watch"]
  - apiGroups: [""]
    resources: ["replicationcontrollers/scale"]
    verbs: ["get", "update"]
  - apiGroups: ["apps"]
    resources: ["deployments/scale", "replicasets/scale"]
    verbs: ["get", "update"]
  - apiGroups: [""]
    resources: ["configmaps"]
    verbs: ["get", "create"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: dns-autoscaler
subjects:
  - kind: ServiceAccount
    name: dns-autoscaler
    namespace: kube-system
roleRef:
  kind: ClusterRole
  name: dns-autoscaler
  apiGroup: rbac.authorization.k8s.io
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: dns-autoscaler
  namespace: kube-system
data:
  linear: |-
    {
      "coresPerReplica": 256,
      "nodesPerReplica": 16,
      "min": 2,
      "max": 100,
      "preventSinglePointFailure": true,
      "includeUnschedulableNodes": true
    }
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: dns-autoscaler
  namespace: kube-system
spec:
  replicas: 1
  selector:
    matchLabels:
      app: dns-autoscaler
  template:
    metadata:
      labels:
        app: dns-autoscaler
    spec:
      serviceAccountName: dns-autoscaler
      securityContext:
        runAsNonRoot: true
        runAsUser: 65532
        runAsGroup: 65532
        seccompProfile:
          type: RuntimeDefault
      containers:
        - name: autoscaler
          image: dhi.io/cluster-proportional-autoscaler:1
          args:
            - --namespace=kube-system
            - --configmap=dns-autoscaler
            - --target=deployment/coredns
            - --logtostderr=true
            - --v=2
          ports:
            - name: http
              containerPort: 8080
          livenessProbe:
            httpGet:
              path: /healthz
              port: http
          resources:
            requests:
              cpu: 20m
              memory: 32Mi
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop: ["ALL"]
          volumeMounts:
            - name: tmp
              mountPath: /tmp
      volumes:
        - name: tmp
          emptyDir: {}
```

Apply it and wait for the autoscaler to start:

```bash
kubectl apply -f dns-autoscaler.yaml
kubectl -n kube-system rollout status deployment/dns-autoscaler
```

Because `includeUnschedulableNodes` is `true`, the autoscaler counts every node and the allocatable CPU cores of every
node, including unschedulable and not-ready ones. It divides the cores by 256 and the nodes by 16, rounds each result
up, takes the larger, and keeps it between `min` (2) and `max` (100). A cluster with up to 32 nodes and 512 cores
therefore runs 2 CoreDNS replicas, one with 2,000 cores on up to 128 nodes runs 8, and one with 25,600 cores or more
runs 100. Within one poll, the autoscaler sets the CoreDNS Deployment's desired replica count, `.spec.replicas`. Added
CoreDNS pods become ready some seconds later, and removed ones stop counting as ready once they start terminating, so
wait for both:

```bash
kubectl -n kube-system wait deployment/coredns --for=jsonpath='{.spec.replicas}'=2 --timeout=60s
kubectl -n kube-system wait deployment/coredns --for=jsonpath='{.status.readyReplicas}'=2 --timeout=120s
kubectl -n kube-system get deployment coredns
```

These commands wait for 2 replicas. If the calculation gives a different count for your cluster, use that count in both
`wait` commands. When they succeed, `READY` shows the count on both sides, for example `2/2` or `8/8`. The autoscaler
logs the node and core counts it saw and each change it made:

```bash
kubectl -n kube-system logs deployment/dns-autoscaler
```

About this manifest:

- **RBAC.** The autoscaler lists and watches nodes, reads and updates the scale subresource of its target, and reads the
  ConfigMap. It creates the ConfigMap only when you pass `--default-params` and the ConfigMap doesn't exist.
- **Parameters.** The ConfigMap key selects the mode: `linear`, as here, or `ladder`, which maps node and core counts to
  replica counts with a step function. The
  [upstream README](https://github.com/kubernetes-sigs/cluster-proportional-autoscaler/blob/v1.11.0/README.md#control-patterns-and-configmap-formats)
  describes both formats.
- **Namespace.** `--namespace` sets where the autoscaler looks for the ConfigMap and the target. If you omit it, the
  autoscaler reads the `MY_POD_NAMESPACE` environment variable, which you can set from the pod's namespace with the
  downward API. The image doesn't set it, and with neither set the autoscaler exits at startup.
- **User.** `runAsUser: 65532` is the image's numeric non-root user. Use a runtime tag, such as `1` or `1-fips`, to run
  the autoscaler; the dev variants are for debugging.
- **Logs and `/tmp`.** Without `--logtostderr=true`, the autoscaler writes its logs to files in `/tmp`, not to the
  container output. If it can't create those files, for example under `readOnlyRootFilesystem: true` with no writable
  `/tmp`, it exits with code 2 and prints nothing. Keep `--logtostderr=true`. If you remove it, keep the `emptyDir` at
  `/tmp`.
- **Pulling the image.** If your nodes need credentials to pull from `dhi.io`, create a `docker-registry` Secret in
  `kube-system` and list it under `imagePullSecrets` in the pod spec.

## Common cluster-proportional-autoscaler use cases

### Run the FIPS variants

The FIPS variants are built with the Go Cryptographic Module v1.0.0 and run in its FIPS 140-3 mode by default, so the
TLS connection to the Kubernetes API server uses only FIPS-approved algorithms. A Kubernetes API server with its default
TLS settings accepts them. To switch the deployment above to a FIPS variant, change its image:

```bash
kubectl -n kube-system set image deployment/dns-autoscaler autoscaler=dhi.io/cluster-proportional-autoscaler:1-fips
kubectl -n kube-system rollout status deployment/dns-autoscaler
```

Use `1-alpine-fips` for the Alpine 3.24 variant. Keep the image's default FIPS mode in production. Go's stricter
`GODEBUG=fips140=only` setting is a best-effort mode for testing and assessment, not for production: it can miss
non-approved algorithms, flag approved ones, and make the program panic. See
[The fips140 GODEBUG option](https://go.dev/doc/security/fips140#the-fips140-godebug-option) in the Go documentation.

### Run the autoscaler outside the cluster

To try parameters before you deploy, run the autoscaler on your workstation against a cluster that you reach with
`kubectl`. This example uses the ConfigMap from the previous section.

The container sees only the files you mount into it, so give it a self-contained kubeconfig. These commands create a
file that only your user can read, then write the current context into it with its certificate files embedded:

```bash
CPA_KUBECONFIG="$(mktemp)"
kubectl config view --minify --flatten > "$CPA_KUBECONFIG"
```

Flattening embeds certificate authority, client certificate, and client key files, but not a `tokenFile` or an `exec`
credential plugin, such as the cloud providers' login helpers. Use a context that authenticates with a client
certificate or with a token written inline in the kubeconfig. This command prints nothing for such a context:

```bash
grep -nE '^ +(tokenFile|exec):' "$CPA_KUBECONFIG"
```

This example uses `--network host`. Run it on native Linux Docker Engine, or use Docker Desktop 4.34 or later and turn
on **Enable host networking** under **Settings > Resources > Network**. See
[Host network driver](https://docs.docker.com/engine/network/drivers/host/) for setup details.

Then start the autoscaler:

```bash
docker run -d --name cpa --network host --user "$(id -u):$(id -g)" \
  -v "$CPA_KUBECONFIG:/kubeconfig:ro" \
  dhi.io/cluster-proportional-autoscaler:1 \
  --kubeconfig=/kubeconfig --namespace=kube-system --configmap=dns-autoscaler \
  --target=deployment/coredns --logtostderr=true
```

- `--user` runs the autoscaler as your user, so it can read the kubeconfig.
- `--network host` lets it reach an API server on the host's loopback address, such as a local kind or k3d cluster, and
  serves port 8080 on the host.

Once the autoscaler has listed the cluster's nodes, it serves two HTTP endpoints on port 8080. Until then, nothing
listens on the port, so the first request retries while the connection is refused. `/healthz` returns 200. `/last-poll`
returns 200 when the last poll succeeded and 500 when it failed, for example because the ConfigMap or the target is
missing:

```bash
curl -i --retry 10 --retry-connrefused --retry-delay 1 http://localhost:8080/healthz
curl -i http://localhost:8080/last-poll
```

If the requests keep failing, read the autoscaler's output with `docker logs cpa`.

Stop the container when you're done:

```bash
docker rm -f cpa
rm "$CPA_KUBECONFIG"
```

### Debug with a dev variant

The dev variants run as root and include `bash`, coreutils, findutils, and the package manager (`apt` on Debian, `apk`
on Alpine). Use them to inspect the image, not to run the autoscaler:

```bash
docker run --rm --entrypoint bash dhi.io/cluster-proportional-autoscaler:1-dev -c 'id -u; readlink /cluster-proportional-autoscaler'
```

The output is `0` and `/usr/bin/cluster-proportional-autoscaler`.

## Non-hardened images vs. Docker Hardened Images

Compared with the upstream image `registry.k8s.io/cpa/cluster-proportional-autoscaler:v1.11.0`:

- **Image and tags.** The image is `dhi.io/cluster-proportional-autoscaler`, and its tags have no `v` prefix: use
  `1.11.0`, not `v1.11.0`.
- **Entrypoint.** The entrypoint is `/cluster-proportional-autoscaler`, as upstream, so manifests that set
  `command: [/cluster-proportional-autoscaler, ...]` or only `args` work unchanged.
- **User.** The runtime variants run as UID and GID `65532` instead of `65535`. The autoscaler writes nothing outside
  `/tmp`, which any user can write to, so a pod that sets `runAsUser: 65535` also works.
- **Version output.** `--version` prints `v1.11.0`. The upstream image prints `UNKNOWN`.
- **License files.** The license files are in `/usr/share/licenses/cluster-proportional-autoscaler/` rather than
  `/LICENSES/`.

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
