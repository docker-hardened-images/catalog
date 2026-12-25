"""Writes the Cargo.lock entries for the crates `cargo tree` lists, so the SBOM names what the binary is built from.

The workspace lock also pins the other workspace members, every optional feature and the build tooling.

Usage: cargo tree ... --prefix none --format '{p}' | cargo-sbom-lock.py <Cargo.lock> <output Cargo.lock>
"""

import re
import sys

lock_path, out_path = sys.argv[1:3]

wanted = set()
for line in sys.stdin:
    match = re.match(r"(\S+) v(\S+)", line)
    if match:
        wanted.add((match[1], match[2]))

header, *blocks = open(lock_path).read().split("\n[[package]]\n")
kept = []
for block in blocks:
    name = re.search(r'^name = "([^"]+)"', block, re.M)[1]
    version = re.search(r'^version = "([^"]+)"', block, re.M)[1]
    if (name, version) in wanted:
        kept.append(block)
        wanted.discard((name, version))

if wanted or not kept:
    sys.exit(f"crates from cargo tree missing in {lock_path}: {sorted(wanted)}")
with open(out_path, "w") as out:
    out.write("\n[[package]]\n".join([header, *kept]))
print(f"{len(kept)} of {len(blocks)} Cargo.lock packages")
