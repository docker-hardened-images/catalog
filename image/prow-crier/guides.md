## How to use this image

Examples use the public image unless noted. If you've mirrored the repository to Docker Hub, substitute your mirrored
image reference.

For example:

- Public image: `dhi.io/<repository>:<tag>`
- Mirrored image: `<your-namespace>/dhi-<repository>:<tag>`

Run `docker login dhi.io` before pulling from `dhi.io`, or `docker login` before pulling from your Docker Hub mirror.

### What's included in this Prow crier image

This Docker Hardened Prow crier image includes:

- `crier` — Prow's reporter controller and the image entrypoint, `/ko-app/crier`, as in upstream's image.
- `kubelogin` — Azure kubeconfig exec credential plugin, at `/usr/local/bin/kubelogin`.
- `gke-gcloud-auth-plugin` — GKE kubeconfig exec credential plugin, at `/usr/local/bin/gke-gcloud-auth-plugin`.
- `aws-iam-authenticator` — EKS kubeconfig exec credential plugin, at `/usr/local/bin/aws-iam-authenticator`.
- **Google Cloud CLI** — `gcloud`, `gsutil` and `bq`. Of these, `gke-gcloud-auth-plugin` uses only `gcloud`, in its
  default mode (see [Authenticate to build clusters](#authenticate-to-build-clusters-with-exec-credential-plugins)).

The Google Cloud CLI runs on Python 3.13, so unlike most hardened runtime images, the runtime variants include
`python3`, `bash`, coreutils, `sed` and `grep`. They don't include a package manager. The Alpine tags also include
BusyBox.

Crier watches ProwJob custom resources in the `prowjob_namespace` of your Prow configuration, reports each job's state
to the services you enable, and records what it reported in the job's `status.prev_report_states`. For its configuration
and every reporter, see the [crier documentation](https://docs.prow.k8s.io/docs/components/core/crier/).

## Start a Prow crier image

The entrypoint is `crier`, so arguments after the image name are crier flags. To list them:

```bash
$ docker run --rm dhi.io/prow-crier:<tag> --help
```

Crier needs at least one reporter. Without a `--*-workers` flag it exits with status 1 and logs
`crier need to have at least one report worker to start`.

### Run crier against a cluster

Crier needs a cluster with the ProwJob custom resource definition. To install it:

```bash
$ kubectl apply --server-side -f https://raw.githubusercontent.com/kubernetes-sigs/prow/main/config/prow/cluster/prowjob-crd/prowjob_customresourcedefinition.yaml
```

Create a minimal Prow configuration, and put a GitHub token in `github-token`:

```bash
$ printf 'prowjob_namespace: default\n' > config.yaml
```

Then start crier with the GitHub reporter, using your kubeconfig:

```bash
$ docker run --rm --network host --user "$(id -u):$(id -g)" \
  -v "$PWD/config.yaml:/etc/config/config.yaml:ro" \
  -v "$HOME/.kube/config:/etc/kubeconfig/config:ro" \
  -v "$PWD/github-token:/etc/github/token:ro" \
  dhi.io/prow-crier:<tag> \
  --config-path=/etc/config/config.yaml \
  --kubeconfig=/etc/kubeconfig/config \
  --github-workers=1 \
  --github-token-path=/etc/github/token
```

Crier logs `Starting workers` for the `crier_github-reporter` controller and serves Prometheus metrics at
`http://localhost:9090/metrics`. `--network host` lets crier reach an API server that the kubeconfig names as
`127.0.0.1`, as kind and k3s write it. For loopback kubeconfigs, run this on Linux Docker Engine or
[enable host networking in Docker Desktop 4.34 or later](https://docs.docker.com/engine/network/drivers/host/#docker-desktop).

The runtime tags run as UID 65532. A kubeconfig is usually readable only by its owner, so `--user "$(id -u):$(id -g)"`
runs crier as you. Without it, crier exits with `open /etc/kubeconfig/config: permission denied`. Every file you mount,
including tokens and credentials, must be readable by the user crier runs as.

## Common Prow crier use cases

### Deploy crier in Kubernetes

The following mirrors upstream's starter manifests, in the `prow` namespace with the GitHub reporter. Create the
namespace, the configuration and the token Secret:

```bash
$ kubectl create namespace prow
$ printf 'prowjob_namespace: prow\n' > config.yaml
$ kubectl -n prow create configmap config --from-file=config.yaml
$ kubectl -n prow create secret generic github-token --from-file=token=./github-token
```

To pull the image, create an image pull secret in the `prow` namespace (`-n prow`), as described in
[Use a Docker Hardened Image](https://docs.docker.com/dhi/how-to/use/#create-an-image-pull-secret).

Save the following as `crier.yaml`, replacing `<secret name>` with the name of that image pull secret, then run
`kubectl apply -f crier.yaml`:

```yaml
apiVersion: v1
kind: ServiceAccount
metadata:
  name: crier
  namespace: prow
imagePullSecrets:
  - name: <secret name>
---
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: crier
  namespace: prow
rules:
  - apiGroups: ["prow.k8s.io"]
    resources: ["prowjobs"]
    verbs: ["get", "list", "watch", "patch"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: crier
  namespace: prow
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: Role
  name: crier
subjects:
  - kind: ServiceAccount
    name: crier
    namespace: prow
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: crier
  namespace: prow
  labels:
    app: crier
spec:
  replicas: 1
  selector:
    matchLabels:
      app: crier
  template:
    metadata:
      labels:
        app: crier
    spec:
      serviceAccountName: crier
      terminationGracePeriodSeconds: 30
      securityContext:
        runAsNonRoot: true
        runAsUser: 65532
        runAsGroup: 65532
        fsGroup: 65532
      containers:
        - name: crier
          image: dhi.io/prow-crier:<tag>
          args:
            - --config-path=/etc/config/config.yaml
            - --github-endpoint=http://ghproxy
            - --github-endpoint=https://api.github.com
            - --github-token-path=/etc/github/token
            - --github-workers=10
          ports:
            - name: metrics
              containerPort: 9090
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop: ["ALL"]
          volumeMounts:
            - name: config
              mountPath: /etc/config
              readOnly: true
            - name: github-token
              mountPath: /etc/github
              readOnly: true
      volumes:
        - name: config
          configMap:
            name: config
        - name: github-token
          secret:
            secretName: github-token
            defaultMode: 0440
```

Notes on the manifest:

- `fsGroup: 65532` gives the Secret files group 65532, so UID 65532 can read the token at mode `0440`.
- This setup runs with `readOnlyRootFilesystem: true`. If you add `--profile-memory-usage`, mount an `emptyDir` at
  `/tmp`, where crier writes the profiles.
- `--github-endpoint=http://ghproxy` sends GitHub calls through [ghproxy](https://docs.prow.k8s.io/docs/ghproxy/), as
  upstream's starter manifests do. Remove that line if you don't run ghproxy.
- To authenticate as a GitHub App, replace `--github-token-path` with `--github-app-id` and
  `--github-app-private-key-path`.
- The Role covers the GitHub reporter. Upstream's starter manifests also bind a Role in the namespace where job pods
  run, with `get` and `list` on pods and events and `patch` on pods. Add it if you enable
  `--kubernetes-blob-storage-workers`, which reports job pod information.

Other reporters are enabled the same way, each with its own worker flag: `--blob-storage-workers` (with
`--gcs-credentials-file` or `--s3-credentials-file`), `--kubernetes-blob-storage-workers`, `--gerrit-workers`,
`--slack-workers` (with `--slack-token-file`), `--pubsub-workers` and `--resultstore-workers`.

To see what crier reported for each job:

```bash
$ kubectl -n prow get prowjobs -o custom-columns=NAME:.metadata.name,STATE:.status.state,REPORTED:.status.prev_report_states
NAME             STATE     REPORTED
demo-presubmit   success   map[github-reporter:success]
```

To read the metrics, forward the port and keep the command running:

```bash
$ kubectl -n prow port-forward deploy/crier 9090:9090
```

Then, in a second terminal:

```bash
$ curl -s http://localhost:9090/metrics | grep crier_github-reporter
```

Crier serves metrics on port 9090 (`--metrics-port`) and pprof on port 6060 (`--pprof-port`). It accepts `--health-port`
but serves nothing on it, so don't point probes at port 8081.

### Authenticate to build clusters with exec credential plugins

Crier uses the default context of `--kubeconfig` (or the in-cluster configuration) for ProwJobs, and every other context
as a build cluster. Kubeconfigs written for upstream's image keep working: the plugins are at the same `/usr/local/bin`
paths.

For GKE, `--use_application_default_credentials` makes `gke-gcloud-auth-plugin` use Application Default Credentials
(Workload Identity, the metadata server, or the key file in `GOOGLE_APPLICATION_CREDENTIALS`), as in upstream's image:

```yaml
users:
  - name: gke
    user:
      exec:
        apiVersion: client.authentication.k8s.io/v1beta1
        command: /usr/local/bin/gke-gcloud-auth-plugin
        args: ["--use_application_default_credentials"]
        provideClusterInfo: true
        interactiveMode: Never
```

Without that argument, the plugin runs `gcloud config config-helper`, which needs an account activated in gcloud's
configuration, `$HOME/.config/gcloud`. Upstream's image has no gcloud, so this mode is new here. To check which mode
works with your credentials, run the plugin directly:

```bash
$ docker run --rm -v "$PWD/key.json:/var/run/secrets/gcp/key.json:ro" \
  -e GOOGLE_APPLICATION_CREDENTIALS=/var/run/secrets/gcp/key.json \
  --entrypoint /usr/local/bin/gke-gcloud-auth-plugin \
  dhi.io/prow-crier:<tag> --use_application_default_credentials
```

It prints an `ExecCredential` with a token. In the runtime tags, `$HOME` is `/home/nonroot`, owned by UID 65532.

### Add a private CA certificate

To trust a private CA, for example for GitHub Enterprise, add it in a stage that uses the `dev` tag, which runs as root
and has `update-ca-certificates`, and copy the bundle into the runtime tag:

```dockerfile
FROM dhi.io/prow-crier:<tag>-dev AS certs
COPY corp-ca.crt /usr/local/share/ca-certificates/corp-ca.crt
RUN update-ca-certificates

FROM dhi.io/prow-crier:<tag>
COPY --from=certs /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
```

```bash
$ docker build -t my-crier .
```

The resulting image still runs as UID 65532.

### Use the FIPS tags

FIPS tags are Debian only and require Docker Hardened Images Select or Enterprise.
[Mirror Prow Crier to your Docker Hub namespace](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant)
and authenticate with `docker login` before running the example.

`crier`, `kubelogin`, `gke-gcloud-auth-plugin` and `aws-iam-authenticator` are built with the Go Cryptographic Module
(`GOFIPS140=v1.0.0`). The Google Cloud CLI uses the OpenSSL FIPS provider:

```bash
$ docker run --rm --entrypoint openssl <your-namespace>/dhi-prow-crier:2026.12.23-debian13-fips list -providers
Providers:
  default
    name: OpenSSL Default Provider
    version: 3.5.10
    status: active
  fips
    name: OpenSSL FIPS Provider
    version: 3.1.2
    status: active
```

The FIPS tags set `OPENSSL_CONF`, `OPENSSL_MODULES`, `SSL_CERT_FILE` and `CLOUDSDK_PYTHON_SITEPACKAGES=1`. The last one
lets `gcloud` load Python's `cryptography` and pyOpenSSL, so it signs service account credentials in the OpenSSL FIPS
provider. `bq` doesn't sign them itself: with a service account activated in `gcloud`, `bq` runs
`gcloud auth print-access-token` to get its token, and `gcloud` makes the signature. Keep within these limits:

- Don't unset `CLOUDSDK_PYTHON_SITEPACKAGES`: `gcloud` then signs with a pure-Python RSA implementation, outside the
  FIPS boundary, and so do the token requests `bq` hands to it.
- Don't point `CLOUDSDK_PYTHON` at another interpreter; that is outside the FIPS boundary.
- Use JSON service account keys with `gcloud` or Application Default Credentials. gcloud's legacy and P12 key modes, and
  `bq --nouse_google_auth`, fail with `AttributeError: module 'OpenSSL.crypto' has no attribute 'sign'`.
- Crier refuses servers whose TLS certificate has an RSA key under 2048 bits:
  `tls: failed to verify certificate: tls: no FIPS compatible certificate chains found`.

### Pick a tag

DHI tags use the UTC date of the Prow source commit, such as `2026.12.23` for version stamp `v20261223-6bd4a074d`.
Upstream tags use the UTC build date, which can differ if the build crosses midnight. To find the equivalent upstream
image, match the commit SHA in the version stamp, not the date. For example, commit `c7093f489` was committed on October
15 UTC and published upstream as `v20261016-c7093f489`. The unqualified tags (`2026`, `2026.12`, `2026.12.23`) are
Debian; Alpine tags end in `-alpine` or `-alpine3.24`.

## Non-hardened images vs. Docker Hardened Images

| Upstream                                                                      | This image                                                                                  |
| ----------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------- |
| Runs as root                                                                  | Runtime and FIPS tags run as UID 65532; `-dev` tags run as root                             |
| Alpine with BusyBox, `git` and `ssh`                                          | Debian (default) or Alpine; no `git` or `ssh`; BusyBox on Alpine tags only                  |
| No Python or Google Cloud CLI                                                 | Google Cloud CLI on Python 3.13, which enables the default mode of `gke-gcloud-auth-plugin` |
| gke-gcloud-auth-plugin 35.0.0, aws-iam-authenticator 0.7.15, kubelogin 0.2.17 | gke-gcloud-auth-plugin 37.3.2, aws-iam-authenticator 0.7.25, kubelogin 0.2.22, same paths   |
| Tags `v<date>-<commit>` and `latest`                                          | Date tags (see Pick a tag)                                                                  |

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
