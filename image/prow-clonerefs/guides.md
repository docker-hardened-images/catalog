## How to use this image

Non-FIPS examples use the public image. If you've mirrored the repository, you can use your mirror instead. FIPS
examples require an entitled organization mirror; see [Use a FIPS variant](#use-a-fips-variant).

For example:

- Public image: `dhi.io/prow-clonerefs:<tag>`
- Mirrored image: `<your-namespace>/dhi-prow-clonerefs:<tag>`

Run `docker login dhi.io` before pulling public images. For mirrored images, authenticate to the mirror's registry.

Clonerefs is the Prow pod utility that checks out a job's code. When Prow decorates a job that has refs to clone, it
adds an init container named `clonerefs` that runs this image. Clonerefs clones each repository into the code volume at
`/home/prow/go`, checks out the base branch, merges the pull requests under test, and writes a JSON record of every git
command to `/logs/clone.json`. Prow's `initupload` utility uploads that record and fails the job if any record failed.
Configuration is documented upstream at https://docs.prow.k8s.io/docs/components/pod-utilities/clonerefs/. This image is
the hardened stand-in for `us-docker.pkg.dev/k8s-infra-prow/images/clonerefs`.

Upstream publishes no releases. It builds commits to Prow's main branch and tags the image `v<YYYYMMDD>-<commit>`. This
image is versioned by the date of the upstream commit, as `YYYY.MM.DD`, and the `YYYY.MM` and `YYYY` tags follow the
newest build. Debian 13 tags have no distribution suffix or end in a suffix such as `-debian13` or `-debian`, and Alpine
3.24 tags end in a suffix such as `-alpine3.24` or `-alpine`. Variants add `-dev`, `-fips`, or `-fips-dev` at the end of
the tag. Images are published for `linux/amd64` and `linux/arm64`.

## Start a Prow Clonerefs image

The entrypoint is `/ko-app/clonerefs`, the same path as in the upstream image, and the image sets no command. Runtime
tags, including `-fips` tags, run as uid and gid 65532 (`nonroot`, with the writable home directory `/home/nonroot`) and
have no package manager. They keep `git`, `/bin/sh`, `sed` and `mkdir`, because clonerefs and git's submodule support
run them. On Alpine these come from BusyBox, with its other applets; on Debian, `coreutils` and git's `perl` dependency
come with them. `-dev` tags run as root and add `bash`, `coreutils`, `findutils` and a package manager.

To list the flags, run:

```bash
docker run --rm dhi.io/prow-clonerefs:<tag> --help
```

Prow doesn't configure clonerefs with flags. It passes a JSON document in the `CLONEREFS_OPTIONS` environment variable,
and when that variable is set the flags are ignored, including the `--cookiefile` flag that Prow also passes. Without
either, clonerefs exits with code 1 and logs `Invalid options: no source root specified`.

### Clone a repository

Clonerefs must be able to write to its source root and its log file. Docker creates a new named volume with the owner of
the directory it's mounted over, so a volume mounted at `/home/nonroot` is writable by uid 65532, and a volume mounted
at a path that doesn't exist in the image is owned by root. A bind-mounted host directory keeps its owner and mode from
the host, so check that uid 65532 can write to it. When clonerefs can't write to the source root, `mkdir` fails with
`Permission denied` and the ref's record is marked failed, but clonerefs still exits with code 0 unless the options set
`fail` to `true`. Then it exits with code 1 and logs `1 clone records failed`. When it can't write the log file, it
exits with code 1 and logs `write clone records: open <log>: permission denied`. In Prow, the code, log and `/tmp`
volumes are `emptyDir` volumes, which every user can write to.

```bash
docker volume create clonerefs-home
docker run --rm -v clonerefs-home:/home/nonroot \
  -e CLONEREFS_OPTIONS='{"src_root":"/home/nonroot/go","log":"/home/nonroot/clone.json","refs":[{"org":"octocat","repo":"Hello-World","base_ref":"master"}]}' \
  dhi.io/prow-clonerefs:<tag>
```

Clonerefs logs each git command as a JSON line and exits with code 0. The repository lands in
`<src_root>/src/github.com/<org>/<repo>`, or in `<src_root>/src/<path_alias>` when the ref sets `path_alias`. The image
includes `git` and `cat`, so you can read the results with it:

```bash
docker run --rm -v clonerefs-home:/home/nonroot --entrypoint git dhi.io/prow-clonerefs:<tag> -C /home/nonroot/go/src/github.com/octocat/Hello-World log --oneline -1
docker run --rm -v clonerefs-home:/home/nonroot --entrypoint cat dhi.io/prow-clonerefs:<tag> /home/nonroot/clone.json
```

The first command prints `7fd1a60 Merge pull request #6 from Spaceghost/patch-1`. `clone.json` holds a list of records.
The first record holds the setup commands for SSH keys, host fingerprints and the cookie file, and is empty here. Each
other record names its ref, lists the commands with their output, and sets `final_sha` to the checked-out commit, or
`failed` to `true`. Clonerefs exits with code 0 even when a record fails, unless the options set `fail` to `true`.

The main fields of `CLONEREFS_OPTIONS` are:

- `src_root`, `log` and `refs`: the source root, the record file and the refs to clone. Required.
- In each ref, `org`, `repo`, `base_ref` and optionally `base_sha`; `pulls` to merge, each with `number` and `sha`;
  `clone_uri` (default `https://github.com/<org>/<repo>.git`), `path_alias` and `skip_submodules`.
- `git_user_name` and `git_user_email`: the identity for merge commits. Prow sets `ci-robot` and `ci-robot@k8s.io`.
- `cookie_path`: the git `http.cookiefile`. Unless every ref skips submodules, clonerefs sets it with
  `git config --global`, which writes to the user's home directory.
- `oauth_token_file`, or `github_app_id`, `github_app_private_key_file` and `github_api_endpoints`: GitHub credentials
  for HTTPS clones.
- `key_files` and `host_fingerprints`: SSH keys for `ssh-agent` and extra known host lines, for SSH remotes. `-fips`
  tags refuse `key_files` and SSH remotes. When either is set, clonerefs runs git with only its SSH variables in the
  environment, for HTTPS remotes too, so git doesn't read the user's global configuration: submodule fetches don't get
  the `cookie_path` cookie. This is upstream behavior.
- `fail`: exit with code 1 when any record fails.

## Common Prow Clonerefs use cases

### Check your jobs before you switch

Prow gives the clonerefs container no security context of its own, so it runs as the pod's `runAsUser` when one is set,
and as the image's user otherwise. Upstream runs as root; runtime and `-fips` tags of this image run as uid 65532. That
changes four things:

- Prow mounts the `cookiefile_secret` and `ssh_key_secrets` Secrets with mode `0400` and no owner, so the files are
  owned by root and uid 65532 can't read them. With a pod `fsGroup`, which `fs_group` in `decoration_config` sets, the
  kubelet makes them mode `0440` with group `fsGroup`, and clonerefs reads them through that group. `ssh-add` accepts
  such a key because the key isn't owned by the user that loads it.
- The checkout is owned by the clonerefs user. git refuses to work in a repository owned by another user, so git
  commands in a test container that runs as another uid, root included, fail with `detected dubious ownership`.
- The clonerefs uid needs an entry in the image's `/etc/passwd` with a writable home directory. Otherwise `HOME` is `/`,
  so a job with a cookie file logs `Failed to configure global cookiefile` and clones nothing, and `ssh` refuses to run.
  In this image that means uid 65532 or 0.
- Root and `fsGroup` together break SSH keys: the key is then owned by root with mode `0440`, and `ssh-add` run by root
  refuses it as an unprotected private key file.

The following commands show the ownership check. The clone from the previous section is owned by uid 65532, and a `-dev`
tag runs git as root:

```bash
docker run --rm -v clonerefs-home:/home/nonroot --entrypoint ls dhi.io/prow-clonerefs:<tag>-dev -ln /home/nonroot/go/src/github.com/octocat
docker run --rm -v clonerefs-home:/home/nonroot --entrypoint git dhi.io/prow-clonerefs:<tag>-dev -C /home/nonroot/go/src/github.com/octocat/Hello-World status --short --branch
```

The second command exits with code 128 and prints `fatal: detected dubious ownership in repository`. If the job trusts
this checkout, it can allow just that path for one Git command:

```bash
docker run --rm -v clonerefs-home:/home/nonroot --entrypoint git dhi.io/prow-clonerefs:<tag>-dev \
  -c safe.directory=/home/nonroot/go/src/github.com/octocat/Hello-World \
  -C /home/nonroot/go/src/github.com/octocat/Hello-World status --short --branch
```

Otherwise, run every container of the job as the same user, as in the next sections. Prow applies `run_as_user`,
`run_as_group` and `fs_group` from `decoration_config` to the whole pod, and only where the job's pod spec doesn't set
`runAsUser`, `runAsGroup` or `fsGroup`; if it does, change the pod spec instead. A container that sets its own
`runAsUser` keeps it.

### Run every container as uid 65532

Set `run_as_user` and `run_as_group` to 65532 so that clonerefs and the test containers share the user. Add `fs_group`
when the job uses `cookiefile_secret` or `ssh_key_secrets`. The job's test images must work as uid 65532.

```yaml
decoration_config:
  run_as_user: 65532
  run_as_group: 65532
  fs_group: 65532
  cookiefile_secret: git-cookies
  utility_images:
    clonerefs: dhi.io/prow-clonerefs:<tag>
```

### Keep an all-root job as root

A job whose containers all ran as root with the upstream image can keep clonerefs as root. Set `run_as_user: 0` and
don't set `fs_group`, so that root-owned `0400` SSH keys stay acceptable to `ssh-add`. The image has a `root` account
with the home directory `/root`, so as uid 0 `ssh` finds its user and git writes the `cookiefile_secret` setting to
`/root/.gitconfig`. On FIPS tags, SSH keys are refused; see [Use a FIPS variant](#use-a-fips-variant).

```yaml
decoration_config:
  run_as_user: 0
  ssh_key_secrets:
    - ssh-secret
  utility_images:
    clonerefs: dhi.io/prow-clonerefs:<tag>
```

`run_as_user: 0` conflicts with `runAsNonRoot: true` and with admission policies that forbid root, such as the Pod
Security `restricted` level.

### Use this image in Prow

Set `utility_images.clonerefs` in the job's `decoration_config`, as above, or in
`plank.default_decoration_config_entries` in Prow's `config.yaml`. Change a default entry only when every job it applies
to passes the check in [Check your jobs before you switch](#check-your-jobs-before-you-switch), and keep your current
images for the other pod utilities:

```yaml
plank:
  default_decoration_config_entries:
    - config:
        utility_images:
          clonerefs: dhi.io/prow-clonerefs:<tag>
          initupload: <initupload-image>
          entrypoint: <entrypoint-image>
          sidecar: <sidecar-image>
```

Job pods pull the image with the pod's image pull secrets. Add a pull secret for `dhi.io` to the job's
`spec.imagePullSecrets`, or to the service account that the job pods run as.

### Clone over SSH

Non-FIPS tags include the OpenSSH client and upstream's GitHub host key pin: GitHub's keys in `/github_known_hosts`, and
upstream's `Host github.com` block as `/etc/ssh/ssh_config.d/50-prow-github.conf`. To check the settings that apply to
GitHub, run:

```bash
docker run --rm --entrypoint ssh dhi.io/prow-clonerefs:<tag> -G github.com | grep -E '^(user|userknownhostsfile|stricthostkeychecking) '
```

The output shows `user git`, `stricthostkeychecking true` and `userknownhostsfile /github_known_hosts`. For other SSH
hosts, list their host keys in `ssh_host_fingerprints` in `decoration_config`.

### Use a FIPS variant

First
[mirror the repository to your entitled organization namespace](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant)
and authenticate Docker to the registry hosting that mirror.

FIPS images clone over HTTPS only. In `-fips` tags, clonerefs is built with the Go Cryptographic Module, validated under
FIPS 140-3, which handles the GitHub App token exchange and the signing of its JWT. git clones over HTTPS through
libcurl with OpenSSL and its FIPS provider, which the image configures. `-fips` tags contain no OpenSSH, because OpenSSH
runs its cryptography outside the validated modules. In its place, `ssh`, `ssh-agent` and `ssh-add` print a refusal and
exit with code 1:

```bash
docker run --rm --entrypoint ssh-add <your-namespace>/dhi-prow-clonerefs:<tag>-fips
```

The command prints
`prow-clonerefs FIPS image: SSH (clonerefs key_files / Prow ssh_key_secrets, ssh remotes) uses OpenSSH outside the validated FIPS module and is refused; clone over HTTPS without key_files`.
A job with `ssh_key_secrets` fails at once and clones nothing. A `git@` or `ssh://` `clone_uri` fails after about a
minute of fetch retries. In both cases the refusal appears in the job's clone log, and `initupload` fails the job. The
quick start HTTPS clone uses the same options with the mirrored `-fips` image:

```bash
docker run --rm -v clonerefs-fips:/home/nonroot \
  -e CLONEREFS_OPTIONS='{"src_root":"/home/nonroot/go","log":"/home/nonroot/clone.json","refs":[{"org":"octocat","repo":"Hello-World","base_ref":"master"}]}' \
  <your-namespace>/dhi-prow-clonerefs:<tag>-fips
```

To move an SSH job to a `-fips` tag, remove `ssh_key_secrets`, `ssh_host_fingerprints` and any `git@` or `ssh://`
`clone_uri` from the job's effective configuration. That includes the `plank.default_decoration_config_entries` that
apply to the job: an empty list in the job inherits the default. With `ssh_host_fingerprints` left in place, clonerefs
runs git without the user's global configuration, so a `cookiefile_secret` cookie doesn't reach submodule fetches. Then
authenticate over HTTPS with one of the following `decoration_config` settings:

- `oauth_token_secret`, with the `name` and `key` of a Secret that holds a GitHub token.
- `github_app_id` and `github_app_private_key_secret`, with the `name` and `key` of a Secret that holds the App's
  private key. Set `github_api_endpoints` for GitHub Enterprise.
- `cookiefile_secret`, as `<secret>` or `<secret>/<key>`, for git hosts that use a cookie file. Add `fs_group`, as in
  [Run every container as uid 65532](#run-every-container-as-uid-65532).

```yaml
decoration_config:
  github_app_id: "123456"
  github_app_private_key_secret:
    name: github-app
    key: private-key
  utility_images:
    clonerefs: <your-namespace>/dhi-prow-clonerefs:<tag>-fips
```

For Prow, add an image pull secret with credentials for the mirror's registry to the job Pod's `spec.imagePullSecrets`
or to the job Pod's service account.

Prow mounts the token and App key Secrets with the default mode `0644`, so uid 65532 can read them without `fs_group`.
`-fips` tags run as uid 65532 too, so check your jobs first, as in
[Check your jobs before you switch](#check-your-jobs-before-you-switch).

## Non-hardened images vs. Docker Hardened Images

### User

The upstream image runs as root, and runtime tags of this image run as uid 65532. See
[Check your jobs before you switch](#check-your-jobs-before-you-switch).

### Image contents

The upstream image is Alpine with `apk`, busybox, `git`, `git-daemon` and the OpenSSH client and server. Runtime tags
keep `git`, a shell, `sed` and `mkdir` (BusyBox on Alpine; `coreutils` and `perl` on Debian), and the OpenSSH client on
non-FIPS tags; they have no package manager, no SSH server and no `git-daemon`, which clonerefs never runs. Upstream
replaces `/etc/ssh/ssh_config` with its GitHub block; this image keeps the distribution's file and adds the same block
as a drop-in, with the same effect for `github.com`. The image doesn't set the ko metadata variables `IMAGE` and
`KO_DATA_PATH`, doesn't add `/ko-app` to `PATH`, and has no `/var/run/ko` directory. Clonerefs reads none of them.

### Tags

Upstream also publishes `latest`, `latest-root` and `ko-*` tags. This image has no equivalent tags. To run as root, set
the user to 0, as in [Keep an all-root job as root](#keep-an-all-root-job-as-root).

### Platforms

Upstream publishes `linux/amd64`, `linux/arm64`, `linux/ppc64le`, `linux/s390x` and `linux/riscv64` images. This image
is published for `linux/amd64` and `linux/arm64` only. Jobs that run on `ppc64le`, `s390x` or `riscv64` nodes can't use
this image as their clonerefs utility image.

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
