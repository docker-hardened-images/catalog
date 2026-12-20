# Hermes Agent host sessions for Docker Sandboxes

> **Deprecated.** Use [`sbx/hermes-sessions`](https://hub.docker.com/r/sbx/hermes-sessions) for new session stores. To
> reconnect to history retained by `sbx/hermes-agent-sessions`, keep using this Kit and reuse the sandbox name. Each Kit
> name has its own host storage.

This v3 mixin Kit retains Hermes Agent conversation state and agent-authored resources on the host across sandbox
removal. It composes with either the Hermes Agent workload or its agent mixin.

This Kit is built on Docker Hardened Images.

## Run

```console
sbx run sbx/hermes-agent:latest --kit sbx/hermes-agent-sessions:latest /path/to/workspace
```

## Kit arguments

This kit has no create-time kit arguments.

## Authentication and configuration

The runtime mounts host storage at `/home/agent/hermes-history`. Each sandbox uses a subdirectory named after that
sandbox, so simultaneous sandboxes do not share one writable session store. Reuse the sandbox name to reconnect to its
retained state.

The kit retains the declared session data, not account credentials or the agent's complete configuration directory.
Conversation history can contain workspace content and tool output. Authentication stays with the composed agent kit.

The install hook refuses to replace existing nonempty session state or unexpected symlinks. Move existing state into the
host-backed directory before adding this mixin to an existing environment.

## Related kits

- [`sbx/hermes-agent`](https://hub.docker.com/r/sbx/hermes-agent) provides the complete agent workload.
- [`sbx/hermes-agent-mixin`](https://hub.docker.com/r/sbx/hermes-agent-mixin) provides the agent overlay for a
  compatible workload.

## Source and security

For the Kit format and capability contracts, see the
[Sandbox Kit v3 specification](https://github.com/docker/sandbox-kit-spec/blob/main/docs/spec/SPEC-v3.md).

For runtime setup, see the [Docker Sandboxes documentation](https://docs.docker.com/ai/sandboxes/). For provenance,
SBOM, VEX, and image verification, see the [Docker Hardened Images documentation](https://docs.docker.com/dhi/).

Hermes Agent is a project of Nous Research. Product names and logos do not imply sponsorship or endorsement.
