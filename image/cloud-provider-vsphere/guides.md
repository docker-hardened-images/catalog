## How to use this image

All examples in this guide use the public image. If you've mirrored the repository for your own use (for example, to
your Docker Hub namespace), update your commands to reference the mirrored image instead of the public one.

For example:

- Public image: `dhi.io/cloud-provider-vsphere:<tag>`
- Mirrored image: `<your-namespace>/dhi-cloud-provider-vsphere:<tag>`

For the examples, you must first use `docker login dhi.io` to authenticate to the registry to pull the images.

## Start a Kubernetes Cloud Provider for vSphere image

This image runs the vSphere cloud controller manager (`vsphere-cloud-controller-manager`) from
[`kubernetes/cloud-provider-vsphere`](https://github.com/kubernetes/cloud-provider-vsphere). Use it to replace
`registry.k8s.io/cloud-pv-vsphere/cloud-provider-vsphere` in an existing vSphere Kubernetes deployment.

Choose the tag whose minor version matches your Kubernetes cluster, such as `1.38` for Kubernetes 1.38. Upstream
guarantees compatibility only between a release and the Kubernetes minor with the same number; see the
[version matrix](https://github.com/kubernetes/cloud-provider-vsphere#compatibility-with-kubernetes). Tags without a
distribution suffix, such as `1.38` and `1.38.0`, are Debian 13 images. Alpine tags carry an `-alpine` suffix; the fully
qualified form names the Alpine release, such as `1.38-alpine3.24`, and shorter aliases such as `1.38-alpine` are also
published.

Inspect the controller version and available flags:

```bash
$ docker run --rm dhi.io/cloud-provider-vsphere:<tag> --version
$ docker run --rm dhi.io/cloud-provider-vsphere:<tag> --help
```

The controller needs the Kubernetes API, its RBAC objects, and a vCenter connection, so you run it in the cluster rather
than as a standalone container. Every kubelet must run with `--cloud-provider=external`. See the upstream
[kubeadm tutorial](https://cloud-provider-vsphere.sigs.k8s.io/tutorials/kubernetes-on-vsphere-with-kubeadm.html) for
cluster prerequisites and the [cloud-config reference](https://cloud-provider-vsphere.sigs.k8s.io/cloud_config.html) for
every configuration option.

### Deploy on Kubernetes

These steps follow upstream's `releases/v1.38/vsphere-cloud-controller-manager.yaml` for the 1.38 line. For another
line, use that line's image tag and release manifest, for example `1.37` with `v1.37.0/releases/v1.37/`.

1. Create the ServiceAccount and RBAC objects from the upstream release manifest. The label selector skips upstream's
   example Secret, ConfigMap, and DaemonSet:

   ```bash
   kubectl apply -l 'vsphere-cpi-infra in (service-account,role,role-binding,cluster-role-binding)' \
     -f https://raw.githubusercontent.com/kubernetes/cloud-provider-vsphere/v1.38.0/releases/v1.38/vsphere-cloud-controller-manager.yaml
   ```

1. Store the vCenter credentials in a Secret and the cloud-config in a ConfigMap. The Secret keys are
   `<server>.username` and `<server>.password`, where `<server>` is the vCenter's `server` value in the cloud-config.
   Save the following as `vsphere-cloud-config.yaml`:

   ```yaml
   apiVersion: v1
   kind: Secret
   metadata:
     name: vsphere-cloud-secret
     namespace: kube-system
   stringData:
     vcenter.example.com.username: "<vcenter-username>"
     vcenter.example.com.password: "<vcenter-password>"
   ---
   apiVersion: v1
   kind: ConfigMap
   metadata:
     name: vsphere-cloud-config
     namespace: kube-system
   data:
     vsphere.conf: |
       global:
         port: 443
         thumbprint: "<vcenter-sha1-thumbprint>"
         secretName: vsphere-cloud-secret
         secretNamespace: kube-system
       vcenter:
         vcenter.example.com:
           server: vcenter.example.com
           datacenters:
             - <datacenter>
   ```

   The controller first verifies the vCenter certificate using standard TLS validation. If validation fails with a
   certificate trust error, the controller can use the configured thumbprint to verify the certificate. Get the SHA-1
   fingerprint from a trusted source, such as your vSphere administrator. The following command prints the fingerprint
   of the certificate presented on that connection, as the value after `sha1 Fingerprint=`. The connection is not
   authenticated, so use its output only after it matches a value you obtained independently:

   ```bash
   openssl s_client -connect vcenter.example.com:443 </dev/null 2>/dev/null | openssl x509 -noout -fingerprint -sha1
   ```

   To verify the vCenter certificate against a CA instead of pinning it, set `caFile` to a CA bundle mounted into the
   pod in place of `thumbprint`.

   Then apply the file:

   ```bash
   kubectl apply -f vsphere-cloud-config.yaml
   ```

1. Save the following DaemonSet as `vsphere-cloud-controller-manager.yaml`. Add `imagePullSecrets` for your `dhi.io`
   credentials.

   ```yaml
   apiVersion: apps/v1
   kind: DaemonSet
   metadata:
     name: vsphere-cloud-controller-manager
     namespace: kube-system
     labels:
       component: cloud-controller-manager
       tier: control-plane
   spec:
     selector:
       matchLabels:
         name: vsphere-cloud-controller-manager
     updateStrategy:
       type: RollingUpdate
     template:
       metadata:
         labels:
           name: vsphere-cloud-controller-manager
           component: cloud-controller-manager
           tier: control-plane
       spec:
         affinity:
           nodeAffinity:
             requiredDuringSchedulingIgnoredDuringExecution:
               nodeSelectorTerms:
                 - matchExpressions:
                     - key: node-role.kubernetes.io/control-plane
                       operator: Exists
         tolerations:
           - key: node.cloudprovider.kubernetes.io/uninitialized
             value: "true"
             effect: NoSchedule
           - key: node-role.kubernetes.io/control-plane
             effect: NoSchedule
             operator: Exists
           - key: node.kubernetes.io/not-ready
             effect: NoSchedule
             operator: Exists
         securityContext:
           runAsNonRoot: true
           runAsUser: 65532
           runAsGroup: 65532
         serviceAccountName: cloud-controller-manager
         priorityClassName: system-node-critical
         hostNetwork: true
         containers:
           - name: vsphere-cloud-controller-manager
             image: dhi.io/cloud-provider-vsphere:1.38
             args:
               - --cloud-provider=vsphere
               - --v=2
               - --cloud-config=/etc/cloud/vsphere.conf
             securityContext:
               allowPrivilegeEscalation: false
               readOnlyRootFilesystem: true
               capabilities:
                 drop:
                   - ALL
             volumeMounts:
               - mountPath: /etc/cloud
                 name: vsphere-config-volume
                 readOnly: true
             resources:
               requests:
                 cpu: 200m
         volumes:
           - name: vsphere-config-volume
             configMap:
               name: vsphere-cloud-config
   ```

   Compared with the upstream release manifest, this DaemonSet:

   - Runs as UID and GID `65532`, the image's nonroot user, instead of upstream's `runAsUser: 1001`, and drops all
     capabilities. With these arguments the controller keeps its serving certificate in memory and writes nothing, so
     the root filesystem can be read-only. If you add `--cert-dir`, mount that directory writable by UID and GID
     `65532`, for example as an `emptyDir` volume.
   - Selects control-plane nodes with node affinity on `node-role.kubernetes.io/control-plane`, as the upstream Helm
     chart does. The 1.37 and 1.38 release manifests select `node-role.kubernetes.io/master`, a label that current
     kubeadm and k3s clusters don't set, so their pods never schedule.
   - Keeps upstream's `args` and sets no `command`. The image entrypoint is `/bin/vsphere-cloud-controller-manager`, the
     same as upstream.

1. Deploy the controller and wait for it to start:

   ```bash
   kubectl apply -f vsphere-cloud-controller-manager.yaml
   kubectl -n kube-system rollout status daemonset/vsphere-cloud-controller-manager
   ```

1. Check that the nodes are initialized. Once the controller finds a node's virtual machine, it sets the node's provider
   ID to `vsphere://<vm-uuid>` and removes the `node.cloudprovider.kubernetes.io/uninitialized` taint:

   ```bash
   kubectl get nodes -o custom-columns=NAME:.metadata.name,PROVIDER-ID:.spec.providerID,TAINTS:.spec.taints
   ```

   If a node stays uninitialized, read the controller log for vCenter connection or login errors:

   ```bash
   kubectl -n kube-system logs daemonset/vsphere-cloud-controller-manager
   ```

The controller serves HTTPS on port 10258 (`--secure-port`) with a self-signed certificate that it keeps in memory. The
pod uses the host network, so you can check its health endpoint on the control-plane node's address:

```bash
curl -k https://<node-ip>:10258/healthz
```

### Cloud-config changes restart the controller

The controller watches the file passed with `--cloud-config`. When the kubelet updates the mounted ConfigMap, which
usually happens within a minute of the change, the controller logs `restarting pod because received event` and exits.
The kubelet then restarts the container with the new configuration, and the pod's restart count goes up by one. The
controller reads the credentials Secret through the Kubernetes API, so you can update it without a restart.

### Environment variable overrides

The image sets no `VSPHERE_*` variables. The controller reads `VSPHERE_*` environment variables after it parses the
cloud-config, and a variable that is set replaces the matching value from the file. With a YAML cloud-config like the
one above, these variables take effect:

- `VSPHERE_SECRET_NAME` and `VSPHERE_SECRET_NAMESPACE` select the Secret that holds the vCenter credentials.
- `VSPHERE_SECRETS_DIRECTORY` makes the controller read credentials from files in that directory instead of a Secret.
- `VSPHERE_LABEL_REGION` and `VSPHERE_LABEL_ZONE` set the vSphere tag categories used for region and zone labels.

For example, to read credentials from a different Secret in the same namespace, add this to the controller container:

```yaml
env:
  - name: VSPHERE_SECRET_NAME
    value: vsphere-cloud-secret-prod
```

Keep credentials in the Secret. The connection variables `VSPHERE_VCENTER`, `VSPHERE_USER`, `VSPHERE_PASSWORD`,
`VSPHERE_DATACENTER`, `VSPHERE_INSECURE`, `VSPHERE_CAFILE`, `VSPHERE_THUMBPRINT`, and `VSPHERE_ROUNDTRIP_COUNT` are read
after the controller has built its vCenter connections from the cloud-config, so they don't change them. For example,
`VSPHERE_PASSWORD` doesn't replace the password stored in the Secret. Don't set `VSPHERE_VCENTER_PORT`: the controller
treats every variable whose name starts with `VSPHERE_VCENTER_` as an additional vCenter definition, so it tries to
connect to a vCenter named after the port number.

## Dev and FIPS variants

Dev variants, such as `1.38-dev` and `1.38-alpine3.24-dev`, run as root and add bash, coreutils, findutils, and the
distribution's package manager (`apt` on Debian, `apk` on Alpine). They keep the same entrypoint, so override it to get
a shell:

```bash
$ docker run --rm --entrypoint bash dhi.io/cloud-provider-vsphere:1.38-dev -c 'id && vsphere-cloud-controller-manager --version'
```

Use a dev variant to troubleshoot or as the base stage when you extend the image. Run the controller in the cluster from
a runtime variant.

FIPS variants, such as `1.38-fips` and `1.38-fips-dev`, build the controller with the Go Cryptographic Module for FIPS
140-3 and enable it by default, and they include OpenSSL with its FIPS provider. Use them when your environment requires
FIPS 140 validated cryptography: set the FIPS tag in the DaemonSet image, for example
`dhi.io/cloud-provider-vsphere:1.38-fips`. Runtime FIPS variants run as UID `65532` like the other runtime variants, so
the DaemonSet above needs no other change.

## Non-hardened images vs. Docker Hardened Images

- Runtime variants, including the FIPS runtime variants, run as the `nonroot` user (UID and GID `65532`); dev and
  FIPS-dev variants run as root. The upstream image runs as `nobody` (`65534`), and upstream's release manifests and
  Helm chart set `runAsUser: 1001`. In your own manifests, set `runAsUser` and `runAsGroup` to `65532` as in the
  DaemonSet above. With the upstream `vsphere-cpi` Helm chart, set both values it templates, `securityContext.runAsUser`
  and `securityContext.fsGroup`, to `65532`; otherwise the pod keeps the chart's `fsGroup` of `1001`. The chart does not
  template `runAsGroup`, so if you need to set the primary group explicitly, patch the rendered manifest. Make sure any
  files you mount, such as a CA file referenced by the cloud-config, are readable by UID `65532`.
- Runtime variants have no shell or package manager. Use a dev variant or Docker Debug to inspect the image.
- The entrypoint is `/bin/vsphere-cloud-controller-manager` with no default arguments, as upstream. Manifests that set
  only `args` work unchanged.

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
