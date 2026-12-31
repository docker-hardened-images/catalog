## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kubernetes-mcp-server:<tag>`
- Mirrored image: `<your-namespace>/dhi-kubernetes-mcp-server:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start a kubernetes-mcp-server image

Like the upstream image, this image runs `/app/kubernetes-mcp-server` and sets `port = "8080"` in its default config. It
serves Streamable HTTP MCP at `http://<host>:8080/mcp`, with `/healthz`, `/stats`, and `/metrics` on the same port. It
uses a kubeconfig or the pod's ServiceAccount to call the Kubernetes API directly, without `kubectl`. Without
credentials it exits with `Error: unable to create kubernetes target provider`.

The HTTP endpoint has no authentication by default. Any client that reaches the port acts with the server's Kubernetes
credentials, so publish the port on `127.0.0.1` and give the server a dedicated, least-privilege identity, as described
in the upstream
[Kubernetes setup guide](https://github.com/containers/kubernetes-mcp-server/blob/main/docs/getting-started-kubernetes.md).

### Run with a kubeconfig

The runtime image runs as `nonroot` (UID 65532) with `HOME=/home/nonroot`, so the default kubeconfig location is
`/home/nonroot/.kube/config`:

```bash
docker run -d --name kubernetes-mcp-server -p 127.0.0.1:8080:8080 \
  -v "$HOME/.kube/config:/home/nonroot/.kube/config:ro" \
  dhi.io/kubernetes-mcp-server:<tag>
```

The file must be readable by UID 65532. On Linux, a kubeconfig with mode `0600` makes the container exit, and
`docker logs kubernetes-mcp-server` shows `open /home/nonroot/.kube/config: permission denied`. In that case, remove the
stopped container, which still holds the name, then run the container as your own UID and point `KUBECONFIG` at the
mounted file, because `HOME` is no longer `/home/nonroot`:

```bash
docker rm kubernetes-mcp-server
docker run -d --name kubernetes-mcp-server -p 127.0.0.1:8080:8080 \
  --user "$(id -u):$(id -g)" \
  -e KUBECONFIG=/kube/config \
  -v "$HOME/.kube/config:/kube/config:ro" \
  dhi.io/kubernetes-mcp-server:<tag>
```

The API server address in the kubeconfig must be reachable from inside the container. A server address such as
`https://127.0.0.1:6443`, which local clusters often use, refers to the container itself. On a Linux host, use
`--network host` instead of `-p`, and set `bind_address` in your own `config.toml` so that the server listens only on
loopback rather than on all of the host's interfaces. Like the previous example, this runs as your own UID, so a
kubeconfig with mode `0600` stays readable:

```toml
port = "8080"
bind_address = "127.0.0.1"
```

```bash
docker rm -f kubernetes-mcp-server
docker run -d --name kubernetes-mcp-server --network host \
  --user "$(id -u):$(id -g)" \
  -e KUBECONFIG=/kube/config \
  -v "$PWD/config.toml:/etc/kubernetes-mcp-server/config.toml:ro" \
  -v "$HOME/.kube/config:/kube/config:ro" \
  dhi.io/kubernetes-mcp-server:<tag>
```

### Check the server

The health endpoint returns `200 OK`:

```bash
curl -i http://localhost:8080/healthz
```

To call a tool, open an MCP session, confirm it, and then call `namespaces_list`:

```bash
SESSION=$(curl -s -D - -o /dev/null -X POST http://localhost:8080/mcp \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"curl","version":"1.0"}}}' \
  | awk 'tolower($1) == "mcp-session-id:" {print $2}' | tr -d '\r')

curl -s -X POST http://localhost:8080/mcp -H "Mcp-Session-Id: $SESSION" \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -d '{"jsonrpc":"2.0","method":"notifications/initialized"}'

curl -s -X POST http://localhost:8080/mcp -H "Mcp-Session-Id: $SESSION" \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -d '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"namespaces_list","arguments":{}}}'
```

The last request returns the cluster's namespaces as an event stream message:

```text
event: message
data: {"jsonrpc":"2.0","id":2,"result":{"content":[{"type":"text","text":"APIVERSION   KIND        NAME   ...
```

Stop the server before you run the next example, which reuses its name and port:

```bash
docker rm -f kubernetes-mcp-server
```

### Run over stdio

MCP clients that start the server themselves talk to it over stdin and stdout. Set `MCP_CONFIG_PATH` to an empty value
so that the server doesn't load the default configuration, which starts HTTP mode, and keep stdin open with `-i`:

```bash
docker run -i --rm \
  -e MCP_CONFIG_PATH= \
  -v "$HOME/.kube/config:/home/nonroot/.kube/config:ro" \
  dhi.io/kubernetes-mcp-server:<tag>
```

For example, in an MCP client configuration file that uses the `mcpServers` format, replace `/path/to/kubeconfig` with
the absolute path of your kubeconfig:

```json
{
  "mcpServers": {
    "kubernetes": {
      "command": "docker",
      "args": [
        "run", "-i", "--rm",
        "-e", "MCP_CONFIG_PATH=",
        "-v", "/path/to/kubeconfig:/home/nonroot/.kube/config:ro",
        "dhi.io/kubernetes-mcp-server:<tag>"
      ]
    }
  }
}
```

### Environment variables

Set the port, toolsets, and read-only mode in TOML; see the
[upstream configuration reference](https://github.com/containers/kubernetes-mcp-server/blob/main/docs/configuration.md).

- `MCP_CONFIG_PATH` defaults to `/etc/kubernetes-mcp-server/config.toml`. `--config` takes precedence. An empty value
  loads no file and starts stdio.
- `KUBECONFIG` supplies credentials if TOML doesn't set `kubeconfig`. By default the server uses `$HOME/.kube/config` or
  in-cluster credentials.

## Common kubernetes-mcp-server use cases

### Restrict the server to read-only tools

To change the configuration, mount your own `config.toml` over the default one. Keep `port` in it to stay in HTTP mode.
For example, `read_only = true` registers only tools that upstream marks as read-only:

```toml
port = "8080"
read_only = true
```

```bash
docker run -d --name kubernetes-mcp-server -p 127.0.0.1:8080:8080 \
  -v "$PWD/config.toml:/etc/kubernetes-mcp-server/config.toml:ro" \
  -v "$HOME/.kube/config:/home/nonroot/.kube/config:ro" \
  dhi.io/kubernetes-mcp-server:<tag>
```

Write tools such as `resources_delete` and `pods_exec` are then missing from `tools/list`, and calling one fails with
`unknown tool "resources_delete"`. For stdio, mount the file the same way without the `port` line. The server refuses to
start on an unknown key, for example `unknown config key "readonly" in /etc/kubernetes-mcp-server/config.toml`.

Upstream describes `read_only`, `disable_destructive`, `toolsets`, and `denied_resources` as best-effort guardrails. The
access control to rely on is the Kubernetes RBAC of the identity the server uses. To stop the server, run:

```bash
docker rm -f kubernetes-mcp-server
```

### Deploy in Kubernetes

To pull the image in Kubernetes, first follow the
[authentication instructions for DHI in Kubernetes](https://docs.docker.com/dhi/how-to/use/#use-with-kubernetes).

Both the manifest and Helm examples use a workstation-only port-forward. The MCP listener has no authentication and acts
with the pod's cluster-wide `view` permissions. A ClusterIP Service is reachable from other workloads even with Ingress
disabled. Use a cluster whose CNI enforces Kubernetes NetworkPolicy; do not deploy these examples without that
enforcement. NetworkPolicies are additive, so make sure no other policy allows ingress to these pods. Grant
`pods/portforward` in the `mcp` namespace only to trusted users. This policy restricts workload traffic; it does not
isolate the server from its node or authenticate MCP clients. Before deploying the server, verify deny-ingress
enforcement on your cluster with a test workload. After deployment, check that an ordinary pod cannot reach the Service
or pod IP and that the loopback port-forward still works.

Set `DOCKER_USERNAME` and `DOCKER_ACCESS_TOKEN` to your registry credentials, then create the namespace and pull secret:

```bash
kubectl create namespace mcp
kubectl -n mcp create secret docker-registry dhi-pull \
  --docker-server=dhi.io --docker-username="$DOCKER_USERNAME" --docker-password="$DOCKER_ACCESS_TOKEN"
```

Save this as `mcp-network-policy.yaml` and apply it before starting either workload. It denies ingress from other
workloads without restricting the server's outbound access to the Kubernetes API.

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: kubernetes-mcp-server
  namespace: mcp
spec:
  podSelector:
    matchLabels:
      app.kubernetes.io/name: kubernetes-mcp-server
      app.kubernetes.io/instance: kubernetes-mcp-server
  policyTypes: [Ingress]
  ingress: []
```

```bash
kubectl apply -f mcp-network-policy.yaml
```

For the manifest install, create the ServiceAccount and bind it to the built-in `view` ClusterRole, which grants read
access to most resources but not to Secrets:

```bash
kubectl -n mcp create serviceaccount kubernetes-mcp-server
kubectl create clusterrolebinding kubernetes-mcp-server-view \
  --clusterrole=view \
  --serviceaccount=mcp:kubernetes-mcp-server
```

Save this as `kubernetes-mcp-server.yaml`. The image uses numeric UID 65532, so `runAsNonRoot: true` works without an
explicit `runAsUser`.

```yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: kubernetes-mcp-server
  namespace: mcp
data:
  config.toml: |
    port = "8080"
    read_only = true
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: kubernetes-mcp-server
  namespace: mcp
spec:
  replicas: 1
  selector:
    matchLabels:
      app: kubernetes-mcp-server
  template:
    metadata:
      labels:
        app: kubernetes-mcp-server
        app.kubernetes.io/name: kubernetes-mcp-server
        app.kubernetes.io/instance: kubernetes-mcp-server
    spec:
      serviceAccountName: kubernetes-mcp-server
      imagePullSecrets:
        - name: dhi-pull
      securityContext:
        runAsNonRoot: true
        seccompProfile:
          type: RuntimeDefault
      containers:
        - name: kubernetes-mcp-server
          image: dhi.io/kubernetes-mcp-server:<tag>
          args: ["--config", "/etc/kubernetes-mcp-server/config.toml"]
          ports:
            - name: http
              containerPort: 8080
          livenessProbe:
            httpGet:
              path: /healthz
              port: http
          readinessProbe:
            httpGet:
              path: /healthz
              port: http
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop: ["ALL"]
          volumeMounts:
            - name: tmp
              mountPath: /tmp
            - name: config
              mountPath: /etc/kubernetes-mcp-server
              readOnly: true
      volumes:
        - name: tmp
          emptyDir: {}
        - name: config
          configMap:
            name: kubernetes-mcp-server
---
apiVersion: v1
kind: Service
metadata:
  name: kubernetes-mcp-server
  namespace: mcp
spec:
  selector:
    app: kubernetes-mcp-server
  ports:
    - name: http
      port: 8080
      targetPort: http
```

Apply it and wait for the rollout:

```bash
kubectl apply -f kubernetes-mcp-server.yaml
kubectl -n mcp rollout status deployment/kubernetes-mcp-server
```

To check the endpoint from your workstation, forward the port on loopback in one terminal:

```bash
kubectl -n mcp port-forward --address 127.0.0.1 service/kubernetes-mcp-server 8080:8080
```

Then run the requests from [Check the server](#check-the-server). With the `view` binding, tool calls that read Secrets
fail with `secrets "<name>" is forbidden`.

### Use the upstream Helm chart

Save these values as `values.yaml`. They disable the chart's Ingress and give its ServiceAccount the `view` role:

```yaml
image:
  registry: dhi.io
  repository: kubernetes-mcp-server
  version: <tag>
imagePullSecrets:
  - name: dhi-pull
ingress:
  enabled: false
config:
  read_only: true
rbac:
  extraClusterRoleBindings:
    - name: view
      roleRef:
        name: view
        external: true
```

If you already applied the manifest, remove its workload and RBAC objects to avoid conflicts with Helm. Keep the
namespace, pull secret, and NetworkPolicy:

```bash
kubectl -n mcp delete deployment,service,configmap,serviceaccount kubernetes-mcp-server
kubectl delete clusterrolebinding kubernetes-mcp-server-view
```

For a fresh Helm install, first create the namespace, secret, and NetworkPolicy from
[Deploy in Kubernetes](#deploy-in-kubernetes). Keep the release name and namespace shown here so the policy selects the
chart's pods:

```bash
kubectl -n mcp get secret/dhi-pull networkpolicy/kubernetes-mcp-server
helm install kubernetes-mcp-server oci://ghcr.io/containers/charts/kubernetes-mcp-server \
  --version 0.2.0 --namespace mcp -f values.yaml
kubectl -n mcp rollout status deployment/kubernetes-mcp-server
```

Use the same loopback port-forward and checks as in the manifest example.

## Non-hardened images vs. Docker Hardened Images

- **Home directory:** Both images run as UID 65532. The upstream image has no user entry for that UID, so its `HOME` is
  `/` and it reads `/.kube/config`. This image has a `nonroot` user with `HOME=/home/nonroot`, so a kubeconfig mounted
  at `/.kube/config` isn't found and the server exits with
  `no current-context is set and no contexts are defined in kubeconfig`. Mount it at `/home/nonroot/.kube/config`, or
  set `KUBECONFIG`.

- **No shell or package manager:** The upstream image is based on UBI 9 minimal and includes `bash` and `microdnf`. The
  runtime variants include neither, so you can't `kubectl exec` into the pod with a shell. For debugging, use a `-dev`
  variant, which runs as root and includes `bash` and the distribution's package manager:

  ```bash
  docker run --rm -it --entrypoint bash dhi.io/kubernetes-mcp-server:0-dev
  ```

  Because the dev variants run as root, their `HOME` is `/root`. Mount the kubeconfig at `/root/.kube/config` or set
  `KUBECONFIG` when you run a dev variant.

- **Exec credential plugins:** Neither image ships credential plugins that a kubeconfig can call through `users[].exec`,
  such as `aws` or `kubelogin`. Without one, tool calls fail with, for example,
  `getting credentials: exec: executable aws not found`. Plugins that are shell scripts can't run in the runtime
  variants and fail with `no such file or directory`. Mount a statically linked plugin binary and set `command` in the
  kubeconfig to the path you mount it at, or use a kubeconfig with a ServiceAccount token instead:

  ```bash
  docker run -d --name kubernetes-mcp-server -p 127.0.0.1:8080:8080 \
    -v "$HOME/.kube/config:/home/nonroot/.kube/config:ro" \
    -v /path/to/credential-plugin:/usr/local/bin/credential-plugin:ro \
    dhi.io/kubernetes-mcp-server:<tag>
  ```

- **CA certificates:** The system CA bundle is `/etc/ssl/certs/ca-certificates.crt` instead of the upstream
  `/etc/pki/tls/certs/ca-bundle.crt`. The server uses it only for TLS endpoints whose CA isn't in the kubeconfig, such
  as OIDC providers and Helm repositories. To trust a private CA, mount its PEM file into `/etc/ssl/certs/`, for example
  `-v "$PWD/my-ca.crt:/etc/ssl/certs/my-ca.crt:ro"`.

- **Tags:** Tags have no `v` prefix, for example `0.2.0` instead of `v0.2.0`, and there's no `latest` tag.

### FIPS variants

The upstream project doesn't publish a FIPS image. In the `-fips` and `-fips-dev` variants:

- The server is built with the Go Cryptographic Module (FIPS 140-3), and FIPS mode is on by default. No configuration is
  needed.
- The image also includes OpenSSL configured with its FIPS provider, and sets `OPENSSL_CONF`, `OPENSSL_MODULES`, and
  `SSL_CERT_FILE`. The server is a static Go binary and doesn't use OpenSSL.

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
