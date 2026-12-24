"""Refresh the RECORD rows of the websocket files the FIPS patches rewrite.

pip records each installed file's sha256 and size in the dist-info RECORD. The FIPS patches change _abnf.py and
_handshake.py after the venv is built, so those two rows are recomputed here. Every other row is kept as written.
"""

import base64
import csv
import hashlib
import os
import sys

PATCHED = ("websocket/_abnf.py", "websocket/_handshake.py")

site = sys.argv[1]
dists = [d for d in os.listdir(site) if d.startswith("websocket_client-") and d.endswith(".dist-info")]
if len(dists) != 1:
    sys.exit("expected one websocket_client dist-info in %s, found %r" % (site, dists))
record = os.path.join(site, dists[0], "RECORD")

with open(record, newline="") as f:
    rows = list(csv.reader(f))

updated = set()
for row in rows:
    if row and row[0] in PATCHED:
        with open(os.path.join(site, row[0]), "rb") as f:
            data = f.read()
        digest = base64.urlsafe_b64encode(hashlib.sha256(data).digest()).rstrip(b"=").decode("ascii")
        row[1] = "sha256=" + digest
        row[2] = str(len(data))
        updated.add(row[0])

if updated != set(PATCHED):
    sys.exit("RECORD rows updated %r, expected %r" % (sorted(updated), list(PATCHED)))

with open(record, "w", newline="") as f:
    csv.writer(f, lineterminator="\n").writerows(rows)
print("refreshed RECORD rows for %s" % ", ".join(PATCHED))
