## How to use this image

The standard examples use the public image. If you've mirrored the repository for your own use (for example, to your
Docker Hub namespace), update those commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/gitlab-certificates:<tag>`
- Mirrored image: `<your-namespace>/dhi-gitlab-certificates:<tag>`

For the public examples, first use `docker login dhi.io` to authenticate to the registry.

## Start a GitLab Certificates image

GitLab Certificates is a one-shot job, not a service. Its default command, `/scripts/bundle-certificates`, rebuilds the
trust store in `/etc/ssl/certs` and exits:

1. It deletes everything in `/etc/ssl/certs`.
1. It runs `update-ca-certificates`, which adds the system CA certificates and every file ending in `.crt` under
   `/usr/local/share/ca-certificates`. Alpine variants also add files ending in `.pem` from that directory.
1. It replaces links that point outside `/etc/ssl/certs` with copies of the files they point to, so the directory is
   self-contained when you mount it into another container.
1. It removes every certificate listed in the distrust directory (see [Environment variables](#environment-variables))
   from the per-certificate files, the hash links, and the bundles.

The result is `/etc/ssl/certs/ca-certificates.crt`, one `.pem` file per certificate, and the OpenSSL `<hash>.0` links.

Use the tag line that matches the GitLab minor version you deploy: `19.7`, `19.6` or `19.5`. The `19` tag follows the
newest maintained minor line, currently 19.7.

### Basic usage

```bash
$ docker run --rm dhi.io/gitlab-certificates:<tag>
```

This builds the store inside the container and discards it when the container exits. On Debian variants the output is
similar to the following; Alpine variants print only the last line.

```text
Updating certificates in /etc/ssl/certs...
148 added, 0 removed; done.
Running hooks in /etc/ca-certificates/update.d...
done.
Removed 0 distrusted certificate entries from /etc/ssl/certs
```

### Build a trust store that includes your own CAs

Put your CA certificates in a directory that holds only the CAs you intend to trust: one PEM certificate per file, each
named with a `.crt` extension and no whitespace in the file name, for example `custom-ca/my-ca.crt`. A name with
whitespace, such as `my ca.crt`, does not work: the bundle still verifies that CA, but its per-certificate file and hash
link cannot be used by hash-directory clients. Debian variants load only `.crt` files, but Alpine variants also load
`.pem` files, so keep out of this directory any `.pem` file you do not want trusted. Mount that directory read-only at
`/usr/local/share/ca-certificates` and mount a writable directory at `/etc/ssl/certs` to receive the result:

```bash
$ mkdir -p out
$ docker run --rm --user "$(id -u):$(id -g)" \
  -v "$PWD/custom-ca:/usr/local/share/ca-certificates:ro" \
  -v "$PWD/out:/etc/ssl/certs" \
  dhi.io/gitlab-certificates:<tag>
```

Running as your own UID keeps `out/` writable by the job and readable by you; see
[Non-hardened images vs. Docker Hardened Images](#non-hardened-images-vs-docker-hardened-images) for the user contract.
The bundle in `out/ca-certificates.crt` now contains your CA as well as the system CAs. To check it:

```bash
$ openssl verify -CAfile out/ca-certificates.crt custom-ca/my-ca.crt
custom-ca/my-ca.crt: OK
```

Mount `out/` at `/etc/ssl/certs` in the containers that need to trust your CA. Debian variants name each custom file
`<name>.pem` (for example `my-ca.pem`); Alpine variants name it `ca-cert-<name>.pem`.

### Environment variables

The job reads one optional variable, which the image leaves unset:

| Variable          | Description                                                                                                                                                                   | Default                                           | Required |
| ----------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------- | -------- |
| `CA_DISTRUST_DIR` | Directory of PEM files (`*.pem`). Every certificate whose SHA-256 fingerprint matches a certificate in these files is removed from the store, including custom CAs you mount. | Unset, which uses `/etc/ca-certificates/distrust` | No       |

The default directory ships a distrust list (`emudhra-2026-10.pem`). Setting `CA_DISTRUST_DIR` replaces that directory
rather than adding to it, so copy any entries you still want applied into your own directory.

FIPS variants also set `OPENSSL_CONF`, `OPENSSL_MODULES` and `SSL_CERT_FILE`, which point OpenSSL at the FIPS provider
configuration, its modules and the bundle. Keep them as they are.

The following example removes the custom CA added in the previous section:

```bash
$ mkdir -p distrust
$ cp custom-ca/my-ca.crt distrust/my-ca.pem
$ docker run --rm --user "$(id -u):$(id -g)" \
  -e CA_DISTRUST_DIR=/distrust \
  -v "$PWD/distrust:/distrust:ro" \
  -v "$PWD/custom-ca:/usr/local/share/ca-certificates:ro" \
  -v "$PWD/out:/etc/ssl/certs" \
  dhi.io/gitlab-certificates:<tag>
```

The last line of the output reports what was removed: the per-certificate file, its hash link and its entry in
`ca-certificates.crt`.

```text
Removed 3 distrusted certificate entries from /etc/ssl/certs
```

The entry point also reads variables from files in `/etc/gitlab/environment`: each non-empty file becomes a variable
named after the file. Use this for single-word values only. A trailing newline is dropped, but a value that contains
spaces or other whitespace is cut at the first one, so set such a value with `-e` as in the previous example. The
following example sets `CA_DISTRUST_DIR` from a file, with the same result:

```bash
$ mkdir -p environment
$ echo /distrust > environment/CA_DISTRUST_DIR
$ docker run --rm --user "$(id -u):$(id -g)" \
  -v "$PWD/environment:/etc/gitlab/environment:ro" \
  -v "$PWD/distrust:/distrust:ro" \
  -v "$PWD/custom-ca:/usr/local/share/ca-certificates:ro" \
  -v "$PWD/out:/etc/ssl/certs" \
  dhi.io/gitlab-certificates:<tag>
```

Only the image's entry point reads this directory. A command that replaces it, such as
`--entrypoint /scripts/bundle-certificates`, does not.

## Common GitLab Certificates use cases

### Use with the GitLab Helm chart

The GitLab Helm chart runs this image as an init container in GitLab pods. It mounts your custom CAs read-only at
`/usr/local/share/ca-certificates` and an `emptyDir` at `/etc/ssl/certs`, which the application containers then use.
Point the chart at this image with `global.certificates.image`, and pass your CAs with `global.certificates.customCAs`.

The pods pull the image from `dhi.io` themselves, so they need registry credentials of their own: `docker login` only
authenticates your local Docker client. Create a registry secret in the release namespace, separate from your CA secret,
and reference it with `global.image.pullSecrets`, which the chart adds to every GitLab pod:

```bash
$ kubectl create secret docker-registry dhi-registry \
  --namespace <namespace> \
  --docker-server=dhi.io \
  --docker-username=<your-docker-id> \
  --docker-password=<your-access-token>
```

```yaml
global:
  image:
    pullSecrets:
      - name: dhi-registry
  certificates:
    image:
      repository: dhi.io/gitlab-certificates
      tag: "19.7"
    customCAs:
      - secret: internal-ca
```

- Set `tag` to the line that matches the chart's GitLab version: `19.7` for chart 10.7, `19.6` for chart 10.6 or `19.5`
  for chart 10.5. Charts 10.6 and 10.7 run `/scripts/bundle-certificates` explicitly, which skips the entry point and
  ignores `/etc/gitlab/environment`. Chart 10.5 runs the image's entry point and default command, which runs the same
  script.
- The keys of the `internal-ca` secret become file names under `/usr/local/share/ca-certificates`, so they must end in
  `.crt` and contain no whitespace. Alpine variants also load keys ending in `.pem`, so leave out any key you do not
  intend to trust.
- The chart runs the init container with the pod's security context, which overrides the image's 65532: the webservice
  and sidekiq pods use UID 1000 with `fsGroup: 1000`. Leave that override in place, and do not change other GitLab
  containers to 65532 to match the image. If you change the pod's security context, keep the following:
  - A group that can read your CAs. The chart projects them with mode `0440`, owned by root and the pod's `fsGroup`.
    Without that group, the job logs `Permission denied` for each CA, still exits with status 0, and leaves the CAs out
    of the store.
  - A writable `/etc/ssl/certs`. The chart mounts an `emptyDir` there.
  - A writable `/tmp`, where the job creates its working directory. With `readOnlyRootFilesystem: true`, mount an
    `emptyDir` at `/tmp`.

See [Custom Certificate Authorities](https://docs.gitlab.com/charts/charts/globals/#custom-certificate-authorities) in
the GitLab chart documentation for the full set of options.

### Share the trust store with other containers in Docker Compose

The same init pattern works in Docker Compose: the job writes the store into a named volume, and other services mount
that volume read-only once the job has completed. In this example, the `app` service only counts the certificates it
received:

```yaml
services:
  certificates:
    image: dhi.io/gitlab-certificates:<tag>
    volumes:
      - ./custom-ca:/usr/local/share/ca-certificates:ro
      - trust-store:/etc/ssl/certs

  app:
    image: dhi.io/busybox:1
    command: ["sh", "-c", "grep -c 'BEGIN CERTIFICATE' /etc/ssl/certs/ca-certificates.crt"]
    volumes:
      - trust-store:/etc/ssl/certs:ro
    depends_on:
      certificates:
        condition: service_completed_successfully

volumes:
  trust-store:
```

```bash
$ docker compose up
$ docker compose down -v
```

The `certificates` service runs as the image's default user, which can write to the new volume because Docker copies the
image's `/etc/ssl/certs` ownership (UID 65532) into it on first use.

## Non-hardened images vs. Docker Hardened Images

- **Smaller entry point.** Both images use `/scripts/entrypoint.sh` as the entry point. The upstream one renders
  configuration templates from `CONFIG_TEMPLATE_DIRECTORY`, exports variables from `/etc/gitlab/environment`, and starts
  the command under `tini`. This image's entry point only exports variables from `/etc/gitlab/environment`, then runs
  the command, by default `/scripts/bundle-certificates`; the job produces the same trust store. What this loses, and
  what to do instead:

  - No configuration templates are rendered or copied. The job reads none.
  - `tini` does not run as PID 1. The job runs once and exits, so it does not need an init process; add
    `docker run --init` if your environment expects one.
  - `/scripts/exec-env` and `/scripts/set-config` do not exist. Use `/scripts/entrypoint.sh`, or call
    `/scripts/bundle-certificates` directly.

- **Non-root user.** Runtime variants, including FIPS runtime variants, run as UID 65532 (`nonroot`); the upstream image
  runs as root. `/etc/ssl/certs` is owned by UID 65532 so that the default user can rebuild it in place. To run the job
  as any other UID (the GitLab chart uses 1000), mount a writable directory at `/etc/ssl/certs`: an `emptyDir`, a host
  directory or a volume. Without one, the job cannot replace the store but still exits with status 0, so check its
  output and the resulting files rather than the exit status. Dev variants run as root.

- **Shell included.** Runtime variants include `/bin/sh` (dash on Debian, BusyBox on Alpine), `openssl` and the
  utilities the job calls, because the job is a shell script. They do not include `bash`, `curl`, `gomplate`, `tini` or
  the other tools from the upstream base image.

- **Output files.** The job writes `ca-certificates.crt`, the per-certificate `.pem` files and the `<hash>.0` links in
  `/etc/ssl/certs`. It does not write `/etc/ssl/certs/ca-bundle.crt` or
  `/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem`, which RHEL and UBI-based images read. Use this image for Debian-
  and Alpine-based application containers; it does not replace the UBI-based GitLab certificates image.

- **FIPS variants.** The job's OpenSSL operations (fingerprinting certificates for the distrust step and computing the
  hash links) use the OpenSSL FIPS provider. With a paid DHI subscription, follow the
  [FIPS mirroring instructions](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant) to
  mirror the repository, then pull the FIPS image from that mirror. Replace `your-namespace` in both commands with the
  namespace where you mirrored the image. To confirm the provider is active:

  ```bash
  $ docker run --rm --entrypoint openssl your-namespace/dhi-gitlab-certificates:19.7.0-debian13-fips list -providers
  ```

  On a FIPS tag, the output lists `OpenSSL FIPS Provider` with `status: active`. Algorithms that FIPS 140 does not
  approve are refused; for example, usage of MD5 fails in FIPS variants:

  ```bash
  $ echo test | docker run --rm -i --entrypoint openssl your-namespace/dhi-gitlab-certificates:19.7.0-debian13-fips dgst -md5
  ```

  On a FIPS tag, this command exits with a non-zero status and reports that the algorithm is unsupported.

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
