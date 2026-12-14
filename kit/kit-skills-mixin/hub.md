# Kit authoring skills for Docker Sandboxes

This v3 mixin Kit puts the Kit authoring skills from the
[Sandbox Kit specification](https://github.com/docker/sandbox-kit-spec/tree/main/skills) into a sandbox, so the agent
can write a new v3 Kit, port a v2 Kit, or put together an `sbxenv.yaml`. Layer it onto any agent workload. It keeps the
workload's command, user and home directory.

This Kit is built on Docker Hardened Images.

## Use

Add `--kit sbx/kit-skills` when creating the sandbox, then ask the agent for the task.

```console
cd <your v2 kit directory>
sbx run sbx/claude --kit sbx/kit-skills . -- "Migrate the v2 kit to v3"
```

```console
sbx run sbx/codex --kit sbx/kit-skills . -- "Create a new v3 kit from scratch"
```

The skills are on disk at `/usr/share/kit-skills`:

| Skill               | Use it for                                                                                  |
| ------------------- | ------------------------------------------------------------------------------------------- |
| `create-kit-v3`     | Writing a new Kit: workload or mixin, the descriptor, the content recipe, and verification. |
| `migrate-kit-to-v3` | Porting a Kit from the v2 `spec.yaml` grammar, with a field-by-field mapping.               |
| `sbxenv`            | Creating or updating an `sbxenv.yaml` from the published Kit catalog.                       |

Runtimes that support `com.docker.sandbox/agent-skill@1` register each skill with the agent. Others still get an agent
context entry that lists the files and when to read them.

The `sbxenv` skill's catalog helper, `sbxenv/scripts/kits.py`, needs a Python 3 interpreter from the workload or from
another Kit. The Docker Hardened Images agent workloads do not ship one.

## Network access

The skills link to the specification, the capability pages and the example Kits, which are not on disk. The Kit allows
read-only access to `github.com/docker/sandbox-kit-spec`, so the agent can clone that one repository. It also allows the
read-only Docker Hub and registry endpoints `kits.py` queries. It allows no push and adds no credential.

## Versions

Tags follow the specification release the skills come from, such as `3.0.0-m.14` for `v3.0.0-m.14`. `latest` is the
newest one.

## References

See the [Sandbox Kit v3 specification](https://github.com/docker/sandbox-kit-spec/blob/main/docs/spec/SPEC-v3.md),
[Docker Sandboxes documentation](https://docs.docker.com/ai/sandboxes/), and
[Docker Hardened Images documentation](https://docs.docker.com/dhi/).
