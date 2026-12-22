# Prints a rules_jvm_external v2 lock file's __RESOLVED_ARTIFACTS_HASH, as v2_lock_file.bzl _compute_lock_file_hash
# computes it (rules_jvm_external 6.7). Usage: python3 rje-lock-hash.py <lock file>
import json
import sys


def sorted_deep(value):
    if isinstance(value, dict):
        return {key: sorted_deep(value[key]) for key in sorted(value)}
    if isinstance(value, list):
        return [sorted_deep(item) for item in value]
    return value


def starlark_repr(value):
    if isinstance(value, dict):
        return "{" + ", ".join(starlark_repr(k) + ": " + starlark_repr(v) for k, v in value.items()) + "}"
    if isinstance(value, list):
        return "[" + ", ".join(starlark_repr(item) for item in value) + "]"
    if isinstance(value, bool):
        return "True" if value else "False"
    if value is None:
        return "None"
    if isinstance(value, int):
        return str(value)
    if isinstance(value, str):
        escaped = value.replace("\\", "\\\\").replace('"', '\\"')
        escaped = escaped.replace("\n", "\\n").replace("\r", "\\r").replace("\t", "\\t")
        return '"' + escaped + '"'
    raise TypeError(f"unsupported value type {type(value).__name__}")


def java_hash(text):
    h = 0
    data = text.encode("utf-16-be")
    for i in range(0, len(data), 2):
        h = (31 * h + ((data[i] << 8) | data[i + 1])) & 0xFFFFFFFF
    return h - (1 << 32) if h >= (1 << 31) else h


with open(sys.argv[1], encoding="utf-8") as handle:
    lock = json.load(handle)
to_hash = {key: sorted_deep(lock.get(key)) for key in sorted(["artifacts", "dependencies", "repositories"])}
print(java_hash(starlark_repr(to_hash)))
