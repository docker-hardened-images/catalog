## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/<repository>:<tag>`
- Mirrored image: `<your-namespace>/dhi-<repository>:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

### Choose a tag

The sbt image is a build-time image: every tag ends in `-dev` or `-fips-dev`. Tags follow the pattern
`<sbt-version>-jdk<jdk-major>[-<os>]-[fips-]dev`:

- `<sbt-version>` is `1`, `1.13`, or `1.13.2` for the sbt 1 line, and `2`, `2.1`, or `2.1.2` for the sbt 2 line.
- `jdk<jdk-major>` is the Eclipse Temurin JDK: `jdk17`, `jdk21`, or `jdk25`.
- `<os>` is omitted, `debian`, or `debian13` for Debian 13, and `alpine` or `alpine3.24` for Alpine 3.24.

For example: `2-jdk21-dev`, `1.13.2-jdk17-debian13-dev`, `2-jdk21-alpine-dev`, and `2.1.2-jdk21-alpine3.24-fips-dev`.
The Alpine `jdk17` tags are available for `linux/amd64` only. All other tags are available for `linux/amd64` and
`linux/arm64`.

The tag selects the sbt launcher. The sbt version that builds a project comes from `sbt.version` in the project's
`project/build.properties`, and the launcher downloads that version when it differs from its own.

## Start an sbt image

Run this from the directory of the sbt project you want to build:

```bash
docker run --rm -v "$PWD":/root/app -w /root/app dhi.io/scala-sbt:<tag> sbt -batch "compile; test"
```

The entry point, `/__cacert_entrypoint.sh`, runs the command it's given, after an optional CA import (see
[Trust a private CA](#trust-a-private-ca)). The default command is `sbt`, so running the image with no command opens the
sbt shell for the mounted project:

```bash
docker run -it --rm -v "$PWD":/root/app -w /root/app dhi.io/scala-sbt:<tag>
```

Pass several sbt commands as one quoted, semicolon-separated argument. sbt 2 sends commands through its client by
default, and the client joins separate arguments into a single command line. `sbt compile test` therefore fails on sbt
2, while `sbt "compile; test"` works on both lines.

## Common sbt use cases

### Create a sample project

The image includes no Scala. sbt downloads the Scala version and the libraries that the project declares, from Maven
Central by default, the first time the project builds. This sample project uses Scala 3.3.9 and the munit test library:

```bash
mkdir -p hello-sbt/project hello-sbt/src/main/scala hello-sbt/src/test/scala && cd hello-sbt
echo 'sbt.version=2.1.2' > project/build.properties
cat > build.sbt <<'EOF'
scalaVersion := "3.3.9"
name := "hello-sbt"
libraryDependencies += "org.scalameta" %% "munit" % "1.3.6" % Test
EOF
echo '@main def hello(): Unit = println("Hello from sbt on a Docker Hardened Image")' > src/main/scala/Main.scala
cat > src/test/scala/HelloSuite.scala <<'EOF'
class HelloSuite extends munit.FunSuite:
  test("addition") {
    assertEquals(1 + 1, 2)
  }
EOF
```

### Build, test, and run a project

```bash
docker run --rm -v "$PWD":/root/app -w /root/app dhi.io/scala-sbt:<tag> sbt -batch "compile; test; run"
```

The image runs as root, so the files that sbt writes to the mounted project, such as `target/`, are owned by root. To
keep them owned by your host user, see [Run with an arbitrary user ID](#run-with-an-arbitrary-user-id).

### Cache dependencies between runs

sbt keeps the sbt, Scala, and library jars it downloads under `.sbt` and `.cache` in the home directory. As in the
upstream image, `HOME` is `/home/sbtuser`, and root's `/root/.sbt` and `/root/.cache` are links to the same directories,
so root and `sbtuser` use the same cache paths. Mount named volumes there so that later runs skip the downloads:

```bash
docker run --rm -v "$PWD":/root/app -w /root/app \
  -v sbt-cache:/home/sbtuser/.cache -v sbt-home:/home/sbtuser/.sbt \
  dhi.io/scala-sbt:<tag> sbt -batch "compile; test; run"
```

The directories and files that sbt creates in the cache are writable only by the user that created them, so a cache that
one user filled can't be reused by another. For example, a run as `sbtuser` on volumes that root filled fails with
`/home/sbtuser/.sbt/boot/sbt.boot.lock (Permission denied)`. Give each user that runs sbt its own volumes, such as
`sbt-cache-sbtuser` and `sbt-home-sbtuser`.

In a Dockerfile, use cache mounts on the same paths, as in the
[multi-stage example](#build-a-runnable-jar-in-a-multi-stage-dockerfile).

### Run as a nonroot user

The image runs as root by default, like the upstream image. It also has upstream's `sbtuser` (UID and GID 1001), whose
home directory is `/home/sbtuser`. To build as that user, switch to it and copy the project into its home directory.

sbt 2 links files under `target/` to its cache in the home directory of the user that built them, so keep earlier build
output out of the build context:

```bash
printf '%s\n' .bsp '**/target' > .dockerignore
```

```dockerfile
FROM dhi.io/scala-sbt:<tag>
USER sbtuser
WORKDIR /home/sbtuser/app
COPY --chown=sbtuser:sbtuser . .
RUN sbt -batch "compile; test"
```

The image also has the Docker Hardened `nonroot` user (UID 65532). `HOME` is `/home/sbtuser` for every user, so set
`ENV HOME=/home/nonroot` after `USER nonroot`.

### Run with an arbitrary user ID

`/home/sbtuser`, its `.sbt` and its `.cache` are owned by group 0, group-writable, and set-group-ID, as in the upstream
image, so a user ID in group 0, such as one that OpenShift assigns, can write there, and the files it creates stay in
group 0. This holds for the image's own directories and for volumes that only that user ID has filled, not for a cache
that another user filled (see [Cache dependencies between runs](#cache-dependencies-between-runs)). When you run with a
user ID outside group 0 and without an account in the image, for example your host user with
`--user "$(id -u):$(id -g)"`, point both the shell and the JVM home directory at a writable directory:

```bash
docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -e SBT_OPTS=-Duser.home=/tmp \
  -v "$PWD":/app -w /app dhi.io/scala-sbt:<tag> sbt -batch "compile; test; run"
```

If the project was already built as root, its build output is owned by root and links to root's cache, so a build as
another user fails. Remove the build output and give the rest of the project back to your user, then run the build
again:

```bash
docker run --rm -v "$PWD":/root/app -w /root/app dhi.io/scala-sbt:<tag> \
  sh -c "rm -rf .bsp target project/target project/project/target && chown -R $(id -u):$(id -g) ."
```

### Build a runnable jar in a multi-stage Dockerfile

The sbt image is for build stages only. Package the application as a single jar, then run it on a runtime image with the
same JDK major version, such as the Docker Hardened Eclipse Temurin JRE image. This example uses the
[sbt-assembly](https://github.com/sbt/sbt-assembly) plugin with the sample project. Add the plugin and set the jar's
output path:

```bash
echo 'addSbtPlugin("com.eed3si9n" % "sbt-assembly" % "2.5.0")' >> project/plugins.sbt
echo 'assembly / assemblyOutputPath := baseDirectory.value / "target" / "app.jar"' >> build.sbt
```

Create a `Dockerfile`:

```dockerfile
# syntax=docker/dockerfile:1
FROM dhi.io/scala-sbt:2-jdk21-dev AS build
WORKDIR /root/app
COPY build.sbt ./
COPY project/build.properties project/plugins.sbt project/
RUN --mount=type=cache,target=/home/sbtuser/.cache sbt update
COPY src ./src
RUN --mount=type=cache,target=/home/sbtuser/.cache sbt "test; assembly"

FROM dhi.io/eclipse-temurin:21
WORKDIR /app
COPY --from=build /root/app/target/app.jar ./app.jar
ENTRYPOINT ["java", "-jar", "/app/app.jar"]
```

Build and run the image:

```bash
docker build -t hello-sbt .
docker run --rm hello-sbt
```

### Use the sbt client and server

The upstream image runs sbt's native client, `sbtn`: it ships the binary on its Ubuntu-based tags and downloads it at
run time on its Alpine `linux/amd64` tags. On its Alpine `linux/arm64` tags, where the only `sbtn` build needs glibc,
upstream already runs the JVM client by default. This image ships no `sbtn` and downloads none. Where sbt would start
`sbtn` (by default on sbt 2, and with `--client` on sbt 1), the launcher runs sbt's JVM client instead, which talks to
the same sbt server. To use `sbtn` anyway, install it yourself and set `SBTN_CMD` to its path.

For one-shot builds, `--server` runs sbt in the foreground without the client. On sbt 2 it also accepts separate
commands:

```bash
docker run --rm -v "$PWD":/root/app -w /root/app dhi.io/scala-sbt:<tag> sbt --server compile test run
```

### Trust a private CA

As in the upstream image, the entry point imports the certificates mounted under `/certificates` when
`USE_SYSTEM_CA_CERTS` is set. Name each certificate file with a `.crt` suffix:

```bash
docker run --rm -e USE_SYSTEM_CA_CERTS=1 -v "$PWD/certs":/certificates:ro \
  -v "$PWD":/root/app -w /root/app dhi.io/scala-sbt:<tag> sbt -batch "compile; test"
```

As root, the entry point adds the certificates to the JVM trust store and to the system bundle that `git` and OpenSSL
use. As any other user, it adds them to a temporary copy of the JVM trust store, for the JVMs of that command only. On
the `fips-dev` tags, the JVM trust store is the BCFKS key store that `JDK_JAVA_OPTIONS` names, and `keytool` writes it
through the BouncyCastle FIPS provider.

To build the CA into an image instead, add it in a Dockerfile: `update-ca-certificates` adds it to the system bundle,
and `keytool` adds it to the JVM trust store that sbt uses to download dependencies.

On the `dev` tags (Debian and Alpine):

```dockerfile
FROM dhi.io/scala-sbt:<tag>
COPY corporate-ca.crt /usr/local/share/ca-certificates/corporate-ca.crt
RUN update-ca-certificates \
 && keytool -importcert -cacerts -storepass changeit -noprompt \
      -alias corporate-ca -file /usr/local/share/ca-certificates/corporate-ca.crt
```

On the `fips-dev` tags, the JVM trusts a BCFKS key store: `/usr/lib/bouncycastle/cacerts.bcfks` on Debian, and
`$JAVA_HOME/lib/security/cacerts.bcfks` on Alpine. `keytool` doesn't read `JDK_JAVA_OPTIONS`, so name the BouncyCastle
FIPS provider explicitly. On Alpine, replace the `-keystore` value with `"$JAVA_HOME/lib/security/cacerts.bcfks"`:

```dockerfile
FROM dhi.io/scala-sbt:<tag>
COPY corporate-ca.crt /usr/local/share/ca-certificates/corporate-ca.crt
RUN update-ca-certificates \
 && keytool -importcert -storetype BCFKS -keystore /usr/lib/bouncycastle/cacerts.bcfks \
      -storepass changeit -noprompt -alias corporate-ca \
      -file /usr/local/share/ca-certificates/corporate-ca.crt \
      -providerpath /usr/lib/bouncycastle/current/bc-fips.jar \
      -providerclass org.bouncycastle.jcajce.provider.BouncyCastleFipsProvider
```

### Build RPM packages

The upstream image installs `rpm` for the RPM packaging of
[sbt-native-packager](https://github.com/sbt/sbt-native-packager). In this image, `rpm` and `rpmbuild` are available on
every Alpine tag and on the Debian `dev` tags. The Debian `fips-dev` tags leave `rpm` out because Debian's `rpm`
cryptography doesn't use a FIPS-validated module. To package the sample project as an RPM:

```bash
echo 'addSbtPlugin("com.github.sbt" % "sbt-native-packager" % "1.13.0")' >> project/plugins.sbt
cat >> build.sbt <<'EOF'
version := "1.0.0"
enablePlugins(JavaAppPackaging, RpmPlugin)
maintainer := "Example <dev@example.com>"
packageSummary := "Hello from sbt"
packageDescription := "A sample application packaged as an RPM"
rpmVendor := "example"
rpmLicense := Some("Apache-2.0")
EOF
docker run --rm -v "$PWD":/root/app -w /root/app dhi.io/scala-sbt:2-jdk21-dev sbt -batch "Rpm / packageBin"
```

The package is written under `target/`, in an `rpm/RPMS/noarch/` directory.

## Non-hardened images vs. Docker Hardened Images

The following table lists the upstream `sbtscala/scala-sbt` tags and the tags that replace them. `<jdk>` is `17`, `21`,
or `25`. The Debian-based tags replace the upstream Ubuntu-based tags. For a FIPS variant, use `fips-dev` in place of
`dev`.

| Upstream tag                       | Docker Hardened Image tag |
| ---------------------------------- | ------------------------- |
| `eclipse-temurin-<jdk>_1.x`        | `1-jdk<jdk>-dev`          |
| `eclipse-temurin-<jdk>_2.x`        | `2-jdk<jdk>-dev`          |
| `eclipse-temurin-alpine-<jdk>_1.x` | `1-jdk<jdk>-alpine-dev`   |
| `eclipse-temurin-alpine-<jdk>_2.x` | `2-jdk<jdk>-alpine-dev`   |

Both images run as root in `/root` with `sbt` as the default command, `/__cacert_entrypoint.sh` as the entry point,
`HOME=/home/sbtuser`, and `/opt/java/openjdk/bin` first on `PATH`. The other differences are:

- **Users**: the image also has the Docker Hardened `nonroot` user (UID 65532). It has no `ubuntu` user, and `sbtuser`
  has no shell startup files.
- **Native client**: `sbtn` is not included, and the JVM client runs in its place. See
  [Use the sbt client and server](#use-the-sbt-client-and-server).
- **Packages**: `curl`, `patch`, the `less` package, and the fontconfig and DejaVu fonts are not included. On Alpine,
  `less` is the BusyBox applet, as on the upstream Alpine tags. Install what your build needs with `apt-get` on Debian
  or `apk` on Alpine. `openssh-client`, for Git over SSH, is on the Debian `dev` tags only, and `rpm` is on all tags
  except the Debian `fips-dev` tags.

### FIPS variants

On the `fips-dev` tags, the JVM uses the BouncyCastle FIPS providers in approved-only mode. `JDK_JAVA_OPTIONS` loads
them, so every JVM that sbt starts uses them: the launcher, the server and client, and the forked `run` and `test` JVMs.
Each JVM prints a `NOTE: Picked up JDK_JAVA_OPTIONS` line when it starts. Don't replace `JDK_JAVA_OPTIONS`; pass your
own JVM options, such as heap size, through `SBT_OPTS`. `git` and `openssl` use OpenSSL with its FIPS provider.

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
