## Prerequisite

The general usage examples use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update those commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/<repository>:<tag>`
- Mirrored image: `<your-namespace>/dhi-<repository>:<tag>`

For public images, first use `docker login dhi.io`. For FIPS tags, follow the mirror instructions below.

### Pull a ZooKeeper FIPS image

FIPS runtime and dev tags require a
[DHI Select or Enterprise subscription with FIPS access](https://docs.docker.com/dhi/explore/security-concepts/fips/#how-docker-hardened-images-support-fips-compliance).
[Mirror the ZooKeeper repository](https://docs.docker.com/dhi/how-to/mirror/) into your entitled Docker Hub namespace
and pull the tag from `<your-namespace>/dhi-zookeeper:3.9-jre25-debian13-fips`. Replace `your-namespace` below with your
namespace, or use the actual repository name if you renamed the mirror:

```bash
docker login docker.io
docker pull your-namespace/dhi-zookeeper:3.9-jre25-debian13-fips
```

For a mirror on another registry, use its hostname and repository path in the image reference. Authenticate to that
registry with credentials that can read the mirrored repository. In Kubernetes, set `image` to the mirrored reference
and use an `imagePullSecrets` entry for the same registry, with credentials for the mirror, not `dhi.io`.

### What's included in this Zookeeper Hardened image

Apache ZooKeeper provides naming, configuration, and distributed coordination. This image includes:

- `zkServer.sh`, `zkCli.sh`, and the rest of the standard ZooKeeper distribution under `/opt/zookeeper`
- A bundled OpenJDK 25 JRE (Eclipse Temurin) at `/opt/java/openjdk/25-jre`
- `entrypoint.sh` wrapper script at `/opt/zookeeper/bin/entrypoint.sh` that translates `ZOO_*` environment variables
  into the ZooKeeper config file
- `bash` and `/bin/sh` (required to run the ZooKeeper distribution's shell-script wrappers)

The image's ENTRYPOINT is `entrypoint.sh` (on PATH) and the default CMD is `zkServer.sh start-foreground`, so
`docker run dhi.io/zookeeper:<tag>` starts a standalone server with no additional configuration.

ZooKeeper 3.10 includes Javadocs under `/opt/zookeeper/docs/apidocs`, but does not bundle the HTML manual found in 3.8
and 3.9. If you use the rolling `3` tag, which now follows 3.10, see the
[online ZooKeeper manual](https://zookeeper.apache.org/doc/current/) or use `3.9-jre25` if you need the bundled manual.

The FIPS variants declare the four ports below for automatic publishing with `docker run -P`. Ordinary variants do not
declare ports; publish the ones you need explicitly with `-p`:

- `2181` — client port
- `8080` — AdminServer HTTP endpoint (enabled by default via `ZOO_ADMINSERVER_ENABLED=true`)
- `2888`, `3888` — peer follower and leader-election ports (only in ensemble mode)

Replace `<tag>` with the variant you want to run. For mirrored images, **View in repository** shows the repository path.

### Start a ZooKeeper instance

To start a single-node ZooKeeper instance in standalone mode, run:

```bash
$ docker run -d --name zookeeper -p 2181:2181 dhi.io/zookeeper:<tag>
```

By default, the image starts the server in foreground mode (`zkServer.sh start-foreground`) with standalone mode
enabled. Data is stored under `/var/zookeeper/data` inside the container. To persist data across container restarts,
mount a volume:

```bash
$ docker run -d --name zookeeper -p 2181:2181 \
    -v zk-data:/var/zookeeper/data \
    -v zk-datalog:/var/zookeeper/datalog \
    dhi.io/zookeeper:<tag>
```

For runtime variants, make bind-mounted data and transaction log directories writable by UID 65532 before starting the
container. See [FIPS dev startup](#fips-dev-startup) for the dev variant's ownership handling.

If you override the entrypoint, invoke it by its absolute path:

```bash
$ docker run --rm --entrypoint /opt/zookeeper/bin/entrypoint.sh \
    dhi.io/zookeeper:<tag> zkServer.sh start-foreground
```

To check the server status from within the container:

```bash
$ docker exec zookeeper /opt/zookeeper/bin/zkServer.sh status
```

In standalone mode, this reports `Mode: standalone`.

To connect a client to the server, use the bundled `zkCli.sh`:

```bash
$ docker exec -it zookeeper /opt/zookeeper/bin/zkCli.sh -server localhost:2181
[zk: localhost:2181(CONNECTED) 0] ls /
[zookeeper]
[zk: localhost:2181(CONNECTED) 1] quit
```

### Common ZooKeeper use cases

#### Run a 3-node ensemble with Docker Compose

For production-style deployments, ZooKeeper is run as an ensemble of 3 or 5 nodes. The following `docker-compose.yml`
starts a 3-node ensemble:

```yaml
services:
  zk1:
    image: dhi.io/zookeeper:<tag>
    container_name: zk1
    environment:
      ZOO_MY_ID: 1
      ZOO_SERVERS: "server.1=zk1:2888:3888;2181 server.2=zk2:2888:3888;2181 server.3=zk3:2888:3888;2181"
      ZOO_STANDALONE_ENABLED: "false"
      ZOO_INIT_LIMIT: 10
      ZOO_SYNC_LIMIT: 5
    networks:
      - zk-net

  zk2:
    image: dhi.io/zookeeper:<tag>
    container_name: zk2
    environment:
      ZOO_MY_ID: 2
      ZOO_SERVERS: "server.1=zk1:2888:3888;2181 server.2=zk2:2888:3888;2181 server.3=zk3:2888:3888;2181"
      ZOO_STANDALONE_ENABLED: "false"
      ZOO_INIT_LIMIT: 10
      ZOO_SYNC_LIMIT: 5
    networks:
      - zk-net

  zk3:
    image: dhi.io/zookeeper:<tag>
    container_name: zk3
    environment:
      ZOO_MY_ID: 3
      ZOO_SERVERS: "server.1=zk1:2888:3888;2181 server.2=zk2:2888:3888;2181 server.3=zk3:2888:3888;2181"
      ZOO_STANDALONE_ENABLED: "false"
      ZOO_INIT_LIMIT: 10
      ZOO_SYNC_LIMIT: 5
    networks:
      - zk-net

networks:
  zk-net:
```

Start the ensemble:

```bash
$ docker compose up -d
```

After approximately 10 seconds, leader election completes and the cluster is ready. Verify each node's role:

```bash
$ for i in 1 2 3; do
    printf "zk%s: " "$i"
    docker exec zk$i /opt/zookeeper/bin/zkServer.sh status | grep Mode
  done
```

You should see one `Mode: leader` and two `Mode: follower` entries.

To test that data writes are replicated across the ensemble, create a znode on one node and read it back from another:

```bash
$ docker exec zk1 /opt/zookeeper/bin/zkCli.sh -server localhost:2181 create /test "hello"
$ docker exec zk3 /opt/zookeeper/bin/zkCli.sh -server localhost:2181 get /test
hello
```

#### Deploy a 3-node ensemble on Kubernetes

For Kubernetes, ZooKeeper is typically deployed as a `StatefulSet` with a headless `Service` so each pod gets a stable
DNS name. The following manifest deploys a 3-node ensemble that derives `ZOO_MY_ID` from the pod ordinal:

```yaml
apiVersion: v1
kind: Service
metadata:
  name: zk-hs
spec:
  clusterIP: None
  selector:
    app: zk
  ports:
    - name: client
      port: 2181
    - name: peer
      port: 2888
    - name: leader-election
      port: 3888
---
apiVersion: apps/v1
kind: StatefulSet
metadata:
  name: zk
spec:
  serviceName: zk-hs
  replicas: 3
  selector:
    matchLabels:
      app: zk
  template:
    metadata:
      labels:
        app: zk
    spec:
      imagePullSecrets:
        - name: helm-pull-secret
      containers:
        - name: zookeeper
          image: dhi.io/zookeeper:<tag>
          ports:
            - name: client
              containerPort: 2181
            - name: peer
              containerPort: 2888
            - name: leader-election
              containerPort: 3888
          env:
            - name: POD_NAME
              valueFrom:
                fieldRef:
                  fieldPath: metadata.name
            - name: ZOO_STANDALONE_ENABLED
              value: "false"
            - name: ZOO_INIT_LIMIT
              value: "10"
            - name: ZOO_SYNC_LIMIT
              value: "5"
            - name: ZOO_SERVERS
              value: "server.1=zk-0.zk-hs.default.svc.cluster.local:2888:3888;2181 server.2=zk-1.zk-hs.default.svc.cluster.local:2888:3888;2181 server.3=zk-2.zk-hs.default.svc.cluster.local:2888:3888;2181"
          command:
            - sh
            - -c
            - "export ZOO_MY_ID=$((${POD_NAME##*-}+1)); exec /opt/zookeeper/bin/entrypoint.sh zkServer.sh start-foreground"
```

The `imagePullSecrets` entry references a pull secret you must create first for the registry specified in `image`. See
[DHI authentication in Kubernetes](https://docs.docker.com/dhi/how-to/k8s/) for the public image shown here.

**Important:** when you override the container `command`, use the absolute path `/opt/zookeeper/bin/entrypoint.sh`
rather than the bare name `entrypoint.sh`. The image's default ENTRYPOINT relies on `PATH` (which includes
`/opt/zookeeper/bin`), but a fresh `sh -c` invocation under `command:` does not inherit the same lookup behavior.

After applying the manifest:

```bash
$ kubectl apply -f zk-statefulset.yaml
$ kubectl get pods -l app=zk
NAME   READY   STATUS    RESTARTS   AGE
zk-0   1/1     Running   0          15s
zk-1   1/1     Running   0          15s
zk-2   1/1     Running   0          14s
```

Verify roles and test replication the same way as in the Compose example, using `kubectl exec` instead of `docker exec`.

#### Configure with environment variables

The entrypoint translates `ZOO_*` variables into `zoo.cfg`. Common settings and defaults:

- Ensemble membership: set `ZOO_MY_ID` to a unique server ID (defaults to `1` in standalone mode) and `ZOO_SERVERS` to a
  space-separated list of `server.N=...` entries, as in the Compose example (unset by default). Do not use commas.
  `ZOO_STANDALONE_ENABLED` defaults to `true`.
- Timing: `ZOO_TICK_TIME` is `2000` ms. `ZOO_INIT_LIMIT` is `5` ticks for followers to connect; `ZOO_SYNC_LIMIT` is `2`
  ticks for them to sync.
- Clients and administration: `ZOO_MAX_CLIENT_CNXNS` is `60` per IP. `ZOO_ADMINSERVER_ENABLED=true` enables HTTP on
  8080\.
- Autopurge: `ZOO_AUTOPURGE_PURGEINTERVAL` is `0` hours (disabled); `ZOO_AUTOPURGE_SNAPRETAINCOUNT` keeps `3` snapshots.
- Storage: `ZOO_DATA_DIR` is `/var/zookeeper/data` for snapshots; `ZOO_DATA_LOG_DIR` is `/var/zookeeper/datalog` for the
  transaction log.

For the full list of ZooKeeper configuration options, see https://zookeeper.apache.org/doc/current/zookeeperAdmin.html.

### Non-hardened images vs Docker Hardened Images

The runtime image runs as UID 65532 and includes `bash` and `/bin/sh` for upstream launchers such as `zkServer.sh`,
`zkCli.sh`, and `zkCleanup.sh`. It does not include a package manager, `nc`, `curl`, or editors. For debugging, use
[Docker Debug](https://docs.docker.com/reference/cli/docker/debug/):

```bash
$ docker debug zookeeper
```

#### Health checks without netcat

The classic ZooKeeper health-check pattern uses the `ruok` four-letter word over `nc`:

```bash
$ echo ruok | nc localhost 2181
```

This image does not include `nc`. Use one of the following alternatives:

- **HTTP via AdminServer** (port 8080): `curl http://localhost:8080/commands/ruok` — run this outside the runtime
  container, which does not include `curl`, after publishing port 8080. See `/commands` for other commands, including
  `mntr` for metrics.
- **`zkServer.sh status`**: works inside the container with no extra tools.
- **`zkCli.sh`** for application-level liveness: connect and run `ls /`.

### ZooKeeper tags

All lines bundle JRE 25. The 3.10 and 3.9 tags have a `-jre25` suffix; 3.8 retains plain version tags. ZooKeeper does
not publish ordinary `dev` variants.

| Line | Public runtime tag    | Subscription FIPS runtime tag | Subscription FIPS dev tag      |
| ---- | --------------------- | ----------------------------- | ------------------------------ |
| 3.10 | `3.10-jre25-debian13` | `3.10-jre25-debian13-fips`    | `3.10-jre25-debian13-fips-dev` |
| 3.9  | `3.9-jre25-debian13`  | `3.9-jre25-debian13-fips`     | `3.9-jre25-debian13-fips-dev`  |
| 3.8  | `3.8-debian13`        | `3.8-debian13-fips`           | `3.8-debian13-fips-dev`        |

`3-jre25`, `3`, `3-debian`, and `3-debian13` select the latest 3.10.x release. `3.10-jre25` and `3.9-jre25` select the
latest patch of their respective lines. ZooKeeper 3.9 and 3.8 do not publish bare major tags.

### FIPS dev startup

The `-fips-dev` container starts as root and includes `apt`. When started with `zkServer.sh`, the entrypoint changes
ownership of the data, transaction log, and log directories to `zookeeper` (UID 65532), then runs the server as that
user through `gosu`. Runtime variants still start directly as `nonroot` (UID 65532).

### Configure ZooKeeper FIPS variants

FIPS variants run ZooKeeper on a Temurin JRE configured with the Bouncy Castle FIPS providers. `BCFIPS` is the first
Java security provider and TLS uses `BCJSSE`; the JDK's `SUN` provider stays listed after them. The OS-level OpenSSL
FIPS provider is also installed and active. The following differences apply to FIPS variants:

- `JDK_JAVA_OPTIONS` turns on Bouncy Castle approved-only mode, sets the BCFKS trust store
  (`/usr/lib/bouncycastle/cacerts.bcfks`), and sets `-Dio.netty.handler.ssl.noOpenSsl=true` and
  `-Dzookeeper.fips-mode=true`. ZooKeeper 3.9 and later already default to FIPS mode; on 3.8 the setting also makes TLS
  clients verify the server host name with standard HTTPS endpoint identification. The Bouncy Castle jars reach
  `zkServer.sh` and `zkCli.sh` through the image's `CLASSPATH`. The image's Java security file includes the Temurin FIPS
  profile and disables the JDK's `DIGEST-MD5` and `GSSAPI` SASL mechanisms. If you set `JDK_JAVA_OPTIONS`,
  `JAVA_TOOL_OPTIONS`, or `CLASSPATH`, append your options to the image values instead of replacing them. For
  ZooKeeper's own JVM options, use `SERVER_JVMFLAGS` and `CLIENT_JVMFLAGS`.
- Use suites supported by Bouncy Castle FIPS JSSE, such as `TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256` for TLS 1.2 with RSA
  certificates. ChaCha20-Poly1305 is refused on the secure client port, by `zkCli.sh`, during quorum TLS election and
  replication, and by the AdminServer HTTPS listener. For TLS-only quorum traffic, configure certificates on each peer,
  set `sslQuorum=true`, and leave `portUnification=false`. The AdminServer still uses HTTP unless HTTPS is configured.
- `ssl.sslProvider=OPENSSL` (Netty's OpenSSL engine, backed by the BoringSSL that netty-tcnative bundles) is not
  supported. The server and `zkCli.sh` fail with
  `OpenSSL was explicit disabled with -Dio.netty.handler.ssl.noOpenSsl=true`. Keep the default `JDK` provider. ZooKeeper
  3.8 has no `ssl.sslProvider` setting and always uses the JDK provider.
- Use PEM or BCFKS key stores and trust stores. A PKCS#12 key store created with `openssl pkcs12 -export` fails to load
  with `failed to decrypt safe contents entry`.

#### Migrate `digest` ACLs

FIPS runtime and dev variants use SHA-256 by default for ZooKeeper's plain `digest` ACL scheme (`addauth digest`), which
is separate from SASL `DIGEST-MD5`. The JVM rejects MD5 and MD2 even if you select them through
`zookeeper.DigestAuthenticationProvider.digestAlg`; ZooKeeper refuses to start with either setting.

Existing ACL IDs and `superDigest` values generated with another algorithm do not match SHA-256 identities. Before
switching, plan to regenerate them for SHA-256 or migrate the ACLs to another supported scheme, such as `x509` with TLS
client certificates. Use the same digest algorithm on all peers, and use TLS when sending `digest` credentials. Ordinary
image tags retain their existing defaults.

#### Migrate SASL authentication

The FIPS runtime and dev variants disable SASL `DIGEST-MD5` and Kerberos (`GSSAPI`) for client connections and quorum
peers on ZooKeeper 3.8, 3.9, and 3.10. They reject JAAS contexts that use `Krb5LoginModule` before Kerberos login or
ticket acquisition. Use ordinary tags if you need either SASL mechanism. Before switching to a FIPS tag, migrate client
authentication and ACLs to TLS client certificates (`x509`) and use mutual TLS between quorum peers. Then remove the
corresponding JAAS configuration and SASL requirements. Do not override the image's Java security policy.

### Image variants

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

### Migrate to a Docker Hardened Image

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
   install additional packages in the Dockerfile. Inspect the image variants to identify which packages are already
   installed.

   Only images tagged as `dev` typically have package managers. You should use a multi-stage Dockerfile to install the
   packages. Use the `dev` image in the build stage that uses a package manager. Then, if needed, copy any necessary
   artifacts to the runtime stage.

   For Alpine-based images, you can use `apk` to install packages. For Debian-based images, you can use `apt-get` to
   install packages.

### Troubleshooting migration

The following are common issues that you may encounter during migration.

#### General debugging

The hardened images intended for runtime don't contain a shell nor any tools for debugging. The recommended method for
debugging applications built with Docker Hardened Images is to use
[Docker Debug](https://docs.docker.com/reference/cli/docker/debug/) to attach to these containers. Docker Debug provides
a shell, common debugging tools, and lets you install other tools in an ephemeral, writable layer that only exists
during the debugging session.

#### Permissions

By default image variants intended for runtime, run as the nonroot user. Ensure that necessary files and directories are
accessible to the nonroot user. You may need to copy files to different directories or change permissions so your
application running as the nonroot user can access them.

#### Privileged ports

Non-dev hardened images run as a nonroot user by default. As a result, applications in these images can't bind to
privileged ports (below 1024) when running in Kubernetes or in Docker Engine versions older than 20.10. To avoid issues,
configure your application to listen on port 1025 or higher inside the container, even if you map it to a lower port on
the host. For example, `docker run -p 80:8080 my-image` will work because the port inside the container is 8080, and
`docker run -p 80:81 my-image` won't work because the port inside the container is 81.

#### No shell

By default, image variants intended for runtime don't contain a shell. Use `dev` images in build stages to run shell
commands and then copy any necessary artifacts into the runtime stage. In addition, use Docker Debug to debug containers
with no shell.

#### Entry point

Docker Hardened Images may have different entry points than images such as Docker Official Images. Use `docker inspect`
to inspect entry points for Docker Hardened Images and update your Dockerfile if necessary.
