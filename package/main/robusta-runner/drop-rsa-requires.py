"""Drop the rsa requirement from the venv distributions that declare it.

Usage: drop-rsa-requires.py SITE PROJECT...

SITE is the venv's site-packages. For each PROJECT the script finds its one
dist-info, removes the single `Requires-Dist: rsa` line from METADATA and
rewrites the METADATA row of RECORD with the new hash and size. It fails if a
PROJECT has no or several dist-infos, if METADATA names rsa other than once,
or if any distribution in SITE still requires rsa afterwards.
"""

import base64
import csv
import hashlib
import io
import re
import sys
from pathlib import Path

RSA_REQUIRES = re.compile(r"^Requires-Dist: rsa(?![A-Za-z0-9._-])", re.I)


def fail(message):
    sys.exit("drop-rsa-requires: " + message)


def record_hash(data):
    return "sha256=" + base64.urlsafe_b64encode(hashlib.sha256(data).digest()).rstrip(b"=").decode()


def drop(site, project):
    name = re.sub(r"[-_.]+", "_", project)
    dist_infos = [p for p in site.glob("*.dist-info") if p.name.lower().startswith(name.lower() + "-")]
    if len(dist_infos) != 1:
        fail("want one %s dist-info in %s, found %s" % (project, site, sorted(p.name for p in dist_infos)))
    dist_info = dist_infos[0]
    metadata = dist_info / "METADATA"
    lines = metadata.read_bytes().decode().splitlines(True)
    kept = [line for line in lines if not RSA_REQUIRES.match(line)]
    if len(kept) != len(lines) - 1:
        fail("%s names Requires-Dist: rsa %d times, want 1" % (metadata, len(lines) - len(kept)))
    data = "".join(kept).encode()
    metadata.write_bytes(data)

    record = dist_info / "RECORD"
    rows = list(csv.reader(io.StringIO(record.read_text())))
    target = dist_info.name + "/METADATA"
    hits = [row for row in rows if row and row[0] == target]
    if len(hits) != 1:
        fail("%s lists %s %d times, want 1" % (record, target, len(hits)))
    hits[0][1:3] = [record_hash(data), str(len(data))]
    out = io.StringIO()
    csv.writer(out, lineterminator="\n").writerows(rows)
    record.write_text(out.getvalue())
    print("dropped rsa from %s" % dist_info.name)


def main():
    if len(sys.argv) < 3:
        fail("usage: drop-rsa-requires.py SITE PROJECT...")
    site = Path(sys.argv[1])
    for project in sys.argv[2:]:
        drop(site, project)
    left = []
    for metadata in site.glob("*.dist-info/METADATA"):
        if any(RSA_REQUIRES.match(line) for line in metadata.read_text().splitlines()):
            left.append(metadata.parent.name)
    if left:
        fail("still requiring rsa: %s" % sorted(left))


if __name__ == "__main__":
    main()
