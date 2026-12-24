## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kubeflow-pipelines-visualization-server:<tag>`
- Mirrored image: `<your-namespace>/dhi-kubeflow-pipelines-visualization-server:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

This image is the [Kubeflow Pipelines](https://www.kubeflow.org/docs/components/pipelines/) visualization server, the
Tornado application `server.py` that the Kubeflow Pipelines API server calls to render
[Python-based visualizations](https://www.kubeflow.org/docs/components/pipelines/legacy-v1/sdk/python-based-visualizations/).
Each request runs a notebook in an IPython kernel and returns the rendered HTML. It replaces
`ghcr.io/kubeflow/kfp-visualization-server`.

Two release lines are published. Tags `2`, `2.18`, and `2.18.3` follow the 2.18 line. Tags `2.17` and `2.17.3` follow
the 2.17 line. Use the line that matches your Kubeflow Pipelines release. All tags are Debian 13. Kubeflow Pipelines
removed the visualization server from its development branch in
[kubeflow/pipelines#14551](https://github.com/kubeflow/pipelines/pull/14551), so 2.18 is the newest release line that
contains it.

## Start a kubeflow-pipelines-visualization-server image

The server listens on port 8888. The port is fixed in `server.py`.

```bash
docker run -d --name kfp-visualization-server -p 127.0.0.1:8888:8888 \
  -e ENABLE_PYTHON_VISUALIZATIONS=true \
  dhi.io/kubeflow-pipelines-visualization-server:<tag>
```

The server answers `GET /` with `alive` when it is ready. Upstream's readiness and liveness probes use the same request:

```bash
curl http://localhost:8888/
```

To render a visualization, send a form-encoded `POST /`. The commands in this guide enable generation for 2.18 tags,
which otherwise return HTTP 503 for `POST /`. The 2.17 tags do not require the opt-in. The examples bind the port to
loopback for local use because the `custom` type runs the Python code supplied in the `code` list of `arguments`:

```bash
curl --fail -X POST http://localhost:8888/ \
  -d type=custom \
  --data-urlencode 'arguments={"code": ["print(sum(range(1234)))"]}' \
  -o custom.html
```

`custom.html` is the notebook rendered as HTML: the code cell and its output, `760761`. When you open the page in a
browser, it loads its scripts from public CDNs.

The request takes these form fields:

| Field       | Description                                                                                                 |
| ----------- | ----------------------------------------------------------------------------------------------------------- |
| `type`      | The visualization to run: `custom`, `table`, or `roc_curve`.                                                |
| `source`    | Path or path pattern of the input data, read inside the container. Required for every type except `custom`. |
| `arguments` | JSON object with the type's arguments. Defaults to `{}`.                                                    |

The `tfdv` and `tfma` types return a page with `ModuleNotFoundError` on every tag, as they do in upstream's image:
neither line ships TensorFlow Data Validation or TensorFlow Model Analysis.

To stop and remove the container:

```bash
docker rm -f kfp-visualization-server
```

## Common kubeflow-pipelines-visualization-server use cases

### Render a table from a CSV file

This walkthrough requires the 2.18 release line. On 2.17, a `table` request can return HTTP 200 with an error notebook
instead of a table. The `table` type reads the CSV files that `source` matches and renders them as one interactive
table. The first row is the header. Mount the files into the container so that the server can read them:

```bash
mkdir -p data
cat > data/runs.csv <<'EOF'
run,status,epochs
run-1,succeeded,10
run-2,failed,3
EOF

docker run -d --name kfp-visualization-server -p 127.0.0.1:8888:8888 \
  -e ENABLE_PYTHON_VISUALIZATIONS=true \
  -v "$PWD/data:/data:ro" \
  dhi.io/kubeflow-pipelines-visualization-server:2.18-debian13
```

When `curl http://localhost:8888/` returns `alive`, request the table:

```bash
curl --fail -X POST http://localhost:8888/ \
  -d type=table \
  -d source=/data/runs.csv \
  -o table.html
```

`source` also accepts a pattern such as `/data/*.csv`. The mounted files must be readable by UID 65532, or by the UID
you run the container as.

The `table` and `roc_curve` types work on 2.18 tags only. On 2.17 tags they return a page with
`ImportError: cannot import name 'MutableMapping' from 'collections'`, exactly as upstream 2.17.3 does, because that
release pins a `gcsfs` version that does not support Python 3.11. The `custom` type works on both lines.

### Run with a read-only root filesystem

With a read-only root filesystem, the server needs only a writable `/tmp`: when the home directory isn't writable, the
kernel's connection files and IPython state go there. This example adds upstream's Kubernetes security context, UID 1000
with group 0, all capabilities dropped, and no privilege escalation:

```bash
docker run -d --name kfp-visualization-server -p 127.0.0.1:8888:8888 \
  -e ENABLE_PYTHON_VISUALIZATIONS=true \
  --user 1000:0 --read-only --tmpfs /tmp:mode=1777 \
  --cap-drop ALL --security-opt no-new-privileges \
  dhi.io/kubeflow-pipelines-visualization-server:<tag>
```

Without a writable `/tmp`, the server exits at startup with `No usable temporary directory found`.

### Use the image in Kubeflow Pipelines

The Kubeflow Pipelines API server reaches the visualization server through the `ml-pipeline-visualizationserver` Service
on port 8888. To switch an installation to this image, set the image of the `ml-pipeline-visualizationserver` container,
in the Deployment of the same name, to `dhi.io/kubeflow-pipelines-visualization-server:<tag>`, and give the Deployment's
service account an image pull secret for `dhi.io`. See
[Use with Kubernetes](https://docs.docker.com/dhi/how-to/use/#use-with-kubernetes).

On 2.18, set `ENABLE_PYTHON_VISUALIZATIONS=true` on both the `ml-pipeline` API-server container and each
`ml-pipeline-visualizationserver` container you intend to use. For multi-user deployments, provide a visualization
service in each namespace where users need generation; there is no fallback to the central service. Enable generation
only for trusted callers: the service can run supplied Python and read data accessible to its identity. See upstream's
[legacy Python visualization compatibility guide](https://github.com/kubeflow/pipelines/blob/3259527236d844d9eab651672adac784b121ce9c/docs/operator-guides/upgrade-2.18.md#legacy-python-visualization-compatibility)
for authorization and routing requirements. The 2.17 tags do not require this opt-in.

The rest of upstream's Deployment works unchanged: the security context (`runAsUser: 1000`, `runAsGroup: 0`,
`runAsNonRoot: true`, all capabilities dropped), the container port 8888, and the `httpGet /` probes on port 8888. If
you add `readOnlyRootFilesystem: true`, mount an `emptyDir` volume at `/tmp`.

## Non-hardened images vs. Docker Hardened Images

The entrypoint (`python3 server.py`), the working directory (`/src`), and the port are the same as upstream's. The
differences that affect a migration are:

- **User**: runtime tags run as UID 65532 (`nonroot`) instead of root. Upstream's Kubernetes security context,
  `runAsUser: 1000` with `runAsGroup: 0`, also works.
- **Shell and package manager**: runtime tags have no shell and no `apt-get`. Use Docker Debug, or a `dev` tag, to look
  inside a container. Neither this image nor upstream's has `pip`.
- **Python location**: `python3`, `jupyter`, `ipython`, and the other commands of the Python environment are in
  `/usr/lib/kubeflow-pipelines-visualization-server-2.18/bin` (`-2.17` on 2.17 tags), which is first on `PATH`.
  `/usr/local/bin/python3` doesn't exist, so call the commands by name instead of by their upstream path. The Python
  version is 3.11, as upstream's.
- **Application files**: `/src` links to the application directory and holds `server.py`, `exporter.py`, `templates`,
  `types`, and `README.md`. Upstream's unit tests, test snapshots, requirements files, and `update_requirements.sh` are
  not included.

Dev tags, such as `2-dev` or `2.17-dev`, run as root and include `bash` and `apt-get`. They use the same entrypoint, so
you can use one in place of a runtime tag while you debug.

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
