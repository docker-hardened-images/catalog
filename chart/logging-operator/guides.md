## Installing the chart

### Prerequisites

- Kubernetes 1.35+ with kubectl
- Helm 4+ (compatible with Helm 3)
- Permission to install cluster-scoped CRDs and RBAC

### Installation steps

#### Step 1: Optional. Mirror the chart and controller image

Follow [How to mirror an image](https://docs.docker.com/dhi/how-to/mirror/) for the chart
(`dhi.io/logging-operator-chart`) and the controller image (`dhi.io/logging-operator`). Copy the chart version and the
image index referenced by that chart. For example, use `regctl` for each artifact:

```console
regctl image copy "$SOURCE_REFERENCE" "$MIRROR_REFERENCE" --referrers --force-recursive
```

Use your mirror's chart URL and credentials in the steps below. To change only the image repository, add
`--set image.repository=registry.example.com/team/renamed-operator` to the install command. Leave `global.registry`
unset and leave `image.tag` unchanged to retain the default tag and digest. The mirror must preserve the digest of the
image index.

#### Step 2: Create a Kubernetes image pull secret

See [Authenticate to DHI from Kubernetes](https://docs.docker.com/dhi/how-to/k8s/#authentication).

```console
kubectl create namespace logging-system
kubectl create secret docker-registry helm-pull-secret --namespace logging-system \
  --docker-server=dhi.io \
  --docker-username="$DOCKER_USERNAME" \
  --docker-password="$DOCKER_ACCESS_TOKEN"
```

#### Step 3: Install the chart

```console
helm registry login dhi.io
helm install my-logging-operator oci://dhi.io/logging-operator-chart --version <version> \
  --namespace logging-system \
  --set "imagePullSecrets[0].name=helm-pull-secret"
```

Replace `<version>` with the chart version to install. To set resource requests and limits for the controller, pass a
values file with `-f`. For example:

```yaml
resources:
  requests:
    cpu: 100m
    memory: 128Mi
  limits:
    cpu: 500m
    memory: 256Mi
```

#### Step 4: Verify the installation

```console
kubectl -n logging-system rollout status deployment/my-logging-operator-logging-operator-chart --timeout=120s
kubectl wait --for=condition=Established crd/loggings.logging.banzaicloud.io --timeout=120s
kubectl -n logging-system get lease logging-operator.logging.banzaicloud.io
```

#### Step 5: Reconcile a logging pipeline

The chart installs the controller and CRDs without creating a pipeline. In a disposable cluster, create a separate
control namespace and save the following as `all-to-file.yaml`. This example requires a default StorageClass and a
namespace that permits the collector to mount node log directories.

```console
kubectl create namespace logging-demo
```

```yaml
apiVersion: logging.banzaicloud.io/v1beta1
kind: Logging
metadata:
  name: all-to-file
spec:
  loggingRef: all-to-file
  controlNamespace: logging-demo
  watchNamespaces: [logging-demo]
  fluentd: {}
---
apiVersion: logging.banzaicloud.io/v1beta1
kind: FluentbitAgent
metadata:
  name: all-to-file
spec:
  loggingRef: all-to-file
  positiondb:
    hostPath:
      path: ""
  bufferStorageVolume:
    hostPath:
      path: ""
---
apiVersion: logging.banzaicloud.io/v1beta1
kind: Flow
metadata:
  name: all
  namespace: logging-demo
spec:
  loggingRef: all-to-file
  match:
    - select: {}
  localOutputRefs: [file]
---
apiVersion: logging.banzaicloud.io/v1beta1
kind: Output
metadata:
  name: file
  namespace: logging-demo
spec:
  loggingRef: all-to-file
  file:
    path: /tmp/logs/${tag}
    append: true
    buffer:
      timekey: 1m
      timekey_wait: 10s
      timekey_use_utc: true
```

```console
kubectl apply -f all-to-file.yaml
kubectl -n logging-demo wait --for=create statefulset/all-to-file-fluentd --timeout=120s
kubectl -n logging-demo wait --for=create daemonset/all-to-file-fluentbit --timeout=120s
```

The controller creates the `all-to-file-fluentd` StatefulSet and `all-to-file-fluentbit` DaemonSet. Once both appear,
check their rollout. When finished, delete the example to remove the pipeline:

```console
kubectl -n logging-demo rollout status statefulset/all-to-file-fluentd --timeout=120s
kubectl -n logging-demo rollout status daemonset/all-to-file-fluentbit --timeout=120s
kubectl delete -f all-to-file.yaml
```

### Choose images for the pipeline

The chart pins only the Logging Operator image. Unless overridden on your custom resources, the operator uses the
upstream Kube Logging Fluentd image (`ghcr.io/kube-logging/logging-operator/fluentd`), Fluent Bit
(`ghcr.io/fluent/fluent-bit`), and AxoSyslog (`ghcr.io/axoflow/axosyslog`) for syslog-ng pipelines. Helpers such as the
config reloader also keep their upstream defaults.

- Set `repository` and `tag` under `Logging.spec.fluentd.image`, `FluentbitAgent.spec.image`, or
  `Logging.spec.syslogNG.syslogNGImage` to choose an image for that component. DHI publishes `dhi.io/fluentd`,
  `dhi.io/fluent-bit`, and `dhi.io/syslog-ng` separately. Before substituting an image, check its compatibility with
  your pipeline's plugins, commands, and security settings. For images that require authentication, make pull
  credentials available in the pipeline namespace; the chart's pull secret applies only to the controller.
- To mirror the operator and its default pipeline images, set `global.registry` to your mirror. The chart passes
  `-default-image-registry` to the operator, which replaces the registry on defaults but preserves the repository paths
  and tags. Mirror each of those paths, including required helper images. This flag does not rewrite images you set
  explicitly in custom resources.

### Scope and CRD lifecycle

This chart installs the controller with leader election and upstream reconciliation RBAC. Apply pipeline and tailer
custom resources separately; this chart does not offer Helm values to create them. The upstream test receiver and
Telemetry Controller are not included.

On fresh installations Helm installs the upstream Logging API CRDs from the chart's `crds/` directory. Helm does not
upgrade or delete these CRDs. Follow the [upstream upgrade guidance](https://kube-logging.dev/docs/install/) to manage
CRD changes separately before upgrading a release. The upstream legacy CRD template and optional CRD subchart are not
included.

### Use the FIPS image variant

The chart defaults to the standard Debian 13 runtime. With a Docker Hardened Images entitlement that includes the FIPS
variant, set `image.tag` to the same application version's `-debian13-fips` tag and its index digest. Replace the entire
default `tag@digest` value, for example:

```yaml
image:
  tag: "<app-version>-debian13-fips@sha256:<fips-image-index-digest>"
```

Pass this values file with `-f` on install, using FIPS-entitled credentials for the image pull secret. Leave
`image.digest` empty when using `tag@digest`; if set, `image.digest` takes precedence over `image.tag`.
