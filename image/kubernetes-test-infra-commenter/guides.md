## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/<repository>:<tag>`
- Mirrored image: `<your-namespace>/dhi-<repository>:<tag>`

For local Docker examples, first run `docker login dhi.io` to authenticate image pulls. For Kubernetes, configure
credentials in the cluster as shown in [Run as a Prow periodic job](#run-as-a-prow-periodic-job).

This image runs `commenter`, the Kubernetes test-infra robot that searches GitHub issues and pull requests and adds a
comment to the matches, up to `--ceiling` per run (3 by default). It is a one-shot job: it runs one search, comments,
and exits. The Kubernetes project runs it as Prow periodic jobs. For the full documentation, see
[robots/commenter](https://github.com/kubernetes/test-infra/tree/master/robots/commenter) in `kubernetes/test-infra`.

## Start a kubernetes-test-infra-commenter image

The entrypoint is `commenter`, so arguments after the image name are its flags. Run the following command to list them:

```bash
$ docker run --rm dhi.io/kubernetes-test-infra-commenter:<tag> --help
```

commenter has no `--version` flag.

### Dry run a search

commenter reads a GitHub token from the file that `--token` names. Without `--confirm` it is a dry run: it searches and
logs the matches it would comment on, but posts nothing. Save a token in a file named `github-token`, mount it, and run
a search:

```bash
$ docker run --rm \
  -v "$PWD/github-token:/etc/github-token/token:ro" \
  dhi.io/kubernetes-test-infra-commenter:<tag> \
  --token=/etc/github-token/token \
  --query='repo:my-org/my-repo label:lifecycle/stale' \
  --updated=720h \
  --comment='This issue has had no activity for 30 days.'
```

The log shows the full search, then a `Matched` and a `Commented on` line for each issue it processes. In a dry run, the
`Commented on` line does not mean a comment was posted. Dry runs and `--confirm` runs both stop after `--ceiling` issues
(3 by default) and log `Stopping at --ceiling=3 of <n> results` when the search found more. To preview every match, add
`--ceiling=0`, which removes the limit.

The runtime tags run as uid 65532, so the token file must be readable by that user. If your token file is readable only
by you (mode `0600`), add `--user "$(id -u):$(id -g)"` before the image name. See [Token file](#token-file).

### Post the comments

Add `--confirm` to post the comments:

```bash
$ docker run --rm \
  -v "$PWD/github-token:/etc/github-token/token:ro" \
  dhi.io/kubernetes-test-infra-commenter:<tag> \
  --token=/etc/github-token/token \
  --query='repo:my-org/my-repo label:lifecycle/stale' \
  --updated=720h \
  --comment='This issue has had no activity for 30 days.' \
  --confirm
```

commenter exits with status 0 when every comment succeeds, and 1 when a flag is missing, the token file cannot be read,
the search fails, or any comment fails.

### Key flags

| Flag                 | Description                                                                                                | Default                          | Required |
| -------------------- | ---------------------------------------------------------------------------------------------------------- | -------------------------------- | -------- |
| `--token`            | Path to a file that holds the GitHub token.                                                                | none                             | Yes      |
| `--query`            | GitHub search query. commenter adds `archived:false is:open is:unlocked` to it.                            | none                             | Yes      |
| `--comment`          | The comment to post.                                                                                       | none                             | Yes      |
| `--confirm`          | Post the comments. Without it, commenter only searches.                                                    | off                              | No       |
| `--updated`          | Match only issues not updated for at least this long. `0` disables the filter.                             | `2h`                             | No       |
| `--ceiling`          | Maximum number of issues to process per run, in dry runs too. `0` means no limit.                          | `3`                              | No       |
| `--dedupe`           | Skip an issue that already has the same comment: `none`, `latest` (the most recent comment only) or `any`. | `none`                           | No       |
| `--template`         | Render `--comment` as a Go template.                                                                       | off                              | No       |
| `--endpoint`         | GitHub API endpoint, such as a ghproxy service. Repeatable.                                                | `https://api.github.com`         | No       |
| `--graphql-endpoint` | GitHub GraphQL endpoint.                                                                                   | `https://api.github.com/graphql` | No       |

`--query` takes GitHub's
[issue and pull request search syntax](https://docs.github.com/en/search-github/searching-on-github/searching-issues-and-pull-requests).
`--include-closed`, `--include-locked` and `--include-archived` remove the matching filter from the query.

## Common kubernetes-test-infra-commenter use cases

### Comment with a template

With `--template`, `--comment` can use `.Org`, `.Repo`, `.Number` and the issue's fields, such as `.Issue.User.Login`,
`.Issue.Title` and `.Issue.HTMLURL`. This example mentions each pull request's author, and `--dedupe=latest` skips pull
requests whose most recent comment is already this text:

```bash
$ docker run --rm \
  -v "$PWD/github-token:/etc/github-token/token:ro" \
  dhi.io/kubernetes-test-infra-commenter:<tag> \
  --token=/etc/github-token/token \
  --query='repo:my-org/my-repo is:pr label:needs-rebase' \
  --template \
  --comment='@{{.Issue.User.Login}}: {{.Org}}/{{.Repo}}#{{.Number}} needs a rebase.' \
  --dedupe=latest \
  --ceiling=10 \
  --confirm
```

### Run as a Prow periodic job

To migrate a Prow job, replace the image and make sure the build cluster can pull from its registry. Create a registry
pull Secret named `dhi-registry` in the namespace where Prow creates the job Pod, using credentials for `dhi.io` (or
your mirror). See [Use DHI with Kubernetes](https://docs.docker.com/dhi/how-to/use/#use-with-kubernetes). If the Pod's
service account or node already provides those credentials, omit `imagePullSecrets`. Running `docker login` on your
workstation does not configure the cluster.

`command: [commenter]` works because `commenter` is on `PATH`. Create a separate `github-token` Secret in the Prow job
Pod's namespace for GitHub API requests. The Secret must have a key named `token`: the volume mounts it as
`/etc/github-token/token`, the file passed to `--token`. The default mode `0644` lets uid 65532 read it:

```yaml
periodics:
- name: my-org-stale-comment
  interval: 24h
  decorate: true
  spec:
    imagePullSecrets:
    - name: dhi-registry
    containers:
    - image: dhi.io/kubernetes-test-infra-commenter:<tag>
      command:
      - commenter
      args:
      - --query=repo:my-org/my-repo label:lifecycle/stale
      - --updated=720h
      - --token=/etc/github-token/token
      - --comment=This issue has had no activity for 30 days.
      - --ceiling=10
      - --confirm
      volumeMounts:
      - name: token
        mountPath: /etc/github-token
        readOnly: true
    volumes:
    - name: token
      secret:
        secretName: github-token
```

Add `--endpoint` to send requests through your ghproxy, as upstream's jobs do. commenter writes no files, so the
container works with a read-only root filesystem.

### Use GitHub Enterprise Server or a private CA

Point `--endpoint` and `--graphql-endpoint` at your server. If its certificate is signed by a private CA, mount a CA
bundle and set `SSL_CERT_FILE` to `/etc/ssl/custom/ca.crt` as shown below. This selects the mounted trust bundle without
changing `/etc/ssl/certs/ca-certificates.crt` on disk. Include every CA commenter needs to trust in the mounted bundle:

```bash
$ docker run --rm \
  -v "$PWD/github-token:/etc/github-token/token:ro" \
  -v "$PWD/ca.crt:/etc/ssl/custom/ca.crt:ro" \
  -e SSL_CERT_FILE=/etc/ssl/custom/ca.crt \
  dhi.io/kubernetes-test-infra-commenter:<tag> \
  --endpoint=https://github.example.com/api/v3 \
  --graphql-endpoint=https://github.example.com/api/graphql \
  --token=/etc/github-token/token \
  --query='repo:my-org/my-repo label:lifecycle/stale' \
  --updated=720h \
  --comment='This issue has had no activity for 30 days.'
```

When commenter does not trust the server's certificate, it retries the search without logging anything for several
minutes, then exits with `tls: failed to verify certificate`.

### Pick a tag

Upstream publishes no releases. Tags are dates: `2026.10.24` is the date of the last upstream commit that changed
commenter, and is built from the same source as upstream's `v20261024-ae3a7551e2`. The year (`2026`) and month
(`2026.10`) tags follow the newest date. Tags without a distribution, such as `2026.10.24`, are Debian 13, the same as
`2026.10.24-debian13`; the Alpine tags end in `-alpine3.24` or `-alpine`.

## Non-hardened images vs. Docker Hardened Images

| Upstream                              | This image                                                                                 |
| ------------------------------------- | ------------------------------------------------------------------------------------------ |
| Runs as root                          | Runtime and FIPS tags run as uid and gid 65532; `-dev` tags run as root                    |
| Includes a BusyBox shell and `apk`    | Runtime tags have no shell or package manager; `-dev` tags have a shell and `apt` or `apk` |
| `linux/amd64` only                    | `linux/amd64` and `linux/arm64`                                                            |
| Sends `User-Agent: unset/0` to GitHub | Sends `User-Agent: commenter/<upstream tag>`, for example `commenter/v20261024-ae3a7551e2` |
| Tags `v<date>-<commit>`               | Date tags (see [Pick a tag](#pick-a-tag))                                                  |

The entrypoint is `/ko-app/commenter`, as upstream.

### Token file

commenter must read the token file as uid 65532 on runtime and FIPS tags. Upstream ran as root, so a token that only
root can read worked there and fails here with `Error starting secrets agent: ... permission denied`. To fix it:

- With Docker, make the file readable by uid 65532, or run as the file's owner with `--user "$(id -u):$(id -g)"`.
- In Kubernetes, keep the Secret volume's default mode (`0644`). If you set `defaultMode` to `0400` or `0600`, also set
  `fsGroup: 65532` in the pod's `securityContext`, so the token file belongs to group 65532 and is group-readable.

### FIPS tags

FIPS variants are available through Docker Hardened Images Select and Enterprise. Follow
[Use a FIPS variant](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant) to mirror the
repository into your organization's namespace. Use the mirrored image with a `-fips` tag, such as
`<your-namespace>/dhi-kubernetes-test-infra-commenter:2026.10.24-debian13-fips`. Authenticate to the mirror's registry;
for Prow, configure its credentials in the job Pod's namespace as described above.

On the FIPS tags, commenter is built with the Go Cryptographic Module for FIPS 140-3 and runs with FIPS mode on by
default, so its TLS connections, including to GitHub, use that module. No flag or environment variable is needed. The
tags also include OpenSSL with its FIPS provider and set `SSL_CERT_FILE` to `/etc/ssl/certs/ca-certificates.crt`.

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
