## How to use this image

The standard examples use the public image. If you've mirrored the repository for your own use (for example, to your
Docker Hub namespace), update your commands to reference the mirrored image instead of the public one. The
[FIPS examples](#fips-variants) show how to reference an entitled mirror.

For example:

- Public image: `dhi.io/holmesgpt:<tag>`
- Mirrored image: `<your-namespace>/dhi-holmesgpt:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start a HolmesGPT image

HolmesGPT is an AI agent that investigates incidents and alerts by asking a large language model (LLM) to call tools
such as `kubectl`, `helm`, Prometheus queries and log searches. The image entrypoint is `python holmes_cli.py`, run from
`/app`, so the arguments you pass to `docker run` are HolmesGPT CLI commands. For the full CLI, configuration and
toolset reference, see the upstream documentation at https://holmesgpt.dev/.

The runtime image contains the commands that HolmesGPT's default toolsets run: `kubectl` 1.37, Helm 3, the Argo CD CLI
3.6, `bash`, GNU coreutils, findutils, grep, sed and gawk, plus `curl`, `jq`, `git`, `dig` and `tcpdump`. Because
HolmesGPT runs tool commands through a shell, this runtime image includes `bash` and `/bin/sh`, unlike most Docker
Hardened runtime images. It still contains no package manager and no `pip`.

Print the HolmesGPT version:

```bash
docker run --rm dhi.io/holmesgpt:0.50.0 version
```

### Investigate a Kubernetes cluster from the command line

HolmesGPT needs a working LLM API key and access to the systems it investigates. The container sees only the files you
mount, so give it a self-contained kubeconfig. `kubectl config view --minify --flatten` writes the current context with
its CA certificate and client credentials, including the private key, embedded instead of referenced by path. Write it
to a new temporary file, which `mktemp` creates readable only by you (mode `0600`):

```bash
HOLMES_KUBECONFIG="$(mktemp)"
kubectl config view --minify --flatten > "$HOLMES_KUBECONFIG"
```

The runtime image runs as UID 65532, which can't read that file. Run the container as your own UID, point `HOME` at the
writable `/tmp` directory, and mount the file read-only:

```bash
docker run --rm \
  --user "$(id -u):$(id -g)" -e HOME=/tmp \
  -e KUBECONFIG=/kubeconfig \
  --mount type=bind,src="$HOLMES_KUBECONFIG",dst=/kubeconfig,readonly \
  -e OPENAI_API_KEY="$OPENAI_API_KEY" \
  dhi.io/holmesgpt:0.50.0 ask "what pods are unhealthy and why?" --model=gpt-4.1 --no-interactive
```

Delete the copy when you're done:

```bash
rm -f "$HOLMES_KUBECONFIG"
```

If the context authenticates with an `exec` credential plugin (for example `aws`, `gcloud` or `kubelogin`), that plugin
isn't in the image, so use a context with a token or client certificate instead.

HolmesGPT checks which toolsets it can use, runs the tools the model asks for, and prints the answer after `AI:`. To use
another provider, set that provider's key (for example `ANTHROPIC_API_KEY`) and pass its LiteLLM model name to
`--model`; see https://holmesgpt.dev/ for supported providers. If the API server address in your kubeconfig is on the
host's loopback interface (for example, a kind or minikube cluster), add `--network host`.

### Run the HTTP API server

The HolmesGPT Helm chart runs the API server with `python3 -u server.py` instead of the CLI entrypoint. To do the same
with Docker, override the entrypoint. Publish port 5050 on loopback only and generate a fresh API key for each launch:

```bash
HOLMES_API_KEY="$(openssl rand -hex 32)" &&
docker run -d --name holmesgpt -p 127.0.0.1:5050:5050 \
  -e OPENAI_API_KEY="$OPENAI_API_KEY" \
  -e MODEL=gpt-4.1 \
  -e HOLMES_API_KEY="$HOLMES_API_KEY" \
  --entrypoint python3 \
  dhi.io/holmesgpt:0.50.0 -u server.py
```

`/healthz` and `/readyz` don't require the API key. Every other endpoint needs it in an `X-API-Key` header or as an
`Authorization: Bearer` token:

```bash
curl http://127.0.0.1:5050/healthz
curl -H "X-API-Key: $HOLMES_API_KEY" http://127.0.0.1:5050/api/info
curl -X POST http://127.0.0.1:5050/api/chat \
  -H "Content-Type: application/json" \
  -H "X-API-Key: $HOLMES_API_KEY" \
  -d '{"ask": "What pods are failing in the default namespace?"}'
```

`/api/info` reports the HolmesGPT version and the configured models. `/api/chat` returns JSON whose `analysis` field
holds the answer. Chat requests need a valid provider key, and answering the sample question also needs Kubernetes
access, for example the self-contained kubeconfig from the previous section, mounted the same way. Without a valid key,
`/api/chat` returns an error whose `detail` field holds the provider's message. The status code depends on how the
provider's error is classified: for example, OpenAI's "Incorrect API key provided" returns HTTP 401, and a missing key
returns HTTP 500. Check `detail` rather than the status code.

### Environment variables

| Variable                              | Description                                                                                   | Default           | Required       |
| ------------------------------------- | --------------------------------------------------------------------------------------------- | ----------------- | -------------- |
| `OPENAI_API_KEY`, `ANTHROPIC_API_KEY` | Credentials for the LLM provider. Other LiteLLM providers use their own variables.            | None              | Yes            |
| `MODEL`                               | LiteLLM model name the API server uses.                                                       | None              | For the server |
| `HOLMES_API_KEY`                      | Requires this key on every API endpoint except `/healthz` and `/readyz`.                      | Unset             | No             |
| `HOLMES_HOST`, `HOLMES_PORT`          | Address and port the API server listens on.                                                   | `0.0.0.0`, `5050` | No             |
| `CERTIFICATE`                         | Base64-encoded PEM CA certificate to trust for outbound TLS, for example a private LLM proxy. | Unset             | No             |

### Deploy with the HolmesGPT Helm chart

The upstream `robusta/holmes` chart runs `python3 -u server.py` with a read-only root filesystem and an `emptyDir`
volume at `/tmp`, which matches what this image needs. When you set `skillRepos`, the chart also sets
`SKILL_REPOS_DIR=/var/holmes/skill-repos` and mounts a writable `emptyDir` there (`skillReposVolumeSize`, 1 GiB by
default). Its pre-stop hook runs `bash`, which the image includes. Point the chart at the hardened image and set the pod
security context to the image's numeric user. Create an image pull secret for `dhi.io` named `dhi-pull-secret` and a
Secret named `holmes-secrets` with your provider key in the release namespace, then use these values:

```yaml
registry: dhi.io
image: holmesgpt:0.50.0
imagePullSecrets:
  - name: dhi-pull-secret

podSecurityContext:
  runAsNonRoot: true
  runAsUser: 65532
  runAsGroup: 65532
  fsGroup: 65532

additionalEnvVars:
  - name: OPENAI_API_KEY
    valueFrom:
      secretKeyRef:
        name: holmes-secrets
        key: openai-api-key

modelList:
  gpt-4.1:
    api_key: "{{ env.OPENAI_API_KEY }}"
    model: openai/gpt-4.1
    temperature: 0
```

```bash
helm repo add robusta https://robusta-charts.storage.googleapis.com
helm install holmes robusta/holmes --version 0.50.0 -f values.yaml
```

The chart enables API key authentication by default and stores the generated key in the `holmes-holmes-api-auth` Secret.

## Non-hardened images vs. Docker Hardened Images

- **Non-root user:** The upstream `robustadev/holmes` image runs as root with `HOME=/root`. The non-dev variants of this
  image run as UID 65532 with `HOME=/home/nonroot`, so HolmesGPT keeps its state in `/home/nonroot/.holmes`. Mount files
  under `/home/nonroot` instead of `/root`, and make sure mounted files are readable by UID 65532, or run the container
  as your own UID as shown above.
- **Bundled CLIs:** `kubectl` comes from the 1.37 line, `helm` from Helm 3 and `argocd` from Argo CD 3.6. Upstream
  0.50.0 bundles Argo CD 3.3, which has reached end of life.
- **Skill repositories:** `/var/holmes/skill-repos`, the directory the Helm chart uses for `SKILL_REPOS_DIR`, exists and
  is owned by UID 65532, so it works without a volume when the container filesystem is writable, as it is by default in
  Docker. With a read-only root filesystem, mount a writable volume at the `SKILL_REPOS_DIR` path. The Helm chart does
  this when `skillRepos` is set.
- **Packet capture:** `tcpdump` is included, but UID 65532 can't open packet sockets, so captures fail in the non-dev
  variants with a permission error. See [Packet capture](#packet-capture).
- **Custom CA certificates:** `CERTIFICATE` works for the nonroot user. HolmesGPT writes the combined bundle to
  `/tmp/custom_ca.pem`, so keep `/tmp` writable when you use a read-only root filesystem.
- **Update check:** Interactive CLI sessions don't contact `api.robusta.dev` to check for a newer HolmesGPT release.
- **Not included:** Poetry and its leftover packages, which upstream's build installs, and the optional `hf_xet`
  accelerator for Hugging Face downloads. Hugging Face downloads use regular HTTP transfers instead.

### Packet capture

To capture traffic, run `tcpdump` as root with the `NET_RAW` capability, which Docker grants by default. No variant
grants it to the nonroot user. For example, to watch the API server started above, run this command and then send the
server a request:

```bash
docker run --rm --user 0 --network container:holmesgpt \
  --entrypoint tcpdump \
  dhi.io/holmesgpt:0.50.0 -i any -nn -c 4 tcp port 5050
```

In Kubernetes, capture from a separate diagnostic container, such as an ephemeral debug container or a sidecar, and keep
HolmesGPT itself nonroot. Where your pod security policy allows it, set `runAsUser: 0` and `runAsNonRoot: false` in that
container's `securityContext`, overriding the pod-level `runAsNonRoot: true` from the chart values above, and add the
`NET_RAW` capability. On Debian-based tags also add `SETUID` and `SETGID`: as root, `tcpdump` switches to its `tcpdump`
user after it opens the capture device.

### FIPS variants

In the FIPS variants, Python's `ssl` and `hashlib` modules, the `cryptography` and `grpcio` packages, `librdkafka` (used
by the Kafka toolset) and `libcurl` (used by `curl` and by `git` over HTTPS) use the OpenSSL FIPS provider. The bundled
`kubectl`, `helm` and `argocd` binaries are built with the Go Cryptographic Module and run in FIPS 140-3 mode by
default. The FIPS variants set `OPENSSL_CONF` and `OPENSSL_MODULES` to load the FIPS provider. They don't set
`SSL_CERT_FILE`, so use `CERTIFICATE` to add a private CA.

FIPS tags require an entitlement. Follow
[Mirror a Docker Hardened Image repository](https://docs.docker.com/dhi/how-to/mirror/) to mirror the entitled
repository. For example, if you mirrored it to `docker.io/myorg/dhi-holmesgpt`, log in to Docker Hub and run:

```bash
docker login docker.io
docker run --rm docker.io/myorg/dhi-holmesgpt:0.50.0-debian13-fips version
```

For Helm, create a pull secret named `dockerhub-pull-secret` in the release namespace with credentials for `docker.io`
and access to the mirror. Save these overrides as `fips-values.yaml`. The chart joins `registry` and `image` with `/`.
Replace `myorg/dhi-holmesgpt` with your mirror's repository path:

```yaml
registry: docker.io
image: myorg/dhi-holmesgpt:0.50.0-debian13-fips
imagePullSecrets:
  - name: dockerhub-pull-secret
```

```bash
helm install holmes robusta/holmes --version 0.50.0 -f values.yaml -f fips-values.yaml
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
