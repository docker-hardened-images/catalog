## Installing the chart

### Prerequisites

- Kubernetes 1.35 or later.
- Helm 4. The chart also renders with Helm 3.19.
- A StorageClass that provisions `ReadWriteOnce` volumes writable by UID/GID `65532` via the pod's `fsGroup`. Use your
  cluster's default class or select classes explicitly as shown below.
- `kubectl` and `curl` with SigV4 support for the verification steps.

### Optional: Mirror the chart and image

Use the [DHI mirroring instructions](https://docs.docker.com/dhi/how-to/mirror/). For example:

```console
regctl image copy dhi.io/seaweedfs-chart:4.58.0 registry.example.com/team/seaweedfs-chart:4.58.0 --referrers
regctl image copy dhi.io/seaweedfs:4.58-debian13 registry.example.com/team/weed:4.58-debian13 --referrers
```

For a mirrored install, use `oci://registry.example.com/team/seaweedfs-chart`, create the pull secret for your mirror,
and set `image.registry=registry.example.com` and `image.repository=team/weed`. The existing `image.tag` includes an
image index digest. Keep that pin if the mirror preserves the digest; otherwise set `image.tag` to the mirrored tag and
index digest together (`tag@sha256:…`). See [DHI chart customization](https://docs.docker.com/dhi/how-to/customize/).

### Install a fresh release

If your cluster has no default StorageClass, save the following as `storage.yaml` and add `-f storage.yaml` to the
`helm install` command below. Replace each `local-path` with the name of an existing StorageClass on your cluster. Helm
replaces the entire `volume.dataDirs` list when you override it, so keep the full entry shown here.

```yaml
master:
  data:
    storageClass: local-path
volume:
  dataDirs:
    - name: data1
      type: persistentVolumeClaim
      size: 10Gi
      maxVolumes: 0
      storageClass: local-path
filer:
  data:
    storageClass: local-path
```

Follow the [DHI Kubernetes authentication instructions](https://docs.docker.com/dhi/how-to/k8s/#authentication). Set
`DOCKER_USERNAME` and `DOCKER_TOKEN` to your own Docker credentials before running:

```console
kubectl create namespace seaweedfs
kubectl create secret docker-registry helm-pull-secret -n seaweedfs \
  --docker-server=dhi.io --docker-username="$DOCKER_USERNAME" --docker-password="$DOCKER_TOKEN"
helm registry login dhi.io
helm install seaweedfs oci://dhi.io/seaweedfs-chart --version 4.58.0 -n seaweedfs \
  --set "global.imagePullSecrets[0].name=helm-pull-secret"
```

```console
kubectl -n seaweedfs rollout status statefulset/seaweedfs-master --timeout=5m
kubectl -n seaweedfs rollout status statefulset/seaweedfs-volume --timeout=5m
kubectl -n seaweedfs rollout status statefulset/seaweedfs-filer --timeout=5m
kubectl -n seaweedfs get pvc
helm get notes seaweedfs -n seaweedfs
```

### Check the embedded S3 gateway

Run this in one terminal and leave it running:

```console
kubectl -n seaweedfs port-forward svc/seaweedfs-s3 8333:8333
```

In another terminal, read the credentials from the release's generated Secret. The following commands create a test
bucket and upload and download a small object. Pick a fresh bucket name if you repeat the check.

```bash
access_key=$(kubectl -n seaweedfs get secret seaweedfs-s3-secret -o jsonpath='{.data.admin_access_key_id}' | base64 -d)
secret_key=$(kubectl -n seaweedfs get secret seaweedfs-s3-secret -o jsonpath='{.data.admin_secret_access_key}' | base64 -d)
s3() {
  curl --fail-with-body --silent --show-error --aws-sigv4 'aws:amz:us-east-1:s3' \
    --user "$access_key:$secret_key" "$@"
}
bucket=http://127.0.0.1:8333/seaweedfs-demo
printf 'SeaweedFS S3 smoke test\n' > object.txt
s3 -X PUT "$bucket"
s3 --upload-file object.txt "$bucket/object.txt"
s3 "$bucket/object.txt" -o downloaded.txt
cmp object.txt downloaded.txt
```

### Enable optional Kubernetes bucket provisioning (COSI)

Install the Kubernetes COSI controller and CRDs that serve `objectstorage.k8s.io/v1alpha1` before enabling this option.
The chart deploys the SeaweedFS driver and COSI sidecar, not the cluster's COSI controller. If your cluster doesn't
already have COSI, use the
[v0.2.2 release](https://github.com/kubernetes-sigs/container-object-storage-interface/tree/v0.2.2) manifests and the
corresponding published controller image. The release manifests still reference a staging image, so replace that
reference before applying them. The following example uses `git` and `yq` v4:

```bash
git clone --depth 1 --branch v0.2.2 \
  https://github.com/kubernetes-sigs/container-object-storage-interface.git
kubectl kustomize container-object-storage-interface |
  yq '(select(.kind == "Deployment") | .spec.template.spec.containers[0].image) = "registry.k8s.io/sig-storage/objectstorage-controller:v0.2.2@sha256:1a403232505f78038737f3ffee2da053138a3acb7e225ff81c35980029fad162"' |
  kubectl apply -f -
kubectl -n container-object-storage-system rollout status deployment/container-object-storage-controller --timeout=3m
```

Add `--set cosi.enabled=true` to the install command. The chart creates a `BucketClass` and `BucketAccessClass` named
`seaweedfs` by default; set `cosi.bucketClassName` to a unique name if those names are already in use. The provisioner
advertises the in-cluster embedded S3 endpoint by default. Set `cosi.endpoint` if clients need a different reachable S3
URL.

```console
kubectl -n seaweedfs rollout status deployment/seaweedfs-objectstorage-provisioner --timeout=5m
```

Create a test claim and wait for provisioning:

```bash
kubectl -n seaweedfs apply -f - <<'EOF'
apiVersion: objectstorage.k8s.io/v1alpha1
kind: BucketClaim
metadata:
  name: seaweedfs-demo
spec:
  bucketClassName: seaweedfs
  protocols: [S3]
EOF
kubectl -n seaweedfs wait --for=jsonpath='{.status.bucketReady}'=true bucketclaim/seaweedfs-demo --timeout=2m
```

For mirrored installs with COSI enabled, also mirror `dhi.io/seaweedfs-cosi-driver` and `dhi.io/objectstorage-sidecar`.
Use `global.imageRegistry` for a registry-only change. For renamed repositories, set `cosi.image` and
`cosi.sidecar.image` to the complete mirrored references (`registry/repository:tag@sha256:…`). Use the digest from the
mirror if it differs from the original.

### Use the optional FIPS image variant

The chart defaults to the standard Debian 13 runtime. With the required entitlement, you can select the matching
`4.58-debian13-fips` image for the master, volume server, and filer by adding this flag to the install command:

```console
--set-string image.tag=4.58-debian13-fips@sha256:f712971a6889cc5b931c716705a86b8735d6e54b62d7c0e2bbf95bcf9d1fc442
```

Use the FIPS image's own digest with the tag, not the digest from the standard variant. The chart itself does not claim
FIPS compliance.

### Differences from the upstream chart

- The supported profile is a fresh distributed install with one master, volume server, and filer, local filer metadata,
  and the embedded S3 gateway. It is not a migration procedure for upstream `hostPath` installations.
- Volume resize automation, automatic bucket creation hooks, S3 Secret hot reload, separate volume-index migration, the
  Rust volume server, all-in-one mode, standalone S3, SFTP, admin, worker, vector, messaging, HA and external metadata
  services, TLS/cert-manager, monitoring, and external routes are outside this chart's validated profile.
- Master, volume, and filer invoke `weed` directly as PID 1; each entry in `extraArgs` is one literal argument. Supply a
  flag and a separate value as two entries. Shell fragments are not interpreted.
