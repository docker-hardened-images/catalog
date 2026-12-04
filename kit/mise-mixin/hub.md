# mise for Docker Sandboxes

This mixin Kit adds [mise](https://mise.jdx.dev), the polyglot development tool manager, to a compatible workload. Keep
tool versions in your project’s `mise.toml`, `.mise.toml`, or `.tool-versions` file and run `mise install` inside the
sandbox. It does not choose or preinstall your project toolchain.

This Kit is built on Docker Hardened Images.

## Use

Add `--kit sbx/mise` when creating a sandbox with a workload such as [Shell](https://hub.docker.com/r/sbx/shell). The
mixin keeps the workload’s command, user, and home directory. The existing DHI mise catalog image remains a standalone
tool.

Run `mise --version`, then `mise install` in your project directory. Shell activation appends to the agent’s `.bashrc`
without replacing it. Login and non-interactive Bash shells also receive the mise shims through the workload’s
persistent shell environment. Zsh and Fish users should follow
[mise’s activation instructions](https://mise.jdx.dev/getting-started.html).

## Trust and downloads

The Kit pre-trusts project configuration with `MISE_TRUSTED_CONFIG_PATHS=/`, because the attached workspace already runs
inside the sandbox. Mise configuration can execute commands. Narrow that setting yourself if your workspace needs a
smaller trust boundary.

The mise binary arrives in the Kit artifact and uses the workload's Debian 13 native libraries. Sandbox creation
requires no download. Runtime grants cover only `github.com`, `api.github.com`, `objects.githubusercontent.com`, and
`release-assets.githubusercontent.com`, for GitHub-hosted tool releases. Other backends need explicit runtime policy
grants for the hosts they use, such as `nodejs.org` for Node. Add only the destinations your project needs.

## References

See the [Sandbox Kit v3 specification](https://github.com/docker/sandbox-kit-spec/blob/main/docs/spec/SPEC-v3.md),
[Docker Sandboxes documentation](https://docs.docker.com/ai/sandboxes/), and
[Docker Hardened Images documentation](https://docs.docker.com/dhi/).
