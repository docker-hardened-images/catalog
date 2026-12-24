"""Check every C/C++ source in the unpacked sdists against vendored-inventory.txt.

Usage: inventory.py INVENTORY SRC_DIR NAME...

Run on the unpacked sdists before they are built, so generated Cython output is
not mistaken for vendored code. Every C, C++ or assembly file under
SRC_DIR/NAME (outside test, doc, example and benchmark directories) must match
a glob in INVENTORY for NAME, and the glob's row must be declared in the
"row" lines. A file that matches no glob fails the build: an sdist bump that
adds vendored code stops here until its license is reviewed. Prints the
per-row file count so the build log keeps the inventory for review.
"""

import collections
import fnmatch
import re
import sys
from pathlib import Path

SOURCES = {".c", ".cc", ".cpp", ".cxx", ".h", ".hh", ".hpp", ".hxx", ".inc", ".S", ".s", ".asm"}
SKIP = re.compile(r"(^|/)(tests?|testing|docs?|demo|examples?|benchmarks?|fuzz|bench)/")


def load(path):
    rows, globs = set(), collections.defaultdict(list)
    for line in Path(path).read_text().splitlines():
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        fields = line.split()
        if fields[0] == "row":
            rows.add(fields[1])
            continue
        dist, pattern, row = fields
        if row not in rows:
            sys.exit("inventory: %s %s maps to undeclared row %s" % (dist, pattern, row))
        globs[dist].append((pattern, row))
    return globs


def main():
    inventory, src_dir, *names = sys.argv[1:]
    globs = load(inventory)
    unmapped = []
    for name in names:
        counts = collections.Counter()
        root = Path(src_dir) / name
        for path in sorted(root.rglob("*")):
            rel = path.relative_to(root).as_posix()
            if not path.is_file() or path.suffix not in SOURCES or SKIP.search(rel):
                continue
            row = next((r for pattern, r in globs.get(name, []) if fnmatch.fnmatchcase(rel, pattern)), None)
            if row is None:
                unmapped.append("%s/%s" % (name, rel))
            else:
                counts[row] += 1
        if counts:
            print("inventory: %s: %s" % (name, ", ".join("%s=%d" % kv for kv in sorted(counts.items()))))
    if unmapped:
        sys.exit("inventory: C/C++ sources with no inventory row:\n  " + "\n  ".join(unmapped))
    print("inventory: ok")


if __name__ == "__main__":
    main()
