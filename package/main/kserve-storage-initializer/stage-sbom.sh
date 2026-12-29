#!/bin/bash
# Copies the SBOM documents into the payload. sbom@v1 writes them into the build container, so a consuming image only
# sees what is copied here. The cargo document lists every crate of the lock files and is first cut down to the crates
# that build.sh found linked.
# ${...} is not expanded here, so the definition exports SOURCE_DIR, TARGET_DIR and PYTHON_BIN.
set -eux -o pipefail

: "${SOURCE_DIR:?SOURCE_DIR is required}"
: "${TARGET_DIR:?TARGET_DIR is required}"
: "${PYTHON_BIN:?PYTHON_BIN is required}"

"${PYTHON_BIN}" - "${SOURCE_DIR}/cargo-sbom/crates.txt" \
  /opt/docker/sbom/kserve-storage-initializer-cargo/.spdx.kserve-storage-initializer-cargo.json <<'PY'
import json
import sys

with open(sys.argv[1]) as f:
    linked = {"pkg:cargo/{}@{}".format(*line.split()) for line in f}
with open(sys.argv[2]) as f:
    doc = json.load(f)


def purl(pkg):
    refs = (r["referenceLocator"] for r in pkg.get("externalRefs", []) if r["referenceType"] == "purl")
    return next(refs, "").split("?")[0]


kept = {purl(p): p for p in doc["packages"] if purl(p) in linked}
if set(kept) != linked:
    sys.exit(f"linked crates without an SBOM row: {sorted(linked - set(kept))}")
ids = {p["SPDXID"] for p in kept.values()}
doc["packages"] = list(kept.values())
doc["documentDescribes"] = sorted(ids)
doc["relationships"] = [
    r for r in doc.get("relationships", []) if {r["spdxElementId"], r["relatedSpdxElement"]} <= ids | {"SPDXRef-DOCUMENT"}
]
doc.pop("files", None)
with open(sys.argv[2], "w") as f:
    json.dump(doc, f, indent=2)
PY

install -d "${TARGET_DIR}/opt/docker/sbom"
cp -a /opt/docker/sbom/. "${TARGET_DIR}/opt/docker/sbom/"
