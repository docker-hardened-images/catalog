## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kubeflow-pipelines-persistence-agent:<tag>`
- Mirrored image: `<your-namespace>/dhi-kubeflow-pipelines-persistence-agent:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start a Kubeflow Pipelines Persistence Agent image

The Persistence Agent runs inside a Kubernetes cluster. It watches Argo `Workflow` and Kubeflow Pipelines
`ScheduledWorkflow` resources, and reports their state to the Kubeflow Pipelines API server, the `ml-pipeline` Service.
It needs the Argo Workflows and ScheduledWorkflow CRDs, RBAC rules to read those resources, a projected service account
token, and a reachable API server. It serves no port. Outside a cluster, the default command exits with
`Error building kubeconfig`. To check the image locally, print the available flags:

```bash
docker run --rm dhi.io/kubeflow-pipelines-persistence-agent:2.18 persistence_agent --help
```

The examples use the `2.18` tag. Other tags include `2.18.3`, `2.18.3-alpine3.24`, `2.17`, and `2.17.3-alpine3.24`.

The image has no entrypoint, the same as the upstream image. Its default command is the upstream shell command, which
turns the environment variables below into `persistence_agent` flags. The agent binary does not read these variables
itself. If you override the command, for example with a Kubernetes `command` or `args`, the variables no longer apply,
so pass the settings as flags instead. Without the entrypoint, the override must start with the program name. In
Kubernetes, set `command` to `persistence_agent` and put the flags in `args`:

```yaml
containers:
  - name: ml-pipeline-persistenceagent
    command: ["persistence_agent"]
    args:
      - --logtostderr=true
      - --namespace=kubeflow
      - --ttlSecondsAfterWorkflowFinish=86400
      - --numWorker=2
```

If you omit `--ttlSecondsAfterWorkflowFinish` from an override, the agent uses its built-in default of `604800` seconds,
not the image's `86400`.

### Environment variables

| Variable                            | Description                                                                                                                                                                            | Default    | Required |
| ----------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------- | -------- |
| `NAMESPACE`                         | Namespace to watch. Unset or empty watches all namespaces, which needs cluster-wide RBAC.                                                                                              | unset      | No       |
| `TTL_SECONDS_AFTER_WORKFLOW_FINISH` | Seconds after a Workflow finishes during which the agent skips reporting it again once its final state is persisted (`--ttlSecondsAfterWorkflowFinish`). It does not delete Workflows. | `86400`    | No       |
| `NUM_WORKERS`                       | Number of workers that sync resources to the API server.                                                                                                                               | `2`        | No       |
| `LOG_LEVEL`                         | Log level, for example `info` or `debug`.                                                                                                                                              | `info`     | No       |
| `EXECUTIONTYPE`                     | Kind of the orchestration resource to watch. Keep the default.                                                                                                                         | `Workflow` | No       |

The upstream Deployment sets `NAMESPACE` to the pod's own namespace, so the agent works with a namespaced Role.

### Run in Kubernetes

Upstream runs the agent as the `ml-pipeline-persistenceagent` Deployment in the `kubeflow` namespace, next to the
Kubeflow Pipelines API server. To switch an existing installation to this image, update the container image of the
Deployment:

```bash
kubectl -n kubeflow set image deployment/ml-pipeline-persistenceagent \
  ml-pipeline-persistenceagent=dhi.io/kubeflow-pipelines-persistence-agent:2.18
```

This keeps the upstream security context, `runAsUser: 1000` and `runAsGroup: 0`. The agent writes no files and its
binary is world-readable and executable, so it also starts as that user, or as any other non-root uid.

To enable TLS for reports to the Pipelines API server, pass both `--mlPipelineServiceTLSEnabled=true` and
`--caCertPath=<mounted-pem-path>`. Mount a PEM CA file at that path and make sure the agent can read it, even if the
system trust store already trusts the server certificate. With the TLS flag alone, the agent sends bearer-authenticated
gRPC reports in plaintext.

The `2.18` tag is Debian-based and trusts a different set of system CA roots than the upstream Alpine image. Adding a CA
with `--caCertPath` does not replace those roots. To keep upstream's roots, use the matching Alpine tag, such as
`2.18-alpine3.24`. To set an exact trust store, see CA trust roots in
[Non-hardened images vs. Docker Hardened Images](#non-hardened-images-vs-docker-hardened-images).

The following manifest deploys the agent on its own, in the same shape as the upstream Deployment: no `command` or
`args`, and configuration only through environment variables. It runs the agent as uid and gid 65532, the image's
numeric user and group, and includes the namespaced Role that upstream uses:

```yaml
# persistence-agent.yaml
apiVersion: v1
kind: ServiceAccount
metadata:
  name: ml-pipeline-persistenceagent
---
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: ml-pipeline-persistenceagent-role
rules:
  - apiGroups: ["argoproj.io"]
    resources: ["workflows"]
    verbs: ["get", "list", "watch"]
  - apiGroups: ["kubeflow.org"]
    resources: ["scheduledworkflows"]
    verbs: ["get", "list", "watch"]
  - apiGroups: ["pipelines.kubeflow.org"]
    resources: ["scheduledworkflows", "workflows"]
    verbs: ["report"]
  - apiGroups: ["pipelines.kubeflow.org"]
    resources: ["runs"]
    verbs: ["reportMetrics", "readArtifact"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: ml-pipeline-persistenceagent-binding
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: Role
  name: ml-pipeline-persistenceagent-role
subjects:
  - kind: ServiceAccount
    name: ml-pipeline-persistenceagent
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: ml-pipeline-persistenceagent
  labels:
    app: ml-pipeline-persistenceagent
spec:
  selector:
    matchLabels:
      app: ml-pipeline-persistenceagent
  template:
    metadata:
      labels:
        app: ml-pipeline-persistenceagent
    spec:
      serviceAccountName: ml-pipeline-persistenceagent
      securityContext:
        runAsNonRoot: true
        runAsUser: 65532
        runAsGroup: 65532
        seccompProfile:
          type: RuntimeDefault
      containers:
        - name: ml-pipeline-persistenceagent
          image: dhi.io/kubeflow-pipelines-persistence-agent:2.18
          env:
            - name: NAMESPACE
              valueFrom:
                fieldRef:
                  fieldPath: metadata.namespace
            - name: TTL_SECONDS_AFTER_WORKFLOW_FINISH
              value: "86400"
            - name: NUM_WORKERS
              value: "2"
            - name: LOG_LEVEL
              value: "info"
          securityContext:
            allowPrivilegeEscalation: false
            capabilities:
              drop: ["ALL"]
          volumeMounts:
            - name: persistenceagent-sa-token
              mountPath: /var/run/secrets/kubeflow/tokens
      volumes:
        - name: persistenceagent-sa-token
          projected:
            sources:
              - serviceAccountToken:
                  path: persistenceagent-sa-token
                  expirationSeconds: 3600
                  audience: pipelines.kubeflow.org
```

Apply it in the namespace of the API server:

```bash
kubectl -n kubeflow apply -f persistence-agent.yaml
```

Your cluster must be able to pull from `dhi.io`, for example through an image pull secret.

The agent authenticates to the API server with the projected token at
`/var/run/secrets/kubeflow/tokens/persistenceagent-sa-token`, with the audience `pipelines.kubeflow.org`. Without that
file, it exits with `Error starting Service Account Token Refresh Ticker`. At startup, it waits about two minutes
(`--initializeTimeout`) for `http://ml-pipeline:8888/apis/v1beta1/healthz`, then reports over gRPC to
`ml-pipeline:8887`. If the API server does not answer in time, the agent exits with
`Failed to initialize pipeline client`, and Kubernetes restarts it.

The agent reports only Workflows that carry the `pipeline/runid` label, which the API server sets on the runs it
creates. It skips other Workflows.

## Common Kubeflow Pipelines Persistence Agent use cases

### Run in multi-user mode

In a multi-user install, the agent watches every profile namespace. Upstream sets `NAMESPACE` to an empty value and
replaces the Role and RoleBinding with a ClusterRole and ClusterRoleBinding. To do the same with the manifest above, set
`kind: ClusterRole` on the Role, set `kind: ClusterRoleBinding` on the RoleBinding, change its `roleRef.kind` to
`ClusterRole`, add `namespace: kubeflow` to its service account subject, and replace the `NAMESPACE` entry:

```yaml
env:
  - name: NAMESPACE
    value: ""
```

### Increase the log level

To debug reporting, set `LOG_LEVEL` to `debug` in the Deployment:

```bash
kubectl -n kubeflow set env deployment/ml-pipeline-persistenceagent LOG_LEVEL=debug
```

## Non-hardened images vs. Docker Hardened Images

- **User.** The runtime and FIPS runtime images run as `nonroot` (uid and gid 65532). The upstream image runs as
  `appuser` (uid 101 on 2.18.3, uid 100 on 2.17.3, gid 65533), and the upstream Deployment overrides that with uid 1000
  and gid 0. Both work, because the agent writes no files.
- **Default command.** The default command is the upstream shell command with an `exec` prefix, so the same environment
  variables configure the agent. The agent runs as the container's main process (PID 1) on both Debian and Alpine, and
  receives the `SIGTERM` that Kubernetes sends when it stops the pod.
- **Shell.** Runtime images include `/bin/sh`, because the default command needs it. The Alpine images use BusyBox
  `ash`, like the upstream image, and include the BusyBox applets. The Debian images use `dash` and include no BusyBox,
  so commands such as `ls` and `cat` are not available. To inspect a running Debian container, use a `dev` variant,
  Docker Debug, or an ephemeral debug container.
- **CA trust roots.** TLS for reports to the Pipelines API server requires both `--mlPipelineServiceTLSEnabled=true` and
  `--caCertPath` pointing to a mounted PEM CA file that the agent can read, even when the system roots already trust the
  server certificate. The agent adds the CA in `--caCertPath` to the system roots. The Alpine images ship the same CA
  roots as the upstream image. The Debian images ship Debian's CA bundle, which lacks some roots that upstream trusts
  and adds others. This applies to every Debian tag, FIPS or not. A server certificate that chains to a root in only one
  of the two bundles is accepted by one image and rejected by the other. To keep upstream's roots, use an Alpine tag.
  For an exact trust store on any tag, set `SSL_CERT_FILE` to your CA bundle and `SSL_CERT_DIR` to a directory that
  holds no other certificates. The agent's Go TLS still reads the default directory `/etc/ssl/certs` when only
  `SSL_CERT_FILE` is set. The CA in `--caCertPath` is added on top either way.
- **Package manager.** The upstream image includes `apk`. Runtime images include no package manager.
- **Dev variants.** The `dev` variants run as root, and include `bash`, coreutils, findutils, and `apk` (Alpine) or
  `apt` (Debian).

## FIPS variants

The `-fips` and `-fips-dev` tags, such as `2.18.3-fips` and `2.18.3-alpine3.24-fips`, are FIPS builds. The agent is a
statically linked Go binary built with the Go FIPS 140-3 module, and its TLS uses that module, not OpenSSL. When you
enable TLS to the API server with `--mlPipelineServiceTLSEnabled=true` and `--caCertPath`, the agent offers only
FIPS-approved cipher suites, and fails to connect to a server that accepts only other suites, such as ChaCha20-Poly1305.

The images also include OpenSSL with its FIPS provider, for other tools in the image. `OPENSSL_CONF` and
`OPENSSL_MODULES` select and configure that provider, and the agent doesn't use either variable. `SSL_CERT_FILE` is set
to the image's CA bundle, `/etc/ssl/certs/ca-certificates.crt`. Both OpenSSL and the agent's Go TLS read it, but it
names the same file Go would use by default, so it doesn't change which CA roots the agent trusts. The FIPS images trust
the same CA roots as the non-FIPS images of the same distribution. See CA trust roots in
[Non-hardened images vs. Docker Hardened Images](#non-hardened-images-vs-docker-hardened-images). The FIPS runtime
images run as `nonroot` (uid and gid 65532), like the other runtime images.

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
