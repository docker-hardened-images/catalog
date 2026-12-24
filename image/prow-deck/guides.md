## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/prow-deck:<tag>`
- Mirrored image: `<your-namespace>/dhi-prow-deck:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

Deck is Prow's web front end. It reads ProwJobs from Kubernetes and serves the dashboard, its JSON API and the Spyglass
artifact viewer; it doesn't run jobs. See the
[upstream documentation](https://docs.prow.k8s.io/docs/components/core/deck/). This image keeps the upstream entrypoint
and flags, but every file that Deck reads must be readable by the nonroot user.

Upstream publishes no releases. It builds every commit to Prow's main branch and tags the image `v<YYYYMMDD>-<commit>`.
This image is versioned by the UTC date of the upstream commit, as `YYYY.MM.DD`, and the `YYYY.MM` and `YYYY` tags
follow the newest build. Debian 13 tags have no distribution suffix or end in `-debian13` or `-debian`, and Alpine 3.24
tags end in `-alpine3.24` or `-alpine`. Variants add `-dev`, `-fips`, or `-fips-dev` at the end of the tag.

### What's included in this Prow Deck image

This Docker Hardened Prow Deck image includes:

- **deck**: the server, at `/ko-app/deck`, the same path as in the upstream image.
- **git**: used by Deck to clone repositories over HTTPS for in-repository configuration and pull request history.
- **aws-iam-authenticator**: the Kubernetes exec credential helper for Amazon EKS build clusters.
- **gke-gcloud-auth-plugin**: the Kubernetes exec credential helper for Google Kubernetes Engine build clusters.
- **kubelogin**: the Kubernetes exec credential helper for Azure Kubernetes Service build clusters that use Microsoft
  Entra ID.

The three helpers are on `PATH` and at their upstream `/usr/local/bin` paths, so kubeconfig `exec.command` entries can
stay the same.

## Start a Prow Deck image

The entrypoint is `/ko-app/deck` and the image sets no command, so arguments that you pass to the container are Deck
flags. Runtime tags, including `-fips` tags, run as uid and gid 65532 (`nonroot`, home directory `/home/nonroot`).
`-dev` tags run as root and include bash and a package manager. To list Deck's flags, run:

```bash
docker run --rm dhi.io/prow-deck:<tag> --help
```

### Basic usage

Deck needs `--config-path` and a Kubernetes cluster with Prow's ProwJob custom resource definition, a namespace for
ProwJobs and a namespace for their Pods:

```bash
kubectl apply --server-side -f https://raw.githubusercontent.com/kubernetes-sigs/prow/main/config/prow/cluster/prowjob-crd/prowjob_customresourcedefinition.yaml
kubectl create namespace prow
kubectl create namespace test-pods
```

Write a minimal Prow configuration, and copy a kubeconfig for the cluster to `prow/kubeconfig`. Its current context is
the cluster that holds the ProwJobs, and its server address must be reachable from inside the container: `127.0.0.1` is
the container itself. Deck runs as uid and gid 65532, and a kubeconfig with mode `0600` fails with `permission denied`.
Make the copy readable by group 65532, not by every user; this assumes Docker Engine without user namespace remapping.

```bash
mkdir -p prow
cat > prow/config.yaml <<'EOF'
prowjob_namespace: prow
pod_namespace: test-pods
EOF
chmod 640 prow/kubeconfig
sudo chgrp 65532 prow/kubeconfig
```

Start Deck and check that it is ready:

```bash
docker run -d --name prow-deck -p 8080:8080 -p 8081:8081 \
  -v "$PWD/prow/config.yaml:/etc/config/config.yaml:ro" \
  -v "$PWD/prow/kubeconfig:/etc/kubeconfig/config:ro" \
  dhi.io/prow-deck:<tag> \
  --config-path=/etc/config/config.yaml --kubeconfig=/etc/kubeconfig/config
curl -fsS --retry 30 --retry-delay 1 --retry-all-errors http://localhost:8081/healthz/ready
curl -s http://localhost:8080/ | grep -o 'prow_bundle.min.js?v=[^"]*'
```

Readiness returns `OK`. Deck has no version flag; its pages load their scripts with the upstream build tag, for example
`prow_bundle.min.js?v=v20261222-35ab9b8b5`.

Deck only displays ProwJobs; Prow's other components create and run them. To see one on the dashboard at
http://localhost:8080, create it by hand:

```bash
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
status:
  state: triggered
EOF
kubectl create -f prowjob.yaml
```

Deck reloads its job list every 30 seconds. After the next reload, its API returns the job:

```bash
curl -s http://localhost:8080/prowjobs.js | grep -o '"job":"hello"'
```

Deck listens on these ports by default:

- `8080`: the dashboard and its JSON API
- `8081`: liveness at `/healthz` and readiness at `/healthz/ready` (`--health-port`)
- `9090`: Prometheus metrics at `/metrics` (`--metrics-port`)
- `6060`: Go pprof profiling (`--pprof-port`)

### Keep the pprof port private

Deck always serves unauthenticated profiles and its process arguments on port 6060; `--pprof-port` moves the listener
but doesn't disable it. The image declares the port, so `docker run -P` publishes it too: publish ports one by one
instead, and for local profiling use `-p 127.0.0.1:6060:6060`. On Kubernetes, keep 6060 out of Services and restrict
ingress to it with a NetworkPolicy.

## Common Prow Deck use cases

### Deploy on Kubernetes

Install the ProwJob CRD, create the namespaces, and write `prow/config.yaml` as shown under Basic usage. You don't need
the kubeconfig or Docker container from that example. From Prow's
[`config/prow/cluster/starter/starter-gcs.yaml`](https://github.com/kubernetes-sigs/prow/blob/main/config/prow/cluster/starter/starter-gcs.yaml),
apply the `deck` ServiceAccount in `prow`, and the `deck` Roles and RoleBindings in `prow` and `test-pods`. Use your
existing Prow plugins configuration or create this minimal file for standalone Deck:

```bash
cat > prow/plugins.yaml <<'EOF'
plugins: {}
EOF
```

Then create the ConfigMaps, the GitHub App secret, and an image pull secret:

```bash
kubectl -n prow create configmap config --from-file=config.yaml=prow/config.yaml
kubectl -n prow create configmap plugins --from-file=plugins.yaml=prow/plugins.yaml
kubectl -n prow create secret generic github-token \
  --from-literal=appid=<app-id> --from-file=cert=<path-to-private-key.pem>
kubectl -n prow create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<access-token>
```

The following Deployment uses a read-only root filesystem and mounts the writable directories Deck needs. Inside the
cluster, Deck uses its ServiceAccount. The pod needs outbound HTTPS access to `api.github.com` for REST and GraphQL
requests. If you already run ghproxy, you can configure Deck to use its reachable REST and GraphQL URLs instead. Hook
and Tide are optional: set `--hook-url` to a running Hook's plugin-help endpoint or `--tide-url` to a running Tide
service only if you want to display their data.

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  namespace: prow
  name: deck
  labels:
    app: deck
spec:
  replicas: 2
  selector:
    matchLabels:
      app: deck
  template:
    metadata:
      labels:
        app: deck
    spec:
      serviceAccountName: deck
      imagePullSecrets:
        - name: dhi-pull-secret
      securityContext:
        runAsNonRoot: true
        runAsUser: 65532
        runAsGroup: 65532
      containers:
        - name: deck
          image: dhi.io/prow-deck:<tag>
          args:
            - --config-path=/etc/config/config.yaml
            - --plugin-config=/etc/plugins/plugins.yaml
            - --github-endpoint=https://api.github.com
            - --github-graphql-endpoint=https://api.github.com/graphql
            - --spyglass=true
            - --github-app-id=$(GITHUB_APP_ID)
            - --github-app-private-key-path=/etc/github/cert
          env:
            - name: GITHUB_APP_ID
              valueFrom:
                secretKeyRef:
                  name: github-token
                  key: appid
          ports:
            - name: http
              containerPort: 8080
          livenessProbe:
            httpGet:
              path: /healthz
              port: 8081
          readinessProbe:
            httpGet:
              path: /healthz/ready
              port: 8081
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
            - name: plugins
              mountPath: /etc/plugins
              readOnly: true
            - name: github-token
              mountPath: /etc/github
              readOnly: true
            - name: var-tmp
              mountPath: /var/tmp
            - name: home
              mountPath: /home/nonroot
      volumes:
        - name: config
          configMap:
            name: config
        - name: plugins
          configMap:
            name: plugins
        - name: github-token
          secret:
            secretName: github-token
        - name: var-tmp
          emptyDir: {}
        - name: home
          emptyDir: {}
---
apiVersion: v1
kind: Service
metadata:
  namespace: prow
  name: deck
spec:
  selector:
    app: deck
  ports:
    - port: 80
      targetPort: 8080
```

- Secret and ConfigMap volumes default to mode `0644`, so uid 65532 can read them. Files that you mount another way,
  such as kubeconfigs, GCS or S3 credentials, the OAuth configuration and the cookie secret, need the same access.
- With a GitHub token or GitHub App, Deck's git client creates its cache in `/var/tmp` at startup. If `/var/tmp` isn't
  writable, Deck exits with `Error getting Git client` and `read-only file system`. With Docker's `--read-only`, add
  `--tmpfs /var/tmp:uid=65532,gid=65532`; on Alpine tags, a plain `--tmpfs /var/tmp` isn't writable by uid 65532.
- The `emptyDir` at `/home/nonroot` holds the credential helpers' token caches (see below). If you add
  `--profile-memory-usage`, which writes heap profiles to `/tmp`, also mount an `emptyDir` at `/tmp`.

### Static, template and lens files

Deck finds its web assets through `KO_DATA_PATH`, which is `/usr/share/prow-deck` in this image and `/var/run/ko`
upstream. If your deployment passes upstream's explicit values, `--static-files-location=/var/run/ko/static`,
`--template-files-location=/var/run/ko/template` and `--spyglass-files-location=/var/run/ko/lenses`, they keep working
through links in `/run/ko`. A runtime that mounts a tmpfs on `/run` hides those links, and Deck then answers `/` with an
error and logs `open /var/run/ko/template/base.html: no such file or directory`. There, drop the three flags, or point
them at `/usr/share/prow-deck/static`, `/usr/share/prow-deck/template` and `/usr/share/prow-deck/lenses`.

### Connect to build clusters

Deck reads job Pod logs from build clusters for its `/log` endpoint and Spyglass's Pod lenses. Each context in the
kubeconfig that `--kubeconfig` or `--kubeconfig-dir` loads is a build cluster, named after the context. Clusters that
authenticate with `aws-iam-authenticator`, `gke-gcloud-auth-plugin` or `kubelogin` can keep their kubeconfig `exec`
entries. kubelogin and gcloud cache tokens under `/home/nonroot`, so with a read-only root filesystem, mount an
`emptyDir` there.

Except on Debian 13 FIPS tags, the image includes gcloud and Python 3.13 for the GKE plugin's default mode, which the
upstream image lacks. Debian 13 FIPS tags ship the plugin without gcloud, as upstream does: use
`--use_application_default_credentials` in the kubeconfig's `exec` arguments, for example with GKE Workload Identity, or
an access token in the `CLOUDSDK_AUTH_ACCESS_TOKEN` variable. The default mode fails there with
`exec: "gcloud": executable file not found in $PATH`.

## Non-hardened images vs. Docker Hardened Images

| Upstream                             | This image                                                     |
| ------------------------------------ | -------------------------------------------------------------- |
| Runs as root                         | Runtime tags run as uid 65532; `-dev` tags run as root         |
| `KO_DATA_PATH=/var/run/ko`           | `KO_DATA_PATH=/usr/share/prow-deck`, with links from `/run/ko` |
| OpenSSH and `/github_known_hosts`    | Not shipped; Deck clones over HTTPS only                       |
| BusyBox `sh` and `apk`               | `sh` is dash; `apk` or `apt` only on `-dev` tags               |
| GKE plugin without gcloud            | With gcloud and Python 3.13, except on the Debian 13 FIPS tags |
| Helpers as files in `/usr/local/bin` | Newer releases, under `/usr`, linked from `/usr/local/bin`     |
| `linux/amd64`                        | `linux/amd64` and `linux/arm64`                                |

Every tag has `/bin/sh`, so `docker exec -it prow-deck sh` works for debugging. The Debian 13 FIPS runtime tags have no
other tools, such as `ls`; use `docker cp` or Docker Debug there.

### FIPS variants

In FIPS variants, Deck and the three credential helpers are built with the Go Cryptographic Module and run with
`fips140=on`, the Go default for these builds; the image sets no `GODEBUG`. git's HTTPS transport uses libcurl and
OpenSSL with its FIPS provider, which the image configures. git's SHA-1 and SHA-256 object IDs are content addressing
and are outside that boundary, so both object formats keep working. On Alpine FIPS tags, gcloud signs service account
credentials through OpenSSL; the image sets `CLOUDSDK_PYTHON_SITEPACKAGES=1` so that gcloud can load that signing
module, so don't unset it.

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
