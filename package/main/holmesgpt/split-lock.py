"""Split a hashed requirements lock into a wheel set and per-package files.

Usage: split-lock.py [--bumps BUMPS_JSON] [--upstream UPSTREAM_LOCK] LOCK WHEELS_OUT SDIST_DIR NAME...

Each NAME's requirement block (pin, markers and --hash lines) is written to
SDIST_DIR/NAME.txt; every other block goes to WHEELS_OUT. Exits non-zero when a
NAME is missing from LOCK or appears more than once, when a package in
BUMPS_JSON is not pinned at its bumped version, or when a pin LOCK shares with
the hashed UPSTREAM_LOCK carries a hash UPSTREAM_LOCK does not list for it.
"""

import json
import re
import sys
from pathlib import Path

REQUIREMENT = re.compile(r"^([A-Za-z0-9][A-Za-z0-9._-]*)(?:\[[A-Za-z0-9._,-]+\])?==([^ ;\\]+)")
HASH = re.compile(r"--hash=(sha256:[0-9a-f]{64})")


def normalize(name):
    return re.sub(r"[-_.]+", "-", name).lower()


def blocks(text):
    current = []
    for line in text.splitlines(True):
        if REQUIREMENT.match(line) and current:
            yield current
            current = []
        current.append(line)
    if current:
        yield current


def hashes_by_pin(text):
    found = {}
    for block in blocks(text):
        match = REQUIREMENT.match(block[0])
        if match:
            pin = (normalize(match.group(1)), match.group(2))
            found.setdefault(pin, set()).update(HASH.findall("".join(block)))
    return found


def main():
    args = sys.argv[1:]
    bumps = []
    upstream = None
    while args[:1] in (["--bumps"], ["--upstream"]):
        if args[0] == "--bumps":
            bumps = json.loads(Path(args[1]).read_text())
        else:
            upstream = hashes_by_pin(Path(args[1]).read_text())
        args = args[2:]
    lock, wheels_out, sdist_dir, *names = args
    if not names:
        sys.exit("split-lock: no package names given")
    text = Path(lock).read_text()
    wanted = {normalize(name): [] for name in names}
    pins = {}
    kept = []
    for block in blocks(text):
        match = REQUIREMENT.match(block[0])
        name = normalize(match.group(1)) if match else None
        if name:
            pins.setdefault(name, []).append(match.group(2))
        if name in wanted:
            wanted[name].append(block)
        else:
            kept.extend(block)
    if upstream is not None:
        shared = 0
        for pin, hashes in hashes_by_pin(text).items():
            if pin not in upstream:
                continue
            shared += 1
            extra = hashes - upstream[pin]
            if extra:
                sys.exit("split-lock: %s==%s carries hashes the upstream lock does not list: %s"
                         % (pin[0], pin[1], " ".join(sorted(extra))))
        print("split-lock: %d pins carry only upstream-locked hashes" % shared)
    out = Path(sdist_dir)
    out.mkdir(parents=True, exist_ok=True)
    for name, found in wanted.items():
        if len(found) != 1:
            sys.exit("split-lock: %s appears %d times in %s" % (name, len(found), lock))
        (out / (name + ".txt")).write_text("".join(found[0]))
    for bump in bumps:
        name = normalize(bump["package"])
        if pins.get(name) != [bump["version"]]:
            sys.exit("split-lock: %s is pinned at %s, not the bumped %s" % (name, pins.get(name), bump["version"]))
    Path(wheels_out).write_text("".join(kept))


if __name__ == "__main__":
    main()
