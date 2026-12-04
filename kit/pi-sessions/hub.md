# Pi host sessions for Docker Sandboxes

This v3 mixin Kit retains Pi conversation state and agent-authored resources on the host across sandbox removal. It
composes with either the Pi workload or its agent mixin.

This Kit is built on Docker Hardened Images.

## Run

```console
sbx run sbx/pi:latest --kit sbx/pi-sessions:latest /path/to/workspace
```

## Kit arguments

This kit has no create-time kit arguments.

To configure the composed agent, set arguments on its workload or agent mixin, such as
`--kit-arg pi.model=anthropic/claude-sonnet-4-6`. This mixin does not declare model or effort arguments.

## Authentication and configuration

The runtime mounts host storage at `/home/agent/pi-history`. Each sandbox uses a subdirectory named after that sandbox,
so simultaneous sandboxes do not share one writable session store. Reuse the sandbox name to reconnect to its retained
state.

The kit retains the declared session data, not account credentials or the agent's complete configuration directory.
Conversation history can contain workspace content and tool output. Authentication stays with the composed agent kit.

The install hook refuses to replace existing nonempty session state or unexpected symlinks. Move existing state into the
host-backed directory before adding this mixin to an existing environment.

## Related kits

- [`sbx/pi`](https://hub.docker.com/r/sbx/pi) provides the complete agent workload.
- [`sbx/pi-acp`](https://hub.docker.com/r/sbx/pi-acp) provides the ACP adapter for the composed agent.
- [`sbx/pi-mixin`](https://hub.docker.com/r/sbx/pi-mixin) provides the agent overlay for a compatible workload.

## Source and security

For the Kit format and capability contracts, see the
[Sandbox Kit v3 specification](https://github.com/docker/sandbox-kit-spec/blob/main/docs/spec/SPEC-v3.md).

For runtime setup, see the [Docker Sandboxes documentation](https://docs.docker.com/ai/sandboxes/). For provenance,
SBOM, VEX, and image verification, see the [Docker Hardened Images documentation](https://docs.docker.com/dhi/).

Pi is a product of Earendil Works, Inc. Product names and logos do not imply sponsorship or endorsement.
