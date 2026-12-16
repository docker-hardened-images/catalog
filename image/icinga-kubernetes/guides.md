## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/icinga-kubernetes:0`
- Mirrored image: `<your-namespace>/dhi-icinga-kubernetes:0`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Choose a tag

The tags `0`, `0.5`, and `0.5.0` are based on Debian 13. Add `-alpine` for the Alpine 3.24 based image, for example
`0.5-alpine`. Add `-dev`, `-fips`, or `-fips-dev` for the other variants, for example `0.5-fips` or `0.5-alpine-fips`.

The `0` tag moves to new 0.x minor releases. Pin `0.5` if you want to schedule minor upgrades yourself. Starting with
0.5, the daemon applies pending database migrations at startup rather than dropping and reimporting the whole schema.

Before upgrading an existing installation, stop every daemon instance that shares the database, then back up the
database. Start one upgraded instance and wait for its schema migration to finish before starting the others. On MySQL
or MariaDB, the 0.5.0 migration records `v0.5.0` with `success` set to `y` in `kubernetes_schema` when it finishes. See
the
[upstream upgrade procedure](https://github.com/Icinga/icinga-kubernetes/blob/v0.5.0/doc/02-Installation.md#upgrading-an-existing-installation).

Upgrade Icinga for Kubernetes Web to a version that supports the new schema. If you need to roll back, restore the
pre-upgrade backup before starting 0.4: it drops tables when the schema version differs.

## Start an Icinga for Kubernetes image

Icinga for Kubernetes is a background daemon and listens on no port. It reads the Kubernetes API with get, list, and
watch permissions on all resources, and writes what it finds into a MySQL, MariaDB, or PostgreSQL database, where
[Icinga for Kubernetes Web](https://icinga.com/docs/icinga-kubernetes-web/latest/) reads it. On first start, the daemon
imports its schema into the empty database.

The examples below use MariaDB. To use PostgreSQL, use version 18 or later built with ICU support, create the database
with UTF-8 encoding, and set `database.type` to `pgsql`. See the
[upstream PostgreSQL setup](https://github.com/Icinga/icinga-kubernetes/blob/v0.5.0/doc/02-Installation.md#setting-up-a-postgresql-database).

The daemon reads its configuration from `/config.yml` and from `ICINGA_FOR_KUBERNETES_*` environment variables, as with
the upstream image. For every option, see the
[Icinga for Kubernetes configuration documentation](https://icinga.com/docs/icinga-kubernetes/latest/doc/03-Configuration/).

```bash
docker run --rm dhi.io/icinga-kubernetes:0 --version
```

The first line reports the version, for example `Icinga for Kubernetes version: 0.5.0`.

### Run with Docker outside the cluster

Start a MariaDB server and create the database and user:

```bash
docker network create icinga

docker run -d --name mariadb-icinga --network icinga \
  -e MARIADB_ROOT_PASSWORD=root-secret \
  dhi.io/mariadb:11.8
```

Wait until `docker logs mariadb-icinga` shows `port: 3306`, which MariaDB prints once it accepts connections, then run:

```bash
docker exec mariadb-icinga mariadb -uroot -proot-secret -e "
  CREATE DATABASE kubernetes;
  CREATE USER 'kubernetes'@'%' IDENTIFIED BY 'CHANGEME';
  GRANT ALL ON kubernetes.* TO 'kubernetes'@'%';"
```

Write the configuration file, created readable only by you because it holds the database password:

```bash
install -m 0600 /dev/null config.yml
cat > config.yml <<'EOF'
database:
  host: mariadb-icinga
  database: kubernetes
  user: kubernetes
  password: CHANGEME
EOF
```

Icinga for Kubernetes needs a kubeconfig for a user with get, list, and watch permissions on all resources. The runtime
image runs as UID 65532, so the mounted kubeconfig and `config.yml` must be readable by that UID. Mounting a `0600` file
owned by you stops the daemon with a `permission denied` error. Copy the kubeconfig, again readable only by you, then
give group 65532 read access to both files without exposing them to other local users:

```bash
install -m 0600 "$HOME/.kube/config" kubeconfig
sudo chgrp 65532 config.yml kubeconfig
chmod 0640 config.yml kubeconfig
```

Start Icinga for Kubernetes:

```bash
docker run -d --name icinga-kubernetes --network icinga \
  -v "$PWD/config.yml:/config.yml:ro" \
  -v "$PWD/kubeconfig:/.kube/config:ro" \
  -e KUBECONFIG=/.kube/config \
  dhi.io/icinga-kubernetes:0
```

Set `KUBECONFIG` when you mount the kubeconfig at `/.kube/config`, as the upstream documentation does: without it,
neither this image nor the upstream image reads that path. After connecting to the database, the daemon reports
`No configuration provided` if it finds no kubeconfig and is not running inside a cluster. Without `KUBECONFIG` or
`--kubeconfig`, both images read `/var/empty/.kube/config`, so a deployment that mounts the kubeconfig there keeps its
mount path. The file must still be readable by UID 65532: a `0600` kubeconfig owned by upstream's UID 1001 stops the
daemon with `permission denied`, so give it group 65532 and mode `0640` as shown above. The API server address in the
kubeconfig must be reachable from the container.

`docker logs icinga-kubernetes` shows the connection and schema import on first start:

```text
Starting Icinga for Kubernetes
Connecting to database
Using Kubernetes API server
Importing initial database schema
```

Without a Prometheus server, the log may also show `Cannot auto-detect prometheus`. The daemon keeps running and skips
the metrics sync; to enable it, set `url` in the `prometheus` section of `config.yml`.

Check that the schema was imported and the namespaces were synchronized:

```bash
docker exec mariadb-icinga mariadb -uroot -proot-secret kubernetes \
  -e 'SELECT version, success FROM kubernetes_schema; SELECT name FROM namespace;'
```

The output lists schema version `v0.5.0` with `success` set to `y`, and the namespaces of your cluster, such as
`default` and `kube-system`.

### Environment variables

Environment variables override the settings in `config.yml`. These are the ones a minimal setup needs:

| Variable                                  | Description                                                           | Default         | Required |
| ----------------------------------------- | --------------------------------------------------------------------- | --------------- | -------- |
| `KUBECONFIG`                              | Path of the kubeconfig in the container. Not needed inside a cluster. | None            | No       |
| `ICINGA_FOR_KUBERNETES_DATABASE_HOST`     | MySQL or MariaDB host.                                                | None            | Yes      |
| `ICINGA_FOR_KUBERNETES_DATABASE_PORT`     | Database port.                                                        | `3306`          | No       |
| `ICINGA_FOR_KUBERNETES_DATABASE_DATABASE` | Database name.                                                        | None            | Yes      |
| `ICINGA_FOR_KUBERNETES_DATABASE_USER`     | Database user.                                                        | None            | Yes      |
| `ICINGA_FOR_KUBERNETES_DATABASE_PASSWORD` | Database password.                                                    | None            | No       |
| `ICINGA_FOR_KUBERNETES_DATABASE_TLS`      | Set to `true` to connect to the database over TLS.                    | `false`         | No       |
| `ICINGA_FOR_KUBERNETES_DATABASE_CA`       | Path of the CA certificate that verifies the database server.         | System CA store | No       |
| `ICINGA_FOR_KUBERNETES_CLUSTER_NAME`      | Name of the cluster shown in Icinga for Kubernetes Web.               | None            | No       |

To configure the daemon without `config.yml`, replace the container from the previous section:

```bash
docker stop icinga-kubernetes
docker rm icinga-kubernetes
docker run -d --name icinga-kubernetes --network icinga \
  -v "$PWD/kubeconfig:/.kube/config:ro" \
  -e KUBECONFIG=/.kube/config \
  -e ICINGA_FOR_KUBERNETES_DATABASE_HOST=mariadb-icinga \
  -e ICINGA_FOR_KUBERNETES_DATABASE_DATABASE=kubernetes \
  -e ICINGA_FOR_KUBERNETES_DATABASE_USER=kubernetes \
  -e ICINGA_FOR_KUBERNETES_DATABASE_PASSWORD=CHANGEME \
  -e ICINGA_FOR_KUBERNETES_CLUSTER_NAME=docker-example \
  dhi.io/icinga-kubernetes:0
```

The daemon keeps the existing schema, and `SELECT name FROM cluster` in the database returns `docker-example`.

## Common Icinga for Kubernetes use cases

### Run inside the Kubernetes cluster

Upstream's primary deployment runs the daemon in the cluster it monitors, with a service account. This manifest follows
the upstream
[sample configuration](https://github.com/Icinga/icinga-kubernetes/blob/v0.5.0/icinga-kubernetes.example.yml) with the
image changed to `dhi.io/icinga-kubernetes:0`. It reads the database password from a secret instead of the ConfigMap.
The ConfigMap expects a MySQL or MariaDB server that is reachable as `mysql` from the `icinga` namespace and has the
`kubernetes` database and user; change `host` and the credentials for your database.

Set `DHI_USERNAME` and `DHI_TOKEN` to your Docker Hub username and an access token, then create the namespace, a pull
secret for `dhi.io`, and the database password secret:

```bash
kubectl create namespace icinga
kubectl -n icinga create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io --docker-username="$DHI_USERNAME" --docker-password="$DHI_TOKEN"
kubectl -n icinga create secret generic icinga-for-kubernetes-db --from-literal=password=CHANGEME
```

Save the following as `icinga-kubernetes.yaml`:

```yaml
apiVersion: v1
kind: ServiceAccount
metadata:
  name: icinga-for-kubernetes
  namespace: icinga
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: icinga-for-kubernetes
rules:
  - apiGroups: ["*"]
    resources: ["*"]
    verbs: ["get", "list", "watch"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: icinga-for-kubernetes
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: icinga-for-kubernetes
subjects:
  - kind: ServiceAccount
    name: icinga-for-kubernetes
    namespace: icinga
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: icinga-for-kubernetes
  namespace: icinga
data:
  config.yml: |-
    database:
      host: mysql
      database: kubernetes
      user: kubernetes
---
apiVersion: v1
kind: Pod
metadata:
  name: icinga-for-kubernetes
  namespace: icinga
spec:
  serviceAccountName: icinga-for-kubernetes
  imagePullSecrets:
    - name: dhi-pull-secret
  securityContext:
    runAsNonRoot: true
    runAsUser: 65532
    runAsGroup: 65532
  containers:
    - name: icinga-for-kubernetes
      image: dhi.io/icinga-kubernetes:0
      env:
        - name: ICINGA_FOR_KUBERNETES_DATABASE_PASSWORD
          valueFrom:
            secretKeyRef:
              name: icinga-for-kubernetes-db
              key: password
      securityContext:
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities:
          drop: ["ALL"]
      volumeMounts:
        - name: config-volume
          mountPath: /config.yml
          subPath: config.yml
  volumes:
    - name: config-volume
      configMap:
        name: icinga-for-kubernetes
```

Apply it and follow the log:

```bash
kubectl apply -f icinga-kubernetes.yaml
kubectl -n icinga wait --for=condition=Ready pod/icinga-for-kubernetes --timeout=120s
kubectl -n icinga logs -f icinga-for-kubernetes
```

Inside the cluster, the daemon uses the service account and needs no kubeconfig. The log shows
`Using Kubernetes API server` with the address of the cluster's `kubernetes` service, for example
`https://10.43.0.1:443`, followed by `Importing initial database schema` on an empty database. The daemon writes no
files, so `readOnlyRootFilesystem: true` needs no extra volumes.

## Non-hardened images vs. Docker Hardened Images

The Docker Hardened Icinga for Kubernetes image differs from the upstream `icinga/icinga-kubernetes` image in the
following ways:

| Item       | Upstream `icinga/icinga-kubernetes:0.4.0`                                                              | Docker Hardened Image                                                                                                                                                                                                                                                                                                   |
| :--------- | :----------------------------------------------------------------------------------------------------- | :---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| User       | Runs as `icinga`, UID and GID 1001.                                                                    | Runtime variants run as `nonroot`, UID and GID 65532. Mounted kubeconfigs, configuration files, and certificates must be readable by UID 65532. Dev variants run as root.                                                                                                                                               |
| Kubeconfig | Without `KUBECONFIG` or `--kubeconfig`, the daemon reads `$HOME/.kube/config`, with home `/var/empty`. | Reads the same `/var/empty/.kube/config` in every variant: the home directory's `.kube` links to `/var/empty/.kube` (`/home/nonroot/.kube` in runtime variants, `/root/.kube` in dev variants). Neither image reads `/.kube/config` without `KUBECONFIG=/.kube/config`. Inside a cluster, both use the service account. |
| Binary     | `/icinga-kubernetes`, found through `PATH=/`.                                                          | `/usr/sbin/icinga-kubernetes`, found through the standard `PATH`. `/icinga-kubernetes` links to it, so commands and manifests that call `/icinga-kubernetes` still work.                                                                                                                                                |
| Shell      | No shell.                                                                                              | No shell in runtime variants. Dev variants add a shell, a package manager (`apk` or `apt`), and core utilities for debugging.                                                                                                                                                                                           |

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
