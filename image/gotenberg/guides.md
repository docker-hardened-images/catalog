## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/<repository>:<tag>`
- Mirrored image: `<your-namespace>/dhi-<repository>:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

This image runs the Gotenberg API with Chromium and LibreOffice, as the upstream `gotenberg/gotenberg` image does. For
the full API and every configuration flag, see the
[Gotenberg documentation](https://gotenberg.dev/docs/getting-started/introduction).

## Start a Gotenberg instance

```bash
$ docker run -d --name gotenberg -p 3000:3000 dhi.io/gotenberg:<tag>
```

The API listens on port 3000. Check that Chromium and LibreOffice are up at `http://localhost:3000/health`, and see the
Gotenberg version at `http://localhost:3000/version`.

To change the configuration, pass Gotenberg flags after the image name. The command must start with `gotenberg`. If the
container from the previous command is running, remove it first:

```bash
$ docker rm -f gotenberg
$ docker run -d --name gotenberg -p 3000:3000 dhi.io/gotenberg:<tag> \
  gotenberg --api-timeout=60s --log-level=debug
```

## Common Gotenberg use cases

The following examples send files to a running container from the host with `curl`.

### Convert HTML to PDF with Chromium

The HTML route needs a file named `index.html`:

```bash
$ echo '<html><body><h1>Hello from Gotenberg</h1></body></html>' > index.html
$ curl --fail --form files=@index.html -o hello.pdf \
  http://localhost:3000/forms/chromium/convert/html
```

### Convert an office document to PDF with LibreOffice

LibreOffice converts the formats it can open, such as `.docx`, `.xlsx`, `.odt` or `.csv`:

```bash
$ printf 'name,qty\napples,3\npears,5\n' > report.csv
$ curl --fail --form files=@report.csv -o report.pdf \
  http://localhost:3000/forms/libreoffice/convert
```

### Merge PDFs

```bash
$ curl --fail --form files=@hello.pdf --form files=@report.pdf -o merged.pdf \
  http://localhost:3000/forms/pdf/merge
```

### Add your own fonts

Copy the font files into a font directory. fontconfig finds them at start, so no cache rebuild is needed:

```dockerfile
FROM dhi.io/gotenberg:<tag>
COPY fonts/ /usr/local/share/fonts/custom/
```

### Health checks with Docker Compose

The image has no `curl` or shell for a `healthcheck:` command. Run the check from a `dhi.io/busybox:1` service instead.
Its health status follows Gotenberg's `/health`:

```yaml
services:
  gotenberg:
    image: dhi.io/gotenberg:<tag>
    ports:
      - "3000:3000"
  gotenberg-health:
    image: dhi.io/busybox:1
    command: ["sh", "-c", "while sleep 3600; do :; done"]
    healthcheck:
      test: ["CMD", "wget", "-q", "-T", "5", "-O", "/dev/null", "http://gotenberg:3000/health"]
      interval: 30s
      timeout: 10s
      retries: 3
      start_period: 30s
```

### Run Gotenberg in Kubernetes

To use the image in Kubernetes, [set up authentication](https://docs.docker.com/dhi/how-to/k8s/) and reference the pull
secret from the workload's namespace in `imagePullSecrets`. The container runs as UID 65532. Gotenberg, Chromium and
LibreOffice need write access only to `/tmp`, so mount it when the root filesystem is read-only. Use an `httpGet` probe
on `/health` in place of a `curl` health check.

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: gotenberg
spec:
  replicas: 1
  selector:
    matchLabels:
      app: gotenberg
  template:
    metadata:
      labels:
        app: gotenberg
    spec:
      securityContext:
        runAsUser: 65532
        runAsGroup: 65532
        runAsNonRoot: true
      imagePullSecrets:
        - name: <your-registry-secret>
      containers:
        - name: gotenberg
          image: dhi.io/gotenberg:<tag>
          ports:
            - containerPort: 3000
          securityContext:
            readOnlyRootFilesystem: true
            allowPrivilegeEscalation: false
          readinessProbe:
            httpGet:
              path: /health
              port: 3000
          livenessProbe:
            httpGet:
              path: /health
              port: 3000
          volumeMounts:
            - name: tmp
              mountPath: /tmp
      volumes:
        - name: tmp
          emptyDir: {}
```

The image also runs with an arbitrary UID in group 0, as OpenShift assigns, because the conversions and Chromium's
crash-report folder (`BREAKPAD_DUMP_LOCATION`) are in `/tmp`.

### Use the dev variant

The `dev` tags run as root and include a shell and `apt`. Use them to inspect the image or to build on it, for example:

```bash
$ docker run --rm --entrypoint bash dhi.io/gotenberg:<tag>-dev -c 'id -u && apt-get --version | head -n 1'
```

## Non-hardened images vs. Docker Hardened Images

- **User and home directory.** The runtime image runs as `nonroot` (UID 65532) with its home at `/home/nonroot`.
  Upstream runs as `gotenberg` (UID 1001) with its home at `/home/gotenberg`. Update `runAsUser`, file ownership and any
  mounts that used the old UID or path.
- **No shell and no `curl`.** Upstream installs `curl` for health checks. Use an `httpGet` probe or a busybox service,
  as shown above.
- **`CHROMIUM_BIN_PATH` is `/usr/lib/chromium/chromium`.** Upstream uses `/usr/bin/chromium`, a shell launcher that
  cannot run without a shell. There is no `/etc/chromium.d`; Gotenberg passes its own Chromium flags. If you set
  `CHROMIUM_BIN_PATH` yourself, point it at `/usr/lib/chromium/chromium`.
- **LibreOffice** is The Document Foundation's build, installed at upstream's `/usr/lib/libreoffice`, so
  `LIBREOFFICE_BIN_PATH` is unchanged. There is no `soffice` on `PATH`; scripts that call LibreOffice directly must use
  `/usr/lib/libreoffice/program/soffice`.
- **Tags.** Only the full image is available. There are no `-chromium`, `-libreoffice`, `-cloudrun` or `-aws-lambda`
  tags.
- **No FIPS variant.** Chromium uses its own built-in BoringSSL, and LibreOffice uses NSS and a bundled OpenSSL. None of
  them use a FIPS-validated module, so this image is not offered as FIPS.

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
