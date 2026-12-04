# OpenCode host sessions for Docker Sandboxes

This v3 mixin Kit retains OpenCode sessions, project snapshots, and credentials on the host across sandbox removal. It
composes with either the OpenCode workload or its agent mixin.

This Kit is built on Docker Hardened Images.

## Run

```console
sbx run sbx/opencode:latest --kit sbx/opencode-sessions:latest /path/to/workspace
```

## Kit arguments

This kit has no create-time kit arguments.

## Authentication and configuration

OpenCode stores credentials and conversations in the same SQLite database. This opt-in kit persists the complete
`/home/agent/.local/share/opencode` data directory, including that database, its journal files, snapshots, and auth
data. Provider login information entered inside OpenCode can therefore survive sandbox deletion.

The runtime mounts host storage at `/home/agent/opencode-history`. Each sandbox selects a subdirectory named after that
sandbox. Reuse the same sandbox name, kit repository, and workspace path to reconnect to its retained state. A new
sandbox name selects a new store.

The mount is shared with other sandboxes composing this kit. The subdirectories separate their selected stores; they do
not prevent another sandbox using this kit from reading them. The runtime requests initial `0700` permissions for
host-user privacy. Treat the retained directory as credential storage.

The install hook refuses existing nonempty local state and unexpected symlinks. Stop OpenCode before copying an existing
data directory into its host-backed location. Copy the complete directory so SQLite files and snapshots stay together.
The kit does not import or overwrite existing local sessions.

Use OpenCode's default data directory and database. A custom `XDG_DATA_HOME` or `OPENCODE_DB` is rejected at install.
Changes made to those variables after creation can bypass this persistence. Configuration under
`/home/agent/.config/opencode` remains managed by the composed agent kit.

## Related kits

- [`sbx/opencode`](https://hub.docker.com/r/sbx/opencode) provides the complete agent workload.
- [`sbx/opencode-mixin`](https://hub.docker.com/r/sbx/opencode-mixin) provides the agent overlay for a compatible
  workload.

## Source and security

For the Kit format and capability contracts, see the
[Sandbox Kit v3 specification](https://github.com/docker/sandbox-kit-spec/blob/main/docs/spec/SPEC-v3.md).

For runtime setup, see the [Docker Sandboxes documentation](https://docs.docker.com/ai/sandboxes/). For provenance,
SBOM, VEX, and image verification, see the [Docker Hardened Images documentation](https://docs.docker.com/dhi/).

OpenCode is an open-source project. Product names and logos do not imply sponsorship or endorsement.
