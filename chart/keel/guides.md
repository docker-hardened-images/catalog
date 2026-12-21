## Installing the chart

Use Kubernetes 1.35 or later and Helm 4 (Helm 3 is also compatible). This guide uses the published chart; for a mirror,
replace the chart and image repositories with yours. You can copy both OCI artifacts with `regctl image copy`:

```console
regctl image copy dhi.io/keel-chart:1.2.3 registry.example.com/team/keel-chart:1.2.3
regctl image copy dhi.io/keel:0.22.4-debian13 registry.example.com/team/renamed-keel:0.22.4-debian13
```

For the mirrored chart, set `image.repository` to `registry.example.com/team/renamed-keel` and leave `image.tag`
unchanged so it retains the published image index digest. The destination must preserve that digest and both platform
manifests. Create the pull secret for whichever registry serves the image.

### Create the namespace and image pull secret

```console
kubectl create namespace keel-system
kubectl create secret docker-registry helm-pull-secret -n keel-system \
  --docker-server=dhi.io --docker-username="$DOCKER_USER" --docker-password="$DOCKER_TOKEN"
helm registry login dhi.io
```

Use a Docker access token for `$DOCKER_TOKEN`. See
[DHI registry authentication](https://docs.docker.com/dhi/how-to/k8s/#authentication).

### Install and verify

```console
helm install keel oci://dhi.io/keel-chart --version 1.2.3 -n keel-system \
  --set 'imagePullSecrets[0].name=helm-pull-secret'
kubectl -n keel-system rollout status deployment/keel-keel-chart --timeout=120s
helm get notes keel -n keel-system
```

The default release enables registry polling and the native and Helm 3 providers, but does not publish an HTTP Service.
To receive direct registry webhooks, install with `service.enabled=true` or enable it on upgrade. The default Service
type is `ClusterIP`; optionally set `ingress.enabled=true` with your Ingress controller, TLS and host rules. Put
external webhook delivery behind a trusted ingress or private network; Basic Auth protects the admin API, not the native
webhook. Webhook Relay and OAuth2 Proxy are not included. `auth.mode=external-proxy` is rejected.

For local verification with the Service enabled:

```console
kubectl -n keel-system port-forward svc/keel-keel-chart 9300:9300
curl -fsS http://127.0.0.1:9300/healthz
```

### Opt a workload into updates

Add `keel.sh/policy: patch` to the metadata annotations on a Deployment, StatefulSet or DaemonSet using a semver image
tag, such as `1.0.0`. For polling, also add `keel.sh/trigger: poll`. The chart's `polling.defaultSchedule` applies
unless the workload sets `keel.sh/pollSchedule`. For a private registry, use workload image pull Secrets or configure
Keel's `dockerRegistry` Secret reference. Keel needs to read nodes to check platform compatibility.

To deliver a native registry event, send the repository (without the tag) and the new tag to the enabled Service:

```console
curl -fsS -H 'Content-Type: application/json' \
  -d '{"name":"registry.example.com/team/app","tag":"1.0.1"}' \
  http://127.0.0.1:9300/v1/webhooks/native
```

Replace the repository with your workload's repository and publish the new tag before sending the event. Verify the
workload's Pod template references the new tag.

### Manage a Helm 3 release

Leave `helmProvider.enabled=true`. Keel's Helm client uses the chart's ServiceAccount. The default ClusterRole lets it
discover Helm release Secrets, but cannot create or modify them. Grant the account a Role and RoleBinding in each
namespace whose releases it should manage. For a release that renders only Deployments, the following grants cover
Helm's Secret storage and Deployment lifecycle. For releases that render other resources, add the required grants in
that namespace; avoid binding a broad role cluster-wide.

```yaml
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: keel-helm-releases
  namespace: managed
rules:
  - apiGroups: [""]
    resources: ["secrets"]
    verbs: ["get", "list", "watch", "create", "update", "patch", "delete"]
  - apiGroups: ["apps"]
    resources: ["deployments"]
    verbs: ["get", "list", "watch", "create", "update", "patch", "delete"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: keel-helm-releases
  namespace: managed
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: Role
  name: keel-helm-releases
subjects:
  - kind: ServiceAccount
    name: keel-keel-chart
    namespace: keel-system
```

Opt a Helm 3 release into updates with values that identify the paths to its rendered image repository and tag:

```yaml
keel:
  policy: patch
  images:
    - repository: image.repository
      tag: image.tag
```

Verify the upgrade with `helm history RELEASE -n managed`. This provider is for Helm 3 releases; installing the Keel
chart itself with Helm 4 is independent of that integration.

### Enable approvals, persistence, or integrations

- To protect the approval and audit APIs, set `basicauth.enabled=true` and supply `basicauth.user` and
  `basicauth.password` through a private values file. Use `keel.sh/approvals` on an opted-in workload to require
  approvals before an update. The admin UI is served on the same Service.
- Set `persistence.enabled=true` to retain SQLite approval and audit data across Pod replacements. The chart uses the
  default StorageClass unless you set `persistence.storageClass`. This chart targets fresh installations. Back up
  upstream data before moving it; existing files from UID 666 must be writable by UID/GID 65532 before attaching an old
  volume.
- Slack, Teams, Discord and SMTP are opt-in under `slack`, `teams`, `discord` and `mail`. Use a private values file or
  configure `secret.create=false` and `secret.name` to supply the credential keys expected by your enabled integration.
- For GCR Pub/Sub, enable `gcr.enabled` and `gcr.pubSub.enabled`, set `gcr.projectId`, and configure either GKE Workload
  Identity with `gcr.gcpServiceAccount` or mount Google application credentials. For ECR, enable `ecr.enabled`, set
  `ecr.region` and configure EKS identity via `ecr.roleArn` or supply AWS credentials. These are separate ServiceAccount
  configurations. You provide the registry, Pub/Sub permissions and other external services.

### Use the FIPS image

The chart defaults to the standard Debian 13 runtime. If your subscription includes the FIPS image, add
`--set-string image.tag=0.22.4-debian13-fips` to the install command. To pin that override by digest, append the FIPS
image's own index digest to the tag.
