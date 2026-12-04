## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/keycloak-config-cli:<tag>`
- Mirrored image: `<your-namespace>/dhi-keycloak-config-cli:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start a Keycloak Config CLI image

The image runs keycloak-config-cli, which reads realm files in Keycloak's realm export format from `/config` and applies
them to a Keycloak server through its admin API. The container exits when the import is done.

Start a Keycloak server on a user-defined network. Its HTTP port is published on loopback only, for the checks below:

```bash
$ docker network create keycloak
$ docker run -d --name keycloak --network keycloak -p 127.0.0.1:8080:8080 \
  -e KC_HTTP_ENABLED=true -e KC_HOSTNAME_STRICT=false -e KC_PROXY_HEADERS=xforwarded \
  -e KC_BOOTSTRAP_ADMIN_USERNAME=admin -e KC_BOOTSTRAP_ADMIN_PASSWORD=<admin-password> \
  dhi.io/keycloak:26
```

Write a realm file, then run the import. The availability check waits up to 120 seconds for Keycloak to answer:

```bash
$ mkdir config
$ printf '{"realm": "example", "enabled": true}\n' > config/example.json
$ docker run --rm --network keycloak \
  -e KEYCLOAK_URL=http://keycloak:8080 \
  -e KEYCLOAK_USER=admin \
  -e KEYCLOAK_PASSWORD=<admin-password> \
  -e KEYCLOAK_AVAILABILITYCHECK_ENABLED=true \
  -e KEYCLOAK_AVAILABILITYCHECK_TIMEOUT=120s \
  -v "$PWD/config:/config:ro" \
  dhi.io/keycloak-config-cli:<tag>
$ curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/realms/example
200
```

- The import runs with a read-only root file system (`--read-only`) and no writable `/tmp`, also with
  [JavaScript substitution](https://github.com/adorsys/keycloak-config-cli/blob/main/docs/javascript-substitution.md),
  which then warns that it cannot write its resource cache in `/tmp/graalvm`. FIPS variants differ, see below.
- For every other setting, see the
  [keycloak-config-cli documentation](https://github.com/adorsys/keycloak-config-cli/blob/main/README.md#configuration).

## Common Keycloak Config CLI use cases

### Run as a Kubernetes Job

Upstream's Helm chart runs the import as a `post-install` hook Job with the image's entrypoint, and mounts the realm
files from a Secret at `/config`, so `helm install` returns after the Job has finished. The chart's default image tag
names no published image, so set `image.repository` and `image.tag`. This image is tested with chart version 6.5.1,
which the command below pins.

The example expects a Keycloak Service named `keycloak` on port 8080 in the same namespace. Save the values as
`values.yaml`:

```yaml
image:
  repository: dhi.io/keycloak-config-cli
  tag: "<tag>"
env:
  KEYCLOAK_URL: http://keycloak:8080
  KEYCLOAK_AVAILABILITYCHECK_ENABLED: "true"
secrets:
  KEYCLOAK_PASSWORD: <admin-password>
config:
  example:
    inline:
      realm: example
      enabled: true
```

```bash
$ helm repo add keycloak-config-cli https://adorsys.github.io/keycloak-config-cli/helm-charts
$ helm install keycloak-config-cli keycloak-config-cli/keycloak-config-cli \
  --namespace <namespace> --version 6.5.1 -f values.yaml
```

A chart that sets its own container command can run the tool with `java -jar /app/keycloak-config-cli.jar`; that form
also works under another UID, such as 1001, with a read-only root file system and a writable `/tmp`.

To log in with the Job's projected service-account token instead of a password, follow upstream's
[Signed JWT client authentication](https://github.com/adorsys/keycloak-config-cli/blob/main/README.md#signed-jwt-client-authentication)
section; the chart's `serviceAccount`, `extraVolumes` and `extraVolumeMounts` values work with this image as with
upstream's.

### Trust a private certificate authority

When Keycloak's HTTPS certificate is signed by your own certificate authority (CA), give the JVM a trust store that
holds the image's default CAs plus yours. This takes the place of upstream's `USE_SYSTEM_CA_CERTS`, which also set the
JVM's trust store.

Build the trust store with the image's own `keytool`: copy the image's default store, then add your CA, here
`tls/ca.crt`. This store and the import below are for the non-FIPS variants; FIPS variants use a BCFKS store, see below.

```bash
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD/tls:/certs" --entrypoint keytool \
  dhi.io/keycloak-config-cli:<tag> -importkeystore -noprompt \
  -srckeystore /usr/lib/jvm/temurin-21/lib/security/cacerts -srcstorepass changeit \
  -destkeystore /certs/truststore.p12 -deststoretype PKCS12 -deststorepass changeit
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD/tls:/certs" --entrypoint keytool \
  dhi.io/keycloak-config-cli:<tag> -importcert -noprompt -alias private-ca -file /certs/ca.crt \
  -keystore /certs/truststore.p12 -storetype PKCS12 -storepass changeit
```

The store holds only public certificates, so the examples keep Java's usual password `changeit`. `keytool` imports only
the first certificate of a file, so import each CA of a bundle with its own alias. The store is a copy of the image's CA
list: when you change the image tag, delete `tls/truststore.p12` and run both commands again.

Then run the import with the store, here against a Keycloak that serves HTTPS on port 8443:

```bash
$ docker run --rm --network keycloak \
  -e KEYCLOAK_URL=https://keycloak:8443 \
  -e KEYCLOAK_USER=admin \
  -e KEYCLOAK_PASSWORD=<admin-password> \
  -e KEYCLOAK_AVAILABILITYCHECK_ENABLED=true \
  -e "JAVA_TOOL_OPTIONS=-Djavax.net.ssl.trustStore=/certs/truststore.p12 -Djavax.net.ssl.trustStorePassword=changeit" \
  -v "$PWD/tls:/certs:ro" -v "$PWD/config:/config:ro" \
  dhi.io/keycloak-config-cli:<tag>
```

In Kubernetes, create a Secret from the store in the Job's namespace with
`kubectl create secret generic keycloak-config-cli-truststore --namespace <namespace> --from-file=tls/truststore.p12`,
mount it at `/certs` through the chart's `extraVolumes` and `extraVolumeMounts`, and set `JAVA_TOOL_OPTIONS` under
`env`. For a test setup, `KEYCLOAK_SSLVERIFY=false` switches certificate checks off.

## Non-hardened images vs. Docker Hardened Images

- The image starts `java -Dpolyglot.engine.userResourceCache=/tmp/graalvm -jar /app/keycloak-config-cli.jar` directly,
  without upstream's `/__cacert_entrypoint.sh` and `sh -c` wrapper, because the runtime variants have no shell.
  `JAVA_OPTS` is not read; put JVM options and Java system properties in `JAVA_TOOL_OPTIONS`, which the JVM reads.
  `USE_SYSTEM_CA_CERTS` and `/certificates` have no effect; build a trust store as in
  [Trust a private certificate authority](#trust-a-private-certificate-authority). `TMPDIR` and `JAVA_HOME` are not read
  at start, `JRE_CACERTS_PATH` is not set, and nothing is appended to `JAVA_TOOL_OPTIONS`. The JRE is at
  `/usr/lib/jvm/temurin-21` instead of `/opt/java/openjdk`, which does not exist.

- The tool runs as UID 65532 instead of 65534. The `dev` and `fips-dev` variants run as root.

- Each release ships one build, for the Keycloak 26 version upstream's release defaults to. Upstream's builds for older
  Keycloak versions and its `<release>-<keycloak version>`, `latest-*`, `edge` and `maven` tags are not published.

- In FIPS variants with a read-only root file system, mount `/tmp` with execution allowed, for example
  `--read-only --tmpfs /tmp:exec`. With Docker's default `noexec` tmpfs, on linux/amd64 the JVM stops before the import
  with an `UnsatisfiedLinkError` for `libbc-probe.so`, and on Debian linux/arm64 the import stops with
  `JENT RNG failed`, as it does on Debian when `/tmp` is not writable at all.

- In FIPS variants, the JVM reads its CAs from the BCFKS store that `JDK_JAVA_OPTIONS` names, with the password
  `changeit`, and `JAVA_TOOL_OPTIONS` does not change that. To trust a private CA, build a copy of `<store>` with the
  commands below, where `<tag>` is a FIPS tag such as `6-fips` or `6-fips-dev` and `<store>` is
  `/usr/lib/bouncycastle/cacerts.bcfks` on Debian and `/usr/lib/jvm/temurin-21/lib/security/cacerts.bcfks` on Alpine.
  Then mount it over `<store>` and set no variable, for example `-v "$PWD/tls/truststore.bcfks:<store>:ro"`. In
  Kubernetes, create the Secret from `tls/truststore.bcfks` instead of `tls/truststore.p12` and mount it with `subPath`
  over `<store>`.

  ```bash
  $ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD/tls:/certs" --entrypoint keytool \
    dhi.io/keycloak-config-cli:<tag> -importkeystore -noprompt \
    -srckeystore <store> -srcstoretype BCFKS -srcstorepass changeit \
    -destkeystore /certs/truststore.bcfks -deststoretype BCFKS -deststorepass changeit \
    -providerclass org.bouncycastle.jcajce.provider.BouncyCastleFipsProvider \
    -providerpath /usr/lib/bouncycastle/current/bc-fips.jar
  $ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD/tls:/certs" --entrypoint keytool \
    dhi.io/keycloak-config-cli:<tag> -importcert -noprompt -alias private-ca -file /certs/ca.crt \
    -keystore /certs/truststore.bcfks -storetype BCFKS -storepass changeit \
    -providerclass org.bouncycastle.jcajce.provider.BouncyCastleFipsProvider \
    -providerpath /usr/lib/bouncycastle/current/bc-fips.jar
  ```

- In FIPS variants, upstream's `KEYCLOAK_TLS_TRUSTSTOREPATH` setting does not load a PKCS12 store
  (`Failed to load keystore`). To use it instead of mounting over `<store>`, point it at `/certs/truststore.bcfks` and
  also set `KEYCLOAK_TLS_TRUSTSTOREPASSWORD=changeit` and `KEYCLOAK_TLS_TRUSTSTORETYPE=BCFKS`.

- In FIPS variants, a remote-state encryption key (`IMPORT_REMOTESTATE_ENCRYPTIONKEY`) must be at least 14 bytes when
  the realm file holds a resource whose state the tool stores, such as a realm role under `roles.realm`. With a shorter
  key the tool creates the realm, then stops with `password must be at least 112 bits`.

- In FIPS variants, keep `JDK_JAVA_OPTIONS` as the image sets it. Replacing it, even with `-Xmx256m`, makes every import
  fail with `Default SSLContext not available`; put JVM options in `JAVA_TOOL_OPTIONS` instead.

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
