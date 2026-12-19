## How to use this image

The non-FIPS examples use the public image. If you've mirrored the repository for your own use (for example, to your
Docker Hub namespace), update those commands to reference your mirror.

For example:

- Public image: `dhi.io/prow-ghproxy:<tag>`
- Mirrored image: `<your-namespace>/dhi-prow-ghproxy:<tag>`

Before pulling the public image, run `docker login dhi.io`. FIPS tags require a repository mirror; see the FIPS example
below.

ghProxy is a reverse proxy HTTP cache for the GitHub API. Prow components send their GitHub API requests through it so
that they share one cache and use fewer API tokens. Configuration and deployment are documented upstream at
https://docs.prow.k8s.io/docs/ghproxy/. This image is the hardened stand-in for
`us-docker.pkg.dev/k8s-infra-prow/images/ghproxy`.

Upstream publishes no releases. It builds every commit to Prow's main branch and tags the image `v<YYYYMMDD>-<commit>`.
This image is versioned by the date of the upstream commit, as `YYYY.MM.DD`, and the `YYYY.MM` and `YYYY` tags follow
the newest build. Debian 13 tags have no distribution suffix or end in a suffix such as `-debian13` or `-debian`, and
Alpine 3.24 tags end in a suffix such as `-alpine3.24` or `-alpine`. Variants add `-dev`, `-fips`, or `-fips-dev` at the
end of the tag.

## Start a Prow ghProxy image

The entrypoint is `/ko-app/ghproxy`, the same path as in the upstream image, and the image sets no command. Arguments
that you pass to the container are ghProxy flags. Runtime tags, including `-fips` tags, run as uid and gid 65532 and
contain no shell. `-dev` tags run as root and include a shell and a package manager.

### Show the available flags

ghProxy has no version flag. To list its flags, run:

```bash
docker run --rm dhi.io/prow-ghproxy:<tag> --help
```

### Basic usage

With no flags, ghProxy caches responses in memory and proxies requests to `https://api.github.com`. Use `--upstream` to
point it at another GitHub API endpoint. The in-memory cache is lost when the container stops.

```bash
docker run -d --name ghproxy -p 8888:8888 -p 8081:8081 -p 9090:9090 dhi.io/prow-ghproxy:<tag>
```

ghProxy listens on these ports by default:

- `8888`: the proxy (`--port`)
- `8081`: liveness at `/healthz` and readiness at `/healthz/ready` (`--health-port`)
- `9090`: Prometheus metrics at `/metrics` (`--metrics-port`)
- `6060`: Go pprof profiling (`--pprof-port`). Keep this port private, as described below.

ghProxy takes a few seconds to start, and requests sent before it's ready get a connection reset. Wait until the
readiness endpoint returns `OK`:

```bash
until curl -fs http://localhost:8081/healthz/ready; do sleep 1; done
```

Then send the same request twice through the proxy:

```bash
curl -sS -o /dev/null -D - http://localhost:8888/repos/kubernetes-sigs/prow | grep -i x-cache-mode
curl -sS -o /dev/null -D - http://localhost:8888/repos/kubernetes-sigs/prow | grep -i x-cache-mode
```

The first response has `X-Cache-Mode: MISS`. The second has `X-Cache-Mode: REVALIDATED`: ghProxy revalidated its cached
copy with a conditional request. GitHub doesn't count an authenticated conditional request that returns
`304 Not Modified` against the token's primary rate limit. Requests without a token, like these, are limited to 60 an
hour. Prow components send their token in the `Authorization` header, and ghProxy forwards it.

Check metrics:

```bash
curl http://localhost:9090/metrics
```

The metrics include `ghcache_*` series, such as `ghcache_responses` by cache mode.

The other `docker run` examples in this guide are alternatives to this one. They reuse the container name `ghproxy` and
host port 8888, so each starts by removing the previous container:

```bash
docker rm -f ghproxy
```

### Keep the pprof port private

ghProxy always serves Go pprof on port 6060, and no flag turns it off. `--pprof-port` only moves it. The endpoints under
`/debug/pprof/` return the process command line and CPU and memory profiles to anyone who can reach the port. The image
declares 6060 with its other ports, so `docker run -P` publishes it. Upstream declares no ports.

- Don't publish 6060 with `-p 6060:6060` or `-P`. Publish only the ports you need, as in the examples in this guide.
- Don't add 6060 to a Kubernetes Service.
- In Kubernetes, restrict ingress to the pod with a NetworkPolicy, as shown in the Kubernetes example below.

## Common Prow ghProxy use cases

### Persist the cache on disk

Set `--cache-dir` and `--cache-sizeGB` together to use a disk cache. If you set only one of them, ghProxy exits at
startup with `--cache-dir and --cache-sizeGB must be specified together`.

```bash
docker rm -f ghproxy
docker volume create ghproxy-cache
docker run -d --name ghproxy -p 8888:8888 \
  -v ghproxy-cache:/cache \
  dhi.io/prow-ghproxy:<tag> --cache-dir=/cache --cache-sizeGB=10
```

The image provides `/cache`, owned by `65532:65532` and writable by UID 65532. A new named volume mounted there takes
that ownership. If you bind-mount a host directory instead, make it writable by UID 65532 first, for example with
`sudo chown 65532:65532 /path/to/cache`. ghProxy doesn't fail when it can't write to the cache directory. It starts and
answers requests, but it can't store responses, so every request is a `MISS`.

### Use Redis as the cache

Use `--redis-address` instead of `--cache-dir` to keep the cache in Redis. With no password set, Redis runs in protected
mode and refuses commands from other containers. ghProxy still starts, but it caches nothing. Set a password, and give
ghProxy the password in a file with `--redis-secret-file`. The file must be readable by uid 65532.

```bash
docker rm -f ghproxy
docker network create ghproxy-net
docker run -d --name redis --network ghproxy-net \
  dhi.io/redis:8 redis-server /etc/redis/redis.conf --requirepass <password>
printf '%s' '<password>' > redis-password
docker run -d --name ghproxy --network ghproxy-net -p 8888:8888 \
  -v "$PWD/redis-password:/etc/ghproxy/redis-password:ro" \
  dhi.io/prow-ghproxy:<tag> \
  --redis-address=redis:6379 --redis-secret-file=/etc/ghproxy/redis-password
```

If Redis uses ACL users, add `--redis-username`. ghProxy requires `--redis-secret-file` with it.

### Point Prow components at ghProxy

Prow's documentation recommends these flags for every Prow component that uses the GitHub API. The second endpoint is
the fallback when ghProxy is unavailable.

```text
--github-endpoint=http://ghproxy
--github-endpoint=https://api.github.com
```

Replace `http://ghproxy` with the address of your instance. In the Kubernetes example below, `http://ghproxy` is the
Service in the `prow` namespace.

### Deploy on Kubernetes

Create an image pull secret for `dhi.io` in the namespace:

```bash
kubectl create namespace prow
kubectl -n prow create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<access-token>
```

The following manifest is based on Prow's starter manifest. ghProxy doesn't support more than one replica, so it runs
one replica with the `Recreate` strategy.

```yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  namespace: prow
  name: ghproxy
spec:
  accessModes:
    - ReadWriteOnce
  resources:
    requests:
      storage: 100Gi
---
apiVersion: apps/v1
kind: Deployment
metadata:
  namespace: prow
  name: ghproxy
  labels:
    app: ghproxy
spec:
  replicas: 1
  strategy:
    type: Recreate
  selector:
    matchLabels:
      app: ghproxy
  template:
    metadata:
      labels:
        app: ghproxy
    spec:
      imagePullSecrets:
        - name: dhi-pull-secret
      securityContext:
        runAsNonRoot: true
        runAsUser: 65532
        runAsGroup: 65532
        fsGroup: 65532
      containers:
        - name: ghproxy
          image: dhi.io/prow-ghproxy:<tag>
          args:
            - --cache-dir=/cache
            - --cache-sizeGB=99
          ports:
            - name: main
              containerPort: 8888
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
            - name: cache
              mountPath: /cache
      volumes:
        - name: cache
          persistentVolumeClaim:
            claimName: ghproxy
---
apiVersion: v1
kind: Service
metadata:
  namespace: prow
  name: ghproxy
  labels:
    app: ghproxy
spec:
  selector:
    app: ghproxy
  ports:
    - name: main
      port: 80
      targetPort: 8888
    - name: metrics
      port: 9090
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  namespace: prow
  name: ghproxy
spec:
  podSelector:
    matchLabels:
      app: ghproxy
  policyTypes:
    - Ingress
  ingress:
    - from:
        - podSelector: {}
      ports:
        - port: 8888
        - port: 9090
```

- `fsGroup: 65532` makes the volume writable by the image's user. The upstream manifest sets no security context because
  the upstream image runs as root.
- The NetworkPolicy admits only ports 8888 and 9090, and only from pods in the `prow` namespace. Change `from` to match
  where your Prow components run. Most network plugins let the kubelet's probes on port 8081 through without a rule; if
  yours doesn't, add port 8081 for the node addresses.
- The upstream manifest also sets `--push-gateway=pushgateway` and `--serve-metrics=true`. When you set
  `--push-gateway`, also set `--serve-metrics=true`, or ghProxy stops serving `/metrics`. Without `--push-gateway`,
  `/metrics` is served by default.
- With `readOnlyRootFilesystem: true`, ghProxy writes only to `/cache`. If you add `--profile-memory-usage`, which
  writes heap profiles to `/tmp`, mount an `emptyDir` volume at `/tmp`.

## Non-hardened images vs. Docker Hardened Images

### Cache written by the upstream image

The upstream image runs as root, so an existing cache volume holds files owned by root. This image runs as uid 65532 and
can read that cache but can't add to it, so every new request is a `MISS`. In Kubernetes, `fsGroup: 65532` gives the
group 65532 write access to the volume's files when it is mounted, for storage that supports `fsGroup`. Otherwise,
delete the cache contents or change their owner to `65532:65532`. The cache holds only GitHub API responses, so ghProxy
fills it again.

### FIPS variants

In FIPS variants, ghProxy uses the Go Cryptographic Module for its TLS connections to GitHub and for hashing, and the
image includes the OpenSSL FIPS provider. The variants run with `fips140=on`, the Go default for this build, and set no
`GODEBUG`.

Don't set `GODEBUG=fips140=only` with the disk cache. The disk cache names its files with MD5, which is not a security
use, but `fips140=only` refuses MD5. Requests that use the disk cache then fail: ghProxy logs a
`crypto/md5: use of MD5 is not allowed in FIPS 140-only mode` panic, and the client gets an empty reply or waits until
it times out. Without `--cache-dir`, the in-memory cache works with `fips140=only`.

To run this example, you need a
[paid Docker Hardened Images subscription with FIPS access](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant).
[Mirror the `prow-ghproxy` repository](https://docs.docker.com/dhi/how-to/mirror/) into your organization's Docker Hub
namespace and wait for the FIPS tag to appear. Run `docker login` with credentials that can pull from the mirror, then
replace `YOUR_NAMESPACE` with your mirror's namespace:

```bash
docker rm -f ghproxy
docker run -d --name ghproxy -p 8888:8888 -e GODEBUG=fips140=only \
  YOUR_NAMESPACE/dhi-prow-ghproxy:2026.12.14-fips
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
