## How to use this image

- Public image: `dhi.io/openbao-snapshot-agent:<tag>`
- Mirrored image: `<your-namespace>/dhi-openbao-snapshot-agent:<tag>`

The examples use the public image. Run `docker login dhi.io` before pulling, or substitute your mirror's reference.

The Debian 13 runtime image is tagged `0`, and the Alpine 3.24 runtime image is tagged `0-alpine3.24`. Add `-dev`,
`-fips`, or `-fips-dev` for the other variants, for example `0-fips` or `0-alpine3.24-dev`. Upstream documentation is at
https://github.com/openbao/openbao-snapshot-agent.

### What's included in this OpenBao Snapshot Agent image

This Docker Hardened OpenBao Snapshot Agent image includes:

- `bao-snapshot.sh` — the job that the image runs by default, at `/bao-snapshot.sh`. It logs in to OpenBao, saves a raft
  snapshot, uploads it to S3, and, if `S3_EXPIRE_DAYS` is set, deletes older objects directly under `S3_URI`.
- `bao` — the OpenBao CLI that the job uses to log in, read S3 credentials from KV, and save the snapshot.
- `s3cmd` — the S3 client that the job uses to upload, list, and delete snapshots.

## Start an OpenBao Snapshot Agent image

The image has no entrypoint, and its command is `/bao-snapshot.sh`. Each run is a one-shot job that does the following
and then exits:

1. Reads a JWT from `TOKEN_PATH` and logs in with `bao write auth/$BAO_AUTH_PATH/login role=$BAO_ROLE jwt=...`.
1. If `BAO_SECRET_PATH` is set, reads `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` from that KV secret.
1. Saves a raft snapshot to `/bao-snapshots/bao_<YYYY-MM-DD-HHMM>.snapshot`.
1. Uploads everything in `/bao-snapshots/` to `S3_URI`.
1. If `S3_EXPIRE_DAYS` is set, deletes objects directly under `S3_URI` that are older than that many days. See
   [Delete old snapshots](#delete-old-snapshots) for the prefix this needs.

The job exits non-zero when any step fails. OpenBao must use integrated (raft) storage.

### Prepare OpenBao

The job needs an OpenBao role that can read the raft snapshot endpoint and, if you use `BAO_SECRET_PATH`, the S3
credentials secret. The following commands use a JWT auth method and a KV version 2 secrets engine at `secret/`. Run
them with an admin token against your OpenBao server. Save this policy as `snapshot-policy.hcl`:

```hcl
path "sys/storage/raft/snapshot" {
  capabilities = ["read"]
}
path "secret/data/s3" {
  capabilities = ["read"]
}
```

Then create the policy, the secret, and a JWT role. First export `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` with
your S3 credentials, and `JWT_AUDIENCE` with the `aud` claim that your JWTs carry. `jwt.pub` is the public key that
verifies your JWTs.

```bash
bao policy write snapshot snapshot-policy.hcl
bao secrets enable -path=secret kv-v2
bao kv put secret/s3 AWS_ACCESS_KEY_ID="$AWS_ACCESS_KEY_ID" AWS_SECRET_ACCESS_KEY="$AWS_SECRET_ACCESS_KEY"
bao auth enable jwt
bao write auth/jwt/config jwt_validation_pubkeys=@jwt.pub
bao write auth/jwt/role/snapshot role_type=jwt bound_audiences="$JWT_AUDIENCE" \
  user_claim=sub token_policies=snapshot token_ttl=10m
```

For Kubernetes auth, see [Run as a Kubernetes CronJob](#run-as-a-kubernetes-cronjob).

### Basic usage

Save a JWT that the role accepts as `jwt` in the current directory, and run the job. The runtime image runs as UID
65532, so the file must be readable by that user.

```bash
docker run --rm \
  -v "$PWD/jwt":/run/secrets/openbao-jwt:ro \
  -e TOKEN_PATH=/run/secrets/openbao-jwt \
  -e BAO_ADDR=https://openbao.example.com:8200 \
  -e BAO_AUTH_PATH=jwt \
  -e BAO_ROLE=snapshot \
  -e BAO_SECRET_PATH=secret/s3 \
  -e S3_HOST=s3.example.com \
  -e S3_BUCKET=s3.example.com \
  -e S3_URI=s3://snapshots/ \
  dhi.io/openbao-snapshot-agent:<tag>
```

A successful run prints the following:

```text
Using OpenBao auth path: jwt
Fetching S3 credentials from OpenBao: secret/s3
upload: '/bao-snapshots/bao_2026-12-09-2301.snapshot' -> 's3://snapshots/bao_2026-12-09-2301.snapshot' (25113 bytes in 0.1 seconds, 252.77 KB/s) [1 of 1]
```

The snapshot name has minute precision, so a second run in the same minute replaces the object.

### Environment variables

The job reads these variables. The image sets none of them. For an endpoint with path-style URLs, set `S3_BUCKET` to the
value of `S3_HOST`, as in the examples. For other values, see the [s3cmd usage](https://s3tools.org/usage) page.

| Variable                | Description                                                            | Default                                               | Required |
| ----------------------- | ---------------------------------------------------------------------- | ----------------------------------------------------- | -------- |
| `BAO_ADDR`              | OpenBao server address.                                                | None                                                  | Yes      |
| `BAO_AUTH_PATH`         | Mount path of the JWT or Kubernetes auth method, for example `jwt`.    | None                                                  | Yes      |
| `BAO_ROLE`              | Role to log in with.                                                   | None                                                  | Yes      |
| `TOKEN_PATH`            | File that holds the JWT.                                               | `/var/run/secrets/kubernetes.io/serviceaccount/token` | No       |
| `BAO_SECRET_PATH`       | KV secret with `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` fields. | None                                                  | No       |
| `AWS_ACCESS_KEY_ID`     | S3 access key, when `BAO_SECRET_PATH` is not set.                      | None                                                  | No       |
| `AWS_SECRET_ACCESS_KEY` | S3 secret key, when `BAO_SECRET_PATH` is not set.                      | None                                                  | No       |
| `BAO_CACERT`            | CA certificate file that verifies the OpenBao server.                  | None                                                  | No       |
| `S3_URI`                | Destination, for example `s3://snapshots/`.                            | None                                                  | Yes      |
| `S3_HOST`               | S3 endpoint, passed to s3cmd as `--host`.                              | None                                                  | Yes      |
| `S3_BUCKET`             | Passed to s3cmd as `--host-bucket`.                                    | None                                                  | Yes      |
| `S3CMD_EXTRA_FLAG`      | Additional s3cmd flags, for example `--ca-certs=/certs/ca.crt`.        | None                                                  | No       |
| `S3_EXPIRE_DAYS`        | Delete objects directly under `S3_URI` older than this many days.      | None                                                  | No       |

Unless both web identity variables, `AWS_ROLE_ARN` and `AWS_WEB_IDENTITY_TOKEN_FILE`, are set, the job needs static S3
credentials from `BAO_SECRET_PATH` or the `AWS_*` variables. Without them, it logs in, prints
`error: variable AWS_ACCESS_KEY_ID is empty` (or `AWS_SECRET_ACCESS_KEY`), and exits with status 1 before it takes a
snapshot.

Setting both, as with Amazon EKS IAM roles for service accounts, only skips that check: s3cmd still uses any static keys
it finds, and asks AWS STS for temporary credentials only when there are none. To switch to web identity, remove every
static key source: `BAO_SECRET_PATH`; `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` and the older `AWS_ACCESS_KEY` and
`AWS_SECRET_KEY`; `access_key` and `secret_key` in any s3cmd configuration file; and `--access_key` or `--secret_key` in
`S3CMD_EXTRA_FLAG`. Also unset `AWS_CREDENTIAL_FILE` and `AWS_PROFILE`: when they lead s3cmd to an AWS credentials file,
s3cmd 2.4.0 exits with status 1 and `AttributeError: 'ConfigParser' object has no attribute 'readfp'`, as upstream's
image does. If STS returns no credentials, s3cmd prints `ERROR: Configuration file not available.` and the job exits
with status 78.

## Common OpenBao Snapshot Agent use cases

### Pass S3 credentials as environment variables

Omit `BAO_SECRET_PATH` and pass the credentials directly. The role then needs only the `sys/storage/raft/snapshot` path.
Export `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` in your shell first; `-e` without a value passes them through
without putting the keys on the command line.

```bash
docker run --rm \
  -v "$PWD/jwt":/run/secrets/openbao-jwt:ro \
  -e TOKEN_PATH=/run/secrets/openbao-jwt \
  -e BAO_ADDR=https://openbao.example.com:8200 \
  -e BAO_AUTH_PATH=jwt \
  -e BAO_ROLE=snapshot \
  -e AWS_ACCESS_KEY_ID \
  -e AWS_SECRET_ACCESS_KEY \
  -e S3_HOST=s3.example.com \
  -e S3_BUCKET=s3.example.com \
  -e S3_URI=s3://snapshots/ \
  dhi.io/openbao-snapshot-agent:<tag>
```

### Delete old snapshots

Add `-e S3_EXPIRE_DAYS=7` to delete objects older than seven days after each upload. The job lists `S3_URI` without
recursing and deletes every object directly under it that is older than the limit, not only snapshots. Each deletion
prints a line such as `delete: 's3://snapshots/bao_2026-12-09-2301.snapshot'`.

Give the snapshots a bucket or prefix of their own, with no nested prefixes under it. The listing shows a nested prefix
as a `DIR` row, which the job cannot parse: after the upload it prints
`date: invalid date 'DIR s3://snapshots/nested/'`, exits with status 1, and deletes nothing.

### Trust a private CA

If OpenBao or the S3 endpoint uses a certificate from a private CA, mount the CA certificate and pass it to both
clients: `BAO_CACERT` for `bao`, and `--ca-certs` in `S3CMD_EXTRA_FLAG` for s3cmd.

```bash
docker run --rm \
  -v "$PWD/jwt":/run/secrets/openbao-jwt:ro \
  -v "$PWD/ca.crt":/certs/ca.crt:ro \
  -e TOKEN_PATH=/run/secrets/openbao-jwt \
  -e BAO_ADDR=https://openbao.example.com:8200 \
  -e BAO_CACERT=/certs/ca.crt \
  -e BAO_AUTH_PATH=jwt \
  -e BAO_ROLE=snapshot \
  -e BAO_SECRET_PATH=secret/s3 \
  -e S3_HOST=s3.example.com:8443 \
  -e S3_BUCKET=s3.example.com:8443 \
  -e S3_URI=s3://snapshots/ \
  -e S3CMD_EXTRA_FLAG=--ca-certs=/certs/ca.crt \
  dhi.io/openbao-snapshot-agent:<tag>
```

Without `BAO_CACERT`, the login fails with `x509: certificate signed by unknown authority`. Without `--ca-certs`, s3cmd
retries the upload and fails with `certificate verify failed: unable to get local issuer certificate`.

### Run as a Kubernetes CronJob

The [upstream Kubernetes setup](https://github.com/openbao/openbao-snapshot-agent/blob/v0.5.0/docs/k8s-configuration.md)
binds the OpenBao `bao-snapshot` role to the `bao-snapshot` ServiceAccount in the `bao-snapshot` namespace. If you
deploy in a different namespace, update `bound_service_account_namespaces` on that role to match.

Run `kubectl create namespace bao-snapshot`, then create a secret named `dhi-pull-secret` in that namespace using
[DHI registry credentials for Kubernetes](https://docs.docker.com/dhi/how-to/use/#use-with-kubernetes). The
ServiceAccount below references it via `imagePullSecrets`. Save the manifest as `bao-snapshot-cronjob.yaml` and deploy
both resources with `kubectl apply -n bao-snapshot -f bao-snapshot-cronjob.yaml`.

```yaml
apiVersion: v1
kind: ServiceAccount
metadata:
  name: bao-snapshot
imagePullSecrets:
  - name: dhi-pull-secret
---
apiVersion: batch/v1
kind: CronJob
metadata:
  name: bao-snapshot
spec:
  schedule: "0 * * * *"
  jobTemplate:
    spec:
      template:
        spec:
          restartPolicy: Never
          serviceAccountName: bao-snapshot
          automountServiceAccountToken: true
          securityContext:
            runAsNonRoot: true
            runAsUser: 65532
            runAsGroup: 65532
            seccompProfile:
              type: RuntimeDefault
          containers:
            - name: bao-snapshot
              image: dhi.io/openbao-snapshot-agent:0
              env:
                - name: BAO_ADDR
                  value: https://openbao.example.com:8200
                - name: BAO_AUTH_PATH
                  value: kubernetes
                - name: BAO_ROLE
                  value: bao-snapshot
                - name: BAO_SECRET_PATH
                  value: secret/s3
                - name: S3_HOST
                  value: s3.example.com
                - name: S3_BUCKET
                  value: s3.example.com
                - name: S3_URI
                  value: s3://snapshots/
              securityContext:
                allowPrivilegeEscalation: false
                readOnlyRootFilesystem: true
                capabilities:
                  drop: ["ALL"]
              volumeMounts:
                - name: snapshot-dir
                  mountPath: /bao-snapshots
          volumes:
            - name: snapshot-dir
              emptyDir: {}
```

The job reads the mounted service account token from the default `TOKEN_PATH`. The `emptyDir` keeps `/bao-snapshots`
writable by UID 65532 with a read-only root filesystem.

## Non-hardened images vs. Docker Hardened Images

The image keeps upstream's command, working directory, script, and job variables. Both `s3cmd` and `bao` stay on `PATH`
and at `/usr/bin/s3cmd` and `/usr/local/bin/bao`, respectively.

| Item             | `openbao/openbao-snapshot-agent` | `dhi.io/openbao-snapshot-agent`                                     |
| ---------------- | -------------------------------- | ------------------------------------------------------------------- |
| User             | root                             | UID 65532 (`nonroot`) on runtime and FIPS tags, root on `-dev` tags |
| `/bao-snapshots` | Not in the image                 | Exists and is owned by UID 65532, so the job runs without a volume  |
| Shell            | BusyBox `sh`                     | Runtime tags: `dash` on Debian 13, BusyBox `sh` on Alpine 3.24      |
| Package manager  | `apk`                            | Only in `-dev` tags                                                 |
| Base             | Alpine 3.24                      | Debian 13 or Alpine 3.24                                            |

- **Non-root user:** files that you mount, such as the JWT and CA certificate, must be readable by UID 65532. A JWT file
  with mode `0600` owned by another user fails with `Permission denied`. In Kubernetes, set `runAsUser: 65532` rather
  than reusing a security context written for upstream's root user.
- **s3cmd configuration file:** s3cmd reads `$HOME/.s3cfg` by default. Upstream runs as root with `HOME=/root`, but the
  runtime and FIPS tags run with `HOME=/home/nonroot`, so a file mounted at `/root/.s3cfg` is not read. Mount it at
  `/home/nonroot/.s3cfg`, readable by UID 65532, or name it explicitly, for example
  `-e S3CMD_EXTRA_FLAG=--config=/config/s3cfg`. The `-dev` tags run as root and read `/root/.s3cfg`. Keys in the file do
  not satisfy the job's credential check; see [Environment variables](#environment-variables).
- **Shell:** unlike most Docker Hardened runtime images, the runtime tags include a minimal shell, because the job is a
  shell script.
- **Environment:** the Debian 13 tags and all FIPS tags set `SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt`, and the
  FIPS tags also set `OPENSSL_CONF` and `OPENSSL_MODULES`. Upstream sets only `PATH`.
- **Standby nodes:** if a snapshot fails through a standby endpoint, point `BAO_ADDR` directly at the active node.
  OpenBao 2.7.3 includes the [upstream fix for snapshot redirects](https://github.com/openbao/openbao/pull/4337); the
  image tests cover single-node snapshots, not standby redirects.

## FIPS variants

- The `-fips` and `-fips-dev` tags build `bao` with the Go FIPS 140-3 module (`GOFIPS140=v1.0.0`), with `fips140=on` as
  the default runtime setting, so `bao` connections to OpenBao use the FIPS module.
- s3cmd runs on Python with the OpenSSL FIPS provider, so S3 TLS uses that provider. The image sets `OPENSSL_CONF` and
  `OPENSSL_MODULES` to load it.
- The job runs unchanged on the FIPS tags, including over TLS with a private CA as shown earlier.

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
