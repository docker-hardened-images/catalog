# Git identity for Docker Sandboxes

This v3 mixin Kit gives a workload the Git author name and email selected by the runtime. Repository-local Git
configuration keeps its normal precedence.

This Kit is built on Docker Hardened Images.

## Run

```console
sbx run sbx/claude:latest --kit sbx/git-identity:latest /path/to/workspace
```

## Kit arguments

This Kit has no create-time kit arguments.

## Identity and permissions

The runtime requests permission to provide a complete name and email pair. The pair becomes the workload user's global
Git defaults before lifecycle hooks and sessions run. The runtime preserves unrelated guest settings.

Creation fails if permission is withheld or either value is unavailable. The Kit has a required identity request. A
composition that omits the request receives no identity through this feature. Optional requests in other Kits may be
skipped and recorded when identity is unavailable.

The runtime retains the selected pair across restart and recreate. Local repository overrides still apply. No host Git
configuration is mounted, and identity values are never baked into this image.

Identity is attribution. SSH authentication, commit signing, and user review require separate authority.

## Source and security

See the
[Git identity capability](https://github.com/docker/sandbox-kit-spec/blob/main/docs/spec/capabilities/com.docker.sandbox/git-identity@1.md)
and the [Sandbox Kit v3 specification](https://github.com/docker/sandbox-kit-spec/blob/main/docs/spec/SPEC-v3.md).

For runtime setup, see the [Docker Sandboxes documentation](https://docs.docker.com/ai/sandboxes/). For provenance,
SBOMs, and image verification, see the [Docker Hardened Images documentation](https://docs.docker.com/dhi/).

Docker is a registered trademark of Docker, Inc.
