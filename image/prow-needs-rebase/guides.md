## How to use this image

All examples in this guide use the public image, except the FIPS example in [FIPS variants](#fips-variants). FIPS
variants are distributed through an entitled mirror, so that example uses a mirrored reference. If you've mirrored the
repository for your own use (for example, to your Docker Hub namespace), update your commands to reference the mirrored
image instead of the public one. To mirror a repository, see
[Mirror a Docker Hardened Image repository](https://docs.docker.com/dhi/how-to/mirror/).

For example:

- Public image: `dhi.io/prow-needs-rebase:<tag>`
- Mirrored image: `<your-namespace>/dhi-prow-needs-rebase:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

needs-rebase is a Prow external plugin. Prow's `hook` component forwards GitHub webhooks to it. When GitHub reports that
a pull request can't be merged, needs-rebase adds the `needs-rebase` label and the comment `PR needs rebase.`. When the
pull request can be merged again, it removes the label and deletes that comment. Pull requests opened by Dependabot get
the comment `rebase` instead, which asks Dependabot to rebase; needs-rebase doesn't delete it. It also searches all open
pull requests in the configured repositories at startup and then every `--update-period` (default `24h`). The plugin is
documented upstream at https://docs.prow.k8s.io/docs/components/plugins/. This image is the hardened stand-in for
`us-docker.pkg.dev/k8s-infra-prow/images/needs-rebase`.

Upstream publishes no releases. It builds every commit to Prow's main branch and tags the image `v<YYYYMMDD>-<commit>`.
This image is versioned by the date of the upstream commit, as `YYYY.MM.DD`, and the `YYYY.MM` and `YYYY` tags follow
the newest build. Debian 13 tags have no distribution suffix or end in a suffix such as `-debian13` or `-debian`, and
Alpine 3.24 tags end in a suffix such as `-alpine3.24` or `-alpine`. Variants add `-dev`, `-fips`, or `-fips-dev` at the
end of the tag.

## Start a Prow needs-rebase image

The entrypoint is `/ko-app/needs-rebase`, the same path as in the upstream image, and the image sets no command.
Arguments that you pass to the container are needs-rebase flags. Runtime tags, including `-fips` tags, run as uid and
gid 65532 and contain no shell. `-dev` tags run as root and include a shell and a package manager.

### Show the available flags

needs-rebase has no version flag. To list its flags, run:

```bash
docker run --rm dhi.io/prow-needs-rebase:<tag> --help
```

The list includes `--metrics-port` and `--pprof-port`, but needs-rebase serves neither metrics nor pprof.

### Basic usage

needs-rebase exits at startup unless it can read two files:

- `/etc/webhook/hmac` (`--hmac-secret-file`): the webhook secret. Use the same file as Prow's `hook`, because hook
  forwards GitHub's signature with each event. needs-rebase trims whitespace around the content, so a trailing newline
  doesn't matter. The file holds either a single secret, which is used for every repository, or a YAML map of secrets in
  the format that hook uses. A map is keyed by `<org>/<repo>`, `<org>`, or `*`, and needs-rebase uses the most specific
  key that matches the event's repository.
- `/etc/plugins/plugins.yaml` (`--plugin-config`): Prow's plugin configuration. The `external_plugins` section tells
  hook which repositories' events to forward to needs-rebase, and needs-rebase's periodic search covers only those
  repositories. needs-rebase doesn't apply this list to the events it receives: it handles every `pull_request` and
  `issue_comment` event with a valid signature.

A secret map looks like this, with one or more secrets per key:

```yaml
'<org>/<repo>':
  - value: <secret>
    created_at: 2026-01-01T00:00:00Z
'*':
  - value: <secret>
    created_at: 2026-01-01T00:00:00Z
```

The examples in this guide use a single secret. Create both files. Replace `<org>/<repo>` with your repository, or with
an organization name to enable needs-rebase for all of its repositories. The files must be readable by uid 65532.

```bash
openssl rand -hex 20 > hmac
cat > plugins.yaml <<'EOF'
external_plugins:
  <org>/<repo>:
    - name: needs-rebase
      events:
        - issue_comment
        - pull_request
EOF
chmod 0644 hmac plugins.yaml
```

Start needs-rebase with the files mounted read-only:

```bash
docker run -d --name needs-rebase -p 8888:8888 -p 8081:8081 \
  -v "$PWD/hmac:/etc/webhook/hmac:ro" \
  -v "$PWD/plugins.yaml:/etc/plugins/plugins.yaml:ro" \
  dhi.io/prow-needs-rebase:<tag>
```

needs-rebase listens on these ports:

- `8888`: GitHub webhooks forwarded by hook (`--port`)
- `8081`: liveness at `/healthz` and readiness at `/healthz/ready` (`--health-port`)

Check that it's ready. The readiness endpoint returns `OK`:

```bash
curl http://localhost:8081/healthz/ready
```

Send it a signed `ping` event, the way hook forwards an event from GitHub. This command signs with the whole content of
`hmac`, so it works only with a single-secret file:

```bash
payload='{"zen":"Design for failure.","hook_id":1}'
signature=$(printf '%s' "$payload" | openssl dgst -sha256 -hmac "$(cat hmac)" | awk '{print $NF}')
curl -sS http://localhost:8888/ \
  -H 'Content-Type: application/json' \
  -H 'X-GitHub-Event: ping' \
  -H 'X-GitHub-Delivery: 1' \
  -H "X-Hub-Signature-256: sha256=$signature" \
  -d "$payload"
```

The response is `Event received. Have a nice day.` needs-rebase accepts only `X-Hub-Signature-256` (HMAC-SHA256)
signatures. It answers a request with a missing or wrong signature with `403 Forbidden`.

This container makes no changes on GitHub, for two reasons:

- `--dry-run` defaults to `true`. needs-rebase still reads from GitHub, but it doesn't add or remove labels or comments.
- `--github-token-path` has no default, so needs-rebase uses an anonymous GitHub client. GitHub rejects the anonymous
  search for open pull requests, and needs-rebase logs `Error during periodic update of all PRs.` with
  `401 Unauthorized`.

`--log-level` defaults to `debug`. Pass `--log-level=info` for less output.

The other `docker run` examples in this guide are alternatives to this one. They reuse the container name `needs-rebase`
and host port 8888, so each starts by removing the previous container:

```bash
docker rm -f needs-rebase
```

## Common Prow needs-rebase use cases

### Label pull requests

To label pull requests, give needs-rebase a GitHub token and set `--dry-run=false`. The token needs permission to read
pull requests and to write labels and comments in the configured repositories. Replace `<github-token>` with your token:

```bash
docker rm -f needs-rebase
# Create github-token owner-only, and refuse to overwrite an existing file, so its old mode is never kept.
(umask 077 && set -C && printf '%s' '<github-token>' > github-token) \
  && chmod 0400 github-token \
  && sudo chown 65532 github-token \
  && docker run -d --name needs-rebase -p 8888:8888 -p 8081:8081 \
  -v "$PWD/hmac:/etc/webhook/hmac:ro" \
  -v "$PWD/plugins.yaml:/etc/plugins/plugins.yaml:ro" \
  -v "$PWD/github-token:/etc/github/oauth:ro" \
  dhi.io/prow-needs-rebase:<tag> \
  --dry-run=false --github-token-path=/etc/github/oauth
```

If `github-token` already exists, the write stops and the rest of the command does not run. Remove the old file with
`rm github-token` before you run the command again.

To authenticate as a GitHub App instead of with a token, replace `--github-token-path` with `--github-app-id` and
`--github-app-private-key-path`, as in the Kubernetes example below.

### Point needs-rebase at ghProxy

Prow's documentation recommends sending GitHub API requests through ghProxy, a caching proxy. The `--github-endpoint`
flags apply only to REST requests; the second one is the fallback when ghProxy is unavailable. The periodic search for
pull requests is a GraphQL request, which goes to `--github-graphql-endpoint` (default
`https://api.github.com/graphql`). To send it through ghProxy too, as Prow's starter deployment does for its own
components, set all three flags:

```text
--github-endpoint=http://ghproxy
--github-endpoint=https://api.github.com
--github-graphql-endpoint=http://ghproxy/graphql
```

Replace `http://ghproxy` with the address of your instance. In the Kubernetes example below, `http://ghproxy` is the
ghProxy Service in the `prow` namespace.

### Use GitHub Enterprise Server

Set `--github-endpoint` and `--github-graphql-endpoint` to your server's API endpoints. If your server's certificate is
signed by a private certificate authority, mount the CA certificate and point `SSL_CERT_FILE` at it. This example also
uses the `github-token` file from the previous section. Replace `<ghe-host>` with your server's host name:

```bash
docker rm -f needs-rebase
docker run -d --name needs-rebase -p 8888:8888 -p 8081:8081 \
  -v "$PWD/hmac:/etc/webhook/hmac:ro" \
  -v "$PWD/plugins.yaml:/etc/plugins/plugins.yaml:ro" \
  -v "$PWD/github-token:/etc/github/oauth:ro" \
  -v "$PWD/ca.crt:/etc/ssl/private-ca.crt:ro" \
  -e SSL_CERT_FILE=/etc/ssl/private-ca.crt \
  dhi.io/prow-needs-rebase:<tag> \
  --dry-run=false --github-token-path=/etc/github/oauth \
  --github-endpoint=https://<ghe-host>/api/v3 \
  --github-graphql-endpoint=https://<ghe-host>/api/graphql
```

This adds your CA to the public CAs that needs-rebase already trusts. `SSL_CERT_FILE` replaces only the default bundle
file. needs-rebase also reads every certificate file in `/etc/ssl/certs`, and the image's bundle,
`/etc/ssl/certs/ca-certificates.crt`, is one of them.

To trust only your CA, mount it in a directory of its own and point both `SSL_CERT_FILE` and `SSL_CERT_DIR` at it.
Replace the CA mount and the `SSL_CERT_FILE` setting in the command above with these lines:

```text
  -v "$PWD/ca.crt:/etc/ssl/private-ca/ca.crt:ro" \
  -e SSL_CERT_FILE=/etc/ssl/private-ca/ca.crt \
  -e SSL_CERT_DIR=/etc/ssl/private-ca \
```

### Deploy on Kubernetes

Prow's starter deployment (`config/prow/cluster/starter/` in the Prow repository) doesn't include needs-rebase. The
following manifest adds a needs-rebase Deployment and Service to it, in the `prow` namespace. It reuses the starter's
`hmac-token` and `github-token` Secrets and its `plugins` ConfigMap, which hook also reads. Enable needs-rebase for your
repositories under `external_plugins` in that ConfigMap, as in `plugins.yaml` above. hook sends events to
`http://needs-rebase` by default, which is the Service below.

Create an image pull secret for `dhi.io` in the namespace:

```bash
kubectl -n prow create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<access-token>
```

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  namespace: prow
  name: needs-rebase
  labels:
    app: needs-rebase
spec:
  replicas: 1
  selector:
    matchLabels:
      app: needs-rebase
  template:
    metadata:
      labels:
        app: needs-rebase
    spec:
      imagePullSecrets:
        - name: dhi-pull-secret
      securityContext:
        runAsNonRoot: true
        runAsUser: 65532
        runAsGroup: 65532
      containers:
        - name: needs-rebase
          image: dhi.io/prow-needs-rebase:<tag>
          args:
            - --dry-run=false
            - --github-endpoint=http://ghproxy
            - --github-endpoint=https://api.github.com
            - --github-graphql-endpoint=http://ghproxy/graphql
            - --github-app-id=$(GITHUB_APP_ID)
            - --github-app-private-key-path=/etc/github/cert
            - --update-period=3h
          env:
            - name: GITHUB_APP_ID
              valueFrom:
                secretKeyRef:
                  name: github-token
                  key: appid
          ports:
            - name: http
              containerPort: 8888
          readinessProbe:
            httpGet:
              path: /healthz/ready
              port: 8081
          livenessProbe:
            httpGet:
              path: /healthz
              port: 8081
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop:
                - ALL
          volumeMounts:
            - name: hmac
              mountPath: /etc/webhook
              readOnly: true
            - name: github-token
              mountPath: /etc/github
              readOnly: true
            - name: plugins
              mountPath: /etc/plugins
              readOnly: true
      volumes:
        - name: hmac
          secret:
            secretName: hmac-token
        - name: github-token
          secret:
            secretName: github-token
        - name: plugins
          configMap:
            name: plugins
---
apiVersion: v1
kind: Service
metadata:
  namespace: prow
  name: needs-rebase
  labels:
    app: needs-rebase
spec:
  selector:
    app: needs-rebase
  ports:
    - name: http
      port: 80
      targetPort: 8888
```

- Secret and ConfigMap volumes default to mode `0644`, so uid 65532 can read the mounted files. If you set `defaultMode`
  to restrict them, use `0440` and add `fsGroup: 65532` to the pod's `securityContext`.
- The pod runs as uid and gid 65532, the user of this image's runtime tags. The upstream image sets no user, so it runs
  as root.
- needs-rebase writes nothing to the container's file system, so it runs with `readOnlyRootFilesystem: true` and no
  writable volumes.

## Non-hardened images vs. Docker Hardened Images

### Mounted files must be readable by uid 65532

The upstream image runs as root, so it can read secret and configuration files that only root can read. This image runs
as uid 65532. If it can't read the HMAC secret, it exits at startup with `Error starting secrets agent.` and
`permission denied`. The same applies to the plugin configuration, the GitHub token, and the GitHub App private key.
Make the files readable by uid 65532, for example with `chmod 0644`. On a shared host, make the file readable only by
uid 65532 instead, with `chmod 0400 <file>` followed by `sudo chown 65532 <file>`.

### FIPS variants

In FIPS variants, needs-rebase uses the Go Cryptographic Module for its TLS connections to GitHub and for webhook
signature checks, and the image includes the OpenSSL FIPS provider. The variants run with `fips140=on`, the Go default
for this build, and set no `GODEBUG`.

FIPS variants are distributed through an entitled mirror, not the public `dhi.io` repository. Before you pull one,
[mirror the repository](https://docs.docker.com/dhi/how-to/mirror/) to your namespace, then run `docker login` with the
account that owns the mirror. The example below uses the mirrored reference
`<your-namespace>/dhi-prow-needs-rebase:<tag>-fips`.

TLS connections use only FIPS-approved key exchange. A GitHub Enterprise Server or proxy that offers only X25519 fails
with `tls: handshake failure`. Offer P-256 as well.

If you set `GODEBUG=fips140=only`, use an HMAC secret of at least 14 bytes. With a shorter secret, needs-rebase panics
on every webhook with `crypto/hmac: use of keys shorter than 112 bits is not allowed in FIPS 140-only mode` and closes
the connection without a response. The 40-character secret from `openssl rand -hex 20` works:

```bash
docker rm -f needs-rebase
docker run -d --name needs-rebase -p 8888:8888 -p 8081:8081 \
  -v "$PWD/hmac:/etc/webhook/hmac:ro" \
  -v "$PWD/plugins.yaml:/etc/plugins/plugins.yaml:ro" \
  -e GODEBUG=fips140=only \
  <your-namespace>/dhi-prow-needs-rebase:<tag>-fips
```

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
