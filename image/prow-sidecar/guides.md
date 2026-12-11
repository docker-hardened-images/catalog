## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/prow-sidecar:<tag>`
- Mirrored image: `<your-namespace>/dhi-prow-sidecar:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

Sidecar is the Prow pod utility that uploads a job's results. When Prow decorates a job, it adds a container named
`sidecar` that runs this image next to the job's test container. The sidecar waits until the test command ends, which
Prow's entrypoint utility records by writing the exit code to a marker file. It then uploads the build log, a
`finished.json` with the result, the job's metadata and the artifacts directory to GCS or to S3-compatible storage. When
the job configures secret censoring, the sidecar first replaces the job's secret values in those files with `X`
characters. If that step fails, the sidecar refuses to upload; see
[Check your jobs before you switch](#check-your-jobs-before-you-switch). Configuration is documented upstream at
https://docs.prow.k8s.io/docs/components/pod-utilities/sidecar/. This image is the hardened stand-in for
`us-docker.pkg.dev/k8s-infra-prow/images/sidecar`.

Upstream publishes no releases. It builds commits to Prow's main branch and tags the image `v<YYYYMMDD>-<commit>`. This
image is versioned by the date of the upstream commit, as `YYYY.MM.DD`, and the `YYYY.MM` and `YYYY` tags follow the
newest build. Debian 13 tags have no distribution suffix or end in a suffix such as `-debian13` or `-debian`, and Alpine
3.24 tags end in a suffix such as `-alpine3.24` or `-alpine`. Variants add `-dev`, `-fips`, or `-fips-dev` at the end of
the tag. Images are published for `linux/amd64` and `linux/arm64`.

## Start a Prow Sidecar image

The entrypoint is `/ko-app/sidecar`, the same path as in the upstream image, and the image sets no command. Prow starts
the sidecar container without a command, as it does with the upstream image. Runtime tags, including `-fips` tags, run
as uid and gid 65532 and contain no shell. `-dev` tags run as root and include a shell and a package manager. They are
build-time images; don't use them to run jobs.

### Show the available flags

Sidecar has no version flag. To list its flags, run:

```bash
docker run --rm dhi.io/prow-sidecar:<tag> --help
```

The flags cover the upload settings only. No flag sets the entries that the sidecar waits for, so a sidecar started with
flags alone exits with code 1 and logs `Invalid options: no wrapper.Option entries`. Configure it with the
`SIDECAR_OPTIONS` environment variable, as Prow does. The flags are read only when `SIDECAR_OPTIONS` isn't set.

### Upload a finished job's results to a local directory

The following example stands in for a job that has finished: it writes a build log, an artifact and a marker file that
holds exit code 0.

```bash
mkdir -p logs/artifacts out
echo "running tests" > logs/process-log.txt
echo '{"tests":3,"failures":0}' > logs/artifacts/results.json
echo 0 > logs/marker-file.txt
```

Run the sidecar as your own user, with `local_output_dir` so that it copies the results instead of uploading them:

```bash
docker run --rm --user "$(id -u):$(id -g)" \
  -v "$PWD/logs:/logs" -v "$PWD/out:/out" \
  -e JOB_SPEC='{"type":"periodic","job":"example-periodic","buildid":"1"}' \
  -e SIDECAR_OPTIONS='{"gcs_options":{"items":["/logs/artifacts"],"local_output_dir":"/out","dry_run":false},"entries":[{"process_log":"/logs/process-log.txt","marker_file":"/logs/marker-file.txt","metadata_file":"/logs/artifacts/metadata.json"}]}' \
  dhi.io/prow-sidecar:<tag>
```

The sidecar exits with code 0. The `out` directory holds `build-log.txt`, `finished.json` with
`"passed":true,"result":"SUCCESS"`, `artifacts/results.json` and `sidecar-logs.json`. `JOB_SPEC` is the job description
that Prow passes to every decorated container. Without it the sidecar logs `Failed to report job status` with the error
`could not resolve job spec: $JOB_SPEC unset`, uploads nothing and still exits with code 0.

The main fields of `SIDECAR_OPTIONS` are:

| Field                                  | Description                                                                                                                                                                     |
| -------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `gcs_options.bucket`                   | Destination bucket, `gs://<bucket>` for GCS or `s3://<bucket>` for S3-compatible storage.                                                                                       |
| `gcs_options.path_strategy`            | How the org and repository of the job appear in the object path: `explicit`, `legacy`, `single`.                                                                                |
| `gcs_options.items`                    | Files and directories to upload. A directory keeps its basename (for example, `/logs/artifacts` becomes `artifacts/`); an individually listed file goes at the job output root. |
| `gcs_options.local_output_dir`         | Copy the results to this directory instead of uploading them.                                                                                                                   |
| `gcs_options.gcs_credentials_file`     | GCP service account key for GCS.                                                                                                                                                |
| `gcs_options.s3_credentials_file`      | Credentials file for S3-compatible storage, shown in the next section.                                                                                                          |
| `entries`                              | One `process_log`, `marker_file` and optional `metadata_file` for each test container.                                                                                          |
| `entry_error`                          | Exit with code 1 when a marker file holds a non-zero code.                                                                                                                      |
| `censoring_options.secret_directories` | Directories whose file contents are replaced with `X` characters in the uploaded files.                                                                                         |

The sidecar waits for every marker file. A failed test only changes the exit code with `entry_error` (exit 1,
`1 containers failed`). Storage upload errors are logged without changing the exit code. On `SIGINT` or `SIGTERM` before
the job ends, the sidecar attempts an `ABORTED` upload, subject to the same redaction check.

## Common Prow Sidecar use cases

### Check your jobs before you switch

Runtime and `-fips` tags run as UID 65532. The upstream image runs as root. With censoring enabled, Sidecar rewrites
files in place and needs write access to the job's directories under `/logs`, including nested artifact directories. If
redaction fails, Sidecar logs `refusing to upload job output: secret redaction failed`, blocks the upload and exits 1.
It cannot retract a previous upload.

With `censor_secrets: true`, Prow finds directly mounted Kubernetes Secret volumes in the job containers, mounts them in
the sidecar and lists their paths in `censoring_options.secret_directories`. Prow does not discover secrets in
environment variables or projected volumes. The sidecar must be able to traverse those directories and read their files.
With no directories listed, the sidecar uploads output unchanged, including any secrets the job wrote.

Before switching a job that censors secrets, check that the new Sidecar can write to the output directories and can
traverse and read the intended Secret mounts under its effective UID and groups. Matching writer and Sidecar UIDs can
give access to the output directories while a restrictive Secret remains unreadable.

Read the UID settings from one of the job's pods. Prow leaves Sidecar's container-level security context unset, so it
uses the pod setting when present. `image USER` means neither level sets the UID:

```bash
kubectl get pod --namespace test-pods <pod-name> -o json | jq '.spec.securityContext.runAsUser as $pod | .spec.containers[] | {name, image, runAsUser: (.securityContext.runAsUser // $pod // "image USER")}'
```

For `image USER`, inspect the existing test image or the replacement Sidecar image, as appropriate. An empty result or
`0` means root:

```bash
docker image inspect --format '{{.Config.User}}' <image>
```

If Sidecar cannot rewrite the output, use [one shared user](#run-a-job-as-one-shared-user) or
[keep an all-root job as root](#keep-an-all-root-job-as-root). To grant read access to a restrictive Secret volume, use
a group-readable mode such as `defaultMode: 0440` (decimal 288) and set a dedicated pod `securityContext.fsGroup` such
as 2000. Set `fs_group: 2000` in the job's `decoration_config` if the pod spec leaves `fsGroup` unset.

Before changing the default image, pilot the new image with `censor_secrets: true` and a synthetic marker in a directly
mounted Secret. Have the job write the marker to its build log and a nested artifact. Confirm both files upload with the
marker replaced by `X` characters.

### Use this image in Prow

Set `utility_images.sidecar` in Prow's `config.yaml`. Change a default entry only when every job that it applies to
passes the check in [Check your jobs before you switch](#check-your-jobs-before-you-switch); otherwise set the image job
by job, as in the next sections. Keep your current images for the other pod utilities, and keep any `run_as_user`,
`run_as_group` and `fs_group` that the entry already sets: Prow applies them to the whole pod, so changing them changes
the uid of every container that doesn't set its own. The following example also sends the results to an S3 bucket, with
the credentials from the `s3-credentials` secret:

```yaml
plank:
  default_decoration_config_entries:
    - config:
        utility_images:
          clonerefs: <clonerefs-image>
          initupload: <initupload-image>
          entrypoint: <entrypoint-image>
          sidecar: dhi.io/prow-sidecar:<tag>
        gcs_configuration:
          bucket: s3://prow-artifacts
          path_strategy: explicit
        s3_credentials_secret: s3-credentials
```

Job pods pull the image with the pod's image pull secrets. Add a pull secret for `dhi.io` to the job's
`spec.imagePullSecrets`, or to the service account that the job pods run as.

### Run a job as one shared user

To switch a job without running it as root, set a pod-level `runAsUser` and `runAsGroup` that the test containers write
as, and don't set a different `runAsUser` on any test container. Every container in the pod, the sidecar included, then
runs as that user and can write to the job's directories without relying on `fsGroup`. Keep any `fsGroup` needed for
volume access, including for Secret files. If the job's pod spec leaves `runAsUser` and `runAsGroup` unset, set them in
the job's `decoration_config`, together with the sidecar image:

```yaml
decoration_config:
  censor_secrets: true
  run_as_user: 1000
  run_as_group: 1000
  utility_images:
    sidecar: dhi.io/prow-sidecar:<tag>
```

If the pod spec already sets `securityContext.runAsUser`, change it there, because the `decoration_config` values don't
replace it.

### Keep an all-root job as root

A job whose containers all ran as root with the upstream image, and whose pod spec sets no `runAsUser`, can keep its
sidecar as root. Set `run_as_user: 0` in that job's `decoration_config`:

```yaml
decoration_config:
  censor_secrets: true
  run_as_user: 0
  utility_images:
    sidecar: dhi.io/prow-sidecar:<tag>
```

Leave `run_as_group` out so that the job keeps the group it runs with now, whether that comes from a default entry, such
as `run_as_group: 1000`, or from its images. Its containers may need that group to write to shared volumes. Set
`run_as_group` only to the group the job's containers already ran with.

Prow puts `run_as_user` in the pod's `securityContext`, so it also applies to every test container that doesn't set its
own `runAsUser`. Don't use it for a job whose containers ran as their images' nonroot users, and don't set it in a
default entry. It conflicts with `runAsNonRoot: true` in the pod spec and with admission policies that forbid root, such
as the Pod Security `restricted` level.

### Store results in S3 or GCS

Prow mounts the secret named by `s3_credentials_secret` in the sidecar at `/secrets/s3-storage`, and reads the
`service-account.json` key. For S3-compatible storage, put a file like the following in that key:

```json
{
  "region": "us-east-1",
  "endpoint": "https://s3.example.com",
  "s3_force_path_style": true,
  "access_key": "<access-key>",
  "secret_key": "<secret-key>"
}
```

Leave `endpoint` out for AWS S3. The scheme of `endpoint` selects HTTP or HTTPS. `"insecure": true` turns off
certificate verification; it doesn't switch to HTTP. Create the secret in the namespace where Prow runs job pods,
`test-pods` in this example:

```bash
kubectl create secret generic s3-credentials --namespace test-pods --from-file=service-account.json=s3-credentials.json
```

For GCS, set `gcs_credentials_secret` instead, to a secret whose `service-account.json` key holds a GCP service account
key, and set `bucket` to `gs://<bucket>`. Prow mounts that secret at `/secrets/gcs`.

### Use a FIPS variant

In `-fips` tags, the sidecar is built with the Go Cryptographic Module, which is validated under FIPS 140-3. The module
handles all of the sidecar's cryptography: TLS to the storage service, S3 request signing, and the signing of GCS access
tokens. In FIPS mode, TLS accepts only certificate chains that FIPS allows. For example, an endpoint whose certificate
has an RSA key shorter than 2048 bits fails with
`tls: failed to verify certificate: tls: no FIPS compatible certificate chains found`, and the sidecar still exits with
code 0. The OpenSSL FIPS provider in `-fips` images is for operating system tools only; the sidecar doesn't use OpenSSL.
To use a FIPS build in Prow, set `utility_images.sidecar` to `dhi.io/prow-sidecar:<tag>-fips` in one of the
configurations above. `-fips` tags also run as uid 65532, so check your jobs first, as in
[Check your jobs before you switch](#check-your-jobs-before-you-switch).

## Non-hardened images vs. Docker Hardened Images

### User

The upstream image runs as root, and runtime tags of this image run as uid 65532. Check the jobs that censor secrets
before you switch; see [Check your jobs before you switch](#check-your-jobs-before-you-switch). `/tmp`, where the
sidecar writes its own log, is writable by every user.

### Image contents

Runtime tags contain no shell, `git`, `ssh` or busybox; the upstream image is built on a base image that includes them.
The sidecar doesn't run any other program. The image doesn't set the ko metadata variables `IMAGE` and `KO_DATA_PATH`,
doesn't add `/ko-app` to `PATH`, and has no `/var/run/ko` directory. The sidecar reads none of them.

### Tags

Upstream also publishes `latest`, `latest-root` and `ko-*` tags. This image has no equivalent tags.

### Platforms

Upstream publishes `linux/amd64`, `linux/arm64`, `linux/ppc64le`, `linux/s390x` and `linux/riscv64` images. This image
is published for `linux/amd64` and `linux/arm64` only. Jobs that run on `ppc64le`, `s390x` or `riscv64` nodes can't use
this image as their sidecar utility image.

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
