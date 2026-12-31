"""Check vendored C/C++ components against bundled-inventory.yaml.

Usage:
  check-inventory.py digest TREE
  check-inventory.py trees INVENTORY SRC_DIR ROUTE
  check-inventory.py payload INVENTORY CRATES SBOM_DIR NOTICE_DIR ROUTE CYGRPC

ROUTE is "system" when grpcio links the HSP re2 and abseil-cpp and "vendored"
when it compiles the copies in its sdist; an entry applies when its route is
"all" or ROUTE. SRC_DIR holds one unpacked sdist per distribution name.

digest prints the tree digest: the sha256 of the LC_ALL=C sorted
"<sha256>  <relative path>" lines of every regular file under TREE.

trees fails unless every applicable entry's tree has the recorded file count
and digest.

payload fails unless the staged SBOM documents and notice directories match
the applicable entries and the crate list exactly, and unless the route agrees
with cygrpc: libre2 among its NEEDED entries and no absl symbol defined in it
on the system route, the reverse on the vendored route.
"""

import hashlib
import json
import os
import re
import subprocess
import sys

FIXED_SBOMS = {"vast-csi", "vast-csi-python", "vast-csi-crates"}


def tree_digest(root):
    lines = []
    for dirpath, _, files in os.walk(root):
        for name in files:
            path = os.path.join(dirpath, name)
            if os.path.islink(path) or not os.path.isfile(path):
                continue
            with open(path, "rb") as f:
                digest = hashlib.sha256(f.read()).hexdigest()
            lines.append("%s  %s" % (digest, os.path.relpath(path, root)))
    lines.sort(key=lambda s: s.encode())
    return len(lines), hashlib.sha256(("\n".join(lines) + "\n").encode()).hexdigest()


def load(inventory, route):
    if route not in ("system", "vendored"):
        sys.exit("route must be system or vendored, got %r" % route)
    import yaml

    with open(inventory) as f:
        entries = yaml.safe_load(f)["components"]
    names = [e["name"] for e in entries]
    if len(names) != len(set(names)):
        sys.exit("duplicate component names in %s" % inventory)
    return [e for e in entries if e["route"] in ("all", route)]


def sha256(path):
    with open(path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def sbom_purls(directory):
    purls = set()
    for dirpath, _, files in os.walk(directory):
        for name in files:
            if not name.endswith(".json"):
                continue
            with open(os.path.join(dirpath, name)) as f:
                doc = json.load(f)
            for pkg in doc.get("packages", []):
                for ref in pkg.get("externalRefs", []):
                    if ref.get("referenceType") == "purl":
                        purls.add(ref["referenceLocator"].split("?")[0])
            for comp in doc.get("components", []):
                if comp.get("purl"):
                    purls.add(comp["purl"].split("?")[0])
    return purls


def check_trees(inventory, src_dir, route):
    problems = []
    for e in load(inventory, route):
        tree = os.path.join(src_dir, e["sdist"], e["tree"])
        if not os.path.isdir(tree):
            problems.append("%s: %s is missing" % (e["name"], tree))
            continue
        count, digest = tree_digest(tree)
        if count != e["files"] or digest != e["tree_sha256"]:
            problems.append("%s: %s has %d files, digest %s; inventory says %d, %s"
                            % (e["name"], tree, count, digest, e["files"], e["tree_sha256"]))
    if problems:
        sys.exit("\n".join(problems))
    print("check-inventory: %d vendored trees match" % len(load(inventory, route)))


def defined_absl(so):
    out = subprocess.run(["nm", "-D", "--defined-only", so], check=True, capture_output=True, text=True).stdout
    return any(re.search(r"\s_ZN\w*4absl", line) for line in out.splitlines())


def needed(so):
    out = subprocess.run(["readelf", "-d", so], check=True, capture_output=True, text=True).stdout
    return re.findall(r"\(NEEDED\).*\[(.+)\]", out)


def check_payload(inventory, crates_file, sbom_dir, notice_dir, route, cygrpc):
    problems = []
    entries = load(inventory, route)

    libs = needed(cygrpc)
    has_re2 = any(n.startswith("libre2.so") for n in libs)
    has_absl_lib = any(n.startswith("libabsl_") for n in libs)
    absl_defined = defined_absl(cygrpc)
    if route == "system" and not (has_re2 and has_absl_lib and not absl_defined):
        problems.append("system route, but cygrpc NEEDED %s and defines absl symbols: %s" % (libs, absl_defined))
    if route == "vendored" and (has_re2 or has_absl_lib or not absl_defined):
        problems.append("vendored route, but cygrpc NEEDED %s and defines absl symbols: %s" % (libs, absl_defined))

    want_sboms = {"vast-csi-" + e["name"] for e in entries} | FIXED_SBOMS
    got_sboms = set(os.listdir(sbom_dir))
    for extra in sorted(got_sboms - want_sboms):
        problems.append("SBOM document %s has no applicable inventory entry" % extra)
    for missing in sorted(want_sboms - got_sboms):
        problems.append("SBOM document %s is missing" % missing)
    for e in entries:
        d = os.path.join(sbom_dir, "vast-csi-" + e["name"])
        if os.path.isdir(d) and sbom_purls(d) != {e["purl"]}:
            problems.append("%s lists %s, inventory says %s" % (d, sorted(sbom_purls(d)), e["purl"]))

    crates = []
    with open(crates_file) as f:
        for line in f:
            if line.strip() and not line.startswith("#"):
                name, version = line.split()[:2]
                crates.append((name, version))
    want_crates = {"pkg:cargo/%s@%s" % c for c in crates}
    got_crates = sbom_purls(os.path.join(sbom_dir, "vast-csi-crates"))
    if got_crates != want_crates:
        problems.append("vast-csi-crates lists %s, rust-crates-cryptography.txt %s"
                        % (sorted(got_crates ^ want_crates), "differs by those"))

    want_dirs = {e["name"] for e in entries} | {"cargo"}
    got_dirs = set(os.listdir(notice_dir))
    for extra in sorted(got_dirs - want_dirs):
        problems.append("notice directory %s has no applicable inventory entry" % extra)
    for missing in sorted(want_dirs - got_dirs):
        problems.append("notice directory %s is missing" % missing)
    for e in entries:
        d = os.path.join(notice_dir, e["name"])
        if not os.path.isdir(d):
            continue
        want = {n["file"]: n["sha256"] for n in e["notices"]}
        got = {name: sha256(os.path.join(d, name)) for name in os.listdir(d)}
        if got != want:
            problems.append("%s holds %s, inventory says %s" % (d, got, want))
    cargo = os.path.join(notice_dir, "cargo")
    want_cargo = {"%s-%s" % c for c in crates}
    got_cargo = set(os.listdir(cargo)) if os.path.isdir(cargo) else set()
    if got_cargo != want_cargo:
        problems.append("cargo notices differ from the crate list: %s" % sorted(got_cargo ^ want_cargo))
    for c in sorted(got_cargo & want_cargo):
        if not os.listdir(os.path.join(cargo, c)):
            problems.append("cargo/%s holds no license file" % c)

    if problems:
        sys.exit("\n".join(problems))
    print("check-inventory: route %s, %d components, %d crates, SBOMs and notices match"
          % (route, len(entries), len(crates)))


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    if mode == "digest" and len(sys.argv) == 3:
        print("%d %s" % tree_digest(sys.argv[2]))
    elif mode == "trees" and len(sys.argv) == 5:
        check_trees(*sys.argv[2:])
    elif mode == "payload" and len(sys.argv) == 8:
        check_payload(*sys.argv[2:])
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
