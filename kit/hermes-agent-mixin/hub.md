# Hermes Agent mixin for Docker Sandboxes

> **Deprecated.** Use [`sbx/hermes-mixin`](https://hub.docker.com/r/sbx/hermes-mixin) in new configurations.
> `sbx/hermes-agent-mixin` remains available for existing configurations.

This v3 mixin Kit packages [Hermes Agent](https://github.com/NousResearch/hermes-agent) for Docker Sandboxes. It adds
the agent, authentication configuration, and runtime integration to a compatible workload. The workload keeps its
entrypoint.

This Kit is built on Docker Hardened Images.

## Run

```console
sbx run sbx/shell:latest --kit sbx/hermes-agent-mixin:latest /path/to/workspace
```

When the shell opens, run `hermes`. This kit supplies an overlay, so it needs a workload such as
[Shell](https://hub.docker.com/r/sbx/shell).

## Kit arguments

This kit has no create-time kit arguments.

## Authentication and configuration

Bind the provider credentials you use on the host. Supported services are `anthropic`, `openai`, `openrouter`, and
`copilot`. For example, run `sbx secret set openrouter`. Credentials remain proxy-managed.

The kit includes the Anthropic, ACP and MCP extras in a private Python 3.14 environment. Runtime package installation in
that environment is disabled.

Run `hermes model` to choose a provider and model. For Anthropic, use an API key or an existing host-managed Claude
subscription login. An API key takes priority when both are available.

Keep authentication on the host. Do not use Hermes-native login or `claude setup-token` inside the sandbox, because
those flows can write real tokens into files the agent can read.

ACP support is included. Configure an ACP client to open a non-TTY stream to the sandbox.

```console
sbx exec -i <sandbox> hermes acp
```

The sandbox supplies the isolation for agent tool execution. Launch the kit through Docker Sandboxes and configure extra
tool or MCP destinations in the runtime network policy as needed.

If a tool cannot reach a service, run `sbx policy log` on the host to identify blocked destinations.

## Related kits

- [`sbx/hermes-agent`](https://hub.docker.com/r/sbx/hermes-agent) provides the complete agent workload.
- [`sbx/hermes-agent-sessions`](https://hub.docker.com/r/sbx/hermes-agent-sessions) provides host-backed conversation
  state.

## Source and security

For the Kit format and capability contracts, see the
[Sandbox Kit v3 specification](https://github.com/docker/sandbox-kit-spec/blob/main/docs/spec/SPEC-v3.md).

For runtime setup, see the [Docker Sandboxes documentation](https://docs.docker.com/ai/sandboxes/). For provenance,
SBOM, VEX, and image verification, see the [Docker Hardened Images documentation](https://docs.docker.com/dhi/).

Hermes Agent is a project of Nous Research. Product names and logos do not imply sponsorship or endorsement.
