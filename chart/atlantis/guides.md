## Installing the chart

### Prerequisites

- Kubernetes 1.35+ with a default StorageClass, or a StorageClass selected through `volumeClaim.storageClassName`
- Helm 4+ (compatible with Helm 3)
- A repository and credentials for a supported version control system (VCS)

This guide covers a fresh install. For changes between upstream chart major versions, see the
[upstream upgrade guide](https://github.com/runatlantis/helm-charts/blob/main/charts/atlantis/guides/upgrading.md).

### Installation steps

#### Step 1: Optional. Mirror the chart and image

Use [`regctl`](https://docs.docker.com/dhi/how-to/mirror/) to copy the OCI artifacts and their attestations. Set
`DEST_REG` to your mirror registry and adjust the destination repository paths for your organization.

```shell
regctl image copy dhi.io/atlantis-chart:7.9.0 "${DEST_REG}/team/atlantis-chart:7.9.0" \
  --referrers --force-recursive
regctl image copy dhi.io/atlantis:0.50.0-debian13 "${DEST_REG}/team/atlantis:0.50.0-debian13" \
  --referrers --force-recursive
```

In the install command, use the mirrored chart URL and add
`--set image.registry="$DEST_REG" --set image.repository=team/atlantis`. Keep the default `image.tag` when your mirror
preserves the digest. If your mirror changes the digest, set `image.tag` to the mirrored tag and digest together
(`tag@sha256:…`). Use your mirror credentials in the pull secret.

#### Step 2: Create pull and VCS secrets

Follow the [DHI authentication instructions](https://docs.docker.com/dhi/how-to/k8s/#authentication). Set `DOCKER_USER`
and `DOCKER_TOKEN` to your Docker username and access token. This example uses a GitHub bot account; set `GITHUB_BOT`,
`GITHUB_TOKEN`, `GITHUB_WEBHOOK_SECRET`, and `ATLANTIS_REPO` for your account and repository. `ATLANTIS_REPO` is a host
and repository path, such as `github.com/my-org/my-infrastructure`, without a scheme.

```shell
kubectl create namespace atlantis
kubectl create secret docker-registry helm-pull-secret -n atlantis \
  --docker-server=dhi.io --docker-username="$DOCKER_USER" --docker-password="$DOCKER_TOKEN"
kubectl -n atlantis create secret generic atlantis-vcs \
  --from-literal=github_token="$GITHUB_TOKEN" --from-literal=github_secret="$GITHUB_WEBHOOK_SECRET"
```

#### Step 3: Install the chart

```shell
helm registry login dhi.io
helm install atlantis oci://dhi.io/atlantis-chart --version 7.9.0 --namespace atlantis \
  --set "imagePullSecrets[0]=helm-pull-secret" \
  --set fullnameOverride=atlantis \
  --set-string orgAllowlist="$ATLANTIS_REPO" \
  --set-string github.user="$GITHUB_BOT" \
  --set vcsSecretName=atlantis-vcs
```

#### Step 4: Verify the installation

```shell
kubectl -n atlantis rollout status statefulset/atlantis --timeout=3m
kubectl -n atlantis get pvc atlantis-data
kubectl -n atlantis port-forward svc/atlantis 8080:80
```

In a second terminal, run `curl -fsS http://127.0.0.1:8080/healthz`. For a VCS server to reach the webhook, configure an
external endpoint as described below.

### Configure webhooks, Terraform, and approvals

Use one VCS configuration. For existing secrets, set `vcsSecretName` and configure the provider's non-secret fields:

| Provider     | Values                                                                                                               | Secret keys                                                |
| ------------ | -------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------- |
| GitHub       | `github.user`; optionally `github.hostname` for GitHub Enterprise                                                    | `github_token`, `github_secret`                            |
| GitHub App   | `githubApp.id`, `githubApp.slug`, and `githubApp.installationId` if required                                         | `key.pem`, `github_secret`                                 |
| GitLab       | `gitlab.user`; optionally `gitlab.hostname`                                                                          | `gitlab_token`, `gitlab_secret`                            |
| Bitbucket    | `bitbucket.user`; `bitbucket.baseURL` for Server or `bitbucket.apiUser` when using a separate API identity for Cloud | `bitbucket_token`, `bitbucket_secret` (optional for Cloud) |
| Azure DevOps | `azuredevops.user`, `azuredevops.webhookUser`                                                                        | `azuredevops_token`, `azuredevops_webhook_password`        |
| Gitea        | `gitea.user`, `gitea.baseUrl`                                                                                        | `gitea_token`, `gitea_secret`                              |

Create the webhook for your provider using the
[Atlantis VCS setup instructions](https://www.runatlantis.io/docs/configuring-webhooks). Use the external Atlantis URL
followed by `/events`. Only allow repositories you trust: Terraform runs on the Atlantis server. Use `orgAllowlist` for
the allowed repositories and `repoConfig` for
[server-side policy](https://www.runatlantis.io/docs/server-side-repo-config.html).

For example, require review before apply:

```yaml
repoConfig: |
  repos:
    - id: github.com/my-org/my-infrastructure
      apply_requirements: [approved]
```

Commit an [`atlantis.yaml`](https://www.runatlantis.io/docs/repo-level-atlantis-yaml.html) to select your projects,
directories, and workspaces. Open a pull request, confirm Atlantis posts the plan, obtain approval, then comment
`atlantis apply` on that pull request. Use the image's bundled Terraform (`1.16.7` for Atlantis `0.50.0`); the runtime
does not download other Terraform versions. The PVC stores Atlantis working copies, saved plans, and the default BoltDB
locks. Configure authoritative Terraform state in your project's backend.

### Optional Ingress, TLS, and authentication

With an Ingress controller already installed, add a values file like this to the install command with `-f values.yaml`.
Create `atlantis-tls` as a TLS Secret in the `atlantis` namespace for your chosen host. TLS terminates at the
controller; the Service and probes continue to use HTTP.

```yaml
ingress:
  enabled: true
  ingressClassName: traefik
  host: atlantis.example.com
  tls:
    - secretName: atlantis-tls
      hosts: [atlantis.example.com]
```

For TLS terminated in Atlantis itself, set `tlsSecretName` and set both `livenessProbe.scheme` and
`readinessProbe.scheme` to `HTTPS`; configure your ingress controller for an HTTPS backend if you use one.

To protect the web UI, create a Secret with the `username` and `password` keys and set `basicAuthSecretName` to its
name. For API command and lock routes, create a separate Secret with key `apisecret`, set `apiSecretName`, and add
`--experiments=api` to `extraArgs`. If using other experiments, use a single comma-separated `--experiments` argument
that includes `api`. Clients must send the secret in the `X-Atlantis-Token` header (for example on `GET /api/locks`).
Web basic authentication does not protect API routes.

### FIPS runtime image

The chart defaults to the standard runtime. With a Docker Hardened Images entitlement for the FIPS image, add
`--set image.tag=0.50.0-debian13-fips` to the install command. To pin its digest, append the **FIPS image's own** digest
to that value (`0.50.0-debian13-fips@sha256:…`). This setting replaces the standard tag and digest together.

### Differences from the upstream chart

- Atlantis runs as the `atlantis` user (UID/GID `65532`) with a read-only root filesystem and writable `/home/atlantis`,
  `/tmp`, and `/atlantis-data`. When Atlantis needs to modify a supplied `.gitconfig`, set `gitconfigReadOnly: false`.
- The default Service is ClusterIP, Ingress is opt-in, and API credentials are not automatically mounted into the pod.
- The upstream Bats Helm test hook and Alpine plugin bootstrap have no default images and are disabled. The hardened
  runtime does not include OpenTofu or Conftest.
