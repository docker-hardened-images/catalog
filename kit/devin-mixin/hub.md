# Devin mixin for Docker Sandboxes

This v3 mixin Kit packages [Devin](https://devin.ai) for Docker Sandboxes. It adds the agent, authentication
configuration, and runtime integration to a compatible workload. The workload keeps its entrypoint.

This Kit is built on Docker Hardened Images.

## Run

```console
sbx run sbx/shell:latest --kit sbx/devin-mixin:latest /path/to/workspace
```

When the shell opens, run `devin`. This kit supplies an overlay, so it needs a workload such as
[Shell](https://hub.docker.com/r/sbx/shell).

A manual `devin` launch keeps its native approval behavior. To match the workload's automatic tool approval, run:

```console
devin --permission-mode dangerous --respect-workspace-trust=false
```

Use the `devin` wrapper so authentication setup still runs.

## Kit arguments

This kit has no create-time kit arguments.

## Authentication and configuration

Run `devin` and complete its sign-in flow inside the sandbox. The `devin` wrapper replaces the durable credential on
disk with a proxy placeholder before launching `devin-cli`. Use the wrapper for interactive sessions.

Devin embeds an intermediate OAuth token in a protobuf request body that the proxy cannot rewrite. The kit permits that
real, short-lived intermediate token to enter the sandbox, which a runtime policy may refuse. The durable account
credential remains proxy-held.

When the runtime supplies an MCP gateway, the kit registers it automatically in `~/.config/devin/mcp_config.json`.
Startup replaces this entire file whenever a gateway is configured. Back up custom entries before restarting the
sandbox.

ACP support is included. Configure an ACP client to open a non-TTY stream to the sandbox.

```console
sbx exec -i <sandbox> devin-cli acp
```

The sandbox supplies the isolation for agent tool execution. Launch the kit through Docker Sandboxes and configure extra
tool or MCP destinations in the runtime network policy as needed.

If a tool cannot reach a service, run `sbx policy log` on the host to identify blocked destinations.

## Related kits

- [`sbx/devin`](https://hub.docker.com/r/sbx/devin) provides the complete agent workload.
- [`sbx/devin-sessions`](https://hub.docker.com/r/sbx/devin-sessions) provides host-backed conversation state.

## Source and security

For the Kit format and capability contracts, see the
[Sandbox Kit v3 specification](https://github.com/docker/sandbox-kit-spec/blob/main/docs/spec/SPEC-v3.md).

For runtime setup, see the [Docker Sandboxes documentation](https://docs.docker.com/ai/sandboxes/). For provenance,
SBOM, VEX, and image verification, see the [Docker Hardened Images documentation](https://docs.docker.com/dhi/).

Devin is a product of Cognition. Product names and logos do not imply sponsorship or endorsement.
