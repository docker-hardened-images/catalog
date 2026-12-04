# Docker Scout for Docker Sandboxes

This mixin Kit adds the [Docker Scout](https://docs.docker.com/scout/) CLI to a compatible workload and signs it in to
Docker Scout with the login of the host's `sbx` session. It keeps the workload's launch command.

This Kit is built on Docker Hardened Images.

## Use

Add `--kit sbx/scout-cli:latest` when creating a sandbox with a workload such as
[Shell](https://hub.docker.com/r/sbx/shell). Inside the sandbox, run `docker scout version`, `docker scout quickview`,
or `docker scout cves`.

The Kit installs Scout as a Docker CLI plugin at `/home/agent/.docker/cli-plugins/docker-scout`, so `docker scout` uses
the workload's Docker CLI. A launcher at `/home/agent/.local/bin/docker-scout` runs the same binary on a workload that
has no Docker CLI.

## Authentication and access

Log in on the host with `sbx login`. Inside the sandbox, `DOCKER_SCOUT_HUB_TOKEN` is a proxy-managed sentinel. The proxy
injects the host's current login token on requests to `api.scout.docker.com` and `api.dso.docker.com`. Do not print or
copy the token, and do not run `docker login` to sign in to Scout. The Kit never puts a real credential in its image
layers.

Runtime access covers those two Scout API hosts only. Scanning an image in a registry also requires network access and
credentials for that registry; configure them separately. Scanning an existing SBOM file with
`docker scout cves sbom://<path>` needs neither.

## References

See the [Sandbox Kit v3 specification](https://github.com/docker/sandbox-kit-spec/blob/main/docs/spec/SPEC-v3.md),
[Docker Scout documentation](https://docs.docker.com/scout/),
[Docker Sandboxes documentation](https://docs.docker.com/ai/sandboxes/), and
[Docker Hardened Images documentation](https://docs.docker.com/dhi/).
