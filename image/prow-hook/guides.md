## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/prow-hook:<tag>`
- Mirrored image: `<your-namespace>/dhi-prow-hook:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

hook is Prow's GitHub webhook server. It checks the HMAC signature of every GitHub webhook and passes the event to the
plugins enabled for the repository, such as `trigger`, which creates ProwJobs. See the
[upstream hook documentation](https://docs.prow.k8s.io/docs/components/core/hook/). This image replaces
`us-docker.pkg.dev/k8s-infra-prow/images/hook` and keeps its entrypoint and flags.

Upstream tags every build of Prow's main branch `v<YYYYMMDD>-<commit>`. This image is versioned by the upstream commit
date, as `YYYY.MM.DD`, and the `YYYY.MM` and `YYYY` tags follow the newest build. Debian 13 tags have no distribution
suffix or end in `-debian13` or `-debian`; Alpine 3.24 tags end in `-alpine3.24` or `-alpine`. Variants add `-dev`,
`-fips`, or `-fips-dev`.

### What's included in this Prow Hook image

This Docker Hardened Prow Hook image includes:

- **hook**: the webhook server, at `/ko-app/hook`, the same path as in the upstream image.
- **aws-iam-authenticator**: the Kubernetes exec credential helper for Amazon EKS clusters.
- **gke-gcloud-auth-plugin**: the Kubernetes exec credential helper for Google Kubernetes Engine clusters.
- **kubelogin**: the Kubernetes exec credential helper for Azure Kubernetes Service clusters that use Microsoft Entra
  ID.

The three helpers are on `PATH` and at their upstream `/usr/local/bin` paths, so kubeconfig `exec.command` entries can
stay the same. Except on Debian 13 FIPS tags, the image includes `gcloud` for the GKE plugin's default mode. On runtime
tags, kubelogin and gcloud cache tokens under `/home/nonroot`, and AWS profiles belong in `/home/nonroot/.aws`, not
`/root/.aws`. The image also includes git, which plugins use to clone repositories over HTTPS.

## Start a Prow Hook image

The entrypoint is `/ko-app/hook` and the image sets no command, so container arguments are hook flags. Runtime tags,
including `-fips` tags, run as uid and gid 65532 (`nonroot`, home `/home/nonroot`). `-dev` tags run as root and include
a shell and a package manager.

### Show the available flags

hook has no version flag. To list its flags, run:

```bash
docker run --rm dhi.io/prow-hook:<tag> --help
```

### Basic usage

hook needs a Kubernetes cluster with Prow's ProwJob custom resource definition and a namespace for ProwJobs:

```bash
kubectl apply --server-side -f https://raw.githubusercontent.com/kubernetes-sigs/prow/main/config/prow/cluster/prowjob-crd/prowjob_customresourcedefinition.yaml
kubectl create namespace prow
kubectl create namespace test-pods
mkdir -p prow/jobs
```

Copy a kubeconfig for the cluster to `prow/kubeconfig`; its server address must be reachable from inside the container,
where `127.0.0.1` is the container itself. Then create the webhook secret, a Prow configuration, a plugin configuration
that enables `trigger` for `my-org/my-repo`, and a postsubmit job for that repository:

```bash
(umask 077 && openssl rand -hex 20 > prow/hmac)
cat > prow/config.yaml <<'EOF'
prowjob_namespace: prow
pod_namespace: test-pods
EOF
cat > prow/plugins.yaml <<'EOF'
plugins:
  my-org/my-repo:
    plugins:
      - trigger
EOF
cat > prow/jobs/my-repo.yaml <<'EOF'
postsubmits:
  my-org/my-repo:
    - name: hello-postsubmit
      branches:
        - ^main$
      spec:
        containers:
          - image: dhi.io/busybox:1
            command: ["echo", "hello from prow"]
EOF
sudo chgrp 65532 prow/hmac prow/kubeconfig
chmod 640 prow/hmac prow/kubeconfig
```

hook runs as uid and gid 65532 and exits with `Error starting secrets agent.` and `permission denied` if it can't read
the HMAC secret. The last two commands restrict access to the owner and group 65532, assuming Docker Engine without user
namespace remapping. The default umask leaves the other files readable.

Start hook with the files mounted read-only, as upstream's deployment mounts them:

```bash
docker run -d --name hook -p 8888:8888 -p 8081:8081 -p 9090:9090 \
  -v "$PWD/prow/hmac:/etc/webhook/hmac:ro" \
  -v "$PWD/prow/config.yaml:/etc/config/config.yaml:ro" \
  -v "$PWD/prow/plugins.yaml:/etc/plugins/plugins.yaml:ro" \
  -v "$PWD/prow/jobs:/etc/job-config:ro" \
  -v "$PWD/prow/kubeconfig:/etc/kubeconfig/config:ro" \
  dhi.io/prow-hook:<tag> \
  --dry-run=false --config-path=/etc/config/config.yaml --job-config-path=/etc/job-config \
  --kubeconfig=/etc/kubeconfig/config
```

Always pass `--dry-run=false`, as upstream's deployment does: in the default dry-run mode, hook exits at startup with
`no dry-run kubernetes client is supported in dry-run mode`. With Docker, pass the kubeconfig with `--kubeconfig`, as
above, or set the `KUBECONFIG` environment variable to its path. hook creates ProwJobs through the in-cluster
configuration whenever one is available, which is in a Kubernetes Pod, even if a kubeconfig is also loaded; outside a
cluster it uses the current context of the loaded kubeconfig.

hook listens on these ports by default:

- `8888`: GitHub webhooks at `/hook` (`--port`, `--webhook-path`), and plugin help for Deck at `/plugin-help`
- `8081`: liveness at `/healthz` and readiness at `/healthz/ready` (`--health-port`)
- `9090`: Prometheus metrics at `/metrics` (`--metrics-port`)
- `6060`: Go pprof profiling (`--pprof-port`). Keep this port private, as described below.

Check readiness and metrics:

```bash
curl -fsS --retry 30 --retry-delay 1 --retry-all-errors http://localhost:8081/healthz/ready
curl -s http://localhost:9090/metrics | grep '^prow_version'
```

Readiness returns `OK`; `prow_version` is the upstream commit date in Unix seconds.

### Send a signed push event

hook checks each webhook's `X-Hub-Signature-256` header against `/etc/webhook/hmac`. To see trigger at work without
GitHub, send a signed push to `main` of `my-org/my-repo`. The command signs with the whole content of `hmac`, so it
works only with a single-secret file:

```bash
payload='{"ref":"refs/heads/main","after":"1111111111111111111111111111111111111111","repository":{"name":"my-repo","owner":{"login":"my-org","name":"my-org"}}}'
signature=$(printf '%s' "$payload" | openssl dgst -sha256 -hmac "$(cat prow/hmac)" | awk '{print $NF}')
curl -sS http://localhost:8888/hook \
  -H 'Content-Type: application/json' \
  -H 'X-GitHub-Event: push' \
  -H 'X-GitHub-Delivery: 1' \
  -H "X-Hub-Signature-256: sha256=$signature" \
  -d "$payload"
```

The response is `Event received. Have a nice day.` hook answers a request with a missing or wrong signature with
`403 Forbidden`, and it does not accept the older `X-Hub-Signature` (SHA-1) header alone. trigger creates a
`hello-postsubmit` ProwJob in the `triggered` state:

```bash
kubectl -n prow get prowjobs -o custom-columns=JOB:.spec.job,TYPE:.spec.type,STATE:.status.state
```

hook only creates ProwJobs; Prow's prow-controller-manager runs them. This container can't change anything on GitHub:
`--github-token-path` has no default, so hook uses an anonymous GitHub client.

### Keep the pprof port private

Port 6060 serves unauthenticated profiles and process arguments, and `--pprof-port` only moves it. `docker run -P`
doesn't publish it; for local profiling, add `-p 127.0.0.1:6060:6060`. On Kubernetes, keep 6060 out of Services and
restrict ingress with a NetworkPolicy.

## Common Prow Hook use cases

### Connect hook to GitHub

To let plugins act on GitHub, give hook a token, `<github-token>`, with the permissions your plugins need, and replace
`my-org/my-repo` with your repository in the files above:

```bash
docker rm -f hook
(umask 077 && printf '%s' '<github-token>' > prow/github-token)
chmod 640 prow/github-token
sudo chgrp 65532 prow/github-token
docker run -d --name hook -p 8888:8888 -p 8081:8081 -p 9090:9090 \
  -v "$PWD/prow/hmac:/etc/webhook/hmac:ro" \
  -v "$PWD/prow/config.yaml:/etc/config/config.yaml:ro" \
  -v "$PWD/prow/plugins.yaml:/etc/plugins/plugins.yaml:ro" \
  -v "$PWD/prow/jobs:/etc/job-config:ro" \
  -v "$PWD/prow/kubeconfig:/etc/kubeconfig/config:ro" \
  -v "$PWD/prow/github-token:/etc/github/oauth:ro" \
  dhi.io/prow-hook:<tag> \
  --dry-run=false --config-path=/etc/config/config.yaml --job-config-path=/etc/job-config \
  --kubeconfig=/etc/kubeconfig/config --github-token-path=/etc/github/oauth
```

hook looks up the token's user at startup and exits with `Error getting Git client.` if GitHub rejects the token. For a
GitHub App, use `--github-app-id` and `--github-app-private-key-path` instead, as in the Kubernetes example below.

On GitHub, point a webhook with content type `application/json` and the secret from `prow/hmac` at hook's `/hook` path.

### Deploy on Kubernetes

Apply the ServiceAccount, Role and RoleBinding named `hook` from Prow's starter manifest,
[`config/prow/cluster/starter/starter-gcs.yaml`](https://github.com/kubernetes-sigs/prow/blob/main/config/prow/cluster/starter/starter-gcs.yaml).
On arm64-only clusters, keep the direct GitHub endpoint below. For [ghProxy](https://docs.prow.k8s.io/docs/ghproxy/)
caching, deploy the starter's `ghproxy` Deployment, Service and PersistentVolumeClaim in `prow`. Its image is
`linux/amd64` only: add `kubernetes.io/arch: amd64` under the proxy Deployment's `spec.template.spec.nodeSelector`. When
ready, add `--github-endpoint=http://ghproxy` before `--github-endpoint=https://api.github.com` in Hook's `args`.

Then create the configuration, the webhook secret, the GitHub App secret and an image pull secret:

```bash
kubectl -n prow create configmap config --from-file=config.yaml=prow/config.yaml
kubectl -n prow create configmap plugins --from-file=plugins.yaml=prow/plugins.yaml
kubectl -n prow create configmap job-config --from-file=prow/jobs
kubectl -n prow create secret generic hmac-token --from-file=hmac=prow/hmac
kubectl -n prow create secret generic github-token \
  --from-literal=appid=<app-id> --from-file=cert=<path-to-private-key.pem>
kubectl -n prow create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<access-token>
```

This is upstream's starter Deployment and Service with the image's user, a read-only root filesystem and the job
configuration. In the cluster, hook uses its ServiceAccount instead of a kubeconfig.

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  namespace: prow
  name: hook
  labels:
    app: hook
spec:
  replicas: 2
  strategy:
    type: RollingUpdate
    rollingUpdate:
      maxSurge: 1
      maxUnavailable: 1
  selector:
    matchLabels:
      app: hook
  template:
    metadata:
      labels:
        app: hook
    spec:
      serviceAccountName: hook
      terminationGracePeriodSeconds: 180
      imagePullSecrets:
        - name: dhi-pull-secret
      securityContext:
        runAsNonRoot: true
        runAsUser: 65532
        runAsGroup: 65532
      containers:
        - name: hook
          image: dhi.io/prow-hook:<tag>
          args:
            - --dry-run=false
            - --config-path=/etc/config/config.yaml
            - --job-config-path=/etc/job-config
            - --github-endpoint=https://api.github.com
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
              containerPort: 8888
          livenessProbe:
            httpGet:
              path: /healthz
              port: 8081
            initialDelaySeconds: 3
            periodSeconds: 3
          readinessProbe:
            httpGet:
              path: /healthz/ready
              port: 8081
            initialDelaySeconds: 10
            periodSeconds: 3
            timeoutSeconds: 600
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop:
                - ALL
          volumeMounts:
            - name: hmac
              mountPath: /etc/webhook
              readOnly: true
            - name: github-token
              mountPath: /etc/github
              readOnly: true
            - name: config
              mountPath: /etc/config
              readOnly: true
            - name: job-config
              mountPath: /etc/job-config
              readOnly: true
            - name: plugins
              mountPath: /etc/plugins
              readOnly: true
            - name: git-cache
              mountPath: /var/tmp
            - name: home
              mountPath: /home/nonroot
      volumes:
        - name: hmac
          secret:
            secretName: hmac-token
        - name: github-token
          secret:
            secretName: github-token
        - name: config
          configMap:
            name: config
        - name: job-config
          configMap:
            name: job-config
        - name: plugins
          configMap:
            name: plugins
        - name: git-cache
          emptyDir: {}
        - name: home
          emptyDir: {}
---
apiVersion: v1
kind: Service
metadata:
  namespace: prow
  name: hook
spec:
  selector:
    app: hook
  ports:
    - port: 8888
  type: NodePort
```

- Secret and ConfigMap volumes default to mode `0644`, so uid 65532 can read them. If you set `defaultMode` to restrict
  them, use `0440` and add `fsGroup: 65532` to the pod's `securityContext`.
- hook creates its git cache under `/var/tmp` at startup and exits with `Error getting Git client.` and
  `read-only file system` if it can't, so mount an `emptyDir` there. The one at `/home/nonroot` holds the credential
  helpers' token caches.
- Route GitHub's webhooks to the Service's `/hook` path, for example with the starter manifest's Ingress.

## Non-hardened images vs. Docker Hardened Images

| Upstream                         | This image                                                                           |
| -------------------------------- | ------------------------------------------------------------------------------------ |
| Runs as root                     | Runtime tags run as uid 65532; `-dev` tags run as root                               |
| git and OpenSSH                  | git only                                                                             |
| `apk`                            | `apk` or `apt` only on `-dev` tags                                                   |
| BusyBox `sh`                     | Alpine: BusyBox `sh` and bash; Debian: dash and bash, only dash on FIPS runtime tags |
| GKE plugin without gcloud        | With gcloud and Python 3.13, except on the Debian 13 FIPS tags                       |
| Helpers as files in `/usr/local` | Newer releases, under `/usr`, linked from `/usr/local/bin`                           |
| `linux/amd64`                    | `linux/amd64` and `linux/arm64`                                                      |

Mounted secrets and configuration must be readable by uid 65532, as in [Basic usage](#basic-usage). hook clones over
HTTPS and doesn't need OpenSSH. hook accepts `--git-signing-key-path`, but the commits it creates, such as the merges of
`verify-owners`, are made with commit signing turned off, so they don't need `ssh-keygen`. bash and Python are there for
gcloud.

### FIPS variants

In FIPS variants, hook and the three credential helpers are built with the Go Cryptographic Module and run with
`fips140=on`, the Go default for these builds; the image sets no `GODEBUG`. The image also includes the OpenSSL FIPS
provider.

- On Alpine FIPS tags, gcloud signs service account credentials through the image's OpenSSL and its FIPS provider. The
  image sets `CLOUDSDK_PYTHON_SITEPACKAGES=1` so that gcloud can load that signing module; don't unset it.
- Debian 13 FIPS tags have the GKE plugin without gcloud, as upstream does. Use its gcloud-free modes:
  `--use_application_default_credentials` in the kubeconfig's `exec` arguments, or an access token in
  `CLOUDSDK_AUTH_ACCESS_TOKEN`.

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
