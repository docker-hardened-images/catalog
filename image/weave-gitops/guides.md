## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/weave-gitops:0`
- Mirrored image: `<your-namespace>/dhi-weave-gitops:0`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

The `0` tag is the Debian 13 runtime for the 0.x line, which ships Weave GitOps 0.38.0. Use a detailed tag such as
`0.38.0-debian13` to pin the release, or an Alpine tag such as `0.38.0-alpine3.24`.

### Prerequisites

- A Kubernetes cluster running Flux. Use the maintained Flux 2.8 line; the HelmRelease and ImageUpdateAutomation views
  are tested with the official Flux 2.8.5 CRDs. To use image automation, include the `image-reflector-controller` and
  `image-automation-controller` Flux components. Older installations are tested with the 2.0.1, 2.6.4 and 2.7.5 CRDs,
  but those releases are not recommended for new deployments.
- `kubectl`, and `helm` for the chart example.
- For the non-FIPS quickstarts, `htpasswd` from the Apache HTTP Server utilities, to create the password hash. On Debian
  and Alpine it is in the `apache2-utils` package.

Configuration guides for OIDC, RBAC and ingress are at https://docs.gitops.weaveworks.org/.

## Start a Weave GitOps image

The runtime image runs `/gitops-server` as UID 65532 and listens on port 9001. It has no shell. The server needs access
to the Kubernetes API. In a pod it uses the pod's service account. Outside a cluster it reads the kubeconfig that
`KUBECONFIG` names.

The non-FIPS server enables `user-account` and `oidc` sign-in by default. With `user-account` enabled, the server reads
the `cluster-user-auth` secret from its own namespace at startup, and it exits if the secret is missing. The
password-based Helm and Docker quickstarts are for non-FIPS tags. The `-fips` and `-fips-dev` tags require
[OIDC sign-in](#fips-variants).

### Generate a password hash

The `cluster-user-auth` secret stores a bcrypt hash of the password, not the password itself. Upstream's
`gitops get bcrypt-hash` command belongs to the separate `gitops` CLI, which is not part of this image or of the
upstream server image. `htpasswd` produces a hash that the server accepts. The pipe hides an `htpasswd` failure, so the
second command checks the result. It prints a hash that starts with `$2y$10$`, or stops with
`PASSWORD_HASH: htpasswd did not produce a hash`:

```bash
PASSWORD_HASH="$(htpasswd -nbBC 10 "" '<password>' | tr -d ':\n')"
echo "${PASSWORD_HASH:?htpasswd did not produce a hash}"
```

Run the later commands in the same shell, because they read `PASSWORD_HASH`. The chart refuses an empty value with
`passwordHash must be set!`.

### Deploy with the Weave GitOps Helm chart

Upstream publishes the `weave-gitops` chart at `oci://ghcr.io/weaveworks/charts/weave-gitops`. Chart version 4.0.36
deploys Weave GitOps 0.38.0. The steps below install it into the `flux-system` namespace with this image.

1. If the cluster pulls from `dhi.io` with credentials, create a pull secret in `flux-system`. Skip this step when the
   pull is anonymous.

   ```bash
   kubectl -n flux-system create secret docker-registry dhi-pull-secret \
     --docker-server=dhi.io --docker-username=<username> --docker-password=<token>
   ```

1. Install the chart. The chart runs the container as UID 1000 by default, so set `securityContext.runAsUser=65532` to
   match the user of this image. The chart's read-only root filesystem works as is, and the server needs no writable
   mounts. The `adminUser` values make the chart create the `cluster-user-auth` secret and the RBAC rules for that user.
   The `rbac` values limit the service account's impersonation permission to the `admin` user. Leave out the
   `imagePullSecrets` line if you skipped the previous step.

   ```bash
   helm install weave-gitops oci://ghcr.io/weaveworks/charts/weave-gitops \
     --version 4.0.36 \
     --namespace flux-system \
     --set image.repository=dhi.io/weave-gitops \
     --set image.tag=0.38.0 \
     --set securityContext.runAsUser=65532 \
     --set "imagePullSecrets[0].name=dhi-pull-secret" \
     --set adminUser.create=true \
     --set adminUser.username=admin \
     --set 'rbac.impersonationResources={users}' \
     --set 'rbac.impersonationResourceNames={admin}' \
     --set-string adminUser.passwordHash="$PASSWORD_HASH"
   ```

1. Forward the service port:

   ```bash
   kubectl -n flux-system port-forward svc/weave-gitops 9001:9001
   ```

   Open `http://localhost:9001` and sign in as `admin` with your password.

If Flux manages Weave GitOps through a HelmRelease, set the same `image`, `securityContext`, `imagePullSecrets`,
`adminUser` and `rbac` values under `spec.values`. The full list of chart values is in the
[Helm chart reference](https://docs.gitops.weaveworks.org/docs/references/helm-reference/).

### Run with docker run

To try the server outside the cluster, run it against a kubeconfig. The image runs as UID 65532 with the home directory
`/home/nonroot`, so it does not find `~/.kube/config`. Mount a kubeconfig and set `KUBECONFIG`. Without one, the server
exits with `Error: could not create client config: invalid configuration: no configuration has been provided`.

The server reads `cluster-user-auth` from the namespace of the kubeconfig's current context, which is `default` when the
context sets none. Write a separate kubeconfig whose context uses `flux-system`. The file holds your cluster
credentials, so `mktemp` creates it first, readable only by you:

```bash
WG_KUBECONFIG="$(mktemp "$PWD/weave-gitops-kubeconfig.XXXXXX")"
kubectl config view --minify --flatten > "$WG_KUBECONFIG"
kubectl --kubeconfig "$WG_KUBECONFIG" config set-context --current --namespace=flux-system
```

The API server address in this file must be reachable from inside the container. An address such as
`https://127.0.0.1:6443` points at the container itself.

The image has no shell and no cloud provider tools, so the kubeconfig user must hold credentials that the server can use
directly, such as a client certificate and key or a token. A user that runs an `exec` credential plugin, such as
`aws eks get-token`, `gke-gcloud-auth-plugin` or `kubelogin`, fails in the container: the server exits with
`getting credentials: exec: executable aws not found` or a similar error. This command prints the plugin's name if the
context uses one, and nothing otherwise:

```bash
kubectl --kubeconfig "$WG_KUBECONFIG" config view -o jsonpath='{.users[0].user.exec.command}'
```

For a cluster that needs a plugin, deploy with the Helm chart instead. In a pod, the server uses its service account.

If you did not install the Helm chart with `adminUser.create=true`, create the secret:

```bash
kubectl -n flux-system create secret generic cluster-user-auth \
  --from-literal=username=admin \
  --from-literal=password="$PASSWORD_HASH"
```

Start the server. `--insecure` serves plain HTTP on port 9001; publish it only on IPv4 loopback for this local example.
Without `--insecure`, the server requires `--tls-cert-file` and `--tls-private-key-file`. `--user` runs the server as
your own UID so that it can read the kubeconfig, which only you can read. Without it, the server exits with
`open /kubeconfig: permission denied`.

```bash
docker run -d --name weave-gitops -p 127.0.0.1:9001:9001 \
  --user "$(id -u):$(id -g)" \
  -v "$WG_KUBECONFIG:/kubeconfig:ro" \
  -e KUBECONFIG=/kubeconfig \
  dhi.io/weave-gitops:0 --insecure
```

Check that the server is up. The command prints `ok`:

```bash
curl -s http://localhost:9001/health/
```

Open `http://localhost:9001` and sign in as `admin`. The server calls the Kubernetes API as the signed-in user through
impersonation. The kubeconfig identity needs permission to impersonate, and the user in `cluster-user-auth` needs RBAC
permissions on the Flux resources. See
[Configuring the emergency user](https://docs.gitops.weaveworks.org/docs/enterprise/getting-started/install-enterprise/#configuring-the-emergency-user)
for the rules.

To remove the container and the kubeconfig copy, run the following commands:

```bash
docker rm -f weave-gitops
rm -f "$WG_KUBECONFIG"
```

## Common Weave GitOps use cases

### List the server flags

```bash
docker run --rm dhi.io/weave-gitops:0 --help
```

The command prints `Runs the gitops-server`, followed by the flags, such as `--auth-methods`, `--port` and
`--route-prefix`.

### Inspect files with the dev variant

The `-dev` variants run as root and include a shell and a package manager, `apk` on Alpine and `apt` on Debian. Use them
to inspect files, and use a runtime tag for deployments. This example uses the Alpine dev tag:

```bash
docker run --rm --entrypoint /bin/sh dhi.io/weave-gitops:0.38.0-alpine3.24-dev \
  -c 'ls -l /gitops-server /dist'
```

`/gitops-server` is a symbolic link to `/usr/bin/gitops-server`, and `/dist` is a symbolic link to
`/usr/lib/weave-gitops/dist`, which holds the web UI.

## Non-hardened images vs. Docker Hardened Images

Upstream `ghcr.io/weaveworks/wego-app:v0.38.0` uses the same `/gitops-server` entrypoint with no default arguments, so
the chart's arguments and flags such as `--insecure` work the same way in this image. The differences below matter when
you migrate:

| Area     | Upstream image                                                                         | This image                                                                                                                                                                   |
| -------- | -------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Tags     | `v0.38.0`, with a `v` prefix. `latest` points at the release candidate `v0.39.0-rc.2`. | `0.38.0`, `0.38` and `0`, without a `v` prefix. 0.38.0 is the newest stable upstream release, so a move from upstream `latest` goes back from a release candidate to 0.38.0. |
| User     | The image runs as root, UID 0. The upstream chart overrides this with UID 1000.        | `nonroot`, UID 65532. Set `securityContext.runAsUser=65532` in the chart. With `docker run`, the container user must be able to read the mounted kubeconfig.                 |
| UI fonts | The web UI ships the Proxima Nova font files and uses them as its main typeface.       | Proxima Nova is not included, so the UI text renders in Helvetica or Arial.                                                                                                  |

### FIPS variants

FIPS runtime and dev variants (`-fips`, `-fips-dev`) require OIDC. The server rejects local password sign-in even if
`cluster-user-auth` exists, and will not start if you enable another authentication method.

This Helm quickstart uses an HTTPS port-forward on the same machine as your browser. Use an OIDC issuer that allows the
exact redirect URI `https://127.0.0.1:9443/oauth2/callback` for your client. The issuer must be reachable over HTTPS and
trusted by the server, and must sign ID tokens with RS256 and an RSA key of at least 2048 bits.

Create an `oidc-auth` Secret in `flux-system` using your secret manager. Set `issuerURL` to your HTTPS issuer,
`clientID` and `clientSecret` to the registered OIDC client, and `redirectURL` to
`https://127.0.0.1:9443/oauth2/callback`. Grant the intended OIDC users or groups only the Kubernetes permissions they
need.

Create the TLS Secret with a certificate trusted by your browser that has `127.0.0.1` as an IP subject alternative name:

```bash
kubectl -n flux-system create secret tls weave-gitops-tls --cert=tls.crt --key=tls.key
```

Save these chart values to `weave-gitops-fips.yaml`. Replace the example OIDC user and group with the identities mapped
from your issuer's claims (by default, `email` and `groups`).

```yaml
image:
  repository: dhi.io/weave-gitops
  tag: 0.38.0-debian13-fips
securityContext:
  runAsUser: 65532
adminUser:
  create: false
oidcSecret:
  create: false
serverTLS:
  enable: true
  secretName: weave-gitops-tls
additionalArgs:
  - --auth-methods=oidc
  - --oidc-secret-name=oidc-auth
rbac:
  viewSecretsResourceNames: [oidc-auth]
  impersonationResources: [users, groups]
  impersonationResourceNames: [operator@example.com, gitops-operators]
```

```bash
helm install weave-gitops oci://ghcr.io/weaveworks/charts/weave-gitops \
  --version 4.0.36 --namespace flux-system --wait -f weave-gitops-fips.yaml
```

Add `imagePullSecrets` if the cluster needs a pull secret. If Flux manages the chart, put the values under
`spec.values`. The chart creates a ClusterIP service. Forward it to your browser's machine, keeping this command running
during sign-in:

```bash
kubectl -n flux-system port-forward --address 127.0.0.1 svc/weave-gitops 9443:9001
```

Open `https://127.0.0.1:9443` and select OIDC sign-in. Use `127.0.0.1`, not `localhost`, so the browser URL matches the
registered callback and the certificate.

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
