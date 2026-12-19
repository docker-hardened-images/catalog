"""Classify every Cargo.lock record of a Rust sdist and check the result.

generate: print the inventory for an extracted sdist (run by a maintainer with
          cargo and network access; the output is committed as
          cargo-inventory/<dist>.txt). --bumps moves the locked
          versions the build's cargo/bump step moves, after any prune.
check:    re-derive the inventory offline inside the build, fail on any
          difference from the committed file, check the built extension's
          crate path strings against it, and write the runtime crate set for
          the build target (a filtered Cargo.lock for sbom@v1 and a name/version
          list for the notices step).

Kinds:
  linked      compiled into the extension on the listed targets
  local       a workspace crate of the sdist itself (covered by the
              distribution's own license and SBOM row)
  proc-macro  a proc-macro crate, or one reachable only through one; host-only
  build       reachable only through build-dependencies
  dev         reachable only through dev-dependencies of a workspace crate
  target-off  a normal dependency only on targets this package does not build
  feature-off in the resolved lock but not activated by the selected features
  stale       in the sdist's Cargo.lock but not in its resolved graph (pruned
              before the build, see README.md)
"""

import argparse
import json
import os
import re
import subprocess
import sys
import tomllib

TARGETS = {
    "x86_64-gnu": "x86_64-unknown-linux-gnu",
    "aarch64-gnu": "aarch64-unknown-linux-gnu",
    "x86_64-musl": "x86_64-unknown-linux-musl",
    "aarch64-musl": "aarch64-unknown-linux-musl",
}
COLUMNS = "name version kind targets license"
REGISTRY = "registry+https://github.com/rust-lang/crates.io-index"


def run(cmd, cwd):
    proc = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
    if proc.returncode != 0:
        sys.stderr.write(proc.stderr)
        raise SystemExit(f"{' '.join(cmd)} exited {proc.returncode}")
    return proc.stdout


def lock_records(path):
    with open(path, "rb") as fh:
        doc = tomllib.load(fh)
    records = {}
    for pkg in doc["package"]:
        key = (pkg["name"], pkg["version"])
        if key in records:
            raise SystemExit(f"{path}: duplicate record {key}")
        records[key] = pkg
    return records


def tree(src, manifest, features, edges, target):
    out = run(
        ["cargo", "tree", "--locked", "--offline", "--manifest-path", manifest, "--edges", edges,
         "--target", target, "--prefix", "none", "--format", "{p}", *features],
        src,
    )
    found = set()
    for line in out.splitlines():
        m = re.match(r"^(\S+) v(\S+)", line)
        if m:
            found.add((m.group(1), m.group(2)))
    if not found:
        raise SystemExit(f"cargo tree --edges {edges} --target {target} printed no crates")
    return found


def crate_license(src, pkg, cargo_home):
    if "source" not in pkg:
        return "-"
    hits = []
    reg = os.path.join(cargo_home, "registry", "src")
    for index in sorted(os.listdir(reg)):
        manifest = os.path.join(reg, index, f"{pkg['name']}-{pkg['version']}", "Cargo.toml")
        if os.path.isfile(manifest):
            hits.append(manifest)
    if not hits:
        raise SystemExit(f"{pkg['name']} {pkg['version']} is not unpacked under {reg}; run cargo fetch")
    with open(hits[0], "rb") as fh:
        meta = tomllib.load(fh)["package"]
    lic = meta.get("license")
    if lic:
        return " ".join(lic.replace("/", " OR ").split())
    if meta.get("license-file"):
        return "LicenseRef-file:" + meta["license-file"]
    return "NOASSERTION"


def classify(src, manifest, features, cargo_home):
    records = lock_records(os.path.join(src, "Cargo.lock"))
    linked = {short: tree(src, manifest, features, "normal,no-proc-macro", t) for short, t in TARGETS.items()}
    normal = {short: tree(src, manifest, features, "normal", t) for short, t in TARGETS.items()}
    normal_all = tree(src, manifest, features, "normal", "all")
    build_all = tree(src, manifest, features, "normal,build", "all")
    every = tree(src, manifest, features, "all", "all")
    rows = []
    for key in sorted(records):
        pkg = records[key]
        on = [s for s in TARGETS if key in linked[s]]
        if "source" not in pkg:
            kind = "local"
        elif on:
            kind = "linked"
        elif any(key in normal[s] for s in TARGETS):
            kind = "proc-macro"
        elif key in normal_all:
            kind = "target-off"
        elif key in build_all:
            kind = "build"
        elif key in every:
            kind = "dev"
        else:
            kind = "feature-off"
        if pkg.get("source", REGISTRY) != REGISTRY and kind != "local":
            raise SystemExit(f"{key} comes from {pkg['source']}, not crates.io")
        rows.append((key[0], key[1], kind, ",".join(on) if on else "-", crate_license(src, pkg, cargo_home)))
    return records, rows


def header(dist, version, manifest, features, stale):
    return [
        f"# cargo-inventory: {dist} {version}",
        f"# manifest: {manifest}",
        f"# features: {' '.join(features)}".rstrip(),
        f"# pruned-stale-records: {stale}",
        f"# columns: {COLUMNS}",
    ]


def render(head, rows):
    return "\n".join(head + [" ".join(r) for r in rows]) + "\n"


def read_inventory(path):
    meta, rows = {}, []
    with open(path) as fh:
        for line in fh:
            line = line.rstrip("\n")
            if line.startswith("# "):
                k, _, v = line[2:].partition(":")
                meta[k] = v.strip()
            elif line:
                parts = line.split(" ", 4)
                if len(parts) != 5:
                    raise SystemExit(f"{path}: malformed row {line!r}")
                rows.append(tuple(parts))
    for k in ("cargo-inventory", "manifest", "features", "pruned-stale-records", "columns"):
        if k not in meta:
            raise SystemExit(f"{path}: missing header {k}")
    if meta["columns"] != COLUMNS:
        raise SystemExit(f"{path}: columns {meta['columns']!r}")
    return meta, rows


def prune(src, original):
    """Drop records the sdist's own workspace does not resolve; versions must not move."""
    before = lock_records(original)
    run(["cargo", "update", "--workspace"], src)
    after = lock_records(os.path.join(src, "Cargo.lock"))
    for key, pkg in after.items():
        if key not in before:
            raise SystemExit(f"pruning added {key}")
        for field in ("source", "checksum"):
            if pkg.get(field) != before[key].get(field):
                raise SystemExit(f"pruning changed {field} of {key}")
    return before, sorted(set(before) - set(after))


def cmd_prune(a):
    lock = os.path.join(a.src, "Cargo.lock")
    with open(lock) as i, open(a.original, "x") as o:
        o.write(i.read())
    _, stale = prune(a.src, a.original)
    if not stale:
        raise SystemExit(f"{lock} has no stale records; drop the prune step")
    print(f"pruned {len(stale)} stale records from {lock}", file=sys.stderr)
    return stale


def read_bumps(path):
    if not path:
        return []
    with open(path) as fh:
        return [((b["package"], b["from"]), (b["package"], b["version"])) for b in json.load(fh)]


def cmd_generate(a):
    cargo_home = os.environ["CARGO_HOME"]
    stale = []
    if a.prune:
        a.original = os.path.join(a.src, "Cargo.lock.orig")
        stale = cmd_prune(a)
    for (name, old), (_, new) in read_bumps(a.bumps):
        run(["cargo", "update", "-p", f"{name}@{old}", "--precise", new], a.src)
    run(["cargo", "fetch", "--locked", "--manifest-path", a.manifest], a.src)
    _, rows = classify(a.src, a.manifest, a.features, cargo_home)
    for key in stale:
        rows.append((key[0], key[1], "stale", "-", "-"))
    rows.sort()
    sys.stdout.write(render(header(a.dist, a.version, a.manifest, a.features, len(stale)), rows))


def cmd_check(a):
    cargo_home = os.environ["CARGO_HOME"]
    meta, want = read_inventory(a.inventory)
    dist, version = meta["cargo-inventory"].split()
    manifest = meta["manifest"]
    features = meta["features"].split()
    if features != a.features:
        raise SystemExit(f"build features {a.features} differ from the inventory's {features}")
    short = next((s for s, t in TARGETS.items() if t == a.target), None)
    if short is None:
        raise SystemExit(f"unknown target {a.target}")

    stale_want = [r for r in want if r[2] == "stale"]
    if len(stale_want) != int(meta["pruned-stale-records"]):
        raise SystemExit("stale row count differs from the header")
    bumps = read_bumps(a.bumps)
    after = lock_records(os.path.join(a.src, "Cargo.lock"))
    for old, new in bumps:
        if old in after or new not in after:
            raise SystemExit(f"bump {old} -> {new} is not applied to {a.src}/Cargo.lock")
    if a.original_lock:
        before = lock_records(a.original_lock)
        moved = dict(bumps)
        for key, pkg in after.items():
            if key in moved.values():
                continue
            if key not in before or any(pkg.get(f) != before[key].get(f) for f in ("source", "checksum")):
                raise SystemExit(f"pruned lock record {key} differs from the sdist's Cargo.lock")
        stale_got = sorted(set(before) - set(after) - set(moved))
        if stale_got != sorted((r[0], r[1]) for r in stale_want):
            raise SystemExit(f"pruned records {stale_got} differ from the inventory's stale rows")
    elif stale_want:
        raise SystemExit("inventory lists stale rows but no original lock was given")

    records, rows = classify(a.src, manifest, features, cargo_home)
    got = sorted(rows + [r for r in want if r[2] == "stale"])
    if got != sorted(want):
        sys.stderr.write("".join(f"- {' '.join(r)}\n" for r in sorted(set(want) - set(got))))
        sys.stderr.write("".join(f"+ {' '.join(r)}\n" for r in sorted(set(got) - set(want))))
        raise SystemExit(f"{a.inventory} differs from the {dist} {version} Cargo.lock graph")

    linked = [r for r in want if r[2] == "linked" and short in r[3].split(",")]
    linked_keys = {(r[0], r[1]) for r in linked}
    if not linked:
        raise SystemExit(f"no linked crates for {short}")
    for macro in ("pyo3-macros", "pyo3-macros-backend"):
        for r in want:
            if r[0] == macro and r[2] != "proc-macro":
                raise SystemExit(f"{macro} {r[1]} is {r[2]}, expected proc-macro")

    names = {f"{r[0]}-{r[1]}": (r[0], r[1]) for r in want}
    seen = set()
    for so in a.so:
        data = open(so, "rb").read()
        for m in re.finditer(rb"/cargo/registry/src/[^/\x00]+/([A-Za-z0-9_.+-]+)/", data):
            crate = m.group(1).decode()
            if crate not in names:
                raise SystemExit(f"{so} names crate source {crate}, which is not a Cargo.lock record")
            seen.add(names[crate])
    bad = sorted(k for k in seen if k not in linked_keys)
    if bad:
        raise SystemExit(f"{a.so} carries source paths of non-linked crates: {bad}")
    if not seen:
        raise SystemExit(f"no /cargo/registry/src paths in {a.so}; is RUSTFLAGS --remap-path-prefix set?")
    print(f"{dist} {version} {short}: {len(linked)} linked crates, {len(seen)} with source paths in the .so")

    os.makedirs(a.sbom_dir, exist_ok=True)
    with open(os.path.join(a.sbom_dir, "Cargo.lock"), "w") as fh:
        fh.write("version = 4\n")
        for name, ver, *_ in sorted(linked):
            pkg = records[(name, ver)]
            fh.write(f'\n[[package]]\nname = "{name}"\nversion = "{ver}"\n'
                     f'source = "{pkg["source"]}"\nchecksum = "{pkg["checksum"]}"\n')
    with open(a.linked_out, "w") as fh:
        for name, ver, _, _, lic in sorted(linked):
            fh.write(f"{name} {ver} {lic}\n")


def main():
    p = argparse.ArgumentParser()
    sub = p.add_subparsers(dest="cmd", required=True)
    g = sub.add_parser("generate")
    g.add_argument("--src", required=True)
    g.add_argument("--dist", required=True)
    g.add_argument("--version", required=True)
    g.add_argument("--manifest", default="Cargo.toml")
    g.add_argument("--prune", action="store_true")
    g.add_argument("--bumps")
    g.add_argument("features", nargs=argparse.REMAINDER)
    pr = sub.add_parser("prune")
    pr.add_argument("--src", required=True)
    pr.add_argument("--original", required=True)
    c = sub.add_parser("check")
    c.add_argument("--inventory", required=True)
    c.add_argument("--src", required=True)
    c.add_argument("--target", required=True)
    c.add_argument("--original-lock")
    c.add_argument("--bumps")
    c.add_argument("--sbom-dir", required=True)
    c.add_argument("--linked-out", required=True)
    c.add_argument("--so", nargs="+", required=True)
    c.add_argument("features", nargs=argparse.REMAINDER)
    a = p.parse_args()
    a.features = [f for f in getattr(a, "features", []) if f != "--"]
    {"generate": cmd_generate, "prune": cmd_prune, "check": cmd_check}[a.cmd](a)


if __name__ == "__main__":
    main()
