## Prerequisites

All examples in this guide use the public image. If you’ve mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/azul:<tag>`
- Mirrored image: `<your-namespace>/dhi-azul:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## What's included in this Azul Zulu image

This Docker Hardened Azul Zulu image includes the full Azul Zulu JDK, a certified build of OpenJDK, on Debian 13:

- The Java runtime and the JDK tools, including `javac`, `jar`, `jcmd`, `jps`, `jstat` and `keytool`
- CA certificates for TLS connections
- The `en_US.UTF-8` locale

Tags follow the `<major>-jdk-zulu` format, for Java 8, 11, 17, 21, 25 and 27 (for example, `21-jdk-zulu`). There are no
separate `dev` tags: every tag includes the full JDK, so the same image can compile and run your application.

For Azul Zulu documentation, see https://docs.azul.com/core/.

## Start an Azul Zulu instance

Run the following command to display the Java help. Replace `<tag>` with the image variant you want to run.

```bash
docker run --rm dhi.io/azul:<tag>
```

To check the Java version:

```bash
docker run --rm dhi.io/azul:<tag> java -version
```

## Common Azul Zulu use cases

### Run a JAR file

Mount the directory that contains your JAR file and run it:

```bash
docker run --rm -v "$(pwd)":/app:ro dhi.io/azul:<tag> java -jar /app/myapp.jar
```

### Run a single-file program

On Java 11 and later, `java` can compile and run a single source file in one step, without writing class files:

```bash
docker run --rm -v "$(pwd)":/app:ro dhi.io/azul:<tag> java /app/Hello.java
```

### Build and run an application with a Dockerfile

The image has no shell, so `RUN` instructions must use the exec form (`RUN ["javac", ...]`). Compile and package in one
stage, then copy only the JAR into the runtime stage:

```docker
FROM dhi.io/azul:21-jdk-zulu AS build
WORKDIR /tmp/build
COPY Hello.java .
RUN ["javac", "-d", "/tmp/build/classes", "Hello.java"]
RUN ["jar", "cfe", "/tmp/build/app.jar", "Hello", "-C", "/tmp/build/classes", "."]

FROM dhi.io/azul:21-jdk-zulu
WORKDIR /app
COPY --from=build /tmp/build/app.jar /app/app.jar
CMD ["java", "-jar", "/app/app.jar"]
```

For Maven or Gradle builds, run the build in a stage that has a shell, such as the Docker Hardened Maven or Gradle
images, and copy the resulting JAR into an Azul Zulu runtime stage.

## Non-hardened images vs. Docker Hardened Images

Compared with the `azul/zulu-openjdk` images, note the following differences:

- **`JAVA_HOME`**: set to `/opt/zulu/zulu-jdk<major>` (for example, `/opt/zulu/zulu-jdk21`). The upstream path
  `/usr/lib/jvm/zulu<major>` does not exist in this image, so update scripts or configuration that hardcode it to use
  `JAVA_HOME` instead. The JDK's `bin` directory is already on `PATH`.
- **Default command**: `java --help` (`java -help` on the Java 8 tags), instead of a shell. Set your own `CMD` or pass
  the command to `docker run`.
- **User**: runs as the nonroot user (UID 65532) instead of root.

## Use a FIPS variant

The `<major>-jdk-zulu-fips` images run the JVM with the Bouncy Castle FIPS provider first in the security provider list,
in approved-only mode, and with TLS served by the Bouncy Castle JSSE provider. The provider jars are in
`/usr/lib/bouncycastle`, and `CLASSPATH` and `JAVA_TOOL_OPTIONS` are already set for them. Applications that depend on
algorithms the module does not approve, such as MD5, or on TLS RSA key exchange cipher suites, fail on these images.

The JDK's own `cacerts` is converted to a BCFKS truststore at `/usr/lib/bouncycastle/cacerts.bcfks`. To trust it, add
the following options to your command:

```text
-Djavax.net.ssl.trustStore=/usr/lib/bouncycastle/cacerts.bcfks
-Djavax.net.ssl.trustStoreType=BCFKS
-Djavax.net.ssl.trustStoreProvider=BCFIPS
-Djavax.net.ssl.trustStorePassword=changeit
```

`keytool` does not read `CLASSPATH`. To open the BCFKS store with it, also pass
`-providerclass org.bouncycastle.jcajce.provider.BouncyCastleFipsProvider`,
`-providerpath /usr/lib/bouncycastle/current/bc-fips.jar`, and `-providerName BCFIPS`.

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

- FIPS variants include `fips` in the variant name and tag. For this image they come in runtime variants. These variants
  use cryptographic modules that have been validated under FIPS 140, a U.S. government standard for secure cryptographic
  operations. For example, usage of MD5 fails in FIPS variants.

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
