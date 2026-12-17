# Docker Offload mixin for Docker Sandboxes

This mixin Kit adds the [Docker Offload](https://docs.docker.com/offload/) CLI plugin to a compatible workload. It also
adds a skill that teaches the agent to run containers, builds, and Compose stacks on a remote Docker Offload sandbox
instead of the local one.

This Kit is built on Docker Hardened Images.

## Run

```console
sbx run sbx/codex:latest --kit dhi.io/offload-mixin:latest /path/to/workspace
```

This kit supplies an overlay, so the workload must already have the `docker` CLI and declare a skills destination
(`agent-skills@1`) for the skill this kit adds, as [Codex](https://hub.docker.com/r/sbx/codex) does.
[Shell](https://hub.docker.com/r/sbx/shell) has the `docker` CLI but no skills destination, so `sbx` refuses to create
the sandbox there. Inside the sandbox, ask the agent to use Docker Offload, or run
`docker offload create --account <account>` yourself.

## Accounts

The agent runs `docker offload create` first. If your sign-in can run Offload as only one account, that is all it takes.
If it can run Offload as more than one, your own account and each organization with Offload access, the agent lists them
for you and asks which to use, then reruns with `--account`. Your Docker Hub username is the personal account, and an
organization is named by its Docker Hub organization name. The organization must have Docker Offload enabled.

## Authentication

Sign in on the host with `sbx login` before you create the sandbox. The sandbox proxy adds your token to Docker API
requests, and the sandbox only holds a placeholder, so no token or personal access token is stored in it. Without a host
login, `docker offload create` cannot sign in. Use `sbx` v0.57.0-rc1 or later. `sbx` prints two warnings about a missing
`sbx-login` credential when it creates the sandbox. They do not mean that sign-in failed.

## Network access

Runtime grants cover `api.sandboxes-cloud.docker.com` on port 443, `ssh.sandboxes-cloud.docker.com:22`, and the IP
addresses the SSH gateway resolves to. The proxy sends your token to `api.sandboxes-cloud.docker.com` on port 443 only.
On `hub.docker.com` the kit allows only the requests Docker Offload makes there, over HTTPS on port 443: `GET` on
`/v2/user/`, `/v2/user/orgs/` and `/v2/orgs/<name>`, which read your account and organizations, and `POST` on
`/rpc/docker.governance.policy.v1.PolicyService/GetMyPolicies`, which fetches an organization's Offload policies before
a sandbox starts. The proxy sends your token with those requests only, unless your own policy allows more of
`hub.docker.com`, as sbx's balanced and allow-all policies do. Under either of them, your token can reach every Hub
endpoint, including `POST /v2/access-tokens`. SSH carries no host name, so an address change can block a connection: if
`docker offload create` fails with `ssh: handshake failed: EOF`, check `sbx policy log` and allow the blocked `IP:22`.

## References

See the [Sandbox Kit v3 specification](https://github.com/docker/sandbox-kit-spec/blob/main/docs/spec/SPEC-v3.md),
[Docker Sandboxes documentation](https://docs.docker.com/ai/sandboxes/), and
[Docker Hardened Images documentation](https://docs.docker.com/dhi/).
