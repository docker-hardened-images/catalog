## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/flagd:<tag>`
- Mirrored image: `<your-namespace>/dhi-flagd:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

The examples use flagd 0.19.0. Choose a tag for your distribution and variant.

- `dhi.io/flagd:0.19.0-debian13` for Debian 13 runtime
- `dhi.io/flagd:0.19.0-alpine3.24` for Alpine 3.24 runtime
- `dhi.io/flagd:0.19.0-debian13-dev` and `dhi.io/flagd:0.19.0-alpine3.24-dev` for development with a shell and package
  manager

To stay on flagd 0.15, use `dhi.io/flagd:0.15.8-debian13` or `dhi.io/flagd:0.15.8-alpine3.24`. Use gRPC for flag sync on
that line. The 0.19 line also supports HTTP flag sync and OFREP server-sent events.

## Start a flagd instance

flagd is a server. The image's entrypoint is `/flagd-build`, so pass `start` to run the server. Without arguments, the
container prints the flagd help text and exits.

Save this file as `flags/flags.json`. It defines one boolean flag, `my-flag`:

```json
{
  "$schema": "https://flagd.dev/schema/v0/flags.json",
  "flags": {
    "my-flag": {
      "state": "ENABLED",
      "variants": {
        "on": true,
        "off": false
      },
      "defaultVariant": "on"
    }
  }
}
```

Start flagd with the `flags` directory mounted read-only at `/etc/flagd`. flagd needs no writable paths, so the example
runs with `--read-only`:

```bash
$ docker run -d --name flagd --read-only \
  -p 127.0.0.1:8013:8013 -p 127.0.0.1:8014:8014 -p 127.0.0.1:8015:8015 -p 127.0.0.1:8016:8016 \
  -v "$(pwd)/flags:/etc/flagd:ro" \
  dhi.io/flagd:0.19.0-debian13 start \
  --sources '[{"uri":"/etc/flagd/flags.json","provider":"file"}]'
```

Wait until the management endpoint reports ready. Use `/healthz` on the same port for liveness checks.

```console
$ curl -fsS --max-time 5 --retry 10 --retry-all-errors --retry-delay 1 \
  -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8014/readyz
200
```

Evaluate `my-flag` with the OpenFeature Remote Evaluation Protocol (OFREP):

```console
$ curl -s -X POST http://127.0.0.1:8016/ofrep/v1/evaluate/flags/my-flag \
  -H 'Content-Type: application/json' -d '{"context":{}}'
{"value":true,"key":"my-flag","reason":"STATIC","variant":"on","metadata":{}}
```

### Ports

flagd listens on four ports inside the container. The example publishes all four on the loopback interface only:

| Port | Protocol           | Purpose                                                                                                        |
| ---- | ------------------ | -------------------------------------------------------------------------------------------------------------- |
| 8013 | Connect, HTTP/JSON | Flag evaluation (`flagd.evaluation.v1.Service`)                                                                |
| 8014 | HTTP               | Management: `/healthz`, `/readyz`, and `/metrics`                                                              |
| 8015 | gRPC, HTTP on 0.19 | Flag sync: `GET /v1/flags` returns the flag configuration                                                      |
| 8016 | HTTP               | OFREP: `/ofrep/v1/evaluate/flags/{key}`, `/ofrep/v1/evaluate/flags`, and server-sent events at `/ofrep/v1/sse` |

Set the ports with the `--port`, `--management-port`, `--sync-port`, and `--ofrep-port` flags. The defaults are the
numbers in the table.

## Common flagd use cases

### Evaluate a flag over Connect

Applications that use the Connect or HTTP/JSON protocol call port 8013 directly. This request evaluates the boolean flag
`my-flag` for an empty evaluation context:

```console
$ curl -s -X POST http://127.0.0.1:8013/flagd.evaluation.v1.Service/ResolveBoolean \
  -H 'Content-Type: application/json' -d '{"flagKey":"my-flag","context":{}}'
{"value":true,"reason":"STATIC","variant":"on","metadata":{}}
```

### Read the flag configuration

Port 8015 serves the flag configuration that flagd loaded from its sources:

```console
$ curl -s http://127.0.0.1:8015/v1/flags
{"flags":{"my-flag":{"state":"ENABLED","defaultVariant":"on","variants":{"off":false,"on":true},"source":"/etc/flagd/flags.json"}}}
```

### Clean up

Stop and remove the example container.

```console
$ docker rm -f flagd
```

### Trace export

By default, flagd exports OpenTelemetry traces to an OTLP collector on `localhost:4318`. If no collector listens there,
the export fails, and the failure appears only in the debug log. To turn off trace export, set the environment variable
`OTEL_TRACES_EXPORTER=none` when you start the container.

## TLS in FIPS variants

The FIPS variants refuse a TLS 1.2 handshake that offers only ChaCha20-Poly1305 on the evaluation port (8013). The
standard variants accept the same handshake. Clients that need TLS to port 8013 from a FIPS variant must negotiate a
cipher suite the FIPS module approves, such as AES-GCM.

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
