## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kubeflow-poddefaults-webhook:<tag>`
- Mirrored image: `<your-namespace>/dhi-kubeflow-poddefaults-webhook:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## What the image runs

The image's entrypoint is the `/webhook` binary, the Kubeflow PodDefaults mutating admission webhook. The image has no
default command, so any arguments you pass to `docker run` are flags for the webhook.

The webhook serves HTTPS on port `4443` and handles admission requests on the `/apply-poddefault` path. For every Pod
the Kubernetes API server sends it, it lists the `PodDefault` resources in the Pod's namespace, and adds the env vars,
volumes, volume mounts and other settings of every PodDefault whose label selector matches the Pod. It needs:

- A TLS certificate and private key. The default paths are `/etc/webhook/certs/cert.pem` and
  `/etc/webhook/certs/key.pem`.
- Access to the Kubernetes API to read PodDefaults, through in-cluster service account credentials when it runs in a
  pod, or through a kubeconfig file (`-kubeconfig`) when it runs outside the cluster.
- The `PodDefault` CRD, and a `MutatingWebhookConfiguration` that points the API server at it.

## Check the flags

Print the webhook's flags. This command needs no cluster:

```bash
$ docker run --rm dhi.io/kubeflow-poddefaults-webhook:2.0.1 -h
Usage of /webhook:
  -kubeconfig string
    	Paths to a kubeconfig. Only required if out-of-cluster.
  -tlsCertFile string
    	File containing the x509 Certificate for HTTPS. (default "/etc/webhook/certs/cert.pem")
  -tlsKeyFile string
    	File containing the x509 private key to --tlsCertFile. (default "/etc/webhook/certs/key.pem")
  -webhookPort int
    	Port number on which the webhook listens. (default 4443)
```

If no certificate is present at the configured path, the webhook exits with status `255` during startup and names the
file, for example `open /etc/webhook/certs/cert.pem: no such file or directory`.

## Deploy with the upstream Kubeflow manifests

Upstream ships the webhook's Kubernetes manifests in the `kubeflow/dashboard` repository. The `cert-manager` overlay
installs the CRD, RBAC and `MutatingWebhookConfiguration`. It creates the Service and Deployment in the `kubeflow`
namespace and configures cert-manager to issue the webhook's certificate. Install
[cert-manager](https://cert-manager.io/docs/installation/) in the cluster first.

Create a `kustomization.yaml` that uses the overlay, replaces the upstream image, and configures the Deployment to use
the `dhi-pull` image pull secret.

```yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - https://github.com/kubeflow/dashboard//components/poddefaults-webhooks/manifests/kustomize/overlays/cert-manager?ref=v2.0.1
images:
  - name: ghcr.io/kubeflow/dashboard/poddefaults-webhook
    newName: dhi.io/kubeflow-poddefaults-webhook
    newTag: 2.0.1
patches:
  - target:
      kind: Deployment
      name: poddefaults-webhook-deployment
    patch: |-
      - op: add
        path: /spec/template/spec/imagePullSecrets
        value:
          - name: dhi-pull
```

The overlay deploys into the `kubeflow` namespace but does not create it. On a cluster without a Kubeflow install,
create the namespace first.

```bash
$ kubectl create namespace kubeflow
```

Kubernetes nodes pull the image using their own registry credentials. Create the `dhi-pull` secret in `kubeflow` before
applying the overlay. If you have a Docker config JSON file with inline pull credentials for the registry that hosts the
image, set `DOCKER_PULL_CONFIG` to its path and run the following command. If your Docker config uses a credential
store, follow the
[Docker instructions for creating a Kubernetes pull secret](https://docs.docker.com/dhi/how-to/use/#create-an-image-pull-secret)
using `kubeflow` as the namespace and `dhi-pull` as the secret name.

```bash
$ kubectl -n kubeflow create secret docker-registry dhi-pull --from-file=.dockerconfigjson="$DOCKER_PULL_CONFIG"
```

Apply the kustomization and wait for the webhook to become available.

```bash
$ kubectl apply -k .
$ kubectl -n kubeflow rollout status deployment/poddefaults-webhook-deployment
```

The upstream Deployment runs the container with `runAsNonRoot: true` and `runAsUser: 65532`, which matches the image's
numeric user. It does not set `readOnlyRootFilesystem`. The image needs no writable path, so you can add
`readOnlyRootFilesystem: true` to the container's `securityContext` without extra volumes.

## Inject settings into a Pod

The webhook only acts on Pods in namespaces labelled `app.kubernetes.io/part-of: kubeflow-profile`, the label Kubeflow
profile namespaces carry. Create and label the `demo` namespace.

```bash
$ kubectl create namespace demo
$ kubectl label namespace demo app.kubernetes.io/part-of=kubeflow-profile
```

Create the `dhi-pull` secret in `demo` using the same pull-secret instructions as for `kubeflow`. If you set
`DOCKER_PULL_CONFIG`, use it again here.

```bash
$ kubectl -n demo create secret docker-registry dhi-pull --from-file=.dockerconfigjson="$DOCKER_PULL_CONFIG"
```

Create a PodDefault that adds an env var and a volume to Pods labelled `add-test-env: "true"`, and a Pod with that
label.

```bash
$ kubectl apply -f - <<'YAML'
apiVersion: kubeflow.org/v1alpha1
kind: PodDefault
metadata:
  name: add-test-env
  namespace: demo
spec:
  desc: Add a test env var and volume
  selector:
    matchLabels:
      add-test-env: "true"
  env:
    - name: TEST_ENV_VAR
      value: test-value
  volumes:
    - name: test-volume
      emptyDir: {}
  volumeMounts:
    - name: test-volume
      mountPath: /test-mount
---
apiVersion: v1
kind: Pod
metadata:
  name: test-pod
  namespace: demo
  labels:
    add-test-env: "true"
spec:
  imagePullSecrets:
    - name: dhi-pull
  containers:
    - name: app
      image: dhi.io/kubeflow-poddefaults-webhook:2.0.1
      args: ["-h"]
  restartPolicy: Never
YAML
```

The stored Pod carries the PodDefault's env var, which shows the webhook mutated it:

```bash
$ kubectl -n demo get pod test-pod -o jsonpath='{.spec.containers[0].env}'
[{"name":"TEST_ENV_VAR","value":"test-value"}]
```

A Pod without the selector label, or a Pod created after its PodDefault is deleted, is admitted unchanged.

The upstream Deployment has no readiness probe, so `rollout status` can return a few seconds before the Service routes
to the webhook. Because the webhook's `failurePolicy` is `Fail`, a Pod created in that window in a profile namespace is
rejected with `failed calling webhook "poddefaults-webhook-deployment.kubeflow.org" ... connection refused`. Create the
Pod again after a few seconds.

## Run outside the cluster

To run the webhook with `docker run`, mount the certificate and key at the default paths and pass a dedicated
kubeconfig. Limit the identity's workload permissions to listing `poddefaults` in the `kubeflow.org` API group in the
namespaces the webhook serves. Use an embedded cluster CA and credentials the container can load directly, such as a
short-lived service account token or an embedded client certificate and key.

To embed file-backed certificates in an existing dedicated kubeconfig, set `PODDEFAULTS_KUBECONFIG` to its path and
write a new private copy.

```bash
(
  umask 077
  set -C
  kubectl --kubeconfig "$PODDEFAULTS_KUBECONFIG" config view --minify --flatten --raw > webhook.kubeconfig
)
```

Keep `webhook.kubeconfig` private and grant read access to the container's UID `65532`. For example, on Linux without
user namespace remapping, give the file owner UID `65532` and mode `0600`. Mount it read-only along with the certificate
and key.

```bash
$ docker run --rm -p 127.0.0.1:4443:4443 \
    -v "$PWD/certs:/etc/webhook/certs:ro" \
    -v "$PWD/webhook.kubeconfig:/kubeconfig:ro" \
    dhi.io/kubeflow-poddefaults-webhook:2.0.1 -kubeconfig /kubeconfig
```

The `certs` directory holds `cert.pem` and `key.pem`, readable by uid `65532`. The port binds to loopback because the
webhook does not authenticate its callers. To listen on another port, pass `-webhookPort <port>`; to use other
certificate paths, pass `-tlsCertFile` and `-tlsKeyFile`, as the cert-manager overlay does with
`--tlsCertFile=/etc/webhook/certs/tls.crt --tlsKeyFile=/etc/webhook/certs/tls.key`.

The kubeconfig's server address must be reachable from inside the container. A kubeconfig that points at `127.0.0.1` or
`localhost` (kind, minikube) reaches the container itself, so every PodDefault lookup fails and the webhook denies the
Pod it was asked to admit. Use an address the container can reach, as with the upstream image.

## Non-hardened images vs. Docker Hardened Images

| Item            | Upstream `ghcr.io/kubeflow/dashboard/poddefaults-webhook:v2.0.1` | This image                                                                                                                                                             |
| :-------------- | :--------------------------------------------------------------- | :--------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Entrypoint      | `/webhook`                                                       | `/webhook`, a symlink to `/usr/bin/kubeflow-poddefaults-webhook`                                                                                                       |
| User            | `65532:65532`                                                    | `65532` (the same uid; the primary group is not set in the image config)                                                                                               |
| `SSL_CERT_FILE` | set to `/etc/ssl/certs/ca-certificates.crt`                      | not set on runtime and dev variants, where the webhook reads the same bundle at the same path by default; FIPS variants set it to `/etc/ssl/certs/ca-certificates.crt` |
| Platforms       | `linux/amd64`, `linux/arm64`, `linux/ppc64le`                    | `linux/amd64`, `linux/arm64`                                                                                                                                           |
| Shell           | none                                                             | none on runtime variants; `-dev` variants include one                                                                                                                  |

## Debugging

The runtime image has no shell and no package manager. To inspect the filesystem or the environment, use the `-dev` tag,
which runs as root and includes a shell. Its entrypoint is still `/webhook`, so override it:

```bash
$ docker run --rm --entrypoint /bin/bash dhi.io/kubeflow-poddefaults-webhook:2.0.1-dev -c 'id'
```

Use the `-dev` tag for debugging only, not in the production Deployment: dev images ship a shell and a package manager.
Dev images default to root (uid `0`), but the upstream Deployment's `runAsUser: 65532` overrides the image user, so a
`-dev` pod in that Deployment starts and runs as uid `65532`.

For the full upstream reference, see the
[PodDefaults webhook README](https://github.com/kubeflow/dashboard/tree/v2.0.1/components/poddefaults-webhooks).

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
