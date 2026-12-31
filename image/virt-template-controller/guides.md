## How to use this image

Standard examples in this guide use the public image. If you've mirrored the repository for your own use (for example,
to your Docker Hub namespace), use the mirrored image instead. FIPS variants require an entitled mirror.

For example:

- Public image: `dhi.io/virt-template-controller:<tag>`
- Mirrored image: `<your-namespace>/dhi-virt-template-controller:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## What this image does

This image packages the controller from [virt-template](https://github.com/kubevirt/virt-template), the KubeVirt add-on
for virtual machine templates. The controller reconciles `VirtualMachineTemplate` and `VirtualMachineTemplateRequest`
resources in the `template.kubevirt.io` API group, and serves the validating admission webhook for
`VirtualMachineTemplate` objects. For template authoring and the API reference, see the upstream project.

You don't usually deploy the controller yourself. KubeVirt's virt-operator deploys it as the `virt-template-controller`
Deployment, with a container named `manager`, in the KubeVirt namespace. virt-operator also deploys
`virt-template-apiserver`. This image replaces only the controller, and the API server keeps its upstream image.

The controller needs a Kubernetes API server. To check the image locally, print its flags:

```bash
docker run --rm dhi.io/virt-template-controller:0.3 --help
```

Without a cluster, the default command exits with `unable to get kubeconfig`.

## Choose the line for your KubeVirt version

Each KubeVirt minor release deploys one virt-template release line. Use the matching tag:

| KubeVirt version | `Template` feature gate | Virt Template Controller image        |
| ---------------- | ----------------------- | ------------------------------------- |
| 1.10.x           | Beta, on by default     | `dhi.io/virt-template-controller:0.3` |
| 1.9.x            | Beta, on by default     | `dhi.io/virt-template-controller:0.2` |
| 1.8.x            | Alpha, off by default   | `dhi.io/virt-template-controller:0.1` |

KubeVirt 1.7 and earlier don't deploy virt-template. The bare `0` tag follows the newest line (0.3). Pin `0.3`, `0.2`,
or `0.1` so that a new line doesn't replace the one that matches your KubeVirt release, and change the tag when you
upgrade KubeVirt to a new minor version. The tags above are Debian-based. For Alpine, use the `alpine3.24` tags, such as
`dhi.io/virt-template-controller:0.3-alpine3.24`.

## Use the image with KubeVirt

### Enable virt-template and pull from dhi.io

On KubeVirt 1.8, add both `Template` and `Snapshot` to `spec.configuration.developerConfiguration.featureGates` in the
KubeVirt custom resource, preserving any existing entries. `Template` enables virt-template, and `Snapshot` is required
to fulfill template requests. On 1.9 and 1.10, `Template` is on by default unless listed under `disabledFeatureGates`.
Setting `spec.configuration.virtTemplateDeployment.enabled: false` disables deployment of the virt-template components
without turning off the `Template` feature gate. See the
[KubeVirt setup guide](https://kubevirt.io/user-guide/user_workloads/vm_templates/#enabling-the-feature).

Your cluster must be able to pull images from `dhi.io` or from your mirror. See
[Authentication for Docker Hardened Images in Kubernetes](https://docs.docker.com/dhi/how-to/k8s/). virt-operator adds
the Secrets listed in the KubeVirt resource's `spec.imagePullSecrets` to the `virt-template-controller` Deployment, so
create the pull Secret in the KubeVirt namespace and list it there:

```yaml
apiVersion: kubevirt.io/v1
kind: KubeVirt
metadata:
  name: kubevirt
  namespace: kubevirt
spec:
  imagePullSecrets:
    - name: dhi-pull-secret
  configuration:
    developerConfiguration:
      featureGates:
        # KubeVirt 1.8: add these to the existing list.
        - Template
        - Snapshot
```

### Install CDI for template requests

`VirtualMachineTemplateRequest` reconciliation needs three more APIs: `datavolumes.cdi.kubevirt.io` from
[CDI](https://github.com/kubevirt/containerized-data-importer) (Containerized Data Importer), and
`virtualmachinesnapshots.snapshot.kubevirt.io` and `virtualmachinesnapshotcontents.snapshot.kubevirt.io`. KubeVirt
installs the two snapshot APIs, but not CDI, so install CDI in the cluster.

A Ready controller pod doesn't mean that requests are reconciled. On the 0.2 and 0.3 lines, the pod becomes Ready and
reconciles `VirtualMachineTemplate` objects, but it starts the request reconciler only when all three APIs exist. Until
then, its log shows `Waiting for required CRDs to become available` with the missing APIs, and pending requests get a
`Ready` condition of `False` that names them. The controller checks again every minute. The 0.1 line sets up its
DataVolume and snapshot watches when it starts, so install CDI before you enable virt-template on KubeVirt 1.8.

### Point virt-operator at the hardened image

virt-operator takes the controller image from the `VIRT_TEMPLATE_CONTROLLER_IMAGE` environment variable of its own
Deployment. When the variable is set, it takes precedence over the KubeVirt resource's `imageRegistry` and
`imagePrefix`. Set it to the line that matches your KubeVirt version:

```bash
kubectl -n kubevirt set env deployment/virt-operator \
  VIRT_TEMPLATE_CONTROLLER_IMAGE=dhi.io/virt-template-controller:0.3
```

virt-operator restarts and then updates the `virt-template-controller` Deployment to the new image. After virt-operator
has reconciled, check the image configured in the Deployment, and wait for the new pod to roll out:

```bash
kubectl -n kubevirt get deployment virt-template-controller \
  -o jsonpath='{.spec.template.spec.containers[0].image}'
kubectl -n kubevirt rollout status deployment/virt-template-controller
```

The configured image changes before the new pod is Ready, so use `rollout status` to confirm the rollout. To return to
the image that virt-operator deploys by default, which follows the KubeVirt resource's `imageRegistry` and
`imagePrefix`, remove the variable with
`kubectl -n kubevirt set env deployment/virt-operator VIRT_TEMPLATE_CONTROLLER_IMAGE-`.

### What virt-operator runs

virt-operator keeps the upstream Deployment, which works with this image unchanged:

- **Command.** `command: ["/manager"]`, the same path as the image entrypoint, with the arguments
  `--metrics-bind-address=:8443 --leader-elect --health-probe-bind-address=:8081`,
  `--metrics-cert-path=/tmp/k8s-metrics-server/metrics-certs`, and
  `--webhook-cert-path=/tmp/k8s-webhook-server/serving-certs`.
- **Ports.** Health probes (`/healthz` and `/readyz`) on `8081`, metrics over HTTPS on `8443`, and the admission webhook
  on `9443`. The ports come from the arguments and defaults, not from image metadata.
- **Certificates.** The controller reads `tls.crt` and `tls.key` for the webhook server from
  `/tmp/k8s-webhook-server/serving-certs`, and for the metrics server from `/tmp/k8s-metrics-server/metrics-certs`. Both
  directories are read-only Secret mounts.
- **User.** The pod sets `runAsNonRoot: true` without `runAsUser`. The image runs as the numeric UID `65532`, so the
  kubelet accepts it without a `runAsUser` override.

### Dev variants

Dev variants, such as `dhi.io/virt-template-controller:0.3-dev`, run as root and add `bash` and the distribution's
package manager (`apt` on Debian, `apk` on Alpine). They keep the `/manager` entrypoint. Use them to inspect the image
with a shell, not in your KubeVirt deployment:

```bash
docker run --rm --entrypoint bash dhi.io/virt-template-controller:0.3-dev -c 'ls -l /manager'
```

### FIPS variants

To deploy a FIPS variant,
[mirror it to a namespace with a FIPS entitlement](https://docs.docker.com/dhi/explore/security-concepts/fips/#use-a-fips-variant).
Use the [pull-secret setup above](#enable-virt-template-and-pull-from-dhiio) with credentials for the mirror: create the
secret in the `kubevirt` namespace and list it in the KubeVirt resource's `spec.imagePullSecrets`. Then set the operator
override to the mirrored tag for your KubeVirt release. For example, on KubeVirt 1.10:

```bash
kubectl -n kubevirt set env deployment/virt-operator \
  'VIRT_TEMPLATE_CONTROLLER_IMAGE=<your-namespace>/dhi-virt-template-controller:0.3-fips'
```

Replace `<your-namespace>` with the mirror namespace, then verify the rollout as above. For Alpine on the same line, use
`0.3-alpine3.24-fips`.

The FIPS controller is built with the Go FIPS 140-3 module and runs in FIPS mode by default. The webhook and metrics
servers, and the controller's connections to the Kubernetes API server, use that module and negotiate only FIPS-approved
cipher suites. A peer that offers only other suites, such as ChaCha20-Poly1305, fails to connect. The FIPS runtime
images run as UID `65532`, like the other runtime images.

The FIPS images also include OpenSSL with its FIPS provider, for other tools in the image. The controller is a
statically linked Go binary and doesn't use OpenSSL.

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
