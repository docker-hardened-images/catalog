## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/prow-initupload:<tag>`
- Mirrored image: `<your-namespace>/dhi-prow-initupload:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

Initupload is the Prow pod utility that records the start of a job. When Prow decorates a job, it adds an init container
named `initupload` that runs this image after `clonerefs` has cloned the job's repositories. Initupload reads the clone
records that `clonerefs` wrote to `/logs/clone.json` and uploads `started.json`, `clone-log.txt` and
`clone-records.json` to GCS or to S3-compatible storage. When a clone failed, it also uploads `build-log.txt` and a
`finished.json` with the result `FAILURE`, then exits with code 1, so Kubernetes never starts the job's test containers.
Configuration is documented upstream at https://docs.prow.k8s.io/docs/components/pod-utilities/initupload/. This image
is the hardened stand-in for `us-docker.pkg.dev/k8s-infra-prow/images/initupload`.

Upstream publishes no releases. It builds commits to Prow's main branch and tags the image `v<YYYYMMDD>-<commit>`. This
image is versioned by the date of the upstream commit, as `YYYY.MM.DD`, and the `YYYY.MM` and `YYYY` tags follow the
newest build. Debian 13 tags have no distribution suffix or end in a suffix such as `-debian13` or `-debian`, and Alpine
3.24 tags end in a suffix such as `-alpine3.24` or `-alpine`. Variants add `-dev`, `-fips`, or `-fips-dev` at the end of
the tag. Images are published for `linux/amd64` and `linux/arm64`.

## Start a Prow Initupload image

The entrypoint is `/ko-app/initupload`, the same path as in the upstream image, and the image sets no command. Prow
starts the init container without a command, as it does with the upstream image. Runtime tags, including `-fips` tags,
run as uid and gid 65532 and contain no shell. `-dev` tags run as root and include a shell and a package manager. They
are build-time images; don't use them to run jobs.

### Show the available flags

Initupload has no version flag. To list its flags, run:

```bash
docker run --rm dhi.io/prow-initupload:<tag> --help
```

Prow configures initupload with the `INITUPLOAD_OPTIONS` environment variable, and the flags are read only when that
variable isn't set. In the flag form, `--dry-run` defaults to `true`: initupload logs `Would upload` for each file and
writes nothing. In `INITUPLOAD_OPTIONS`, `dry_run` defaults to `false`.

### Record a job's start in a local directory

The following example stands in for a postsubmit job whose repository `clonerefs` cloned successfully. It writes the
clone records that initupload reads:

```bash
mkdir -p logs out
cat > logs/clone.json <<'EOF'
[{"refs":{"org":"example","repo":"app","base_ref":"main","base_sha":"0123abc"},"commands":[{"command":"git init","output":"Initialized empty Git repository"}],"final_sha":"0123abc"}]
EOF
```

Run initupload as your own user, with `local_output_dir` so that it copies the files to `/output` instead of uploading
them:

```bash
docker run --rm --user "$(id -u):$(id -g)" \
  -v "$PWD/logs:/logs" -v "$PWD/out:/output" \
  -e JOB_SPEC='{"type":"postsubmit","job":"example-postsubmit","buildid":"1","refs":{"org":"example","repo":"app","base_ref":"main","base_sha":"0123abc"}}' \
  -e INITUPLOAD_OPTIONS='{"log":"/logs/clone.json","local_output_dir":"/output"}' \
  dhi.io/prow-initupload:<tag>
```

Initupload exits with code 0. The `out` directory holds `started.json`, with `"repo-commit":"0123abc"`, `clone-log.txt`
and `clone-records.json`. `JOB_SPEC` is the job description that Prow passes to every decorated container. Without it,
initupload exits with code 1 and logs `could not resolve job spec: $JOB_SPEC unset`.

To see a failed clone, add `"failed":true` to the record in `logs/clone.json` and run the same command again. Initupload
also writes `build-log.txt` and `finished.json` with `"passed":false,"result":"FAILURE"`, logs
`cloning the appropriate refs failed` and exits with code 1. It also exits with code 1 when an upload fails.

The main fields of `INITUPLOAD_OPTIONS` are:

| Field                  | Description                                                                                      |
| ---------------------- | ------------------------------------------------------------------------------------------------ |
| `bucket`               | Destination bucket, `gs://<bucket>` for GCS or `s3://<bucket>` for S3-compatible storage.        |
| `path_strategy`        | How the org and repository of the job appear in the object path: `explicit`, `legacy`, `single`. |
| `log`                  | The clone records written by `clonerefs`. Prow sets `/logs/clone.json`.                          |
| `local_output_dir`     | Copy the files to this directory instead of uploading them.                                      |
| `gcs_credentials_file` | GCP service account key for GCS.                                                                 |
| `s3_credentials_file`  | Credentials file for S3-compatible storage, shown in the S3 section below.                       |
| `dry_run`              | Log the uploads without writing anything.                                                        |

When `bucket` is set, `path_strategy` is required: without it initupload exits with code 1 and logs
`gcs_path_strategy must be one of "legacy", "explicit", or "single"`. Prow sets it from the job's `gcs_configuration`. A
postsubmit or periodic job uploads to `logs/<job>/<build>/` and updates `logs/<job>/latest-build.txt`; presubmits use
`pr-logs/`. In local mode, the files go directly into the output directory.

## Common Prow Initupload use cases

### Use this image in Prow

Set `utility_images.initupload` in Prow's `config.yaml`. Keep your current images for the other pod utilities. Jobs that
upload with a GCP service account key or an S3 access key in `gcs_credentials_secret` or `s3_credentials_secret` need no
other change. Before you switch, check the jobs that the entry applies to for these cases:

- Jobs that run in local mode need a writable output directory. See
  [Run local mode as a nonroot user](#run-local-mode-as-a-nonroot-user).
- Jobs that get S3 credentials from an AWS `credential_process` fail in initupload, before their test containers start.
  See [AWS `credential_process` needs a shell](#aws-credential_process-needs-a-shell).
- Jobs that use GCP executable-sourced credentials need to enable the helper on the init container. See
  [GCP executable-sourced credentials](#gcp-executable-sourced-credentials).
- Jobs whose pod places cloud credentials under `/root` need them moved. See
  [Store results in S3 or GCS](#store-results-in-s3-or-gcs).

```yaml
plank:
  default_decoration_config_entries:
    - config:
        utility_images:
          clonerefs: <clonerefs-image>
          initupload: dhi.io/prow-initupload:<tag>
          entrypoint: <entrypoint-image>
          sidecar: <sidecar-image>
```

To change only some jobs, set the same field in the job's `decoration_config`. Fields that the job leaves empty come
from `default_decoration_config_entries`.

```yaml
decoration_config:
  utility_images:
    initupload: dhi.io/prow-initupload:<tag>
```

Job pods pull the image with the pod's image pull secrets. Add a pull secret for `dhi.io` to the job's
`spec.imagePullSecrets`, or to the service account that the job pods run as. Because initupload is an init container, a
failed pull or a non-zero exit keeps the job's test containers from starting.

### Run local mode as a nonroot user

Runtime and `-fips` tags run as uid 65532. The upstream image runs as root. For uploads with a service account key or an
S3 access key this makes no difference: initupload only reads the clone log and the credential secret, which Prow mounts
readable by any user, and it writes nothing to the container's file system.

Local mode is different. `mkpod --local`, which the `pj-on-kind.sh` script in the Prow repository uses, mounts a
`hostPath` directory at `/output`, and initupload writes its files there. `mkpod --local` without `--out-dir` creates a
temporary directory with mode `0700`, owned by the user who ran `mkpod`. With `--out-dir`, as in `pj-on-kind.sh`, the
directory for the build doesn't exist yet and the node creates it owned by root with mode `0755`. When the pod sets no
`runAsUser`, initupload runs as 65532 and can't write to either directory. It logs
`open /output/started.json: permission denied` and exits with code 1, where the upstream image succeeded as root.

Set `run_as_user` in the job's `decoration_config` to a uid that can write to the output directory: the uid of the user
who ran `mkpod`, or `0` for a directory created by the node:

```yaml
decoration_config:
  run_as_user: 0
  utility_images:
    initupload: dhi.io/prow-initupload:<tag>
```

Alternatively, keep the nonroot user and create the directory that the pod mounts before you apply the pod, owned by uid
65532 on the node. This also works where `run_as_user: 0` isn't allowed. That directory is the `hostPath.path` of the
pod's `output` volume, not the `--out-dir` value: with `--out-dir`, `mkpod` mounts `<out-dir>/<build-id>`. Read the path
from the pod that `mkpod` generated:

```bash
out_path=$(yq '.spec.volumes[] | select(.name == "output") | .hostPath.path' pod.yaml)
sudo mkdir -p "$out_path"
sudo chown 65532:65532 "$out_path"
```

Run these commands where that path is on the node's file system. The kind cluster that `pj-on-kind.sh` creates mounts
its output directory from the host at the same path, so the host works there. Changing the owner of `--out-dir` itself
doesn't help, because the node still creates the build directory owned by root. `fs_group` doesn't help either, because
Kubernetes doesn't change the ownership of `hostPath` volumes.

Prow puts `run_as_user` in the pod's `securityContext`, so it also applies to the other pod utilities and to every test
container that doesn't set its own `runAsUser`. If the job's pod spec already sets `securityContext.runAsUser`, change
it there, because the `decoration_config` value doesn't replace it. `run_as_user: 0` conflicts with `runAsNonRoot: true`
in the pod spec and with admission policies that forbid root, such as the Pod Security `restricted` level.

The same example shows the difference with Docker. Run the command from
[Record a job's start in a local directory](#record-a-jobs-start-in-a-local-directory) without `--user` and initupload
fails with `permission denied`, because `out` belongs to your user. After `sudo chown -R 65532:65532 out`, it succeeds.

### Store results in S3 or GCS

Prow mounts the secret named by `s3_credentials_secret` in the initupload container at `/secrets/s3-storage`, and reads
the `service-account.json` key. For S3-compatible storage, put a file like the following in that key:

```json
{
  "region": "us-east-1",
  "endpoint": "https://s3.example.com",
  "s3_force_path_style": true,
  "access_key": "<access-key>",
  "secret_key": "<secret-key>"
}
```

Leave `endpoint` out for AWS S3. Create the secret in the namespace where Prow runs job pods, `test-pods` in this
example, and point the decoration configuration at it:

```bash
kubectl create secret generic s3-credentials --namespace test-pods --from-file=service-account.json=s3-credentials.json
```

```yaml
decoration_config:
  gcs_configuration:
    bucket: s3://prow-artifacts
    path_strategy: explicit
  s3_credentials_secret: s3-credentials
```

For GCS, set `gcs_credentials_secret` instead, to a secret whose `service-account.json` key holds a GCP service account
key, and set `bucket` to `gs://<bucket>`. Prow mounts that secret at `/secrets/gcs`.

Without a credentials file, the cloud client libraries also look in the user's home directory, for example
`~/.aws/credentials` or the gcloud application default credentials. For uid 65532 the home directory is `/home/nonroot`,
not `/root`. Prow mounts nothing in either, so decorated jobs aren't affected. If you run the image in your own pod with
credential files mounted under `/root`, mount them under `/home/nonroot` instead, or pass them with
`gcs_credentials_file` or `s3_credentials_file`.

### AWS `credential_process` needs a shell

Without `s3_credentials_file`, initupload finds S3 credentials through the AWS SDK default chain, which includes the
`credential_process` setting of an AWS config file. The SDK runs that command as `sh -c <command>`. Runtime and `-fips`
tags have no `sh`, so the command never runs. This is true even when it's an absolute path to a standalone helper. The
upload then fails for lack of credentials. With the upstream image, the same configuration works, because its base image
includes busybox `sh`.

Pass credentials with `s3_credentials_secret` or `s3_credentials_file` instead, as in
[Store results in S3 or GCS](#store-results-in-s3-or-gcs). That file holds a static access key, so it doesn't replace
short-lived or rotating credentials that a `credential_process` helper fetches. If a job depends on those, it needs an
image that contains a shell.

### GCP executable-sourced credentials

Prow passes the `service-account.json` key of `gcs_credentials_secret` to initupload as its GCS credentials file. For an
external account configuration that names an executable, the Google client library requires
`GOOGLE_EXTERNAL_ACCOUNT_ALLOW_EXECUTABLES=1` on the `initupload` container itself. Stock Prow decoration mounts the
credentials file but does not set this variable. Use executable-sourced credentials only if your deployment can set the
variable and make the helper available to that init container. With stock decoration, use a supported credential source
such as the service account key described above.

The library runs the helper directly. It must run as uid 65532 and have any interpreter or other programs it needs. For
example, a script that requires `/bin/sh` needs that interpreter, which the runtime image does not ship. See
[Google's executable-sourced credential requirements](https://docs.cloud.google.com/iam/docs/workload-identity-federation-with-other-providers#create_a_credential_configuration).

### Use a FIPS variant

In `-fips` tags, initupload uses the Go Cryptographic Module (FIPS 140-3) for TLS, S3 request signing, and GCS token
signing. The OpenSSL FIPS provider serves operating system tools. A server RSA key shorter than 2048 bits causes TLS to
fail with `tls: no FIPS compatible certificate chains found`, so the upload fails and the job does not start.

FIPS tags require a
[Docker Hardened Images Select or Enterprise subscription with FIPS access](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant).
[Mirror the repository](https://docs.docker.com/dhi/how-to/mirror/) into your organization's Docker Hub namespace and
wait for the FIPS tag to appear. Set `utility_images.initupload` to a mirrored FIPS tag such as
`YOUR_NAMESPACE/dhi-prow-initupload:2026.12.14-fips`. Replace `YOUR_NAMESPACE` with your mirror's namespace, and give
the job pod or its service account an image pull secret that can authenticate to the mirror. FIPS runtime tags run as
uid 65532. Check [local-mode output permissions](#run-local-mode-as-a-nonroot-user) before switching.

## Non-hardened images vs. Docker Hardened Images

### User

Runtime tags use uid 65532. For local uploads, follow the [output directory setup](#run-local-mode-as-a-nonroot-user).

### Image contents

Runtime tags omit the upstream image's shell, `git`, `ssh` and BusyBox. See the
[AWS](#aws-credential_process-needs-a-shell) and [GCP](#gcp-executable-sourced-credentials) credential helper
requirements.

### Tags

Upstream also publishes `latest`, `latest-root` and `ko-*` tags. This image has no equivalent tags.

### Platforms

Upstream publishes `linux/amd64`, `linux/arm64`, `linux/ppc64le`, `linux/s390x` and `linux/riscv64` images. This image
is published for `linux/amd64` and `linux/arm64` only. Jobs that run on `ppc64le`, `s390x` or `riscv64` nodes can't use
this image as their initupload utility image.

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
