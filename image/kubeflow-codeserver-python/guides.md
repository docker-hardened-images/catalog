## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kubeflow-codeserver-python:<tag>`
- Mirrored image: `<your-namespace>/dhi-kubeflow-codeserver-python:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

### What's included in this Kubeflow code-server Python image

This Docker Hardened Kubeflow code-server Python image includes:

- `code-server` — Visual Studio Code in the browser, served on port 8888, with the Python and Jupyter extensions.
- `python` — Conda Python 3.12 in the base environment at `/opt/conda`, with `ipykernel`, `kfp`, and the `kubeflow` SDK.
- `conda` — The Conda package manager for the base environment, together with `mamba` and `pip`.
- `kubectl` — The Kubernetes command-line tool, at `/usr/local/bin/kubectl`.

The code-server terminal opens `bash` with the conda base environment active. It also has `git`, `curl`, `wget`, `vim`,
`nano`, `tmux`, `less`, `awk`, `zip`, and `unzip`.

## Start a Kubeflow code-server Python image

The entrypoint is `/init` from [s6-overlay](https://github.com/just-containers/s6-overlay). It runs the startup scripts
in `/etc/cont-init.d/` and then starts code-server as the `jovyan` user (UID 1000). Run the following command and
replace `<tag>` with the image variant you want to run, such as `1.11.1-debian13`:

```bash
docker run -d --name codeserver -p 127.0.0.1:8888:8888 dhi.io/kubeflow-codeserver-python:<tag>
```

Open `http://localhost:8888/` in a browser. code-server redirects to `/?folder=/home/jovyan` and opens the home
directory as the workspace. To check from a script that the server is up, query its health endpoint, which returns HTTP
200 while code-server runs:

```bash
curl http://localhost:8888/healthz
```

As in the upstream image, code-server runs with authentication turned off (`--auth none`), so anyone who can reach the
port gets a terminal as `jovyan`. The examples publish the port on the loopback interface only. Outside Kubeflow, keep
it that way or put an authenticating proxy in front of it.

Run the container with primary group 0, the image default. A container started with another primary group, such as
`--user 1000:100` or a Kubernetes `runAsGroup: 100`, exits at startup with `/run belongs to uid 0 instead of 1000`.
Supplementary groups, for example from `--group-add 100`, are fine. The image's `/home/jovyan` is writable by UID 1000
and group 100 (`users`). Its setgid bit makes new files inherit group 100.

Dockerfiles that build on this image run `RUN` steps with `/bin/sh`. Add `SHELL ["/bin/bash", "-c"]` if your steps use
bash syntax.

### Persist the home directory

Kubeflow mounts a persistent volume on `/home/jovyan`. To keep your work across container restarts locally, mount a
volume there too. Docker initializes a fresh named volume from the image's home directory, including its permissions:

```bash
docker run -d --name codeserver -p 127.0.0.1:8888:8888 \
  -v codeserver-home:/home/jovyan \
  dhi.io/kubeflow-codeserver-python:<tag>
```

At startup, `/etc/cont-init.d/01-copy-tmp-home` copies the default home files from `/tmp_home/jovyan` into
`/home/jovyan` without overwriting existing files, so the server also starts on an empty volume. The volume must be
writable by UID 1000 or by group 100 (`users`). If it isn't, the copy fails and code-server does not start. In Kubeflow,
the notebook controller adds `fsGroup: 100` to notebook pods that don't set a pod `securityContext`, which makes the
volume writable.

### Environment variables

The image sets the same environment as the upstream image. These variables affect how the server runs:

| Variable        | Description                                                                                                                    | Default            | Required |
| --------------- | ------------------------------------------------------------------------------------------------------------------------------ | ------------------ | -------- |
| `NB_PREFIX`     | URL path Kubeflow serves the notebook under. The notebook controller sets it. code-server serves at `/` whatever its value is. | `/`                | No       |
| `HOME_TMP`      | Directory whose contents are copied into `$HOME` at startup.                                                                   | `/tmp_home/jovyan` | No       |
| `XDG_DATA_HOME` | Location of code-server's user data and extensions, kept off the home volume so the bundled extensions always load.            | `/tmp/data-jovyan` | No       |
| `CONDA_DIR`     | The conda base environment.                                                                                                    | `/opt/conda`       | No       |

## Common Kubeflow code-server Python use cases

### Run Python, kfp, and kubectl in the container

Besides the code-server terminal, you can run the bundled tools with `docker exec`:

```bash
docker exec codeserver python -c "import kfp; print(kfp.__version__)"
docker exec codeserver kubectl version --client
```

### Add Python packages in a custom image

The `jovyan` user owns `/opt/conda`, so `pip install` and `conda install` work without switching to root. Packages that
users install in a running notebook last only as long as the pod. To make them permanent, build them into a derived
image:

```dockerfile
FROM dhi.io/kubeflow-codeserver-python:<tag>
RUN pip install --no-cache-dir pandas \
 && conda install -y -q htop \
 && conda clean -a -f -y
```

```bash
docker build -t my-codeserver-python .
```

Install into `/opt/conda` as above rather than with `pip install --user`. A `--user` install writes to the home volume
and can shadow the package versions in `/opt/conda`.

### Add system packages with the dev variant

The runtime image has no `apt-get`. The upstream pattern of switching to root to run `apt-get` needs the dev variant,
which runs as root and includes APT. Switch back to UID 1000 at the end, so s6-overlay and code-server run as `jovyan`:

```dockerfile
FROM dhi.io/kubeflow-codeserver-python:<tag>-dev
RUN apt-get update \
 && apt-get install -y --no-install-recommends graphviz \
 && rm -rf /var/lib/apt/lists/*
USER 1000
```

### Run a script at container startup

s6-overlay runs every script in `/etc/cont-init.d/` in alphanumeric order before code-server starts. The `with-contenv`
helper passes the container environment, such as `NB_PREFIX`, to the script. Create a script named `02-print-prefix`:

```bash
#!/command/with-contenv bash
echo "INFO: NB_PREFIX is ${NB_PREFIX}"
```

Copy it into a derived image with the same owner as the image's own s6 files, UID 1000 and group 0:

```dockerfile
FROM dhi.io/kubeflow-codeserver-python:<tag>
COPY --chown=1000:0 --chmod=755 02-print-prefix /etc/cont-init.d/02-print-prefix
```

The script's output appears in the container logs. To run an extra long-running service, add a directory with a `run`
script under `/etc/services.d/`. See the
[upstream image README](https://github.com/kubeflow/notebooks/tree/v1.11.1/components/example-notebook-servers#configure-s6-overlay)
for details.

### Use the image in Kubeflow Notebooks

To offer the image in the Kubeflow Notebooks web app, add it to the `imageGroupOne` options in the web app's
`spawner_ui_config.yaml`. That group is for VS Code-like images that serve at `/`. To create a notebook directly, apply
a `Notebook` resource and a volume claim for the home directory:

```yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: codeserver-workspace
  namespace: <your-profile-namespace>
spec:
  accessModes:
    - ReadWriteOnce
  resources:
    requests:
      storage: 10Gi
---
apiVersion: kubeflow.org/v1
kind: Notebook
metadata:
  name: codeserver
  namespace: <your-profile-namespace>
  annotations:
    notebooks.kubeflow.org/http-rewrite-uri: /
spec:
  template:
    spec:
      serviceAccountName: default-editor
      imagePullSecrets:
        - name: <your-dhi-pull-secret>
      containers:
        - name: codeserver
          image: dhi.io/kubeflow-codeserver-python:<tag>
          volumeMounts:
            - name: workspace
              mountPath: /home/jovyan
      volumes:
        - name: workspace
          persistentVolumeClaim:
            claimName: codeserver-workspace
```

The `notebooks.kubeflow.org/http-rewrite-uri: /` annotation makes Istio rewrite the notebook's URL path to `/`, where
code-server serves. The web app sets it for images in `imageGroupOne`. The pod template sets no `securityContext`, so
the notebook controller adds `fsGroup: 100` and the empty volume is writable. If you add a pod `securityContext`, set
`fsGroup: 100` yourself, use `runAsUser: 1000`, and leave `runAsGroup` unset or set it to `0`.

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
  cryptographic operations. For example, usage of MD5 fails in FIPS variants.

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
