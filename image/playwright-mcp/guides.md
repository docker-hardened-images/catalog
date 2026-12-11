## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/<repository>:<tag>`
- Mirrored image: `<your-namespace>/dhi-<repository>:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

### What's included in this playwright-mcp image

The Playwright MCP server is a [Model Context Protocol](https://modelcontextprotocol.io/) server for
[Playwright](https://playwright.dev), published by Microsoft. It exposes browser tools to MCP clients, such as
navigating to a page, reading an accessibility snapshot, clicking, typing, filling forms, evaluating JavaScript, taking
screenshots, and managing tabs, so an agent can work with web pages without a vision model.

This image runs the server on Node.js with a headless Chromium browser. Chromium is the Docker Hardened Images build of
the Debian `chromium` package, wired into the path the Playwright driver expects, together with the fonts Playwright's
own Chromium setup installs. The server speaks the stdio transport used by desktop MCP clients and, when started with
`--port`, a streamable HTTP transport. The image runs Chromium with `--no-sandbox`, as the upstream image does, so run
it only with the isolation Docker provides and never expose the HTTP port to an untrusted network: Playwright MCP is not
a security boundary.

### Quick start

The default entrypoint starts the server in headless mode over stdio. MCP clients keep the container's standard input
open, which is why every stdio example uses `-i`. The entrypoint starts the server behind `tini`, which reaps the
browser processes the server leaves behind when it closes the browser.

To confirm the image runs, without any credentials or network access:

```bash
docker run --rm dhi.io/playwright-mcp:0 --version
```

The command prints `Version <version>`, the version of the server in the tag.

To drive a real browser, send the server an MCP `initialize` request and a `browser_navigate` call on standard input and
read the answer:

```bash
{
  printf '%s\n' \
    '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"quickstart","version":"1.0.0"}}}' \
    '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
    '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"browser_navigate","arguments":{"url":"https://example.com"}}}'
  sleep 10
} | docker run --rm -i dhi.io/playwright-mcp:0 | jq -r 'select(.id==2) | .result.content[0].text'
```

The `jq` filter on the host trims the output to the answer for the `browser_navigate` call. It reports the page the
headless browser loaded, and the timestamp in the snapshot file name differs on every run:

````text
### Ran Playwright code
```js
await page.goto('https://example.com');
```
### Page
- Page URL: https://example.com/
- Page Title: Example Domain
### Snapshot
- [Snapshot](.playwright-mcp/page-2026-12-01T20-00-39-063Z.yml)
````

The `sleep` keeps standard input open while the browser starts and loads the page. An MCP client does this for you.

### Configure an MCP client

Every client launches the same command: `docker run -i --rm dhi.io/playwright-mcp:0`.

#### Claude Desktop

Add the server to `claude_desktop_config.json` (macOS:
`~/Library/Application Support/Claude/claude_desktop_config.json`):

```json
{
  "mcpServers": {
    "playwright": {
      "command": "docker",
      "args": ["run", "-i", "--rm", "dhi.io/playwright-mcp:0"]
    }
  }
}
```

#### Cursor

Add the server to `.cursor/mcp.json` at the root of your project or to your global Cursor settings:

```json
{
  "mcpServers": {
    "playwright": {
      "command": "docker",
      "args": ["run", "-i", "--rm", "dhi.io/playwright-mcp:0"]
    }
  }
}
```

#### VS Code

Register the server with the VS Code CLI, as the upstream README does for the `npx` command:

```bash
code --add-mcp '{"name":"playwright","command":"docker","args":["run","-i","--rm","dhi.io/playwright-mcp:0"]}'
```

### Run as an HTTP service

To run the server as a long-lived service that MCP clients reach over HTTP, pass `--port` and `--host`. The flags are
appended to the default entrypoint, which already sets `--headless --browser chromium --no-sandbox`:

```bash
docker run -d --rm --name playwright-mcp \
  -p 127.0.0.1:8931:8931 \
  dhi.io/playwright-mcp:0 --port 8931 --host 0.0.0.0
```

The server prints `Listening on http://localhost:8931` and serves MCP at `/mcp`. The HTTP port has no authentication, so
the example publishes it on the loopback interface only. Point an MCP client at the endpoint:

```json
{
  "mcpServers": {
    "playwright": {
      "url": "http://localhost:8931/mcp"
    }
  }
}
```

Stop the service with `docker stop playwright-mcp`.

The server only answers requests whose `Host` header names `localhost`, `127.0.0.1` or `[::1]`, with the container port.
Publishing the port under a different number, or reaching the server by another name such as a Compose service name, is
answered with `403 Forbidden`. List the host and port the client uses with `--allowed-hosts`:

```bash
docker run -d --rm --name playwright-mcp \
  -p 127.0.0.1:9000:8931 \
  dhi.io/playwright-mcp:0 --port 8931 --host 0.0.0.0 --allowed-hosts localhost:9000
```

Pass `--allowed-hosts '*'` to disable the host check, only on a network you control.

All clients of one service share one browser profile, so a second client's first browser call fails with
`Browser is already in use ... use --isolated to run multiple instances`. Start the service with `--isolated` to give
every client its own in-memory profile.

The upstream README's service form works unchanged with this image, because `node` is on the path and the server lives
at `/app/cli.js`. It replaces the entrypoint, `tini` included, so it keeps the upstream `--init` flag:

```bash
docker run -d --rm --init --name playwright-mcp \
  --entrypoint node \
  -p 127.0.0.1:8931:8931 \
  dhi.io/playwright-mcp:0 \
  /app/cli.js --headless --browser chromium --no-sandbox --port 8931 --host 0.0.0.0
```

### Configure the server

The server takes its settings from command-line flags, from `PLAYWRIGHT_MCP_*` environment variables, and from a JSON
configuration file. The [upstream README](https://github.com/microsoft/playwright-mcp#configuration) lists every option.

The container's working directory is `/home/nonroot`, which the nonroot user owns. Snapshots go to `.playwright-mcp` and
the browser profile to `.cache/ms-playwright-mcp` under it when the container runs as the default user, inside the
container's writable layer, so both disappear with the container. Mount a configuration file and an output directory,
and the server uses them. This example fixes the viewport and saves screenshots to a host directory:

```bash
mkdir -p output
cat > playwright-mcp.json <<'JSON'
{
  "browser": {
    "contextOptions": {
      "viewport": { "width": 1024, "height": 768 }
    }
  }
}
JSON
docker run -i --rm \
  -v "$PWD/playwright-mcp.json:/config/playwright-mcp.json:ro" \
  -v "$PWD/output:/output" \
  dhi.io/playwright-mcp:0 --config /config/playwright-mcp.json --output-dir /output
```

A `browser_take_screenshot` call from the client writes a PNG sized by the configured viewport into `output`. On a Linux
host the container user must be able to write to the mounted directory: run the container as your own uid with
`--user "$(id -u):$(id -g)" -e HOME=/tmp` (see below).

To run the container as another uid, with `--user`, give the browser a writable `HOME`, because `/home/nonroot` is owned
by uid 65532: for example `docker run -i --rm --user 12345:12345 -e HOME=/tmp dhi.io/playwright-mcp:0`.

### Run with a read-only root filesystem

The server runs with `--read-only` when two directories are writable: `/tmp`, where Playwright creates its artifacts
directory, and `/home/nonroot`, where it keeps the browser profile and snapshots. The tmpfs for `/tmp` can stay
`noexec`, which is Docker's default:

```bash
docker run -d --rm --read-only --name playwright-mcp \
  --tmpfs /tmp \
  --tmpfs /home/nonroot:uid=65532,gid=65532,mode=0770 \
  -p 127.0.0.1:8931:8931 \
  dhi.io/playwright-mcp:0 --port 8931 --host 0.0.0.0
```

Without those two mounts the first browser tool call fails because the server cannot create `/home/nonroot/.cache` or a
directory under `/tmp`.

## Non-hardened images vs. Docker Hardened Images

The image replaces the upstream `mcp/playwright` and `mcr.microsoft.com/playwright/mcp` images. The server command and
its default flags, the `/app` and `/ms-playwright` paths and the `PLAYWRIGHT_BROWSERS_PATH` and `NODE_ENV` variables are
the upstream ones. These differences come from hardening or from what the image ships:

| Item                       | Upstream image                                                     | Docker Hardened Image                                                      |
| :------------------------- | :----------------------------------------------------------------- | :------------------------------------------------------------------------- |
| User                       | `node` (uid 1000)                                                  | `nonroot`, numeric uid 65532                                               |
| Working directory          | `/home/node`                                                       | `/home/nonroot`, owned by uid 65532, with `HOME` set to it                 |
| Shell, `npm`, `npx`, `apt` | Present                                                            | Not included                                                               |
| Node.js location           | `/usr/local/bin/node`                                              | `/usr/bin/node`, on the `PATH`                                             |
| Init process               | `tini` in the Microsoft registry image, none in `mcp/playwright`   | `tini` as the entrypoint's first word, as in the Microsoft registry image  |
| Node.js                    | Node.js 22 in `mcp/playwright`, 26 in the Microsoft registry image | Node.js 24 from Docker Hardened Images                                     |
| Browser                    | Chrome for Testing, downloaded by Playwright                       | Docker Hardened Images `chromium` package, symlinked into `/ms-playwright` |
| Other browsers             | Not included                                                       | Not included                                                               |
| Video recording            | Includes `ffmpeg`                                                  | Includes `ffmpeg`, and `--caps devtools` enables the video tools           |

- **No shell, `npm`, `npx` or `apt`.** Run additional commands with
  [Docker Debug](https://docs.docker.com/reference/cli/docker/debug/). `dpkg` and its tools are present, because the
  `fonts-ipafont-gothic` package that supplies Japanese glyphs depends on `dpkg`.
- **Entrypoint behind `tini`.** The image starts `/usr/bin/tini -s -- node /app/cli.js ...`, the entrypoint of the
  Microsoft registry image. Without an init process the Chromium helper processes that exit when the server closes the
  browser stay behind as zombie processes, and the upstream README passes `--init` in its examples. With this image you
  do not need to, unless you replace the entrypoint as in the `--entrypoint node` example.
- **Chromium only.** The image ships Chromium, as the upstream image does, and no Firefox or WebKit. `--browser firefox`
  and `--browser webkit` fail with a message that the browser is not installed, and `--browser chrome` and
  `--browser msedge` fail with a message that the distribution is not found. The default `--browser chromium` is the one
  that works.
- **Chromium version.** The browser is the Docker Hardened Images build of Chromium rather than the Chrome for Testing
  revision the Playwright driver was released with.
- **No browser downloads.** `install-browser` writes to the browsers path, which the nonroot user cannot write, so
  `node /app/cli.js install-browser firefox` fails with `Set PLAYWRIGHT_BROWSERS_PATH to a writable directory`. The
  messages that report a browser as not installed suggest `npx @playwright/mcp install-browser`; `npx` is not in the
  image.
- **Sandbox.** The default flags include `--no-sandbox`, as upstream's do, so the container is the isolation boundary.
- **Platforms.** Both images are published for `linux/amd64` and `linux/arm64`.
- **Variants.** Only the runtime variant is published: there is no `dev`, FIPS or Alpine variant of this image.

## Image variants

Docker Hardened Images come in different variants depending on their intended use. Image variants are identified by
their tag.

- Runtime variants are designed to run your application in production. These images are intended to be used either
  directly or as the FROM image in the final stage of a multi-stage build. These images typically:

  - Run as a nonroot user
  - Do not include a shell or a package manager
  - Contain only the minimal set of libraries needed to run the app

**playwright-mcp is an exception:** the runtime variant ships `dpkg` and its tools, as the Chromium font set requires,
and no shell.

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
