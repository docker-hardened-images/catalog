## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/kai-resource-management-project-controller:<tag>`
- Mirrored image: `<your-namespace>/dhi-kai-resource-management-project-controller:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

### Image tags

The tags below are for the 0.22 line, which matches KAI Resource Management v0.22.0.

| Tag                    | Base        | Variant                |
| ---------------------- | ----------- | ---------------------- |
| `0.22`                 | Debian 13   | Runtime                |
| `0.22-dev`             | Debian 13   | Build-time (dev)       |
| `0.22-fips`            | Debian 13   | Runtime, FIPS          |
| `0.22-fips-dev`        | Debian 13   | Build-time (dev), FIPS |
| `0.22-alpine`          | Alpine 3.24 | Runtime                |
| `0.22-alpine-dev`      | Alpine 3.24 | Build-time (dev)       |
| `0.22-alpine-fips`     | Alpine 3.24 | Runtime, FIPS          |
| `0.22-alpine-fips-dev` | Alpine 3.24 | Build-time (dev), FIPS |

Patch version tags such as `0.22.0` and `0.22.0-fips` point to the same images. The major tags `0`, `0-alpine` and their
variants also point to the 0.22 line. The 0.19 and 0.18 lines publish the same variants under the `0.19` and `0.18`
prefixes, for example `0.19`, `0.19.3-fips` or `0.18-alpine`. Use the line that matches the KAI Resource Management
release you run.

## Start a KAI Resource Management project controller image

The project controller is one of the four services of KAI Resource Management. It reconciles `Department` and `Project`
resources (`kai.resources/v1alpha1`) into KAI Scheduler Queues, one namespace per project and, optionally, RoleBindings,
and it serves validating admission webhooks for Projects, Departments and Queues. In an installation, the KAI Resource
Management operator creates and configures its Deployment, so you run this image by pointing the Helm chart at it (see
[Use the image in a KAI Resource Management installation](#use-the-image-in-a-kai-resource-management-installation)).

### Basic usage

List the flags the controller accepts:

```bash
docker run --rm dhi.io/kai-resource-management-project-controller:0.19 --help
```

The controller has no version flag. Without access to a cluster, it exits with code 1 and logs
`unable to load in-cluster config`.

By default, the controller serves metrics on port 9400 (`--metrics-port`) and the validating webhooks on port 8443
(`--webhook-port`). The webhook server reads its certificate and key from `/etc/webhook/certs`, where the operator
mounts them.

## Common KAI Resource Management project controller use cases

### Use the image in a KAI Resource Management installation

The examples in this section install the 0.19 line: chart version `0.19.1` and image tag `0.19`. The chart's
`projectController.image` values select the image the operator deploys for the project controller. Use Helm 3 for a
fresh install of either chart line (verified with Helm 3.19.0). On Helm 4, creating the default NodePool fails with a
`service "nodepool-controller" not found` webhook error before the project controller rolls out. Create a pull secret
for `dhi.io`, then install the chart with the image overrides:

```bash
kubectl create namespace kai-resource-management
kubectl -n kai-resource-management create secret docker-registry dhi-pull-secret \
  --docker-server=dhi.io --docker-username=<username> --docker-password=<token>
helm upgrade --install krm \
  oci://ghcr.io/kai-scheduler/kai-resource-management/kai-resource-management \
  --namespace kai-resource-management --version 0.19.1 --wait --timeout 10m \
  --set 'global.imagePullSecrets[0].name=dhi-pull-secret' \
  --set projectController.image.registry=dhi.io \
  --set projectController.image.name=kai-resource-management-project-controller \
  --set projectController.image.tag=0.19 \
  --set serviceMonitor.create=false
```

The `serviceMonitor.create=false` value skips the Prometheus `ServiceMonitor` objects, which need the Prometheus
Operator CRDs; drop it if you run the Prometheus Operator. The `--wait` flag matters: a pre-install hook applies the
CRDs that the objects below need. The chart installs only the operator, and the operator then creates the project
controller Deployment with the image you set. For the 0.18 line, install chart version `0.18.10` and set
`projectController.image.tag=0.18`. Check it:

```bash
kubectl -n kai-resource-management rollout status deployment/project-controller
kubectl -n kai-resource-management get deployment project-controller \
  -o jsonpath='{.spec.template.spec.containers[0].image}{"\n"}'
```

The second command prints `dhi.io/kai-resource-management-project-controller:0.19`.

### Create a department and a project

The validating webhook rejects a project whose parent department does not exist, so create the department first. Both
objects use the `default` node pool, which the chart creates:

```bash
kubectl apply -f - <<'EOF'
apiVersion: kai.resources/v1alpha1
kind: Department
metadata:
  name: engineering
spec:
  queues:
    - name: engineering
      nodepool: default
      resources:
        gpu: {deserved: 0, limit: 0, overQuotaWeight: 0}
        cpu: {deserved: 8000, limit: -1, overQuotaWeight: 1}
        memory: {deserved: 1000, limit: -1, overQuotaWeight: 1}
EOF
```

Wait for the department's Queue before you create the project. If the 0.18 line reconciles the project before that Queue
exists, it creates the project's Queue without a parent, and it does not reconcile the project again when the
department's Queue appears. The `--for=create` condition needs kubectl 1.31 or later:

```bash
kubectl wait --for=create queue/engineering --timeout=60s
```

Then create the project:

```bash
kubectl apply -f - <<'EOF'
apiVersion: kai.resources/v1alpha1
kind: Project
metadata:
  name: research
spec:
  parent: engineering
  queues:
    - name: research
      nodepool: default
      resources:
        gpu: {deserved: 0, limit: 0, overQuotaWeight: 0}
        cpu: {deserved: 4000, limit: -1, overQuotaWeight: 1}
        memory: {deserved: 1000, limit: -1, overQuotaWeight: 1}
EOF
```

The project controller creates the project's namespace and its Queue, parented to the department's Queue. Wait for both,
then print them:

```bash
kubectl wait --for=jsonpath='{.status.namespace}'=kai-research project/research --timeout=60s
kubectl wait --for=create queue/research --timeout=60s
kubectl wait --for=jsonpath='{.spec.parentQueue}'=engineering queue/research --timeout=60s
kubectl get project research -o jsonpath='{.status.namespace}{"\n"}'
kubectl get queue research -o jsonpath='{.spec.parentQueue}{"\n"}'
```

The last two commands print `kai-research` and `engineering`.

### Run a FIPS variant

Set `global.fipsMode` to `on`. The chart then appends `-fips` to the image tag, so the same
`projectController.image.tag` value selects `0.19-fips`. As in the first install, run the command with Helm 3:

```bash
helm upgrade --install krm \
  oci://ghcr.io/kai-scheduler/kai-resource-management/kai-resource-management \
  --namespace kai-resource-management --version 0.19.1 --wait --timeout 10m \
  --set 'global.imagePullSecrets[0].name=dhi-pull-secret' \
  --set projectController.image.registry=dhi.io \
  --set projectController.image.name=kai-resource-management-project-controller \
  --set projectController.image.tag=0.19 \
  --set global.fipsMode=on \
  --set serviceMonitor.create=false
```

The mode applies to every KAI Resource Management service, and the chart sets `GODEBUG=fips140=on` on each container.
The value `only` also makes Go fail non-approved algorithms at runtime.

### Check the project controller

To read the controller's metrics, forward the metrics port:

```bash
kubectl -n kai-resource-management port-forward deployment/project-controller 9400:9400
```

Then, in another terminal, query the endpoint:

```bash
curl -s http://localhost:9400/metrics | grep controller_runtime_reconcile_total
```

For departments, projects and queues, see the
[upstream concepts documentation](https://github.com/kai-scheduler/kai-resource-management/tree/v0.19.1/docs/concepts).

### Use the -dev variant for debugging only

The `-dev` variants run as root and include a shell, common utilities and the package manager. Use them to inspect the
image or debug a problem, not to run the controller:

```bash
docker run --rm --entrypoint bash dhi.io/kai-resource-management-project-controller:0.19-dev -c 'id; ls -l /workspace'
```

Use a runtime tag, such as `0.22`, `0.22-fips` or `0.22-alpine`, in the cluster.

## Non-hardened images vs. Docker Hardened Images

The working directory (`/workspace`), the entrypoint (`/workspace/app`), the default user (UID 65532, GID 65532) and the
controller's flags and ports match the upstream image. The differences are:

- **Exposed ports.** The Docker Hardened Image declares the metrics port 9400 and the webhook port 8443 as exposed
  ports; the upstream image declares none. The controller listens on the same ports in both images.
- **Environment.** The upstream image sets `TARGETARCH` and `SERVICE_NAME`, its build arguments; the Docker Hardened
  Image does not. The controller doesn't read them.
- **Image name and tags.** The upstream image is
  `ghcr.io/kai-scheduler/kai-resource-management/project-controller:v0.19.1`. The Docker Hardened Image is
  `dhi.io/kai-resource-management-project-controller`, and its tags have no `v` prefix. Because the name differs, set
  the image through the chart's `projectController.image` values as shown in
  [Use the image in a KAI Resource Management installation](#use-the-image-in-a-kai-resource-management-installation).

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
