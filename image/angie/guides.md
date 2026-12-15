## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/<repository>:<tag>`
- Mirrored image: `<your-namespace>/dhi-<repository>:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start an Angie image

Run the following command and replace `<tag>` with the image variant you want to run.

```bash
docker run -d --name angie -p 8080:8080 dhi.io/angie:<tag>
```

Angie listens on port 8080 and serves the default welcome page at http://localhost:8080. The access and error logs are
written to the container's standard output and standard error, so `docker logs angie` shows both.

The image has no entry point, and its default command is `angie -g "daemon off;"`. To run another `angie` command, pass
it as the container command. For example, to print the version or the full effective configuration:

```bash
docker run --rm dhi.io/angie:<tag> angie -v
docker run --rm dhi.io/angie:<tag> angie -T
```

For the full configuration reference, see the [Angie documentation](https://en.angie.software/angie/docs/).

## Common Angie use cases

### Serve static content

Bind mount a directory of content to `/usr/share/angie/html`. The files must be readable by the `angie` user (UID
65532).

```bash
docker run -d --name angie -p 8080:8080 \
  -v /var/www:/usr/share/angie/html:ro \
  dhi.io/angie:<tag>
```

Alternatively, build an image that includes the content:

```dockerfile
FROM dhi.io/angie:<tag>
COPY site /usr/share/angie/html
```

```bash
docker build -t my-angie-site .
docker run -d --name angie -p 8080:8080 my-angie-site
```

### Use a custom configuration

The main configuration file is `/etc/angie/angie.conf`. It includes every `/etc/angie/http.d/*.conf` file inside the
`http` block, and the default site is `/etc/angie/http.d/default.conf`. Runtime images don't include a shell or `cat`,
so copy the default configuration out of the image with `docker cp`:

```bash
docker create --name angie-config dhi.io/angie:<tag>
docker cp angie-config:/etc/angie ./angie-config
docker rm angie-config
```

Edit the files in `./angie-config`. Keep `listen` directives on ports above 1023, such as the default `listen 8080;`.
Test the configuration, then start Angie with it:

```bash
docker run --rm -v "$(pwd)/angie-config:/etc/angie:ro" dhi.io/angie:<tag> angie -t

docker run -d --name angie -p 8080:8080 \
  -v "$(pwd)/angie-config:/etc/angie:ro" \
  dhi.io/angie:<tag>
```

After you change the mounted configuration, reload it without restarting the container:

```bash
docker kill -s HUP angie
```

### Obtain certificates with the built-in ACME client

Angie's ACME client answers HTTP-01 challenges on port 80 by default. Because the image runs as a nonroot user, set
`acme_http_port` to the port Angie listens on in the container (8080), and publish host port 80 to it. Serve HTTPS on a
port above 1023, such as 8443, and publish host port 443 to it.

Save the following as `angie-config/http.d/example.com.conf` in the configuration directory from the previous section,
replacing `example.com` with a domain that resolves to your host:

```nginx
acme_http_port 8080;
acme_client example https://acme-v02.api.letsencrypt.org/directory;

server {
    listen 8443 ssl;
    server_name example.com;

    acme example;
    ssl_certificate $acme_cert_example;
    ssl_certificate_key $acme_cert_key_example;

    root /usr/share/angie/html;
}
```

Angie stores the ACME account key, certificate key, and issued certificate under `/var/lib/angie/acme`. Mount a volume
there so certificates survive container re-creation and Angie doesn't request a new certificate on every start:

```bash
docker run -d --name angie -p 80:8080 -p 443:8443 \
  -v angie-acme:/var/lib/angie/acme \
  -v "$(pwd)/angie-config:/etc/angie:ro" \
  dhi.io/angie:<tag>
```

A new named volume inherits the directory's ownership from the image. If you bind mount a host directory instead, it
must be owned by UID and GID 65532, or Angie fails to start with a `Permission denied` error.

## Non-hardened images vs. Docker Hardened Images

The upstream Angie images listen on port 80 and start the master process as root. The Docker Hardened Angie image
differs as follows:

- **Port.** Angie listens on port 8080 instead of 80. Replace `-p 8080:80` with `-p 8080:8080`, and change `listen 80`
  in your own configuration to 8080 or another port above 1023. For the ACME client, set `acme_http_port 8080;` as shown
  above.
- **User.** In runtime and FIPS variants, the master and worker processes run as the `angie` user (UID and GID 65532).
  Upstream images use UID 100 (Alpine) or 999 (Debian) for workers. The `user` directive in an upstream `angie.conf` is
  ignored with a warning. Mounted configuration and content must be readable by UID 65532, and data written by an
  upstream container, such as an existing ACME volume, must be re-owned to UID 65532.
- **Writable paths.** `/etc/angie` and `/usr/share/angie/html` are read-only to the `angie` user, so mount or copy your
  configuration and content. Angie can write to `/run/angie`, `/var/cache/angie`, `/var/lib/angie/acme`, and
  `/var/log/angie`.
- **Modules.** The image includes the same built-in modules as the upstream `minimal` image, including HTTP/2, HTTP/3,
  ACME, and the stream and mail modules. It doesn't include the Angie Console Light web console that upstream images
  ship, or the dynamic `angie-module-*` packages that upstream images such as `latest` and `debian` ship. Remove a
  `load_module` directive for an omitted module only if your configuration doesn't use that module. If it uses the
  module's features, such as ModSecurity rules, provide a compatible replacement before switching images. Validate the
  resulting configuration with `angie -t` in the target image.
- **No shell or package manager.** Runtime and FIPS variants don't include a shell or a package manager. Use `angie -t`
  and `angie -T` to check configuration, and `docker cp` to read files from the image. The `dev` variants include
  `bash`, coreutils, and `apt` (Debian) or `apk` (Alpine), and run the master process as root while workers run as
  `angie`.
- **FIPS.** In FIPS variants, the OpenSSL FIPS provider is active by default and Angie's TLS uses only FIPS-approved
  algorithms. For example, TLS 1.3 connections negotiate AES-GCM cipher suites, and clients that offer only
  ChaCha20-Poly1305 are refused.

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
