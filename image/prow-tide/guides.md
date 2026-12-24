## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/prow-tide:<tag>`
- Mirrored image: `<your-namespace>/dhi-prow-tide:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

### Image tags

| Tag                    | Base        | Variant                |
| ---------------------- | ----------- | ---------------------- |
| `2026`                 | Debian 13   | Runtime                |
| `2026-dev`             | Debian 13   | Build-time (dev)       |
| `2026-alpine`          | Alpine 3.24 | Runtime                |
| `2026-alpine-dev`      | Alpine 3.24 | Build-time (dev)       |
| `2026-alpine-fips`     | Alpine 3.24 | Runtime, FIPS          |
| `2026-alpine-fips-dev` | Alpine 3.24 | Build-time (dev), FIPS |

There is no Debian FIPS tag. Prow publishes no releases; upstream builds an image from every commit to `main`. Tags are
the UTC date of the upstream commit, so `2026.12.14`, `2026.12`, and distro-qualified tags such as `2026.12.14-debian13`
and `2026.12.14-alpine3.24` are also published. A date tag moves to the newest commit of that day.

## Start a prow-tide image

Tide is Prow's merge automation. It searches GitHub for pull requests that match the `tide` queries in the Prow
configuration and merges them through the GitHub API once their required status contexts pass against the current base
branch. When none is ready to merge, it can test several eligible pull requests that still need results together, by
creating a `batch` ProwJob in the cluster for other Prow components to run. See the
[tide documentation](https://docs.prow.k8s.io/docs/components/core/tide/) for the configuration.

To list the flags without a cluster:

```bash
docker run --rm dhi.io/prow-tide:2026 --help
```

`--config-path` is required. Without it, tide exits with code 1 and logs `"msg":"Invalid options"` with
`"error":"--config-path is mandatory"`.

### Deploy in Kubernetes

Tide needs the ProwJob custom resource definition (CRD) and permission to create, get, list, and watch ProwJobs. Apply
the CRD and upstream's tide RBAC, which creates the `tide` service account, role, and role binding in the `default`
namespace:

```bash
kubectl apply --server-side -f https://raw.githubusercontent.com/kubernetes-sigs/prow/main/config/prow/cluster/prowjob-crd/prowjob_customresourcedefinition.yaml
kubectl apply -f https://raw.githubusercontent.com/kubernetes-sigs/prow/main/test/integration/config/prow/cluster/tide_rbac.yaml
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

Save the GitHub token of the bot account that merges pull requests in a file named `github-token`, and store it as a
secret:

```bash
kubectl create secret generic github-token -n default --from-file=token=github-token
```

Then create the configuration, and run tide as upstream does: one replica, the `Recreate` strategy, and a Service for
the status API. Replace `my-org/my-repo` with your repository. Tide merges pull requests that have the `lgtm` and
`approved` labels, no `do-not-merge/hold` label, and a passing `unit-test` presubmit:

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
    tide:
      queries:
        - repos:
            - my-org/my-repo
          labels:
            - lgtm
            - approved
          missingLabels:
            - do-not-merge/hold
    presubmits:
      my-org/my-repo:
        - name: unit-test
          always_run: true
          spec:
            containers:
              - image: busybox
                command: ["true"]
---
apiVersion: apps/v1
kind: Deployment
metadata:
  namespace: default
  name: tide
  labels:
    app: tide
spec:
  replicas: 1
  strategy:
    type: Recreate
  selector:
    matchLabels:
      app: tide
  template:
    metadata:
      labels:
        app: tide
    spec:
      serviceAccountName: tide
      imagePullSecrets:
        - name: dhi-pull-secret
      securityContext:
        runAsNonRoot: true
        runAsUser: 65532
        runAsGroup: 65532
      containers:
        - name: tide
          image: dhi.io/prow-tide:2026
          args:
            - --dry-run=false
            - --config-path=/etc/config/config.yaml
            - --github-token-path=/etc/github/token
            - --history-uri=/tmp/tide-history.json
            - --status-path=/tmp/tide-status-checkpoint.yaml
          ports:
            - name: http
              containerPort: 8888
            - name: metrics
              containerPort: 9090
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop: ["ALL"]
          volumeMounts:
            - name: github-token
              mountPath: /etc/github
              readOnly: true
            - name: config
              mountPath: /etc/config
              readOnly: true
            - name: tmp
              mountPath: /tmp
            - name: var-tmp
              mountPath: /var/tmp
      volumes:
        - name: github-token
          secret:
            secretName: github-token
        - name: config
          configMap:
            name: config
        - name: tmp
          emptyDir: {}
        - name: var-tmp
          emptyDir: {}
---
apiVersion: v1
kind: Service
metadata:
  namespace: default
  name: tide
spec:
  selector:
    app: tide
  ports:
    - port: 80
      targetPort: 8888
EOF
kubectl rollout status -n default deployment/tide
```

Each sync pass logs a `Synced` line with its duration, and one `Subpool synced.` line per repository and branch with
open pull requests that match a query:

```bash
kubectl logs -n default deployment/tide | grep -E '"msg":"(Synced|Subpool synced.)"'
```

When tide starts testing a batch, `kubectl get prowjobs -n default` lists a ProwJob of type `batch` for `unit-test`.
Without prow-controller-manager, the Prow component that runs ProwJobs, the job stays in the `triggered` state.

- **One replica.** Tide has no leader election, so keep `replicas: 1` and the `Recreate` strategy, as upstream does.
- **`--dry-run=false`.** The flag defaults to `true`, which stops tide from writing to GitHub, so it never sets its
  status context or merges. Pass `--dry-run=false`, as upstream's starter manifest does.
- **Writable paths.** The image runs as UID 65532. Default batch operation needs writable `/var/tmp` and `/tmp`: tide's
  git client keeps its cache and batch clones under the hard-coded `/var/tmp`. With `readOnlyRootFilesystem: true`,
  mount writable volumes at both. `--profile-memory-usage` writes heap profiles to that `/tmp` mount. History and status
  state in `/tmp` are lost with the pod, and a new pod logs `Cannot open stored state`. To keep them, use
  `gs://<bucket>/<object>` with `--gcs-credentials-file` or `s3://<bucket>/<object>` with `--s3-credentials-file`, as
  upstream's starter manifests do, or a volume. A local `--history-uri` or `--status-path` outside `/tmp` needs its
  parent directory writable by UID 65532, because tide creates the file. A `--cache-dir-base` directory must be writable
  too, and `--cookiefile` writes `$HOME/.gitconfig`, which needs a writable volume at `/home/nonroot`.
- **GitHub credentials.** For a GitHub App, replace `--github-token-path` with `--github-app-id` and
  `--github-app-private-key-path`. Upstream's starter manifests route API calls through ghproxy with
  `--github-endpoint=http://ghproxy`, `--github-endpoint=https://api.github.com`, and
  `--github-graphql-endpoint=http://ghproxy/graphql`; without ghproxy, tide logs a warning.
- **Deck.** Deck reads the status API through the `tide` Service. Tide serves it on port 8888 only after its first sync
  pass.

### Metrics and profiling

Tide serves Prometheus metrics on port 9090 at `/metrics` and unauthenticated Go pprof on port 6060 at `/debug/pprof/`.
With Docker, publish ports with `-p`, not `-P`, which publishes every declared port. Tide serves nothing on
`--health-port`, so don't configure probes on port 8081. Forward the metrics port in one terminal:

```bash
kubectl port-forward -n default deployment/tide 9090:9090
```

In another terminal, read the sync duration metric:

```bash
curl -s http://localhost:9090/metrics | grep '^syncdur'
```

## Common prow-tide use cases

### Run tide outside the cluster

To try tide against a cluster you reach with `kubectl`, apply the CRD and RBAC as shown above, save the bot's GitHub
token in a file named `github-token`, and write the configuration to a local file:

```bash
cat > config.yaml <<'EOF'
prowjob_namespace: default
tide:
  queries:
    - repos:
        - my-org/my-repo
      labels:
        - lgtm
        - approved
      missingLabels:
        - do-not-merge/hold
presubmits:
  my-org/my-repo:
    - name: unit-test
      always_run: true
      spec:
        containers:
          - image: busybox
            command: ["true"]
EOF
```

Only the kubeconfig file is mounted, so it must be self-contained. Write the current context, with any certificate, key,
and CA files it references embedded, to a new `0600` file from `mktemp`:

```bash
tide_kubeconfig="$(mktemp)"
kubectl config view --minify --flatten --raw > "$tide_kubeconfig"
```

Then start tide with a read-only root filesystem and that kubeconfig:

```bash
docker run -d --name tide --network host --user "$(id -u):$(id -g)" \
  --read-only --tmpfs /tmp --tmpfs /var/tmp \
  -v "$tide_kubeconfig:/kubeconfig:ro" \
  -v "$PWD/github-token:/etc/github/token:ro" \
  -v "$PWD/config.yaml:/etc/config/config.yaml:ro" \
  dhi.io/prow-tide:2026 \
  --config-path=/etc/config/config.yaml --github-token-path=/etc/github/token \
  --kubeconfig=/kubeconfig --dry-run=false
```

After a few seconds, the first sync pass is in the log:

```bash
docker logs tide 2>&1 | grep -E '"msg":"(Synced|Subpool synced.)"'
```

- `--read-only` with `--tmpfs` on `/tmp` and `/var/tmp` matches the read-only root of the Deployment above.
- `--user` lets tide read a kubeconfig and token that only your user can read.
- `--network host` reaches an API server on the host's loopback address, such as a local kind or k3d cluster. It needs
  Linux with Docker Engine, or Docker Desktop 4.34 or later with
  [host networking](https://docs.docker.com/engine/network/drivers/host/#docker-desktop) enabled. It also serves ports
  8888, 9090, and the unauthenticated pprof port, 6060, on every host interface, so use it only on a trusted network.
- Without flattening, a kubeconfig with certificate file paths fails, for example with
  `open /client.crt: no such file or directory`. Credential plugins such as `gke-gcloud-auth-plugin` aren't in the
  image, so the context needs static credentials. Ignore the warning
  `Could not create in-cluster config (expected when running outside the cluster).`

Remove the container and the credential-bearing file with `docker rm -f tide && rm -- "$tide_kubeconfig"`.

### Run the FIPS images

The FIPS variants build tide with the Go Cryptographic Module v1.0.0 (FIPS 140-3, CMVP certificate #5247), with Go's
FIPS 140-3 mode on by default. That module handles tide's own cryptography: TLS to the GitHub REST and GraphQL APIs, to
the Kubernetes API server, and to GCS or S3, and the signing of GitHub App tokens. In this mode Go's TLS client
negotiates only FIPS-approved protocol versions, cipher suites, and key exchanges, so a connection fails if the server
offers none of them.

Tide also runs `git` to fetch pull requests over HTTPS. In the FIPS variants, git's HTTPS transport uses OpenSSL with
the OpenSSL FIPS Provider 3.1.2 (FIPS 140-3, CMVP certificate #4985), which is active by default. To check the
providers:

```bash
docker run --rm --entrypoint openssl <your-namespace>/dhi-prow-tide:2026-alpine-fips list -providers
```

The output lists the `fips` provider with `status: active`. Git's SHA-1 object hashing identifies content rather than
protecting it, and is outside the FIPS claim. The OpenSSL provider's certificate lists tested Linux environments of
Ubuntu 22.04.1 and Debian 11.5 on x86_64, not Alpine 3.24; the Go module's security policy lists Alpine 3.24 on
`linux/amd64` and `linux/arm64` as vendor-affirmed.

FIPS tags aren't served from the public `dhi.io` registry. They need a Select or Enterprise mirror, such as
`<your-namespace>/dhi-prow-tide:2026-alpine-fips`
([DHI FIPS pull instructions](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant)). To
switch the Deployment above, create a pull secret with the username and read-only access token of an identity that can
pull the mirror, then change the image and the pull secrets in one update:

```bash
kubectl create secret docker-registry dockerhub-pull-secret -n default \
  --docker-username="<your-docker-username>" \
  --docker-password="<read-only-access-token>"
kubectl patch -n default deployment/tide \
  -p '{"spec":{"template":{"spec":{"imagePullSecrets":[{"name":"dhi-pull-secret"},{"name":"dockerhub-pull-secret"}],"containers":[{"name":"tide","image":"<your-namespace>/dhi-prow-tide:2026-alpine-fips"}]}}}}'
kubectl rollout status -n default deployment/tide
```

### Debug with a dev variant

The dev variants run as root and include `bash`, coreutils, findutils, and the package manager (`apk` on Alpine, `apt`
on Debian). Use them to inspect the image:

```bash
docker run --rm --entrypoint bash dhi.io/prow-tide:2026-dev -c 'id -u; readlink /ko-app/tide; git --version'
```

## Non-hardened images vs. Docker Hardened Images

Upstream's Kubernetes manifests work with this image once the volumes for the writable paths are in place. The
differences from `us-docker.pkg.dev/k8s-infra-prow/images/tide` are:

- **User.** All runtime tags, including the FIPS runtime tag `2026-alpine-fips`, run as UID and GID 65532 with `HOME`
  `/home/nonroot`. All dev tags, including the FIPS dev tag `2026-alpine-fips-dev`, run as root with `/root`, as
  upstream does. For the paths UID 65532 must be able to write, see **Writable paths** above.
- **Shell and package manager.** Upstream's Alpine base has BusyBox and `apk`. All runtime tags, including FIPS runtime,
  keep a `/bin/sh`, which git needs to run `git-upload-pack` when tide clones from its cache: BusyBox on Alpine, `dash`
  on Debian. They have no package manager. All dev tags, including FIPS dev, add Bash and a package manager (`apk` on
  Alpine, `apt` on Debian).
- **No SSH.** The image doesn't include OpenSSH, `/github_known_hosts`, or `/etc/ssh/ssh_config`. Tide fetches over
  HTTPS and merges through the GitHub API. `--git-signing-key-path` is accepted: tide turns commit signing off for the
  local trial merges it makes while picking a batch. Running SSH, or `git` with SSH commit signing, yourself in the
  container fails, for example with `cannot run ssh-keygen: No such file or directory`.
- **Environment.** The entrypoint is upstream's, `/ko-app/tide`, a link to `/usr/bin/tide`. The image doesn't set
  `IMAGE` or `KO_DATA_PATH`, and `PATH` has no `/ko-app`; tide reads none of them.
- **Platforms.** Upstream publishes `linux/amd64` only. These images are published for `linux/amd64` and `linux/arm64`.
- **Version stamp and tags.** Upstream stamps `v<build date>-<commit>` into the binary and uses it as the tag, for
  example `v20261214-b8e11f064`. Here the date is the UTC commit date, and the tag is that date: `2026.12.14`.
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

Most hardened images intended for runtime don't contain a shell. This image's runtime variants keep the minimal
`/bin/sh` that git needs (see [No shell](#no-shell) below): BusyBox, with its applets, on Alpine and `dash` on Debian.
They have no Bash or package manager; dev variants add both. The recommended method for debugging applications built
with Docker Hardened Images is to use [Docker Debug](https://docs.docker.com/reference/cli/docker/debug/) to attach to
these containers. Docker Debug provides a shell, common debugging tools, and lets you install other tools in an
ephemeral, writable layer that only exists during the debugging session.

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

This image's runtime variants keep the `/bin/sh` that git needs (see [General debugging](#general-debugging)). Use `dev`
images in build stages to run other shell commands and then copy any necessary artifacts into the runtime stage.

### Entry point

Docker Hardened Images may have different entry points than images such as Docker Official Images. Use `docker inspect`
to inspect entry points for Docker Hardened Images and update your Dockerfile if necessary.
