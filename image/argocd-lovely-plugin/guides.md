## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/argocd-lovely-plugin:<tag>`
- Mirrored image: `<your-namespace>/dhi-argocd-lovely-plugin:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

This is lovely, the Argo CD config management plugin (CMP) that renders an application directory with any mix of Helm,
Kustomize, helmfile, plain YAML and your own pre-processors and plugins. It replaces `ghcr.io/crumbhole/lovely`, and the
plugin registers with Argo CD as `lovely`. Lovely's configuration and plugin system are documented at
https://github.com/crumbhole/argocd-lovely-plugin.

The Debian 13 runtime tag is `dhi.io/argocd-lovely-plugin:2`, and the Alpine 3.24 runtime tag is
`dhi.io/argocd-lovely-plugin:2-alpine`. FIPS and dev tags add `-fips` and `-dev`, for example `2-fips`, `2-dev` and
`2-alpine-fips`.

### What's included in this Argo CD Lovely Plugin image

This Docker Hardened Argo CD Lovely Plugin image includes:

- `argocd-lovely-plugin` — the lovely plugin, which Argo CD runs to render an application
- `helm` — Helm 4, the default Helm for charts
- `helm3` — Helm 3, for charts that don't work with Helm 4 yet
- `helmfile` — renders `helmfile.yaml`, `helmfile.yaml.gotmpl` and `helmfile.d/` applications
- `kustomize` — builds Kustomize overlays, including over rendered Helm output
- `yq` — YAML processor, which the entrypoint uses to set the plugin name
- `git` — Git client, for the remote sources that Kustomize and helmfile fetch
- `bash` — runs the entrypoint, and runs your pre-processors and plugins with `bash -c`

All of them are on the `PATH`. `argocd-lovely-plugin`, `helm`, `helm3`, `helmfile`, `kustomize` and `yq` are also at
`/usr/local/bin/<tool>`, the paths the upstream image uses.

## Start an Argo CD Lovely Plugin image

The entrypoint is `/entrypoint.sh`, as upstream. It writes `PLUGIN_NAME` into
`/home/argocd/cmp-server/config/plugin.yaml` and then runs `/var/run/argocd/argocd-cmp-server`. That binary is not in
this image: Argo CD's repo-server copies it into a shared volume, so the image only works as a sidecar of the
repo-server. Started on its own, the container exits with
`/var/run/argocd/argocd-cmp-server: No such file or directory`.

Runtime tags run as user 999, the uid of Argo CD's `argocd` user, and need `/tmp` to be writable.

### Add lovely to the Argo CD repo-server

Create an image pull secret for `dhi.io` in the namespace where Argo CD runs. If you are about to install Argo CD with
Helm, create the namespace first with `kubectl create namespace argocd`:

```bash
kubectl -n argocd create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<access-token>
```

If you install Argo CD from its manifests, save this patch as `lovely-sidecar.yaml`. It mounts the repo-server's
`var-files` volume, which holds `argocd-cmp-server`, and its `plugins` volume, where the plugin creates its socket. It
gives the sidecar its own `/tmp`, separate from the repo-server's:

```yaml
spec:
  template:
    spec:
      imagePullSecrets:
        - name: dhi-pull-secret
      containers:
        - name: lovely
          image: dhi.io/argocd-lovely-plugin:2
          securityContext:
            runAsNonRoot: true
            runAsUser: 999
          volumeMounts:
            - name: var-files
              mountPath: /var/run/argocd
            - name: plugins
              mountPath: /home/argocd/cmp-server/plugins
            - name: lovely-tmp
              mountPath: /tmp
      volumes:
        - name: lovely-tmp
          emptyDir: {}
```

Then apply it to the repo-server:

```bash
kubectl -n argocd patch deployment argocd-repo-server --patch-file lovely-sidecar.yaml
```

If you install Argo CD with its Helm chart, such as `oci://dhi.io/argocd-chart` or the upstream `argo/argo-cd` chart,
add the sidecar through `repoServer.extraContainers` instead. The chart already defines the `var-files` and `plugins`
volumes. Save these values as `lovely-values.yaml`:

```yaml
global:
  imagePullSecrets:
    - name: dhi-pull-secret
repoServer:
  extraContainers:
    - name: lovely
      image: dhi.io/argocd-lovely-plugin:2
      securityContext:
        runAsNonRoot: true
        runAsUser: 999
      volumeMounts:
        - name: var-files
          mountPath: /var/run/argocd
        - name: plugins
          mountPath: /home/argocd/cmp-server/plugins
        - name: lovely-tmp
          mountPath: /tmp
  volumes:
    - name: lovely-tmp
      emptyDir: {}
```

Then pass them to the install, after `helm registry login dhi.io`:

```bash
helm install argocd oci://dhi.io/argocd-chart --version <version> --namespace argocd -f lovely-values.yaml
```

### Render an application with lovely

Lovely has no discovery rules, so an application uses it only when it names the plugin:

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: guestbook
  namespace: argocd
spec:
  project: default
  source:
    repoURL: https://github.com/argoproj/argocd-example-apps.git
    targetRevision: HEAD
    path: helm-guestbook
    plugin:
      name: lovely
  destination:
    server: https://kubernetes.default.svc
    namespace: guestbook
  syncPolicy:
    syncOptions:
      - CreateNamespace=true
```

### Render a directory locally

To see what lovely produces for a directory before you commit it, run the plugin binary on a copy of the directory.
Lovely writes intermediate files, such as `_lovely_resource.yaml` and `kustomization.yaml`, into the directory it
renders, as it does in the repo-server's working copy. This command mounts your directory read-only and renders a
scratch copy that the image's user (999) can write, so your checkout is left unchanged. Argo CD sets `ARGOCD_APP_NAME`
in real use, and lovely needs it as the Helm release name:

```bash
docker run --rm -e ARGOCD_APP_NAME=my-app -v "$PWD":/src:ro --entrypoint bash dhi.io/argocd-lovely-plugin:2 \
  -ec 'cd "$(mktemp -d)"; cp -R /src/. .; exec /usr/local/bin/argocd-lovely-plugin'
```

The rendered YAML goes to standard output and errors to standard error. Lovely has no command-line flags and no version
command. To check a bundled tool's version, run the tool:

```bash
docker run --rm --entrypoint helm dhi.io/argocd-lovely-plugin:2 version --short
```

## Configure lovely

Lovely looks up each setting as `PARAM_<NAME>`, then `ARGOCD_ENV_<NAME>`, then `<NAME>`, and uses the first one that is
set. Argo CD creates `PARAM_<NAME>` from an application's plugin parameter, named in lower case (for example
`lovely_helm_path`), and `ARGOCD_ENV_<NAME>` from the application's plugin `env`, so write the name there without the
prefix. A plain `<NAME>` comes from the sidecar's environment and applies to every application. The settings are listed
in [lovely's parameter documentation](https://github.com/crumbhole/argocd-lovely-plugin/blob/v2.0.1/doc/parameter.md).

The image sets these variables:

| Variable                                                        | Description                                                                 | Default                    |
| --------------------------------------------------------------- | --------------------------------------------------------------------------- | -------------------------- |
| `PLUGIN_NAME`                                                   | Name the plugin registers with. Empty leaves `plugin.yaml` unchanged.       | `lovely`                   |
| `LOVELY_HELM_PATH`                                              | Helm that lovely runs for charts. `/usr/local/bin/helm3` selects Helm 3.    | `/usr/local/bin/helm`      |
| `LOVELY_HELMFILE_PATH`                                          | helmfile that lovely runs.                                                  | `/usr/local/bin/helmfile`  |
| `LOVELY_KUSTOMIZE_PATH`                                         | Kustomize that lovely runs.                                                 | `/usr/local/bin/kustomize` |
| `HELMFILE_UPGRADE_NOTICE_DISABLED`                              | Turns off helmfile's upgrade check. Set it empty to turn the check back on. | `1`                        |
| `HOME`, `HELM_CACHE_HOME`, `HELM_CONFIG_HOME`, `HELM_DATA_HOME` | Home and Helm state directories, under the writable `/tmp`.                 | `/tmp`, `/tmp/.helm`       |

### Plugin name

The plugin registers as `lovely`. Upstream's `doc/variations.md` says that `ghcr.io/crumbhole/lovely` registers as
`argocd-lovely-plugin`, but that page is out of date. Set `PLUGIN_NAME` to an empty value to register as
`argocd-lovely-plugin`, like `ghcr.io/crumbhole/argocd-lovely-plugin-cmp`, or to another name to run several lovely
sidecars with different settings.

If you mount your own `plugin.yaml` from a ConfigMap, the file is read-only and the entrypoint can't rewrite it: the
container exits before `argocd-cmp-server` starts. The same happens with `readOnlyRootFilesystem: true`. In both cases,
set `PLUGIN_NAME` to an empty value in the sidecar, and set the name in `metadata.name` of your `plugin.yaml` (or accept
the shipped name, `argocd-lovely-plugin`):

```yaml
env:
  - name: PLUGIN_NAME
    value: ""
```

### Helm 3

Lovely renders charts with Helm 4 by default. To use Helm 3 for every application, set `LOVELY_HELM_PATH` in the
sidecar's `env`:

```yaml
env:
  - name: LOVELY_HELM_PATH
    value: /usr/local/bin/helm3
```

To use Helm 3 for one application, set it in the application, either as a plugin `env` entry or as a parameter:

```yaml
spec:
  source:
    plugin:
      name: lovely
      parameters:
        - name: lovely_helm_path
          string: /usr/local/bin/helm3
```

`LOVELY_HELM_PATH` only changes the Helm that lovely runs for charts itself. helmfile applications render with the Helm
4 `helm` on the `PATH` by default. To render one with Helm 3, set helmfile's own `helmBinary` in its `helmfile.yaml`:

```yaml
helmBinary: /usr/local/bin/helm3
```

### helmfile

`HELMFILE_UPGRADE_NOTICE_DISABLED=1` stops `helmfile version` from asking GitHub for the latest helmfile release.
Rendering is unaffected. To restore the upgrade notice, set the variable to an empty value; helmfile only checks whether
it is empty.

helmfile's `ref+` secret references work for every vals provider except 1Password: `ref+op://` and
`ref+onepasswordconnect://` fail with `no provider registered for scheme`.

## FIPS variants

In FIPS variants, `argocd-lovely-plugin`, `helm`, `helm3`, `helmfile`, `kustomize` and `yq` use the Go FIPS 140-3
cryptographic module, and git's HTTPS connections use the OpenSSL FIPS provider, which the image turns on by default.
The `argocd-cmp-server` binary is outside this image's FIPS claim. The Argo CD `copyutil` init container copies it from
the repo-server image into a shared volume. Use a FIPS Argo CD image for both `argocd-repo-server` and `copyutil`, and a
FIPS Lovely image for the `lovely` sidecar.

With a [DHI FIPS entitlement](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant), mirror
both repositories. Use the FIPS tag for your Argo CD release, for example
`docker.io/<namespace>/dhi-argocd:3.6.7-debian13-fips`, alongside
`docker.io/<namespace>/dhi-argocd-lovely-plugin:2-fips`. Create an image pull secret in the `argocd` namespace for each
mirror registry, using the command above with `--docker-server` set to that registry's host (and port, if any) and
credentials for the mirror. Use one secret if both images use the same registry. Keep any existing secrets needed by
other images.

For Helm, in `lovely-values.yaml` add `repoServer.image.repository` (the full mirrored Argo CD repository, without a
tag) and `repoServer.image.tag` (the FIPS tag). This sets the image for both the repo-server and `copyutil`. Replace
`repoServer.extraContainers`' `lovely` image with the full mirrored Lovely FIPS reference, including its tag, and list
the mirror secret names under `global.imagePullSecrets`.

For a manifest install, in `lovely-sidecar.yaml` add an `argocd-repo-server` entry under `spec.template.spec.containers`
and a `copyutil` entry under `spec.template.spec.initContainers`. In both entries set `image` to the same full mirrored
Argo CD FIPS reference. Replace the `lovely` container's `image` with the full mirrored Lovely FIPS reference and list
the mirror secrets under `spec.template.spec.imagePullSecrets`. The strategic merge patch matches containers by name, so
keep their existing settings, including the Lovely sidecar's mounts and security context.

## Non-hardened images vs. Docker Hardened Images

- Runtime tags run as user 999 and include bash and git, which lovely and its plugins need, but no package manager. Dev
  tags run as root and include a shell, a package manager and more tools. The `argocd` user (999) exists in every
  variant, so the sidecar's `runAsUser: 999` works with dev tags too.
- The default tag, `2`, is Debian 13, while the upstream image is Alpine. Your own plugin scripts can only call tools
  that the image ships: the Debian runtime has bash, dash, coreutils and sed, but no `grep` or `awk`, and the Alpine
  runtime has busybox. To add tools, build your own image from a dev tag.
- The tools are installed in `/usr/bin`, and `/usr/local/bin` holds symlinks to them, so upstream's absolute paths, such
  as `/usr/local/bin/helm3`, keep working. `/usr/local/bin/argocd-lovely-plugin` is a small launcher script instead of a
  symlink, for the reason below.
- The bundled tools can be newer releases than in the upstream image. Check them with each tool's version command, for
  example `helm version --short`.
- `LOVELY_PLUGINS` and `LOVELY_PREPROCESSORS` aren't in the image configuration, where upstream sets them to empty
  values. `/usr/local/bin/argocd-lovely-plugin` sets both to empty when they're unset and keeps any value you supply, so
  your plugins and pre-processors see the same variables as with upstream. Only `/usr/bin/argocd-lovely-plugin`, which
  upstream doesn't have, skips that.
- `HELMFILE_UPGRADE_NOTICE_DISABLED=1` is set, and helmfile can't resolve 1Password references (see
  [helmfile](#helmfile)).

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
