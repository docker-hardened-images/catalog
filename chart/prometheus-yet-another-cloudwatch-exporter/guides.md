## Installing the chart

### Prerequisites

- Kubernetes 1.35+ and Helm 4+ (the chart also works with Helm 3).
- Docker Hardened Images registry access for Helm and the cluster.
- For CloudWatch collection, reachable AWS endpoints and credentials with permissions for your discovery jobs.

### Configure discovery

Save the following as `yace-values.yaml`. Change the region and tag filter to match your EC2 instances. This example
uses `tag:GetResources`, `cloudwatch:ListMetrics`, and `cloudwatch:GetMetricData`. Other job types may need additional
permissions; see the [YACE documentation](https://github.com/prometheus-community/yet-another-cloudwatch-exporter).

```yaml
config: |
  apiVersion: v1alpha1
  sts-region: us-east-1
  discovery:
    jobs:
      - type: AWS/EC2
        regions: [us-east-1]
        searchTags:
          - key: Monitoring
            value: "^enabled$"
        metrics:
          - name: CPUUtilization
            statistics: [Average]
            period: 300
            length: 600
```

Add **one** of the following credential configurations to `yace-values.yaml`:

- **IAM roles for service accounts (IRSA) on EKS.** Configure your cluster's OIDC provider and IRSA webhook, and set the
  role's trust policy for `system:serviceaccount:monitoring:yace`. Replace the example role ARN. The webhook projects an
  AWS web-identity token; the chart does not mount the Kubernetes API token by default. Leave `aws.role` unset: it
  configures a legacy pod annotation, not IRSA.

  ```yaml
  serviceAccount:
    create: true
    name: yace
    annotations:
      eks.amazonaws.com/role-arn: arn:aws:iam::123456789012:role/yace-monitoring
  ```

- **Existing Kubernetes Secret.** In the release namespace, provision `yace-aws` with keys `access_key` and
  `secret_key`. For temporary credentials also add `security_token` and set `includesSessionToken: true`. Leave
  `aws.role` unset. Keep credential values in the Secret so Helm does not store them in release values.

  ```yaml
  aws:
    secret:
      name: yace-aws
      includesSessionToken: false
  ```

### Install and verify

Create the namespace and registry pull secret. Set `DHI_USERNAME` and `DHI_TOKEN` to your Docker username and access
token before running these commands. The exporter and Helm test hook use the same pull secret.

```sh
kubectl create namespace monitoring
kubectl create secret docker-registry helm-pull-secret --namespace monitoring \
  --docker-server=dhi.io --docker-username="$DHI_USERNAME" --docker-password="$DHI_TOKEN"
printf '%s' "$DHI_TOKEN" | helm registry login dhi.io --username "$DHI_USERNAME" --password-stdin
helm install yace oci://dhi.io/prometheus-yet-another-cloudwatch-exporter-chart --version 0.52.0 \
  --namespace monitoring -f yace-values.yaml --set 'imagePullSecrets[0].name=helm-pull-secret'
```

Check the exporter, run the connectivity hook, and forward the Service:

```sh
kubectl --namespace monitoring rollout status deployment/yace-prometheus-yet-another-cloudwatch-exporter-chart --timeout=120s
helm test yace --namespace monitoring --logs
kubectl --namespace monitoring port-forward service/yace-prometheus-yet-another-cloudwatch-exporter-chart 8080:80
```

In another terminal, run `curl -fsS http://127.0.0.1:8080/metrics`. After a successful collection cycle, look for
`aws_ec2_cpuutilization_average` for matching instances with CloudWatch data. The connectivity hook checks that the
Service responds; passing it does not verify AWS access or successful collection.

### Mirror the chart and its images

Use [`regctl` to mirror DHI artifacts](https://docs.docker.com/dhi/how-to/mirror/). For example, after authenticating to
the source and your destination registry, copy the chart and both images. Replace `registry.example.com/team` with your
own registry and namespace.

```sh
DEST=registry.example.com/team
regctl image copy dhi.io/prometheus-yet-another-cloudwatch-exporter-chart:0.52.0 \
  "$DEST/prometheus-yet-another-cloudwatch-exporter-chart:0.52.0" --referrers --force-recursive
regctl image copy dhi.io/yet-another-cloudwatch-exporter:0.69.0-debian13 \
  "$DEST/yace:0.69.0-debian13" --referrers --force-recursive
regctl image copy dhi.io/busybox:1.37.0-debian13 \
  "$DEST/yace-test:1.37.0-debian13" --referrers --force-recursive
```

The destination tags must resolve to the digests pinned in the chart. Set `image.registry` and `testImage.registry` to
your mirror host, and set `image.repository` and `testImage.repository` to the new repository paths (in this example,
`team/yace` and `team/yace-test`). Keep the default pinned tags if the mirror preserves those digests. Use the mirrored
chart's OCI URL and create `helm-pull-secret` for the mirror instead of `dhi.io`.

### Use FIPS/STIG image variants

If you are entitled to the FIPS/STIG image variants, add both overrides to `yace-values.yaml` before installing. Keep
the pull secret. These values replace the complete standard `tag@digest` values. If you pin a digest, use the digest for
the FIPS tag, not the standard variant.

```yaml
image:
  tag: 0.69.0-debian13-fips
testImage:
  tag: 1.37.0-debian13-fips
```

These are image selections. They do not certify the chart or your Kubernetes cluster or configure AWS FIPS service
endpoints.
