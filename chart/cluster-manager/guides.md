## Installing the chart

### Prerequisites

- Kubernetes 1.35+ with access to create cluster-scoped resources, including CRDs and admission webhooks.
- Helm 4+.
- Docker Hardened Images registry credentials with access to the chart and its images.

Install one OCM hub per cluster: the ClusterManager resource and several hub resources have fixed cluster-wide names.
This guide covers a fresh hub in Default mode, with CSR registration and the Kubernetes work driver.

### Optional: Mirror the chart and images

Follow [How to mirror an image](https://docs.docker.com/dhi/how-to/mirror/). Both the chart and its container images are
OCI artifacts, so you can copy either with `regctl`:

```console
regctl image copy "${SOURCE_REF}" "${MIRROR_REF}" --referrers --referrers-src "${SOURCE_REPO}" \
  --referrers-tgt "${MIRROR_REPO}" --force-recursive
```

For mirrored images, use an overrides file and pass it with `-f` on install and upgrade. Set
`images.overrides.operatorImage`, `registrationImage`, `workImage`, `placementImage`, and `addOnManagerImage` (all under
`images.overrides`) to their full mirror references, including `tag@sha256:…`. Use `helm show values` on the chosen
chart version to get the default references. Keep the digest of each unchanged image when renaming repositories.
Changing `images.registry` alone does not change these full overrides. Use your mirror's registry and credentials when
creating the pull secret below. If you also mirrored the chart, use its mirror OCI reference.

### Create a pull secret and install

Create the secret in the release namespace. The operator copies the first named pull secret to
`open-cluster-management-hub`, where the reconciled hub Pods use it.

```console
kubectl create namespace open-cluster-management
kubectl create secret docker-registry helm-pull-secret --namespace open-cluster-management \
  --docker-server=dhi.io --docker-username="$DOCKER_USERNAME" --docker-password="$DOCKER_TOKEN"
helm registry login dhi.io
helm install cluster-manager oci://dhi.io/cluster-manager-chart --version 1.4.0 \
  --namespace open-cluster-management --set 'images.imagePullSecrets[0].name=helm-pull-secret'
```

See [Authenticate to DHI from Kubernetes](https://docs.docker.com/dhi/how-to/k8s/#authentication) for credential setup.
Leave `images.imageCredentials.createImageCredentials` off when referencing an existing secret.

### Verify the hub

```console
kubectl wait crd/clustermanagers.operator.open-cluster-management.io --for=condition=Established --timeout=5m
kubectl -n open-cluster-management rollout status deployment/cluster-manager --timeout=5m
kubectl wait clustermanager/cluster-manager --for=condition=Applied --timeout=5m
kubectl wait clustermanager/cluster-manager --for=condition=Progressing=False --timeout=5m
kubectl -n open-cluster-management-hub get deployments
kubectl get managedclusterset default
```

The hub runs the registration controller and webhook, the work webhook, the placement controller with its debug sidecar,
and the add-on manager controller and webhook. The `default` ManagedClusterSet is created automatically.

### Enable the work controller with a Helm upgrade

The default work configuration starts the admission webhook. Enable the upstream `ManifestWorkReplicaSet` gate to also
run the work controller:

```console
helm upgrade cluster-manager oci://dhi.io/cluster-manager-chart --version 1.4.0 \
  --namespace open-cluster-management --set 'images.imagePullSecrets[0].name=helm-pull-secret' \
  --set 'clusterManager.workConfiguration.featureGates[0].feature=ManifestWorkReplicaSet' \
  --set 'clusterManager.workConfiguration.featureGates[0].mode=Enable'
kubectl -n open-cluster-management-hub wait --for=create deployment/cluster-manager-work-controller --timeout=5m
kubectl -n open-cluster-management-hub rollout status deployment/cluster-manager-work-controller --timeout=5m
```

When upgrading to another chart version, review upstream CRD changes separately: Helm installs CRDs from `crds/` on a
fresh install but does not upgrade existing CRDs automatically.

### Use FIPS image variants

The default chart uses standard runtime images and does not claim FIPS compliance. If entitled FIPS variants are
published for all five images at the chart's OCM version, update all five `images.overrides` references together.
Replace each `-debian13` tag with its corresponding `-debian13-fips` tag and replace the standard digest with the
published FIPS image index digest. Do not mix versions or reuse a standard digest with a FIPS tag.
