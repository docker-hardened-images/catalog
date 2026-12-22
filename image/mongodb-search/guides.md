## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/mongodb-search:<tag>`
- Mirrored image: `<your-namespace>/dhi-mongodb-search:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

This image runs `mongot`, the MongoDB Search server. mongot doesn't accept client connections. It syncs data from a
MongoDB replica set, builds search indexes, and answers the `$search` and `$vectorSearch` stages that mongod forwards to
it over gRPC. For configuration options and sizing, see the
[MongoDB Search documentation](https://www.mongodb.com/docs/search/self-managed/current/).

mongot listens on three ports:

- `27028`: gRPC. Point mongod's `mongotHost` and `searchIndexManagementHostAndPort` parameters here.
- `9946`: Prometheus metrics at `/metrics`.
- `8080`: health checks at `/health` and `/ready`.

The image starts mongot with upstream's sample configuration, `/mongot-on-prem/config.default.yml`. That file binds all
three ports to `localhost` and syncs from `localhost:27017`, so mongot can't be reached from other containers. Mount
your own configuration that binds to `0.0.0.0`, as in the following example.

## Start MongoDB Search with a MongoDB replica set

mongot needs MongoDB 8.3 or later, running as a replica set, and a user with the `searchCoordinator` role. The following
example also uses a keyfile. It runs mongod from `dhi.io/mongodb:8.3` and `mongosh` from `dhi.io/mongodb:8.3-dev`. Those
images are available for `linux/amd64` only; on an `arm64` host, run mongod and mongosh from another MongoDB 8.3 or
later image.

1. Create a network for mongod and mongot:

   ```bash
   docker network create mongot-net
   ```

1. Create the keyfile for mongod and the password file for mongot. Both programs reject files that the group or others
   can read, so each file has mode `0400` and belongs to the user that reads it: UID 999 for mongod and UID 65532 for
   mongot:

   ```bash
   docker run --rm \
     -v mongodb-keyfile:/keyfile \
     -v mongot-secrets:/secrets \
     --entrypoint bash \
     dhi.io/mongodb:8.3-dev -c '
       head -c 756 /dev/urandom | base64 -w0 > /keyfile/keyfile
       chown 999:999 /keyfile/keyfile && chmod 0400 /keyfile/keyfile
       printf %s mongotPassword > /secrets/passwordFile
       chown 65532:65532 /secrets/passwordFile && chmod 0400 /secrets/passwordFile'
   ```

   The password file must not end with a newline.

1. Start mongod as a replica set that sends search requests to the `mongot` container:

   ```bash
   docker run -d --name mongod --network mongot-net \
     -v mongodb-keyfile:/etc/mongodb-keyfile:ro \
     dhi.io/mongodb:8.3 \
     --replSet rs0 --bind_ip_all \
     --keyFile /etc/mongodb-keyfile/keyfile \
     --setParameter mongotHost=mongot:27028 \
     --setParameter searchIndexManagementHostAndPort=mongot:27028 \
     --setParameter useGrpcForSearch=true
   ```

1. Wait a few seconds for mongod to start. Then initiate the replica set and create two users: `admin` for your
   applications, and `mongotUser` with the `searchCoordinator` role for mongot. The command shares mongod's network
   namespace, so it connects through `localhost` and can create the first user without authenticating:

   ```bash
   docker run --rm --network container:mongod \
     --entrypoint mongosh dhi.io/mongodb:8.3-dev --quiet --eval '
       rs.initiate({ _id: "rs0", members: [{ _id: 0, host: "mongod:27017" }] });
       while (!db.hello().isWritablePrimary) { sleep(500); }
       const admin = db.getSiblingDB("admin");
       admin.createUser({ user: "admin", pwd: "adminPassword", roles: ["root"] });
       admin.auth("admin", "adminPassword");
       admin.createUser({ user: "mongotUser", pwd: "mongotPassword", roles: ["searchCoordinator"] });'
   ```

1. Write a mongot configuration that syncs from mongod and binds all three ports to `0.0.0.0`. mongot reads it as UID
   65532, so the file must be readable by others, as it is with the default `umask`:

   ```bash
   cat > mongot.yml <<'EOF'
   syncSource:
     replicaSet:
       hostAndPort: "mongod:27017"
       scramAuth:
         username: mongotUser
         authSource: admin
         passwordFile: /etc/mongot/secrets/passwordFile
         tls:
           enabled: false
   storage:
     dataPath: "/var/lib/mongot"
   server:
     grpc:
       address: "0.0.0.0:27028"
       tls:
         mode: "disabled"
   metrics:
     enabled: true
     address: "0.0.0.0:9946"
   healthCheck:
     address: "0.0.0.0:8080"
   logging:
     verbosity: INFO
   EOF
   ```

   This example leaves TLS off. Enable TLS on both connections across a network you don't control; see the
   [configuration reference](https://www.mongodb.com/docs/search/self-managed/current/configuration/reference/).

1. Start mongot. Mounting your file over `/mongot-on-prem/config.default.yml` keeps the image's entrypoint. The
   `mongot-data` volume holds the search indexes and mongot's server ID, so keep it when you replace the container. The
   health check and metrics endpoints have no authentication, so the command publishes them on `127.0.0.1` only:

   ```bash
   docker run -d --name mongot --network mongot-net \
     -p 127.0.0.1:8080:8080 -p 127.0.0.1:9946:9946 \
     -v "$(pwd)/mongot.yml:/mongot-on-prem/config.default.yml:ro" \
     -v mongot-secrets:/etc/mongot/secrets:ro \
     -v mongot-data:/var/lib/mongot \
     dhi.io/mongodb-search:1
   ```

1. Wait for mongot to report ready, then read its metrics:

   ```bash
   until curl -fs -o /dev/null http://localhost:8080/ready; do sleep 2; done
   curl -s http://localhost:9946/metrics | grep -m 3 '^mongot'
   ```

   `/health` and `/ready` return `{"status":"SERVING"}`; use them for liveness and readiness probes.

1. Insert documents, create a search index, wait until it can be queried, and run a `$search` query:

   ```bash
   docker run --rm --network mongot-net \
     --entrypoint mongosh dhi.io/mongodb:8.3-dev \
     "mongodb://admin:adminPassword@mongod:27017/demo?authSource=admin&replicaSet=rs0" \
     --quiet --eval '
       db.movies.insertMany([
         { title: "The Matrix", plot: "A hacker learns that reality is a simulation." },
         { title: "Inception", plot: "A thief steals secrets by entering dreams." },
         { title: "Up", plot: "An old man flies his house with balloons." }
       ]);
       db.movies.createSearchIndex("default", { mappings: { dynamic: true } });
       while (!db.movies.getSearchIndexes("default")[0].queryable) { sleep(1000); }
       printjson(db.movies.aggregate([
         { $search: { text: { query: "dreams", path: "plot" } } },
         { $project: { _id: 0, title: 1 } }
       ]).toArray());'
   ```

   The query returns the matching movie, `Inception`.

To remove everything that the example created:

```bash
docker rm -f mongot mongod
docker network rm mongot-net
docker volume rm mongodb-keyfile mongot-secrets mongot-data
```

### Pass options to mongot

The entrypoint is upstream's shell-form command,
`sh -c "/mongot-on-prem/mongot --config /mongot-on-prem/config.default.yml"`, which ignores arguments that you add to
`docker run`, as upstream does. To pass options, override the entrypoint with the mongot launcher:

```bash
docker run --rm --entrypoint /mongot-on-prem/mongot dhi.io/mongodb-search:1 --version
```

The launcher then needs `--config` with the configuration file, and takes JVM options with `--jvm-flags`, such as
`--jvm-flags "-Xms1g -Xmx1g"`.

### Run with a read-only root filesystem

mongot writes only to its data path and to `/tmp`, where it unpacks native libraries and loads them, so `/tmp` must
allow executables. Add `--read-only --tmpfs /tmp:exec` to the `docker run` command from step 6. With a `noexec` `/tmp`,
mongot exits with `UnsatisfiedLinkError: /tmp/jna<number>.tmp`, as upstream does, and Debian FIPS tags with
`EntropyProviderOperationException: JENT RNG failed`. A Kubernetes `emptyDir` volume allows executables.

## Common MongoDB Search use cases

### Run MongoDB Search with the MongoDB Kubernetes operator

The [MongoDB Controllers for Kubernetes operator](https://github.com/mongodb/mongodb-kubernetes) deploys mongot for each
`MongoDBSearch` resource with the image that the Helm values `search.repo`, `search.name`, and `search.version` name;
`spec.version` in the resource overrides the version.

- **Tags:** the operator refuses tags without a minor version, such as `1-compat`, with
  `MongoDBSearch version '1-compat' is not supported`. Use a tag such as `1.80-compat` or `1.80.0-compat`. The
  operator's default image, `quay.io/mongodb/mongodb-enterprise-search:1.70.1` in chart 1.16.0, is on the older 1.70
  line.
- **sed:** the operator's start script sets the server name in a copy of the configuration with `sed -i`. On Debian, use
  a `-compat` tag, or `-compat-fips` for FIPS: the runtime and FIPS tags don't include `sed`, so the pod log shows
  `sed: not found` and mongot starts without its server name. Alpine tags include `sed` through BusyBox.
- **Security context:** mongot runs with the operator's default pod security context, UID 2000 with `fsGroup` 2000. The
  operator also sets a read-only root filesystem and mounts an `emptyDir` at `/tmp`.

The following example deploys a three-member replica set and MongoDB Search in the `mongodb` namespace.

1. Create the namespace and a pull secret for `dhi.io`:

   ```bash
   kubectl create namespace mongodb
   kubectl -n mongodb create secret docker-registry dhi-pull-secret \
     --docker-server=dhi.io --docker-username=<username> --docker-password=<access-token>
   ```

1. Install the operator. `registry.imagePullSecrets` attaches the pull secret to the `mongodb-kubernetes-database-pods`
   service account that the mongot pods use:

   ```bash
   helm repo add mongodb https://mongodb.github.io/helm-charts
   helm install mongodb-kubernetes mongodb/mongodb-kubernetes \
     --namespace mongodb --version <version> \
     --set search.repo=dhi.io \
     --set search.name=mongodb-search \
     --set search.version=1.80-compat \
     --set registry.imagePullSecrets=dhi-pull-secret
   kubectl -n mongodb rollout status deployment/mongodb-kubernetes-operator --timeout=2m
   ```

1. Create the passwords and the replica set. mongot syncs as the `search-sync-source` user, whose password the
   `MongoDBSearch` resource reads from the `mdb-rs-search-sync-source-password` secret:

   ```bash
   kubectl -n mongodb create secret generic mdb-admin-password --from-literal=password=adminPassword
   kubectl -n mongodb create secret generic mdb-rs-search-sync-source-password --from-literal=password=syncPassword
   kubectl -n mongodb apply -f - <<'EOF'
   apiVersion: mongodbcommunity.mongodb.com/v1
   kind: MongoDBCommunity
   metadata:
     name: mdb-rs
   spec:
     version: 8.3.13
     type: ReplicaSet
     members: 3
     security:
       authentication:
         modes:
           - SCRAM
     users:
       - name: mdb-admin
         db: admin
         passwordSecretRef:
           name: mdb-admin-password
         scramCredentialsSecretName: mdb-admin
         roles:
           - name: root
             db: admin
       - name: search-sync-source
         db: admin
         passwordSecretRef:
           name: mdb-rs-search-sync-source-password
         scramCredentialsSecretName: mdb-rs-search-sync-source
         roles:
           - name: searchCoordinator
             db: admin
   EOF
   kubectl -n mongodb wait --for=jsonpath='{.status.phase}'=Running mdbc/mdb-rs --timeout=10m
   ```

1. Create the `MongoDBSearch` resource, named like the `MongoDBCommunity` resource it syncs from. The operator then
   restarts the replica set members with the search parameters, so wait for both resources to reach `Running`:

   ```bash
   kubectl -n mongodb apply -f - <<'EOF'
   apiVersion: mongodb.com/v1
   kind: MongoDBSearch
   metadata:
     name: mdb-rs
   spec:
     clusters:
       - resourceRequirements:
           requests:
             cpu: "1"
             memory: 2Gi
   EOF
   kubectl -n mongodb wait --for=jsonpath='{.status.phase}'=Running mdbs/mdb-rs --timeout=10m
   kubectl -n mongodb wait --for=jsonpath='{.status.phase}'=Running mdbc/mdb-rs --timeout=10m
   ```

1. Run the search query using `mongosh` in the first replica set pod. This step requires permission to exec into that
   pod.

   ```bash
   kubectl -n mongodb exec mdb-rs-0 -c mongod -- mongosh \
     "mongodb://mdb-admin:adminPassword@mdb-rs-0.mdb-rs-svc.mongodb.svc.cluster.local:27017/demo?authSource=admin&replicaSet=mdb-rs" \
     --quiet --eval '
       db.movies.insertMany([
         { title: "The Matrix", plot: "A hacker learns that reality is a simulation." },
         { title: "Inception", plot: "A thief steals secrets by entering dreams." }
       ]);
       db.movies.createSearchIndex("default", { mappings: { dynamic: true } });
       while (!db.movies.getSearchIndexes("default")[0].queryable) { sleep(1000); }
       printjson(db.movies.aggregate([
         { $search: { text: { query: "dreams", path: "plot" } } },
         { $project: { _id: 0, title: 1 } }
       ]).toArray());'
   ```

   The query returns `Inception`.

## Non-hardened images vs. Docker Hardened Images

- **User:** The image runs as the nonroot user, UID 65532. The upstream image runs as root.

- **Secret files:** mongot reads a secret file, such as the password file, only when its owner alone can read it (mode
  `0400` or `0600`). Upstream runs as root, so a mode `0400` host file works there whoever owns it. Here the file must
  belong to UID 65532, or you run the container with `--user` set to its owner and mount a data directory that this user
  can write. Otherwise mongot exits with `AccessDeniedException: /etc/mongot/secrets/passwordFile`, and a file that the
  group or others can read fails with `permissions are too permissive (must only be readable by owner)`.

- **Existing data:** Index data that the upstream image wrote belongs to root, and mongot exits with an
  `AccessDeniedException` under its data path. Change the owner once before you reuse the volume, for example with the
  dev variant:

  ```bash
  docker run --rm \
    -v mongot-data:/var/lib/mongot \
    --entrypoint chown dhi.io/mongodb-search:1-dev -R 65532:65532 /var/lib/mongot
  ```

- **Data directories:** The `/var/lib/mongot` and `/data/mongot` data directories belong to UID 65532. A host directory
  that you mount there must be writable by UID 65532, or mongot exits with
  `AccessDeniedException: /var/lib/mongot/serverId.txt`.

- **Environment:** Debian tags set `JDK_JAVA_OPTIONS` to the library path from which Java loads `libudev`. Pass extra
  JVM options with `--jvm-flags` instead of replacing `JDK_JAVA_OPTIONS`.

- **Java runtime:** mongot runs on the Eclipse Temurin 21 JRE at `/usr/lib/jvm/temurin-21` instead of upstream's bundled
  JDK. The JRE includes `java`, `jfr`, and `keytool`, but not JDK tools such as `jcmd`, `jstack`, or `jmap`.

- **Removed files:** The image doesn't include upstream's `/async-profiler` directory or the sample keyfile at
  `/data/keyfile`. Create your own keyfile, as in the example above.

- **Shell and tools:** Runtime variants include `sh` and `bash` for the shell-form entrypoint and mongot's launcher
  scripts, with basic file tools: dash and coreutils on Debian, BusyBox and coreutils on Alpine. They don't include
  `curl` or a package manager, and the Debian runtime and FIPS tags don't include `sed`.

- **FIPS variants:** FIPS variants set environment variables, such as `JDK_JAVA_OPTIONS` and `OPENSSL_CONF`, for the
  Bouncy Castle FIPS provider in approved-only mode and the OpenSSL FIPS provider; keep them when you change the
  environment. mongot's TLS to MongoDB runs on the OpenSSL FIPS provider on `amd64` and on Bouncy Castle FIPS on
  `arm64`. The gRPC server's `certificateKeyFile` and a `tlsCertificateKeyFile` for x509 authentication work as on the
  other variants.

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
