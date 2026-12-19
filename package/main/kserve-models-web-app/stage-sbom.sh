#!/bin/bash
# Copy the SBOM documents into the payload. The cargo document is filtered to
# the linked and local cryptography crates, the frontend document is written
# from frontend-inventory.txt, and the app document gains the common backend
# under the repository's identity. sbom@v1 writes into the build
# container, not the payload, so a consuming image's scan sees only what is
# copied here.
# ${...} is not expanded here, so the definition must export:
#   SOURCE_DIR  - work dir with the crate and frontend inventories
#   TARGET_DIR  - package root
#   PYTHON_BIN  - interpreter path, e.g. /usr/bin/python3.12
#   VERSION     - upstream version, for the frontend document namespace
set -eux -o pipefail

: "${SOURCE_DIR:?SOURCE_DIR is required}"
: "${TARGET_DIR:?TARGET_DIR is required}"
: "${PYTHON_BIN:?PYTHON_BIN is required}"
: "${VERSION:?VERSION is required}"

SBOM="${TARGET_DIR}/opt/docker/sbom"
mkdir -p "${SBOM}"
for d in kserve-models-web-app kserve-models-web-app-python; do
  test -d "/opt/docker/sbom/$d"
  cp -a "/opt/docker/sbom/$d" "${SBOM}/"
done
test -s /opt/docker/sbom/kserve-models-web-app-cargo/.spdx.kserve-models-web-app-cargo.json

export SOURCE_DIR SBOM VERSION
"${PYTHON_BIN}" - <<'EOF'
import base64
import datetime
import hashlib
import json
import os
import re
import sys
from urllib.parse import quote

source = os.environ["SOURCE_DIR"]
sbom = os.environ["SBOM"]
errors = []


def purl_of(pkg):
    for ref in pkg.get("externalRefs", []):
        if ref.get("referenceType") == "purl":
            return ref["referenceLocator"].split("?", 1)[0].split("#", 1)[0]
    return None


def npm_purl(name, version):
    if name.startswith("@"):
        scope, bare = name.split("/", 1)
        return f"pkg:npm/{quote(scope)}/{bare}@{version}"
    return f"pkg:npm/{name}@{version}"


def filtered(doc, allowed, kind):
    kept = [p for p in doc.get("packages", []) if purl_of(p) in allowed]
    ids = {p["SPDXID"] for p in kept} | {"SPDXRef-DOCUMENT"}
    doc["packages"] = kept
    doc["documentDescribes"] = [p["SPDXID"] for p in kept]
    doc["relationships"] = [
        r for r in doc.get("relationships", [])
        if r.get("spdxElementId") in ids and r.get("relatedSpdxElement") in ids
    ]
    doc.pop("files", None)
    found = {purl_of(p) for p in kept}
    for purl in sorted(allowed - found):
        errors.append(f"{kind} SBOM has no row for {purl}")
    return doc


def write(name, doc):
    out = os.path.join(sbom, name)
    os.makedirs(out, exist_ok=True)
    with open(os.path.join(out, f".spdx.{name}.json"), "w", encoding="utf-8") as f:
        json.dump(doc, f, indent=2)


with open(os.path.join(source, "cryptography-cargo-inventory.txt"), encoding="utf-8") as f:
    crates = {
        f"pkg:cargo/{p[0]}@{p[1]}"
        for p in (l.split() for l in f if not l.startswith("#"))
        if len(p) >= 3 and p[2] in ("linked", "local")
    }
with open("/opt/docker/sbom/kserve-models-web-app-cargo/.spdx.kserve-models-web-app-cargo.json", encoding="utf-8") as f:
    write("kserve-models-web-app-cargo", filtered(json.load(f), crates, "cargo"))

# npm sbom refuses this lockfile (invalid peers in the dev tree), so the
# frontend document is written from the inventory. Metadata comes from
# package-lock.json or the pinned sanitizer archive, and each package.json.
ui = os.path.join(source, "models-web-app/frontend")
with open(os.path.join(ui, "package-lock.json"), encoding="utf-8") as f:
    lock = json.load(f)["packages"]
packages = []
with open(os.path.join(source, "frontend-inventory.txt"), encoding="utf-8") as f:
    for line in f:
        name, version, kind, rel = line.split()
        if kind == "vendored":
            with open(os.path.join(source, f"{rel}.tgz"), "rb") as f:
                digest = hashlib.file_digest(f, "sha256").digest()
            entry = {
                "resolved": f"https://registry.npmjs.org/{name}/-/{name}-{version}.tgz",
                "integrity": "sha256-" + base64.b64encode(digest).decode(),
            }
            root = source
        else:
            entry = lock.get(rel)
            if not entry or entry.get("version") != version:
                errors.append(f"package-lock.json has no {rel} at {version}")
                continue
            root = ui
        with open(os.path.join(root, rel, "package.json"), encoding="utf-8") as p:
            license = json.load(p).get("license")
        pkg = {
            "name": name,
            "SPDXID": "SPDXRef-Package-npm-" + re.sub(r"[^A-Za-z0-9.-]", "-", f"{name}-{version}"),
            "versionInfo": version,
            "downloadLocation": entry.get("resolved", "NOASSERTION"),
            "filesAnalyzed": False,
            "licenseConcluded": "NOASSERTION",
            "licenseDeclared": license if isinstance(license, str) else "NOASSERTION",
            "copyrightText": "NOASSERTION",
            "externalRefs": [{
                "referenceCategory": "PACKAGE-MANAGER",
                "referenceType": "purl",
                "referenceLocator": npm_purl(name, version),
            }],
        }
        if kind == "vendored":
            pkg["comment"] = "Embedded in the served Monaco AMD and ESM assets."
        algo, _, digest = entry.get("integrity", "").partition("-")
        if algo in ("sha512", "sha256", "sha1") and digest:
            pkg["checksums"] = [{"algorithm": algo.upper(), "checksumValue": base64.b64decode(digest).hex()}]
        packages.append(pkg)
created = datetime.datetime.fromtimestamp(int(os.environ.get("SOURCE_DATE_EPOCH", "0")), datetime.timezone.utc)
write("kserve-models-web-app-frontend", {
    "spdxVersion": "SPDX-2.3",
    "dataLicense": "CC0-1.0",
    "SPDXID": "SPDXRef-DOCUMENT",
    "name": "kserve-models-web-app-frontend",
    "documentNamespace": f"https://dhi.io/spdx/kserve-models-web-app-frontend/{os.environ['VERSION']}",
    "creationInfo": {"created": created.strftime("%Y-%m-%dT%H:%M:%SZ"), "creators": ["Tool: kserve-models-web-app stage-sbom.sh"]},
    "documentDescribes": [p["SPDXID"] for p in packages],
    "packages": packages,
    "relationships": [
        {"spdxElementId": "SPDXRef-DOCUMENT", "relationshipType": "DESCRIBES", "relatedSpdxElement": p["SPDXID"]}
        for p in packages
    ],
})

# The common backend is application source under src/kubeflow, from
# common/backend of the same checkout, with no installed distribution. Record
# it in the app document under the repository's identity. Name and version are
# the repository's: scout lists versionInfo, and name-derived CPEs must not read
# as Kubeflow.
python_doc = os.path.join(sbom, "kserve-models-web-app-python", ".spdx.kserve-models-web-app-python.json")
with open(python_doc, encoding="utf-8") as f:
    for pkg in json.load(f)["packages"]:
        refs = [r.get("referenceLocator", "") for r in pkg.get("externalRefs", [])]
        if pkg.get("name") == "kubeflow" or any(r.startswith("pkg:pypi/kubeflow@") for r in refs):
            errors.append(f"python SBOM catalogued a kubeflow distribution as {refs}")
app_doc = os.path.join(sbom, "kserve-models-web-app", ".spdx.kserve-models-web-app.json")
with open(app_doc, encoding="utf-8") as f:
    doc = json.load(f)
roots = [r["relatedSpdxElement"] for r in doc.get("relationships", []) if r.get("relationshipType") == "DESCRIBES"]
if len(roots) != 1:
    errors.append(f"app SBOM has {len(roots)} DESCRIBES roots")
else:
    backend_id = "SPDXRef-Package-kserve-models-web-app-common-backend"
    doc["packages"].append({
        "name": "kserve-models-web-app-common-backend",
        "SPDXID": backend_id,
        "versionInfo": os.environ["VERSION"],
        "supplier": "NOASSERTION",
        "originator": "NOASSERTION",
        "downloadLocation": f"git+https://github.com/kserve/models-web-app.git@v{os.environ['VERSION']}#common/backend",
        "filesAnalyzed": False,
        "licenseConcluded": "NOASSERTION",
        "licenseDeclared": "Apache-2.0",
        "comment": "common/backend of kserve/models-web-app (setup.py name kubeflow), shipped as application source in /usr/lib/kserve-models-web-app/src/kubeflow; not the PyPI project kubeflow.",
        "externalRefs": [{
            "referenceCategory": "PACKAGE-MANAGER",
            "referenceType": "purl",
            "referenceLocator": f"pkg:github/kserve/models-web-app@{os.environ['VERSION']}#common/backend",
        }],
    })
    doc["relationships"].append({"spdxElementId": roots[0], "relatedSpdxElement": backend_id, "relationshipType": "CONTAINS"})
    with open(app_doc, "w", encoding="utf-8") as f:
        json.dump(doc, f, indent=2)

for e in errors:
    print(e, file=sys.stderr)
sys.exit(1 if errors else 0)
EOF

# The package image is scanned from its own root, where sbom@v1 left the
# unfiltered cargo document and the app one without the common backend.
# Replace them and add the frontend one so that scan covers the same
# components as the payload.
for d in kserve-models-web-app kserve-models-web-app-python kserve-models-web-app-cargo kserve-models-web-app-frontend; do
  test -s "${SBOM}/$d/.spdx.$d.json"
  install -D -m 0644 "${SBOM}/$d/.spdx.$d.json" "/opt/docker/sbom/$d/.spdx.$d.json"
  cmp "${SBOM}/$d/.spdx.$d.json" "/opt/docker/sbom/$d/.spdx.$d.json"
done
