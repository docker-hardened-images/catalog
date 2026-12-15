## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kubernetes-remediation-mcp:<tag>`
- Mirrored image: `<your-namespace>/dhi-kubernetes-remediation-mcp:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

### What's included in this kubernetes-remediation-mcp image

This Docker Hardened kubernetes-remediation-mcp image includes:

- `kubernetes-remediation-mcp` — Robusta's Kubernetes Remediation MCP server, a HolmesGPT toolset. It exposes the
  `read_file_from_container`, `run_preapproved_kubectl_exec_command`, `run_preapproved_diagnostic_image`,
  `run_gpu_node_diagnostics`, `get_remediation_mcp_config`, and `run_kubectl_command` tools.
- `kubectl` — Kubernetes CLI from the 1.37 release line. The server invokes it for cluster operations, using the
  configured Kubernetes credentials (the pod's ServiceAccount in the deployments below).

The image has no entry point, like the upstream image. The default command,
`python kubernetes_remediation.py --transport http --host 0.0.0.0 --port 8000`, serves streamable HTTP MCP at
`http://<host>:8000/mcp`. HolmesGPT asks a human to approve each `run_kubectl_command` call. The other tools run without
approval, inside the limits that the server's allowlists set. Within those limits, the server can do whatever the
ServiceAccount's RBAC allows.

## Start a kubernetes-remediation-mcp image

The HTTP endpoint is unauthenticated unless you set `MCP_AUTH_TOKEN`. The human approval step lives in HolmesGPT, not in
the server, so without the token anyone who can reach port 8000 can call every tool, including cluster changes with the
server's credentials. The server logs a warning at startup when the token isn't set. Always set `MCP_AUTH_TOKEN`:

```bash
export MCP_AUTH_TOKEN="$(openssl rand -hex 32)"
docker run -d --name k8s-remediation-mcp -p 127.0.0.1:8000:8000 \
  -e MCP_AUTH_TOKEN \
  dhi.io/kubernetes-remediation-mcp:<tag>
```

The server takes a few seconds to start. Requests without the token are rejected:

```bash
curl -i -X POST http://localhost:8000/mcp \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"curl","version":"1.0"}}}'
```

```text
HTTP/1.1 401 Unauthorized
...
www-authenticate: Bearer

{"error": "Unauthorized: missing or invalid bearer token"}
```

With `Authorization: Bearer <token>`, the server returns `200 OK`, an `mcp-session-id` header, and the `initialize`
result:

```bash
curl -i -X POST http://localhost:8000/mcp \
  -H "Authorization: Bearer $MCP_AUTH_TOKEN" \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"curl","version":"1.0"}}}'
```

The container has no Kubernetes credentials, so tool calls that run `kubectl` fail outside a cluster. Deploy the server
in the cluster as shown in [Common kubernetes-remediation-mcp use cases](#common-kubernetes-remediation-mcp-use-cases).
Stop the local server before you run the next example, which reuses its name and port:

```bash
docker rm -f k8s-remediation-mcp
```

### Environment variables

The server reads its policy from the environment. The following are the variables you are most likely to set. For the
full list, including the diagnostic-image, file-read, and GPU diagnostics settings, see the
[upstream configuration reference](https://github.com/robusta-dev/holmes-mcp-integrations/tree/master/servers/kubernetes-remediation#configuration).

| Variable                           | Description                                                                                                | Default                                                                               | Required |
| ---------------------------------- | ---------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------- | -------- |
| `MCP_AUTH_TOKEN`                   | Bearer token required on every HTTP request. Unset means unauthenticated.                                  | unset                                                                                 | Yes      |
| `KUBECTL_ALLOWED_COMMANDS`         | Verbs that `run_kubectl_command` accepts.                                                                  | `edit,patch,delete,scale,rollout,cordon,uncordon,drain,taint,label,annotate,run,exec` | No       |
| `KUBECTL_ALLOW_ARBITRARY_COMMANDS` | Set to `false` to disable `run_kubectl_command`, so only the auto-approved tools work.                     | `true`                                                                                | No       |
| `KUBECTL_DANGEROUS_FLAGS`          | Extra flags to block on `run_kubectl_command`, added to the built-in list of credential and context flags. | empty                                                                                 | No       |
| `KUBECTL_TIMEOUT`                  | Timeout in seconds for each `kubectl` command.                                                             | `60`                                                                                  | No       |
| `GPU_DIAG_ENABLED`                 | Set to `true` to enable `run_gpu_node_diagnostics`, which starts privileged pods on nodes.                 | `false`                                                                               | No       |
| `LOG_LEVEL`                        | Python log level.                                                                                          | `INFO`                                                                                | No       |

For example, to disable the approval-gated tool and shorten the timeout:

```bash
docker run -d --name k8s-remediation-mcp -p 127.0.0.1:8000:8000 \
  -e MCP_AUTH_TOKEN \
  -e KUBECTL_ALLOW_ARBITRARY_COMMANDS=false \
  -e KUBECTL_TIMEOUT=30 \
  dhi.io/kubernetes-remediation-mcp:<tag>
```

The server logs its effective policy at startup. Check it, then stop the container before the next example:

```bash
docker logs k8s-remediation-mcp
docker rm -f k8s-remediation-mcp
```

The server also loads variables from `/app/.env` when that file exists. For example, to keep the token in a file instead
of the environment:

```bash
printf 'MCP_AUTH_TOKEN=%s\n' "$(openssl rand -hex 32)" > .env
docker run -d --name k8s-remediation-mcp -p 127.0.0.1:8000:8000 \
  -v "$PWD/.env:/app/.env:ro" \
  dhi.io/kubernetes-remediation-mcp:<tag>
```

The file must be readable by the UID the container runs as. To stop the server, run:

```bash
docker rm -f k8s-remediation-mcp
```

### Run over stdio

For an MCP client that starts the server itself, override the command to drop the HTTP transport flags, and keep stdin
open with `-i`. `MCP_AUTH_TOKEN` applies only to the HTTP transport.

```bash
docker run --rm -i dhi.io/kubernetes-remediation-mcp:<tag> python kubernetes_remediation.py
```

## Common kubernetes-remediation-mcp use cases

To pull the image in Kubernetes, first follow the
[authentication instructions for DHI in Kubernetes](https://docs.docker.com/dhi/how-to/k8s/#authentication).

### Deploy with Kubernetes manifests

The upstream project publishes the manifests that go with the server in
[`servers/kubernetes-remediation`](https://github.com/robusta-dev/holmes-mcp-integrations/tree/master/servers/kubernetes-remediation):

- `rbac.yaml` creates the `kubernetes-remediation-mcp-sa` ServiceAccount and binds it to a scoped ClusterRole. The
  ClusterRole doesn't grant access to Secrets.
- `service.yaml` exposes port 8000 as the `kubernetes-remediation-mcp` Service.
- `networkpolicy.yaml` admits traffic to port 8000 from pods labeled `app: holmes` in the MCP server's namespace. Check
  that the label matches your HolmesGPT pods.

Use a `kubectl` context set to the MCP server's namespace for all commands below. Download the upstream RBAC manifest:

```bash
curl -fsSLo rbac.yaml https://raw.githubusercontent.com/robusta-dev/holmes-mcp-integrations/master/servers/kubernetes-remediation/rbac.yaml
```

If the MCP server runs outside `default`, edit `subjects[0].namespace` in the `ClusterRoleBinding` in `rbac.yaml` to
match the server's namespace. This makes the binding refer to the ServiceAccount created in that namespace.

Apply the local manifest and create the token Secret:

```bash
kubectl apply -f rbac.yaml
kubectl create secret generic kubernetes-remediation-mcp-auth \
  --from-literal=token="$(openssl rand -hex 32)"
```

Save the following Deployment as `kubernetes-remediation-mcp.yaml`. It runs as the image's nonroot user (UID 65532) with
a read-only root filesystem. The server and its `kubectl` calls need no writable paths, so it needs no volumes.

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: kubernetes-remediation-mcp
  labels:
    app: kubernetes-remediation-mcp
spec:
  replicas: 1
  selector:
    matchLabels:
      app: kubernetes-remediation-mcp
  template:
    metadata:
      labels:
        app: kubernetes-remediation-mcp
    spec:
      serviceAccountName: kubernetes-remediation-mcp-sa
      imagePullSecrets:
        - name: <secret name>
      securityContext:
        runAsNonRoot: true
        runAsUser: 65532
        runAsGroup: 65532
      containers:
        - name: mcp-server
          image: dhi.io/kubernetes-remediation-mcp:<tag>
          ports:
            - name: http
              containerPort: 8000
          env:
            - name: MCP_AUTH_TOKEN
              valueFrom:
                secretKeyRef:
                  name: kubernetes-remediation-mcp-auth
                  key: token
          readinessProbe:
            tcpSocket:
              port: 8000
          securityContext:
            readOnlyRootFilesystem: true
            allowPrivilegeEscalation: false
            capabilities:
              drop: ["ALL"]
```

Download the upstream NetworkPolicy:

```bash
curl -fsSLo networkpolicy.yaml https://raw.githubusercontent.com/robusta-dev/holmes-mcp-integrations/master/servers/kubernetes-remediation/networkpolicy.yaml
```

If HolmesGPT runs in a different namespace, edit `networkpolicy.yaml` before applying it. In the same ingress `from`
entry as the `podSelector` matching `app: holmes`, add a `namespaceSelector` that matches `kubernetes.io/metadata.name`
to the HolmesGPT namespace. Keeping both selectors in one entry requires both to match.

Apply the Deployment with the upstream Service and your local copy of the NetworkPolicy:

```bash
kubectl apply -f kubernetes-remediation-mcp.yaml \
  -f https://raw.githubusercontent.com/robusta-dev/holmes-mcp-integrations/master/servers/kubernetes-remediation/service.yaml \
  -f networkpolicy.yaml
kubectl rollout status deployment/kubernetes-remediation-mcp
```

To check the endpoint from your workstation, forward the port in one terminal:

```bash
kubectl port-forward service/kubernetes-remediation-mcp 8000:8000
```

Then send an `initialize` request with the token from the Secret:

```bash
TOKEN=$(kubectl get secret kubernetes-remediation-mcp-auth -o jsonpath='{.data.token}' | base64 -d)
curl -X POST http://localhost:8000/mcp \
  -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"curl","version":"1.0"}}}'
```

Point HolmesGPT at `http://kubernetes-remediation-mcp.default.svc.cluster.local:8000/mcp` with `mode: streamable-http`.
Replace `default` in the URL with the MCP server's namespace if it differs. Send the token in the toolset's
`extra_headers`, and list `run_kubectl_command` under `approval_required_tools`. See
[HTTP transport authentication](https://github.com/robusta-dev/holmes-mcp-integrations/tree/master/servers/kubernetes-remediation#http-transport-authentication)
in the upstream README.

### HolmesGPT Helm chart

The [HolmesGPT Helm chart](https://github.com/HolmesGPT/holmesgpt/tree/master/helm/holmes) can also deploy this server
as its `mcpAddons.kubernetesRemediation` add-on. As of chart version 0.49.0, the chart sets `runAsUser: 1000` on the
add-on's Deployment and on its token bootstrap Job, and has no value to change that UID, so it can't run the server as
the image's nonroot user (UID 65532). To run with the image's own identity, deploy the server with the Kubernetes
manifests in [Deploy with Kubernetes manifests](#deploy-with-kubernetes-manifests), leave the chart's add-on disabled,
and point the HolmesGPT toolset at the Service as described there.

## Non-hardened images vs. Docker Hardened Images

- **User:** The upstream image runs as UID 1000. The runtime variants run as `nonroot` (UID 65532), and the dev variants
  run as root. Nothing in the image depends on which UID runs it, so manifests that override the UID, such as
  `runAsUser: 1000`, still run. Files you mount, such as `/app/.env`, must be readable by the UID the container runs as.
- **`/app`:** `/app/kubernetes_remediation.py` is a symlink to
  `/usr/lib/kubernetes-remediation-mcp/kubernetes_remediation.py`, and there's no `requirements.txt`. `/app` is owned by
  root. The upstream `/app` holds a copy of the script and `requirements.txt` and is owned by UID 1000.
- **Python:** The image uses Python 3.13. The upstream image uses Python 3.11. The server's dependencies are installed
  in a virtual environment at `/usr/lib/kubernetes-remediation-mcp`, which is first on `PATH`, so `python` and `python3`
  both run with them.
- **kubectl:** The image ships kubectl 1.37, at `/usr/bin/kubectl` with a symlink at `/usr/local/bin/kubectl`. The
  upstream image installs the current Kubernetes stable release at build time. Check that kubectl 1.37 is within the
  [supported version skew](https://kubernetes.io/releases/version-skew-policy/#kubectl) of your clusters.
- **No shell:** The upstream image includes a shell. The runtime variants don't include a shell or a package manager, so
  you can't `kubectl exec` into the server pod with `sh`. Use a `-dev` variant for debugging.

### FIPS variants

The upstream project doesn't publish a FIPS image. In the `-fips` and `-fips-dev` variants:

- Python's `ssl` and `hashlib` modules and the `cryptography` package use the system OpenSSL with its FIPS provider.
  Algorithms that FIPS doesn't allow are refused. For example, with a FIPS tag:

  ```bash
  docker run --rm dhi.io/kubernetes-remediation-mcp:<tag> python -c "import hashlib; hashlib.md5()"
  ```

  fails with `_hashlib.UnsupportedDigestmodError: [digital envelope routines] unsupported`.

- `kubectl` is built with the Go Cryptographic Module, and FIPS mode is on by default.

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
