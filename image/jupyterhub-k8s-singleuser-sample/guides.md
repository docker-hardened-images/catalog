## How to use this image

The standalone examples below use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update those commands to reference the mirrored image instead of the public one. FIPS tags
must be pulled from an entitled mirror, as shown in the Helm example.

For example:

- Public image: `dhi.io/<repository>:<tag>`
- Mirrored image: `<your-namespace>/dhi-<repository>:<tag>`

To pull the public image, first authenticate with `docker login dhi.io`.

Replace `<version>` in the standalone commands with the desired image version (for example, `4.5.0`).

This image provides the JupyterLab single-user notebook server used by
[Zero to JupyterHub on Kubernetes](https://z2jh.jupyter.org/) (Z2JH). When JupyterHub spawns a session for a user, it
launches a pod running this image. For full spawner configuration, see the
[Z2JH configuration reference](https://z2jh.jupyter.org/en/stable/resources/reference.html).

### What's included in this JupyterHub K8s Singleuser Sample image

This Docker Hardened Image ships the JupyterLab single-user server with `nbgitpuller` and `nbclassic` extensions,
installed in a self-contained virtual environment at `/opt/singleuser/.venv`. The `tini` init process manager is present
at `/usr/bin/tini`. Port **8888** is the default JupyterLab listen port.

## Start JupyterHub K8s Singleuser Sample

Run the container and open JupyterLab in your browser:

```console
docker run --rm -p 8888:8888 dhi.io/jupyterhub-k8s-singleuser-sample:<version>-debian13
```

Then open `http://localhost:8888` in your browser. By default a token is required for authentication. To disable the
token for local testing only, pass `--ServerApp.token=`:

```console
docker run --rm -p 8888:8888 dhi.io/jupyterhub-k8s-singleuser-sample:<version>-debian13 \
  jupyter lab --ip 0.0.0.0 --ServerApp.token=
```

### Use with Zero to JupyterHub on Kubernetes

With a
[Docker Hardened Images subscription that includes FIPS variants](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant),
[mirror this repository](https://docs.docker.com/dhi/how-to/mirror/) into your Docker Hub namespace. Before deploying,
create a [registry pull secret](https://kubernetes.io/docs/tasks/configure-pod-container/pull-image-private-registry/)
named `dhi-registry` in the Helm release namespace (`jupyterhub` below), using credentials that can pull from the
mirror. Replace `<your-namespace>` with the Docker Hub namespace that owns the mirror.

Save these values as `singleuser-fips.yaml` for the upstream Z2JH Helm chart version `4.5.0`:

```yaml
singleuser:
  uid: 1000
  fsGid: 100
  extraEnv:
    HOME: /home/jovyan
  image:
    name: docker.io/<your-namespace>/dhi-jupyterhub-k8s-singleuser-sample
    tag: "4.5.0-debian13-compat-fips"
    pullSecrets:
      - dhi-registry
```

These settings preserve the chart's notebook UID and volume group and point `HOME` to the notebook volume mounted at
`/home/jovyan`. The Hub uses the image and pull secret when it spawns a notebook pod.

Render the chart before deploying:

```console
helm template jupyterhub jupyterhub --repo https://jupyterhub.github.io/helm-chart/ \
  --version 4.5.0 --namespace jupyterhub --values singleuser-fips.yaml
```

In the rendered hook and continuous image-puller DaemonSets, the relevant pod spec fields are:

```yaml
imagePullSecrets: [{name: dhi-registry}]
initContainers:
  - name: image-pull-singleuser
    image: docker.io/<your-namespace>/dhi-jupyterhub-k8s-singleuser-sample:4.5.0-debian13-compat-fips
    command:
      - /bin/sh
      - -c
      - echo "Pulling complete"
```

Both pullers run `/bin/sh` in the selected single-user image. The `-compat-fips` runtime provides it, so the defaults
work. If you choose the shell-free `4.5.0-debian13-fips` tag instead, disable both pullers in your values:

```yaml
prePuller:
  hook:
    enabled: false
  continuous:
    enabled: false
```

The notebook pods still use the configured pull secret and pull the image when scheduled. Use the dev variant from the
same mirror as a Dockerfile build-stage base when you need build tools:

```dockerfile
FROM docker.io/<your-namespace>/dhi-jupyterhub-k8s-singleuser-sample:4.5.0-debian13-compat-fips-dev AS build
```

Deploy the runtime tag (or your derived runtime image) in the chart. These values select the FIPS image for notebook
pods only; they do not change the Hub or proxy images.

### Verify the image

Check which JupyterLab version is installed:

```console
docker run --rm \
  --entrypoint /opt/singleuser/.venv/bin/jupyter \
  dhi.io/jupyterhub-k8s-singleuser-sample:<version>-debian13 \
  lab --version
```

### Environment variables

| Variable             | Description                                   |
| -------------------- | --------------------------------------------- |
| `JUPYTERLAB_VERSION` | JupyterLab application version in this image. |

### Paths and ports

| Path                    | Purpose                                                    |
| ----------------------- | ---------------------------------------------------------- |
| `/home/jovyan`          | Working directory and home for the jovyan user.            |
| `/opt/singleuser/.venv` | Python virtual environment with JupyterLab and extensions. |
| `8888/tcp`              | Default JupyterLab listen port.                            |

### Use a FIPS variant

FIPS tags provide Good/Light coverage for TLS in the built-in Jupyter HTTPS server, Tornado HTTPS client, and Git HTTPS
transport used by `nbgitpuller`. These paths use the system OpenSSL FIPS provider. Configure TLS peers to offer a NIST
P-curve (P-256, P-384, or P-521) or an FFDHE group. X25519-only peers cannot connect, and TLS 1.2 peers must support
Extended Master Secret (EMS). Use JupyterHub token or OAuth authentication with these tags.

For `nbgitpuller`, use an unauthenticated HTTPS repository or a repository that offers only HTTP Basic authentication
over HTTPS. Use a proxy without Git HTTP authentication if one is needed. Do not use endpoints that offer Negotiate
(SPNEGO/GSSAPI with Kerberos) or other authentication schemes, even if they also offer Basic. Git's libcurl can still
negotiate Kerberos through a separate backend that is not covered by the OpenSSL FIPS provider; the image does not
disable it.

On the shell-free runtime tags (`<version>-debian13` and `<version>-debian13-fips`), Git cannot launch a credential
helper. Mount a read-only Git config from a Kubernetes Secret and set `GIT_CONFIG_GLOBAL` in the single-user pod to that
file's path. Use the exact repository HTTPS URL in the config, and use that same URL without credentials in the
`nbgitpuller` link:

```gitconfig
[http "https://git.example.com/team/notebooks.git"]
    extraHeader = Authorization: Basic <base64 of username:token>
    followRedirects = false
```

Use the repository's final URL; redirects are disabled for this entry. Base64 is not encryption: protect the file as you
would the token and make it readable only by the single-user process. On shell-equipped `-compat` and `-dev` tags,
including their FIPS equivalents, you can instead configure a Git credential helper such as
`store --file=<mounted-credentials-file>`, with the credential file mounted as a read-only Secret.

The following optional workload modes are outside that coverage and must not be enabled in a FIPS deployment:

- Local Jupyter password authentication, including `PasswordIdentityProvider.hashed_password` or the legacy
  `ServerApp.password`, because the shipped `argon2-cffi` password-hashing implementation is not an OpenSSL-provider
  path.
- CurveZMQ/libsodium cryptography exposed through `pyzmq`.
- User-installed notebook packages or extensions that implement cryptography outside the image's OpenSSL FIPS provider.

## Official Docker image (DOI) vs Docker Hardened Image (DHI)

| Topic | `quay.io/jupyterhub/k8s-singleuser-sample` (upstream) | This image                                                                  |
| ----- | ----------------------------------------------------- | --------------------------------------------------------------------------- |
| Base  | Upstream-built image                                  | Minimal Debian-based hardened runtime                                       |
| User  | jovyan (UID 1000, GID 100)                            | Runtime defaults to UID 65532; the chart sets UID 1000 and volume group 100 |
| Shell | Includes bash and system tools                        | Minimal runtime has no shell; `-compat` and `-dev` variants provide one     |
| Entry | `tini` plus `jupyter lab`                             | `tini` plus `jupyter lab --ip 0.0.0.0` (see **Start the notebook server**)  |

## Image variants

Docker Hardened Images come in different variants depending on their intended use. Image variants are identified by
their tag.

- Runtime variants are designed to run your application in production. These images are intended to be used either
  directly or as the `FROM` image in the final stage of a multi-stage build. These images typically:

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
  cryptographic operations. For example, usage of MD5 fails in FIPS variants.

To view the image variants and get more information about them, select the Tags tab for this repository, and then select
a tag.

## Migrate to a Docker Hardened Image

To migrate your application to a Docker Hardened Image, update your Kubernetes manifests to reference this image.

| Item               | Migration note                                                                                                                             |
| ------------------ | ------------------------------------------------------------------------------------------------------------------------------------------ |
| Base image         | Replace upstream image references with the Docker Hardened Image tag.                                                                      |
| Package management | Runtime images don't contain package managers. Use dev-tagged images for build stages.                                                     |
| Non-root user      | The runtime defaults to UID 65532. With the Z2JH chart, use `singleuser.uid` and `singleuser.fsGid` as shown above.                        |
| TLS certificates   | Docker Hardened Images contain standard TLS certificates by default.                                                                       |
| Entry point        | Docker Hardened Images may have different entry points than upstream images. Inspect entry points and update your deployment if necessary. |
| No shell           | Minimal runtime tags don't contain a shell. Use [Docker Debug](https://docs.docker.com/reference/cli/docker/debug/) for inspection.        |

## Troubleshoot migration

The following are common issues that you may encounter during migration.

### General debugging

The hardened images intended for runtime don't contain a shell nor any tools for debugging. The recommended method for
debugging applications built with Docker Hardened Images is to use
[Docker Debug](https://docs.docker.com/reference/cli/docker/debug/) to attach to these containers. Docker Debug provides
a shell, common debugging tools, and lets you install other tools in an ephemeral, writable layer that only exists
during the debugging session.

### Permissions

By default, image variants intended for runtime run as the nonroot user. Ensure that necessary files and directories are
accessible to the nonroot user. You may need to copy files to different directories or change permissions so your
application running as the nonroot user can access them.

### No shell

By default, image variants intended for runtime don't contain a shell. Use `dev` images in build stages to run shell
commands and then copy any necessary artifacts into the runtime stage. In addition, use Docker Debug to debug containers
with no shell.

### Entry point

Docker Hardened Images may have different entry points than images such as Docker Official Images. Use `docker inspect`
to inspect entry points for Docker Hardened Images and update your Dockerfile if necessary.
