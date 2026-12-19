"""Checks on requirements-lock.txt, and the split into install inputs.

header  fail unless the lock names the upstream tag being built
drift   fail unless every pin equals upstream's requirements.lock, apart from
        the entries in patch/python-bumps.json
split   write main.txt (every entry except the locally built ones and pip)
        and <name>.txt for each locally built entry, byte for byte, and prove
        nothing was lost
sdist   fail unless a downloaded sdist's sha256 is one of the lock's hashes
        for that pin
"""

import argparse
import hashlib
import json
import os
import re
import sys

NAME = re.compile(r"^([A-Za-z0-9][A-Za-z0-9._-]*)==([^ ;\\]+)\s*(?:;\s*([^\\]*?))?\s*\\?$")
# Built from their extracted sdists (LOCAL) or not installed (pip); see README.md.
LOCAL = ("cramjam", "pydantic-core")
NOT_INSTALLED = {"pip"}


def norm(name):
    return re.sub(r"[-_.]+", "-", name).lower()


def entries(path):
    """Yield (name, version, marker, text) for each requirement with its continuation lines."""
    out, cur = [], None
    with open(path) as fh:
        for line in fh:
            if cur is not None:
                cur[3] += line
                if not line.rstrip("\n").endswith("\\"):
                    out.append(tuple(cur))
                    cur = None
                continue
            if not line.strip() or line.lstrip().startswith("#"):
                continue
            m = NAME.match(line.rstrip("\n"))
            if not m:
                raise SystemExit(f"{path}: cannot parse {line!r}")
            cur = [norm(m.group(1)), m.group(2), " ".join((m.group(3) or "").split()), line]
            if not line.rstrip("\n").endswith("\\"):
                out.append(tuple(cur))
                cur = None
    if cur is not None:
        raise SystemExit(f"{path}: dangling continuation in {cur[0]}")
    names = [e[0] for e in out]
    dupes = {n for n in names if names.count(n) > 1}
    if dupes:
        raise SystemExit(f"{path}: duplicate pins {sorted(dupes)}")
    return out


def hashes(text):
    return re.findall(r"--hash=sha256:([0-9a-f]{64})", text)


def cmd_header(a):
    want = f"# upstream: datahub-project/datahub v{a.version}\n"
    with open(a.lock) as fh:
        first = fh.readline()
    if first != want:
        raise SystemExit(f"{a.lock} starts with {first!r}, expected {want!r}; regenerate it for v{a.version}")


def cmd_drift(a):
    with open(a.bumps) as fh:
        bumps = {norm(b["package"]): b["version"] for b in json.load(fh)}
    ours = {e[0]: e for e in entries(a.lock)}
    theirs = {e[0]: e for e in entries(a.upstream)}
    problems = []
    for name in sorted(set(ours) | set(theirs)):
        o, t = ours.get(name), theirs.get(name)
        if o is None or t is None:
            problems.append(f"{name}: only in {'upstream' if o is None else 'our'} lock")
            continue
        if not hashes(o[3]):
            problems.append(f"{name}: no hashes")
        if o[2] != t[2]:
            problems.append(f"{name}: marker {o[2]!r} != upstream {t[2]!r}")
        if o[1] == t[1]:
            if name in bumps and bumps[name] != o[1]:
                problems.append(f"{name}: bump manifest says {bumps[name]}, lock has {o[1]}")
            continue
        if bumps.get(name) == o[1]:
            print(f"{name}: {t[1]} -> {o[1]} (patch/python-bumps.json)")
            continue
        problems.append(f"{name}: {o[1]} != upstream {t[1]}")
    for name in sorted(set(bumps) - set(ours)):
        problems.append(f"{name}: in patch/python-bumps.json but not in the lock")
    if problems:
        raise SystemExit("lock drift:\n  " + "\n  ".join(problems))
    print(f"{len(ours)} pins match upstream's requirements.lock")


def cmd_split(a):
    lock = entries(a.lock)
    main = [e for e in lock if e[0] not in LOCAL and e[0] not in NOT_INSTALLED]
    local = {name: [e for e in lock if e[0] == name] for name in LOCAL}
    skipped = [e for e in lock if e[0] in NOT_INSTALLED]
    if any(len(v) != 1 for v in local.values()) or len(skipped) != len(NOT_INSTALLED):
        raise SystemExit(f"expected one each of {list(LOCAL)} and {sorted(NOT_INSTALLED)} in {a.lock}")
    os.makedirs(a.out, exist_ok=True)
    parts = [("main.txt", main)] + [(f"{name}.txt", local[name]) for name in LOCAL]
    for fname, part in parts:
        with open(os.path.join(a.out, fname), "w") as fh:
            fh.write("".join(e[3] for e in part))
    back_main = entries(os.path.join(a.out, "main.txt"))
    if any(e[0] in LOCAL or e[0] in NOT_INSTALLED for e in back_main):
        raise SystemExit(f"main.txt names one of {list(LOCAL)} or pip")
    back_local = []
    for name in LOCAL:
        back = entries(os.path.join(a.out, f"{name}.txt"))
        if len(back) != 1 or back[0] != local[name][0] or not hashes(back[0][3]):
            raise SystemExit(f"{name}.txt is not exactly the lock's {name} entry")
        back_local += back
    rejoined = sorted(back_main + back_local + skipped, key=lambda e: [x[0] for x in lock].index(e[0]))
    if rejoined != lock:
        raise SystemExit("the split files and skipped entries differ from the lock")
    print(f"main.txt {len(back_main)} entries, built locally: {list(LOCAL)}, not installed: {sorted(NOT_INSTALLED)}")


def cmd_sdist(a):
    pins = {e[0]: e for e in entries(a.lock)}
    for path in a.sdists:
        base = os.path.basename(path)
        m = re.match(r"^(.+)-([0-9][^-]*)\.tar\.gz$", base)
        if not m:
            raise SystemExit(f"cannot read name and version from {base}")
        name, version = norm(m.group(1)), m.group(2)
        pin = pins.get(name)
        if pin is None or pin[1] != version:
            raise SystemExit(f"{base}: lock pins {name} at {pin[1] if pin else 'nothing'}")
        digest = hashlib.sha256(open(path, "rb").read()).hexdigest()
        if digest not in hashes(pin[3]):
            raise SystemExit(f"{base}: sha256 {digest} is not a lock hash for {name}=={version}")
        print(f"{base}: sha256 matches the lock")


def main():
    p = argparse.ArgumentParser()
    sub = p.add_subparsers(dest="cmd", required=True)
    h = sub.add_parser("header")
    h.add_argument("--lock", required=True)
    h.add_argument("--version", required=True)
    d = sub.add_parser("drift")
    d.add_argument("--lock", required=True)
    d.add_argument("--upstream", required=True)
    d.add_argument("--bumps", required=True)
    s = sub.add_parser("split")
    s.add_argument("--lock", required=True)
    s.add_argument("--out", required=True)
    sd = sub.add_parser("sdist")
    sd.add_argument("--lock", required=True)
    sd.add_argument("sdists", nargs="+")
    a = p.parse_args()
    {"header": cmd_header, "drift": cmd_drift, "split": cmd_split, "sdist": cmd_sdist}[a.cmd](a)


if __name__ == "__main__":
    sys.exit(main())
