## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/asyncapi-cli:<tag>`
- Mirrored image: `<your-namespace>/dhi-asyncapi-cli:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

The images are based on Debian 13. The examples use the runtime tag `6`. Dev tags end in `-dev` (for example `6-dev`),
and FIPS tags end in `-fips` or `-fips-dev`.

AsyncAPI CLI is a command-line tool: each run executes one command. Most commands exit when they finish; the Studio
commands serve HTTP until you stop them. The entrypoint is `/usr/bin/asyncapi`, so the arguments after the image name
are passed to the CLI, as with the upstream `asyncapi/cli` image. The working directory is `/app`. The command reference
is at https://www.asyncapi.com/docs/tools/cli.

## Start an AsyncAPI CLI image

### Check the version

```bash
$ docker run --rm dhi.io/asyncapi-cli:6 --version
```

The command prints the AsyncAPI CLI and Node.js versions.

### Validate a document

Save the following as `asyncapi.yml`. Runtime images run as uid 65532, so mounted files must be readable by uid 65532.

```yaml
asyncapi: 3.0.0
info:
  title: Account Service
  version: 1.0.0
channels:
  userSignedUp:
    address: user/signedup
    messages:
      UserSignedUp:
        payload:
          $ref: '#/components/schemas/UserSignedUp'
operations:
  sendUserSignedUp:
    action: send
    channel:
      $ref: '#/channels/userSignedUp'
components:
  schemas:
    UserSignedUp:
      type: object
      properties:
        displayName:
          type: string
        email:
          type: string
          format: email
```

```bash
$ docker run --rm -v "$PWD/asyncapi.yml:/app/asyncapi.yml:ro" dhi.io/asyncapi-cli:6 validate /app/asyncapi.yml
```

The output starts with `File /app/asyncapi.yml is valid` and the command exits 0. The `asyncapi-latest-version` line is
information only. An invalid document prints `The AsyncAPI document failed validation.` and exits with a non-zero
status, so you can use `validate` as a CI check.

`validate`, `bundle`, `convert`, `diff` and `generate models` work without network access when every input is a local
file and the document has no remote `$ref`. A document that references schemas by URL needs those URLs to be reachable:
without network access, `validate` reports an `invalid-ref` error for each one, ends with
`one or more references could not be resolved`, and exits with a non-zero status.

## Common AsyncAPI CLI use cases

### Generate typed models

`generate models` writes one file per message payload. The output directory must be writable by uid 65532.

```bash
$ mkdir -p models && chmod a+rwx models
$ docker run --rm -v "$PWD/asyncapi.yml:/app/asyncapi.yml:ro" -v "$PWD/models:/app/models" \
  dhi.io/asyncapi-cli:6 generate models typescript /app/asyncapi.yml -o /app/models
```

The command writes `models/UserSignedUp.ts`. Run `generate models --help` for the other languages and their options.

### Generate HTML and PDF documentation

`generate fromTemplate` downloads the template from the npm registry, so it needs network access to
https://registry.npmjs.org or to the registry you pass with `--registry-url`. The generator contacts that registry even
when the template is already installed.

The upstream installation guide runs template generation as root, because templates are installed into the CLI's own
directory, which only root can write. The same command works with this image. `--param pdf=true` also renders
`index.pdf` with the bundled Chromium.

```bash
$ mkdir -p output
$ docker run --rm --user root -v "$PWD/asyncapi.yml:/app/asyncapi.yml" -v "$PWD/output:/app/output" \
  dhi.io/asyncapi-cli:6 generate fromTemplate -o /app/output /app/asyncapi.yml @asyncapi/html-template@3.5.6 \
  --param pdf=true --force-write
```

The command prints `PDF generated!` and writes `index.html`, `index.pdf`, `css/` and `js/` to `output/`. The files are
owned by root. While it renders the PDF, Chromium also contacts its own Google services (`accounts.google.com`,
`clients2.google.com`, `update.googleapis.com` and `www.google.com`), as it does in the upstream image.

To generate as the default nonroot user instead, install the template into a directory you own with the npm module that
ships with the CLI, and then generate from that directory. Run these commands from a directory that contains
`asyncapi.yml` and that uid 65532 can write to. The template directory must stay writable, because the generator
compiles the template in place.

```bash
$ docker run --rm -v "$PWD:/work" -w /work --entrypoint /usr/bin/node dhi.io/asyncapi-cli:6 \
  /usr/lib/asyncapi-cli/node_modules/npm/bin/npm-cli.js install --no-audit --no-fund @asyncapi/html-template@3.5.6
$ docker run --rm -v "$PWD:/work" -w /work dhi.io/asyncapi-cli:6 \
  generate fromTemplate asyncapi.yml @asyncapi/html-template --param pdf=true -o out
```

The files are written to `out/`.

### Generate a client from a built-in template

`generate client <language>` uses a template that ships inside the CLI, but it behaves like `generate fromTemplate` in
two ways. It needs `--user root`, because the generator compiles the built-in template into the CLI's own directory: as
the default user, the command fails with `Generator Error: EACCES: permission denied` on a file under
`/usr/lib/asyncapi-cli/node_modules/@asyncapi/generator/lib/templates/bakedInTemplates`, even when the output directory
is writable. It also needs access to the npm registry: without network access, the root run fails with
`Can't fetch registryURL: https://registry.npmjs.org`. For example, for a document with a WebSocket server named
`echoServer`, run `generate client javascript /app/asyncapi.yml -p server=echoServer -o /app/client` with `--user root`
and a writable `client/` directory mounted at `/app/client`.

### Run AsyncAPI Studio

The Studio commands (`start studio`, `start preview`, `new file --studio` and `studio install`) install AsyncAPI Studio
with `npm` on first use, so they need a dev image (`6-dev` or `6-fips-dev`). Non-dev images stop with
`npm was not found on PATH`. To use FIPS, follow the [mirror setup below](#fips-variants) and use
`<your-namespace>/dhi-asyncapi-cli:6-fips-dev` in the following command.

```bash
$ docker run --rm -p 3210:3210 -v "$PWD/asyncapi.yml:/app/asyncapi.yml" dhi.io/asyncapi-cli:6-dev \
  start studio /app/asyncapi.yml --yes --noBrowser --port 3210
```

`--yes` installs Studio (about 450 MB) without prompting. When Studio is ready, the CLI prints
`Open this URL in your web browser` followed by an `http://localhost:3210?liveServer=3210...` URL. Open that URL to edit
the mounted `asyncapi.yml`.

### FIPS variants

With a subscription that includes FIPS, [mirror the AsyncAPI CLI repository](https://docs.docker.com/dhi/how-to/mirror/)
to your organization's Docker Hub namespace and sign in to Docker Hub. Replace `<your-namespace>` with that namespace.

In the FIPS images, `OPENSSL_CONF` is set to `/usr/lib/ssl/fips.cnf`. That configuration makes Node.js, `git` and the
`openssl` command use the OpenSSL FIPS provider, including for template downloads from the npm registry. For example,
Node.js reports FIPS mode as enabled:

```bash
$ docker run --rm --entrypoint /usr/bin/node '<your-namespace>/dhi-asyncapi-cli:6-fips' -p "require('crypto').getFips()"
```

The command prints `1`.

Chromium, which renders PDF output (`--param pdf=true`), uses its own bundled cryptography and is not covered by the
FIPS provider. Chromium also fetches any remote resources referenced in the rendered page, such as images, outside the
FIPS boundary.

## Non-hardened images vs. Docker Hardened Images

This image replaces `asyncapi/cli`. It runs the same `asyncapi` program, uses `/app` as the working directory, and sets
`PUPPETEER_EXECUTABLE_PATH=/usr/bin/chromium-browser`. The differences below can change a migrated run.

**User.** Upstream runs as `myuser` (uid 100). Non-dev images run as `nonroot` (uid 65532) with `HOME=/home/nonroot`.
Files you mount must be readable by uid 65532, and output directories must be writable by it. `--user root` works as in
the upstream documentation. A uid that has no entry in the image's `/etc/passwd`, such as `--user "$(id -u)"`, makes the
CLI fail at startup with `uv_os_get_passwd returned ENOENT`; use root or 65532. Dev images run as root.

**No shell or npm.** Non-dev images don't include a shell, `npm`, `npx` or `yarn` on `PATH`. Use a dev image for the
Studio commands and for any step that needs a shell.

**npm install scripts.** The images set `npm_config_ignore_scripts=true`, so npm doesn't run install scripts of
templates and their dependencies; the runtime images have no shell to run them. A template that depends on an install
script needs a dev image with `-e npm_config_ignore_scripts=false`.

**Analytics and update check.** Upstream enables usage metrics by default. This image sets
`ASYNCAPI_METRICS_CONFIG_PATH=/etc/asyncapi-cli/analytics.json`, a root-owned file that disables analytics. To check the
setting, run `config analytics --json`, which reports `"enabled": false` and exits 0. `config analytics --enable`,
`--disable` and `--status` rewrite the file, so as the default user they fail with `EACCES` on
`/etc/asyncapi-cli/analytics.json`. To opt in to metrics, set `ASYNCAPI_METRICS_CONFIG_PATH` to a path the user can
write, such as `/home/nonroot/.asyncapi-analytics`; the CLI creates the file with analytics enabled. The image also sets
`ASYNCAPI_SKIP_NEW_VERSION_CHECK=true` to opt out of the CLI's update check. Neither upstream 6.3.0 nor this 6.3.1 image
loads the update-check plugin, so the variable has no effect on these releases; it covers later releases that do.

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
