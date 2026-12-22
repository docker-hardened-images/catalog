## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/nessie-gc:<tag>`
- Mirrored image: `<your-namespace>/dhi-nessie-gc:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start a Nessie GC image

Nessie GC is a command-line job, not a server. The image runs `java -jar /nessie-gc.jar`, passes the container arguments
to it, and exits when the command finishes. The tool reads the commit history of a Nessie server through the Nessie REST
API and deletes the files of Apache Iceberg tables that no live Nessie commit references. Tags without a distro suffix,
such as `0` or `0.110.2`, are Debian 13; Alpine 3.24 tags contain `alpine`, such as `0-alpine`. For every command and
option, see the [Nessie GC documentation](https://projectnessie.org/nessie-latest/gc/).

List the commands, print the version, and show the options of the `gc` command:

```bash
$ docker run --rm dhi.io/nessie-gc:<tag> --help
$ docker run --rm dhi.io/nessie-gc:<tag> --version
$ docker run --rm dhi.io/nessie-gc:<tag> gc --help
```

### Basic usage

The following example starts an in-memory Nessie server on a user-defined network, waits until it accepts requests, and
runs a full garbage collection. `gc` runs the identify phase, which finds the live content in every Nessie reference,
and then the expire phase, which deletes the files that are not live:

```bash
$ docker network create nessie-gc
$ docker run -d --name nessie --network nessie-gc dhi.io/nessie:0
$ until docker logs nessie 2>&1 | grep -q 'Listening on'; do sleep 1; done
$ docker run --rm --network nessie-gc dhi.io/nessie-gc:<tag> gc \
  --uri http://nessie:19120/api/v2 --inmemory
```

The tool prints `finished with status EXPIRY_SUCCESS` and the number of deleted files. `--inmemory` keeps the
live-content set in memory, so it only works with `gc` and is lost when the container exits. Use it to try the tool, not
in production.

### Keep live-content sets in PostgreSQL

In production, the tool stores live-content sets in a JDBC database, so you can inspect them and run the phases
separately. Create the schema once with `create-sql-schema`, then pass `--jdbc` and the connection options:

```bash
$ docker run -d --name postgres --network nessie-gc \
  -e POSTGRES_USER=pguser -e POSTGRES_PASSWORD=<postgres-password> -e POSTGRES_DB=nessie_gc \
  dhi.io/postgres:17
$ until docker exec postgres pg_isready -q -h 127.0.0.1 -U pguser; do sleep 1; done
$ docker run --rm --network nessie-gc dhi.io/nessie-gc:<tag> create-sql-schema \
  --jdbc-url jdbc:postgresql://postgres:5432/nessie_gc \
  --jdbc-user pguser --jdbc-password <postgres-password>
$ docker run --rm --network nessie-gc dhi.io/nessie-gc:<tag> gc \
  --uri http://nessie:19120/api/v2 --jdbc \
  --jdbc-url jdbc:postgresql://postgres:5432/nessie_gc \
  --jdbc-user pguser --jdbc-password <postgres-password>
$ docker run --rm --network nessie-gc dhi.io/nessie-gc:<tag> list \
  --jdbc-url jdbc:postgresql://postgres:5432/nessie_gc \
  --jdbc-user pguser --jdbc-password <postgres-password>
```

`list` shows each live-content set with its status, such as `EXPIRY_SUCCESS`. To create the tables yourself, print the
DDL with `docker run --rm dhi.io/nessie-gc:<tag> show-sql-create-schema-script`.

### Environment variables

Every long option defaults from an environment variable named `NESSIE_GC_` followed by the option name in upper case,
with dashes replaced by underscores. For example, `--jdbc-url` reads `NESSIE_GC_JDBC_URL`. Options given on the command
line take precedence.

| Variable                                     | Description                                        | Default                         | Required           |
| -------------------------------------------- | -------------------------------------------------- | ------------------------------- | ------------------ |
| `NESSIE_GC_URI`                              | Nessie API endpoint, as `--uri`                    | `http://localhost:19120/api/v2` | No                 |
| `NESSIE_GC_JDBC_URL`                         | JDBC URL of the live-set database, as `--jdbc-url` | None                            | With `--jdbc`      |
| `NESSIE_GC_JDBC_USER`                        | Database user, as `--jdbc-user`                    | None                            | With `--jdbc`      |
| `NESSIE_GC_JDBC_PASSWORD`                    | Database password, as `--jdbc-password`            | None                            | With `--jdbc`      |
| `NESSIE_GC_ICEBERG`                          | Iceberg FileIO properties, as `--iceberg`          | None                            | For non-AWS stores |
| `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` | AWS S3 credentials, unless `--iceberg` sets them   | None                            | No                 |
| `AWS_REGION`                                 | AWS S3 region, unless `--iceberg` sets it          | None                            | No                 |
| `JAVA_TOOL_OPTIONS`                          | JVM options; FIPS variants set it, so append       | None, or the FIPS settings      | No                 |

The environment variables do not select the storage, so still pass `--jdbc` or `--inmemory`. For example, put the
settings in an environment file, `nessie-gc.env`:

```text
NESSIE_GC_URI=http://nessie:19120/api/v2
NESSIE_GC_JDBC_URL=jdbc:postgresql://postgres:5432/nessie_gc
NESSIE_GC_JDBC_USER=pguser
NESSIE_GC_JDBC_PASSWORD=<postgres-password>
NESSIE_GC_ICEBERG=s3.endpoint=http://<s3-host>:9000,s3.path-style-access=true
AWS_ACCESS_KEY_ID=<access-key>
AWS_SECRET_ACCESS_KEY=<secret-key>
AWS_REGION=us-east-1
```

Then run the collection with only the command and the storage flag:

```bash
$ docker run --rm --network nessie-gc --env-file nessie-gc.env dhi.io/nessie-gc:<tag> gc --jdbc
```

## Common Nessie GC use cases

### Collect garbage in S3 or S3-compatible storage

The tool reads table metadata and deletes files through Iceberg's FileIO, which you configure with `--iceberg` (`-I`)
`key=value` pairs or `NESSIE_GC_ICEBERG`. For an S3-compatible store such as MinIO, set `s3.endpoint` and
`s3.path-style-access=true`; for AWS S3, omit both. S3 also needs credentials and a region, either as `--iceberg`
properties (`s3.access-key-id`, `s3.secret-access-key`, `client.region`) or from the AWS SDK's defaults, such as the
`AWS_*` variables below. Without a region, expiry fails with `Unable to load region` (status `EXPIRY_FAILED`).

```bash
$ docker run --rm --network nessie-gc \
  -e AWS_ACCESS_KEY_ID=<access-key> -e AWS_SECRET_ACCESS_KEY=<secret-key> -e AWS_REGION=us-east-1 \
  dhi.io/nessie-gc:<tag> gc \
  --uri http://nessie:19120/api/v2 --jdbc \
  --jdbc-url jdbc:postgresql://postgres:5432/nessie_gc \
  --jdbc-user pguser --jdbc-password <postgres-password> \
  --iceberg s3.endpoint=http://<s3-host>:9000,s3.path-style-access=true
```

The tool only deletes files older than the live-content set, so files written while it runs are kept. For Google Cloud
Storage and Azure Data Lake Storage, `gc --help` lists the `--iceberg` properties to set.

### Run the identify and expire phases separately

With JDBC storage, you can identify the live content in one run and delete files in a later one, for example to review
the live-content set first. `mark-live` prints `live-content-set ID is <live-set-id>.`; pass that ID to `sweep` and
`show`:

```bash
$ docker run --rm --network nessie-gc --env-file nessie-gc.env dhi.io/nessie-gc:<tag> mark-live --jdbc
$ docker run --rm --network nessie-gc --env-file nessie-gc.env dhi.io/nessie-gc:<tag> sweep --jdbc -l <live-set-id>
$ docker run --rm --network nessie-gc --env-file nessie-gc.env dhi.io/nessie-gc:<tag> show --jdbc -l <live-set-id>
```

### Run with a read-only root file system

The tool writes only to `/tmp`, where some Java libraries unpack native code and load it from there:

- When the tool reads Iceberg manifests compressed with Snappy, which tables get with
  `write.manifest.compression-codec=snappy`, the Snappy library unpacks its native code. Without it, the collection
  fails with `Unrecognized codec: snappy`.
- In Debian FIPS variants, the BouncyCastle jitter entropy source unpacks its native code when a command creates the
  Nessie client, such as `gc` or `mark-live`, even over plain HTTP. Without it, they log `unable to invoke JENT RNG` and
  fail with `Default SSL config is invalid`. `--version` and `show-sql-create-schema-script` don't need it.

With `--read-only`, mount a tmpfs on `/tmp` with exec permission, because Docker mounts a tmpfs without exec permission
by default:

```bash
$ docker run --rm --network nessie-gc --read-only --tmpfs /tmp:exec \
  --env-file nessie-gc.env dhi.io/nessie-gc:<tag> gc --jdbc
```

### Trust a private certificate authority

To reach an object store or Nessie server whose certificate a private certificate authority (CA) signed, add the CA
certificate, `ca.crt`, to a copy of the image's Java trust store and mount the copy over the original. On non-FIPS tags,
the trust store is `/usr/lib/jvm/temurin-21/lib/security/cacerts`:

```bash
$ cid=$(docker create dhi.io/nessie-gc:<tag>)
$ docker cp -L "$cid:/usr/lib/jvm/temurin-21/lib/security/cacerts" ./cacerts
$ docker rm "$cid"
$ docker run --rm --user "$(id -u):$(id -g)" -v "$(pwd):/certs" --entrypoint keytool dhi.io/nessie-gc:<tag> \
  -importcert -noprompt -alias my-ca -file /certs/ca.crt -keystore /certs/cacerts -storepass changeit
$ docker run --rm --network nessie-gc \
  -v "$(pwd)/cacerts:/usr/lib/jvm/temurin-21/lib/security/cacerts:ro" \
  --env-file nessie-gc.env dhi.io/nessie-gc:<tag> gc --jdbc
```

FIPS variants use a BCFKS trust store with the password `changeit`: `/usr/lib/bouncycastle/cacerts.bcfks` on Debian and
`/usr/lib/jvm/temurin-21/lib/security/cacerts.bcfks` on Alpine. Use that path in the commands above, and add these
options to `keytool`, which needs them to open a BCFKS store:

```text
-storetype BCFKS -providerclass org.bouncycastle.jcajce.provider.BouncyCastleFipsProvider
-providerpath /usr/lib/bouncycastle/current/bc-fips.jar
```

### Run Nessie GC as a Kubernetes CronJob

The Nessie Helm chart can run this image as its optional GC CronJob. The chart creates no database or credentials: first
provide a reachable PostgreSQL database with the GC schema (`create-sql-schema`), and a secret `nessie-gc-jdbc` with its
password under `password` in the chart's namespace:

```bash
$ kubectl create secret generic nessie-gc-jdbc --from-literal=password=<postgres-password>
```

Nodes do not use your `docker login`, so the job also needs a registry secret to pull from `dhi.io`. Create it in the
same namespace from a Docker access token, as in
[DHI Kubernetes authentication](https://docs.docker.com/dhi/how-to/use/#use-with-kubernetes):

```bash
$ kubectl create secret docker-registry dhi-pull-secret --docker-server=dhi.io \
  --docker-username=<docker-username> --docker-password=<access-token>
```

Then set the pull secret, image and command in the chart values, here for a release `nessie` and a PostgreSQL service
`postgres`. Keep the tag quoted; the chart needs a string, and a bare `0` is a YAML number:

```yaml
imagePullSecrets:
  - name: dhi-pull-secret
gc:
  enabled: true
  schedule: "0 2 * * *"
  image:
    repository: dhi.io/nessie-gc
    tag: "<tag>"
  args: ["gc", "--uri", "http://nessie:19120/api/v2", "--jdbc"]
  env:
    - name: NESSIE_GC_JDBC_URL
      value: jdbc:postgresql://postgres:5432/nessie_gc
    - name: NESSIE_GC_JDBC_USER
      value: pguser
    - name: NESSIE_GC_JDBC_PASSWORD
      valueFrom:
        secretKeyRef:
          name: nessie-gc-jdbc
          key: password
```

The chart runs the job as UID 10000 and GID 10001, the image's `nessie` user, with a read-only root file system and no
`/tmp` volume. Snappy-compressed manifests and Debian FIPS tags therefore fail under the chart, as the
[read-only section](#run-with-a-read-only-root-file-system) explains. In those cases, run your own CronJob that mounts
an `emptyDir` on `/tmp`. This one reads its settings from a secret made from the environment file above, with
`kubectl create secret generic nessie-gc --from-env-file=nessie-gc.env`, and uses the `dhi-pull-secret` from above:

```yaml
apiVersion: batch/v1
kind: CronJob
metadata:
  name: nessie-gc
spec:
  schedule: "0 2 * * *"
  concurrencyPolicy: Forbid
  jobTemplate:
    spec:
      template:
        spec:
          restartPolicy: Never
          imagePullSecrets:
            - name: dhi-pull-secret
          securityContext:
            runAsUser: 10000
            runAsGroup: 10001
            runAsNonRoot: true
            fsGroup: 10001
          containers:
            - name: nessie-gc
              image: dhi.io/nessie-gc:<tag>
              args: ["gc", "--jdbc"]
              envFrom:
                - secretRef:
                    name: nessie-gc
              securityContext:
                readOnlyRootFilesystem: true
                allowPrivilegeEscalation: false
                capabilities:
                  drop: ["ALL"]
              volumeMounts:
                - name: tmp
                  mountPath: /tmp
          volumes:
            - name: tmp
              emptyDir: {}
```

### Check the FIPS provider

In FIPS variants, the Java runtime lists the BouncyCastle FIPS provider, `BCFIPS`, first. Run this with a FIPS tag, such
as `0-fips`:

```bash
$ docker run --rm --entrypoint java dhi.io/nessie-gc:<tag> -XshowSettings:security:providers -version
```

## Non-hardened images vs. Docker Hardened Images

- The entrypoint (`java -jar /nessie-gc.jar`, with no default command), the `nessie` user (UID 10000, GID 10001) and the
  working directory (`/home/nessie`) are the same as in the upstream image, so existing commands and the upstream Helm
  chart's security context work unchanged.
- Runtime and FIPS variants have no shell. Replace `sh -c` wrappers in container commands with direct tool arguments and
  environment variables. Dev variants run as root and include bash; start them with `--entrypoint bash` to get a shell.
- The image uses Eclipse Temurin 21 (`JAVA_HOME=/usr/lib/jvm/temurin-21`) instead of Red Hat OpenJDK 21
  (`/usr/lib/jvm/jre`). `LANG` and `LC_ALL` are `en_US.UTF-8` instead of `LANG=C.utf8`. The upstream base image's
  variables, such as `JAVA_VENDOR`, `JAVA_DATA_DIR` and `JBOSS_*`, are not set, and `/deployments` and `/opt/jboss` do
  not exist. The tool reads none of them.
- The image declares no exposed ports, because the tool does not listen on any. The upstream image inherits 8080 and
  8443 from its base image.
- `/tmp` is writable by every user, as upstream. Under a read-only root file system, mount an exec-enabled tmpfs or an
  `emptyDir` on `/tmp`, as in [Run with a read-only root file system](#run-with-a-read-only-root-file-system).
- Alpine variants load a musl build of the Snappy native library. The glibc-only optional native libraries of netty,
  netty-tcnative, Conscrypt and WildFly OpenSSL are left out, so network and TLS code use Java NIO and the JDK TLS
  provider.
- In FIPS variants, the tool's jar does not contain the regular Bouncy Castle provider, BoringSSL (netty-tcnative),
  Conscrypt or WildFly OpenSSL. The BouncyCastle FIPS providers come first in the Java provider list and TLS uses
  BCJSSE; the JDK's `SUN` provider stays listed after them. `JDK_JAVA_OPTIONS` loads those providers in approved-only
  mode with the BCFKS trust store, and `JAVA_TOOL_OPTIONS` sets the FIPS `java.security` file. If you set either
  variable, append your options to the values that `docker inspect` shows instead of replacing them. Replacing
  `JDK_JAVA_OPTIONS` turns off approved-only mode and the BCFKS trust store.
- In FIPS variants, a PostgreSQL password used for SCRAM authentication must be at least 112 bits, which is 14 ASCII
  characters. A shorter password fails with `password must be at least 112 bits`.
- In FIPS variants, the Hadoop Azure (ABFS) `OpenSSL` SSL channel mode is not supported. The default channel mode falls
  back to the JDK TLS provider. `abfs`, `abfss`, `gs` and `s3` locations go through Iceberg's FileIOs, not Hadoop.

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
  cryptographic operations. For example, usage of MD5 fails in FIPS variants.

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
