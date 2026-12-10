## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kata-containers-kata-monitor:<tag>`
- Mirrored image: `<your-namespace>/dhi-kata-containers-kata-monitor:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start a kata-containers-kata-monitor image

kata-monitor is the per-node metrics daemon of [Kata Containers](https://github.com/kata-containers/kata-containers). It
finds the Kata sandboxes on its node under `/run/vc/sbs` (Go runtime) and `/run/kata` (runtime-rs), scrapes each sandbox
shim over its `shim-monitor.sock`, labels the samples with the pod's CRI metadata read from the containerd socket, and
serves the result on port 8090 for Prometheus. Upstream's
[kata-monitor README](https://github.com/kata-containers/kata-containers/blob/4.4.0/src/runtime/cmd/kata-monitor/README.md)
documents every flag and metric.

Kata Containers ships one release line at a time, and the image follows it:

- Debian 13 tags include `4`, `4.4`, `4.4.0` and `4.4.0-debian13`.
- Alpine 3.24 tags include `4-alpine3.24`, `4.4-alpine3.24` and `4.4.0-alpine3.24`.
- Variants append `-dev`, `-fips` or `-fips-dev`, for example `4-fips` or `4-alpine3.24-fips-dev`.

Without arguments the image prints its flags and exits:

```bash
$ docker run --rm dhi.io/kata-containers-kata-monitor:4
```

### Run kata-monitor on a Kata node

The image runs as the nonroot user (UID 65532) by default, but kata-monitor has to be root on the node. Kata shims
create `shim-monitor.sock` with mode `0600` inside root-owned sandbox directories with mode `0700`, and the containerd
socket is owned by root. With the default user, kata-monitor still starts and serves its own endpoints, but it logs
`cannot monitor /run/vc/sbs, retry in 60 sec.` with `error="permission denied"`, lists no sandboxes, and reports no
sandbox metrics.

Override the user to `0:0` and keep everything else locked down: mount the host directories read-only, drop all
capabilities, and use a read-only root filesystem. kata-monitor writes no files. It listens on `127.0.0.1:8090` by
default, which can't be reached from outside the container, so pass `-listen-address=0.0.0.0:8090`:

```bash
$ docker run -d --name kata-monitor \
  --user 0:0 --read-only --cap-drop ALL --security-opt no-new-privileges \
  -v /run/vc/sbs:/run/vc/sbs:ro \
  -v /run/kata:/run/kata:ro \
  -v /run/containerd:/run/containerd:ro \
  -p 8090:8090 \
  dhi.io/kata-containers-kata-monitor:4 \
  -listen-address=0.0.0.0:8090
```

- Root without capabilities can still read the sockets because root owns them. It can't read files that other users own
  with mode `0600`.
- Mount the `/run/containerd` directory rather than the socket file, as upstream does. containerd re-creates its socket
  when it restarts, and a mount of the old socket file then fails with `connection refused`.
- `-runtime-endpoint` defaults to `/run/containerd/containerd.sock`. If your node keeps the socket elsewhere (k3s uses
  `/run/k3s/containerd/containerd.sock`), mount that directory instead and pass its socket path to `-runtime-endpoint`.

## Common kata-containers-kata-monitor use cases

### Read the metrics

`http://localhost:8090/` lists the endpoints. `/sandboxes` lists the sandbox IDs kata-monitor found, and `/metrics`
returns every sandbox's metrics with `sandbox_id`, `cri_uid`, `cri_name` and `cri_namespace` labels added, plus
kata-monitor's own `kata_monitor_*` metrics:

```bash
$ curl http://localhost:8090/sandboxes
6fcf0a90b01e90d8747177aa466c3462d02e02a878bc393649df83d4c314af0c
$ curl http://localhost:8090/metrics
```

- `/metrics?sandbox=<id>` returns the raw metrics of one sandbox's shim, without the added labels.
- `/metrics?filter_family=<prefix>` keeps only the sandbox metric families whose names start with that prefix, for
  example `kata_hypervisor`. A filtered scrape omits kata-monitor's own `kata_monitor_*` metrics, even when the prefix
  matches them.
- `/agent-url?sandbox=<id>` and the profiling proxies under `/debug/pprof/` (`?sandbox=<id>`) forward to the sandbox's
  shim. The profiling endpoints answer only when the Kata configuration sets `enable_pprof = true`.
- The CRI labels are filled in about 5 seconds after a sandbox appears. Until then they are empty.
- `kata_monitor_running_shim_count` is updated after each scrape, so it reports the shim count of the previous scrape.

### Deploy with the kata-deploy Helm chart

Upstream's kata-deploy Helm chart deploys kata-monitor when `monitor.enabled` is `true`. The chart already runs it as
`runAsUser: 0` and `runAsGroup: 0` with read-only mounts of `/run/containerd`, `/run/vc/sbs` and `/run/kata`, so
switching the image reference keeps upstream's behavior. Save these values as `kata-monitor-values.yaml`. The
`securityContext` repeats the chart's user override and adds the hardening from the previous section:

```yaml
imagePullSecrets:
  - name: dhi-pull
monitor:
  enabled: true
  image:
    reference: dhi.io/kata-containers-kata-monitor
    tag: "4"
  securityContext:
    runAsUser: 0
    runAsGroup: 0
    privileged: false
    allowPrivilegeEscalation: false
    readOnlyRootFilesystem: true
    capabilities:
      drop: ["ALL"]
```

Create the pull secret in the namespace you install the chart into, then install or upgrade the release:

```bash
$ kubectl create secret docker-registry dhi-pull \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<access-token>
$ helm upgrade --install kata-deploy oci://ghcr.io/kata-containers/kata-deploy-charts/kata-deploy \
  --version 4.4.0 -f kata-monitor-values.yaml
```

- `imagePullSecrets` applies to every pod the chart creates. Without `monitor.image.tag`, the chart uses its own
  version, such as `4.4.0`, which the image also publishes.
- For the FIPS image, set `tag` to `4-fips`.
- For TLS, create a Secret with `cert.pem` and `key.pem` and set `monitor.tls.secretName` to its name. The chart mounts
  it at `/etc/kata-monitor/certs`.

### Deploy as a DaemonSet

Without the chart, the `securityContext` below is required: it overrides the image's default user, for the reasons in
[Run kata-monitor on a Kata node](#run-kata-monitor-on-a-kata-node). Save it as `kata-monitor.yaml`:

```yaml
apiVersion: apps/v1
kind: DaemonSet
metadata:
  name: kata-monitor
  namespace: kata-system
  labels:
    app.kubernetes.io/name: kata-monitor
spec:
  selector:
    matchLabels:
      app.kubernetes.io/name: kata-monitor
  template:
    metadata:
      labels:
        app.kubernetes.io/name: kata-monitor
    spec:
      imagePullSecrets:
        - name: dhi-pull
      containers:
        - name: kata-monitor
          image: dhi.io/kata-containers-kata-monitor:4
          args:
            - -listen-address=0.0.0.0:8090
          ports:
            - name: metrics
              containerPort: 8090
          # Override of the image default user (65532): the sockets kata-monitor reads are owned by root.
          securityContext:
            runAsUser: 0
            runAsGroup: 0
            privileged: false
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop: ["ALL"]
          volumeMounts:
            - name: containerd
              mountPath: /run/containerd
              readOnly: true
            - name: go-runtime-sbs
              mountPath: /run/vc/sbs
              readOnly: true
            - name: runtime-rs-sbs
              mountPath: /run/kata
              readOnly: true
      volumes:
        - name: containerd
          hostPath:
            path: /run/containerd
            type: Directory
        - name: go-runtime-sbs
          hostPath:
            path: /run/vc/sbs
            type: DirectoryOrCreate
        - name: runtime-rs-sbs
          hostPath:
            path: /run/kata
            type: DirectoryOrCreate
```

```bash
$ kubectl create namespace kata-system
$ kubectl -n kata-system create secret docker-registry dhi-pull \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<access-token>
$ kubectl apply -f kata-monitor.yaml
$ kubectl -n kata-system rollout status daemonset kata-monitor
```

### Scrape with Prometheus

This scrape job finds kata-monitor pods from both the chart and the DaemonSet above, and adds the node name:

```yaml
scrape_configs:
  - job_name: kata-monitor
    kubernetes_sd_configs:
      - role: pod
    relabel_configs:
      - source_labels: [__meta_kubernetes_pod_label_app_kubernetes_io_name, __meta_kubernetes_pod_container_port_number]
        regex: kata-monitor;8090
        action: keep
      - source_labels: [__meta_kubernetes_pod_node_name]
        target_label: node
```

With TLS enabled, add `scheme: https` and a `tls_config` to the job. Prometheus connects to each pod IP, so it accepts a
certificate only if that certificate is valid for the name it verifies. Pod IPs change when pods restart, so give every
kata-monitor certificate a common DNS SAN and set `server_name` to it:

```yaml
    scheme: https
    tls_config:
      ca_file: /etc/prometheus/kata-monitor-ca.pem
      server_name: kata-monitor.kata-system.svc
```

The name doesn't need to resolve, because Prometheus still connects to the discovered address. Without `server_name`,
each certificate must carry its pod's IP address as a SAN. The `localhost` certificate in the next section is only for
the local `curl` example.

### Serve metrics over TLS

kata-monitor serves HTTPS when you pass `-tls-cert-file` and `-tls-key-file`. `-tls-min-version` accepts `VersionTLS12`
(the default) or `VersionTLS13`. `-tls-cipher-suites` takes comma-separated IANA suite names for TLS 1.2 and can't be
combined with `VersionTLS13`. Upstream mounts the certificate and key at `/etc/kata-monitor/certs`.

With all capabilities dropped, root in the container can read the key only if root owns it, so this example hands the
files to root. Files in a Kubernetes Secret volume are already owned by root. The example replaces the container from
the previous section, which uses the same name and port:

```bash
$ docker rm -f kata-monitor
$ mkdir certs
$ openssl req -x509 -newkey rsa:2048 -nodes -days 365 -subj "/CN=localhost" \
  -addext "subjectAltName=DNS:localhost" -keyout certs/key.pem -out certs/cert.pem
$ sudo chown -R root:root certs
$ docker run -d --name kata-monitor \
  --user 0:0 --read-only --cap-drop ALL --security-opt no-new-privileges \
  -v /run/vc/sbs:/run/vc/sbs:ro \
  -v /run/kata:/run/kata:ro \
  -v /run/containerd:/run/containerd:ro \
  -v "$PWD/certs:/etc/kata-monitor/certs:ro" \
  -p 8090:8090 \
  dhi.io/kata-containers-kata-monitor:4 \
  -listen-address=0.0.0.0:8090 \
  -tls-cert-file=/etc/kata-monitor/certs/cert.pem \
  -tls-key-file=/etc/kata-monitor/certs/key.pem \
  -tls-min-version=VersionTLS12
$ curl --cacert certs/cert.pem https://localhost:8090/sandboxes
```

### Use the FIPS variants

The FIPS variants build kata-monitor with the Go Cryptographic Module v1.0.0, with FIPS mode on by default
(`fips140=on`). kata-monitor uses cryptography only for its own TLS server: its connections to the shims and to
containerd are plain unix sockets. With TLS enabled, approved cipher suites work, and a client that offers only
ChaCha20-Poly1305 over TLS 1.2 fails the handshake. Replace the TLS container from the previous section with the FIPS
image, using the same certificate, then try:

```bash
$ docker rm -f kata-monitor
$ docker run -d --name kata-monitor \
  --user 0:0 --read-only --cap-drop ALL --security-opt no-new-privileges \
  -v /run/vc/sbs:/run/vc/sbs:ro \
  -v /run/kata:/run/kata:ro \
  -v /run/containerd:/run/containerd:ro \
  -v "$PWD/certs:/etc/kata-monitor/certs:ro" \
  -p 8090:8090 \
  dhi.io/kata-containers-kata-monitor:4-fips \
  -listen-address=0.0.0.0:8090 \
  -tls-cert-file=/etc/kata-monitor/certs/cert.pem \
  -tls-key-file=/etc/kata-monitor/certs/key.pem \
  -tls-min-version=VersionTLS12
$ curl --cacert certs/cert.pem --tls-max 1.2 --ciphers ECDHE-RSA-CHACHA20-POLY1305 https://localhost:8090/sandboxes
```

The FIPS variants also include OpenSSL with its FIPS provider active, for OS-level tooling. kata-monitor doesn't use
OpenSSL. The provider refuses non-approved algorithms such as MD5:

```bash
$ docker run --rm --entrypoint openssl dhi.io/kata-containers-kata-monitor:4-fips dgst -md5 /etc/os-release
Error setting digest
```

### Debug with a dev variant

The `-dev` and `-fips-dev` variants run as root and include a shell and a package manager: `apt` on Debian 13 and `apk`
on Alpine 3.24. Use one to look at what kata-monitor sees on a node:

```bash
$ docker run --rm -v /run/vc/sbs:/run/vc/sbs:ro --entrypoint /bin/bash \
  dhi.io/kata-containers-kata-monitor:4-dev -c 'ls -l /run/vc/sbs/*/'
```

On the Alpine 3.24 dev variants, use `/bin/sh`.

## Non-hardened images vs. Docker Hardened Images

- User: the upstream image runs as root. The runtime and FIPS variants run as UID 65532, and the `dev` variants as root.
  kata-deploy's Helm chart sets the user to `0` itself. Plain DaemonSet manifests need the `securityContext` override in
  [Deploy as a DaemonSet](#deploy-as-a-daemonset).
- Environment: the upstream image sets `SSL_CERT_FILE`. Only the Debian 13 FIPS variants set it here, because
  kata-monitor makes no outbound TLS connections. The CA bundle is still at `/etc/ssl/certs/ca-certificates.crt`.
- Version: `kata-monitor --version` reports `Version: 0.3.0` in both images. Its `Git commit` line shows the 4.4.0 tag
  commit `f9cbda4d…`, where the upstream image shows `3fa2b14e…`. Both commits have the same `src/runtime` source.
- Platforms: the image is published for `linux/amd64` and `linux/arm64`. Upstream also publishes `ppc64le` and `s390x`.
- Base files: the upstream image includes `/etc/services`, `/etc/protocols` and `/etc/mime.types` from its distroless
  base. The Debian 13 image has none of them, and the Alpine 3.24 image has only `/etc/services` and `/etc/protocols`.
  kata-monitor doesn't read them.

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
