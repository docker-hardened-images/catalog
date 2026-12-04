# GitHub CLI for Docker Sandboxes

This mixin Kit adds the [GitHub CLI](https://cli.github.com) executable `gh` to a compatible workload. It keeps the
workload’s launch command and works with native agents without a Node runtime.

This Kit is built on Docker Hardened Images.

## Use

Add `--kit sbx/github-cli:latest` when creating a sandbox with a workload such as
[Shell](https://hub.docker.com/r/sbx/shell). Inside the sandbox, run `gh --version`, `gh pr list`, `gh issue list`, or
`gh api`.

The Kit is named `github-cli`; the installed command remains `gh`, at `/usr/local/bin/gh`. Git commands use the
workload’s Git installation.

## Authentication and access

Bind your GitHub credential on the host through Docker Sandboxes. With a binding, `GH_TOKEN` inside the sandbox is a
proxy-managed sentinel. The proxy injects the real token for `github.com`, `api.github.com`, and `uploads.github.com`.
Do not print or copy the token, and do not run `gh auth login`. The Kit never puts a real credential in its image
layers. Without a host credential, authenticated GitHub operations remain unavailable.

Runtime access covers GitHub repository paths, the API methods used by gh, and upload requests. DELETE requests under
`api.github.com/repos/**` are explicitly denied, including repository deletion. This is a scoped grant, not permission
to reach arbitrary release-asset hosts or GitHub Enterprise servers; configure additional destinations separately when
needed.

## References

See the [Sandbox Kit v3 specification](https://github.com/docker/sandbox-kit-spec/blob/main/docs/spec/SPEC-v3.md),
[GitHub CLI documentation](https://cli.github.com/manual/),
[Docker Sandboxes documentation](https://docs.docker.com/ai/sandboxes/), and
[Docker Hardened Images documentation](https://docs.docker.com/dhi/).
