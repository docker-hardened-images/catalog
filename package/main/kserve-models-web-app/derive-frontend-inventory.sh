#!/bin/bash
# Derive the npm packages that ship in the compiled UI, and write them to
# ${SOURCE_DIR}/frontend-inventory.txt as `name version kind path`:
#   bundled - a module of it is in an emitted chunk (webpack stats)
#   asset   - webpack emitted one of its files (the material-icons fonts), or
#             angular.json copies its files (monaco-editor, ace-builds)
#   vendored - part of a prebuilt asset, verified against a separate npm input
# path is the key in package-lock.json, or the vendored input's directory. The
# frontend SBOM, notices and CVE scope follow this inventory, not the
# lockfile, which also holds type-only and build-only packages.
# ${...} is not expanded here, so the definition must export:
#   SOURCE_DIR  - work dir with the built checkout
#   PYTHON_BIN  - interpreter path, e.g. /usr/bin/python3.12
set -eux -o pipefail

: "${SOURCE_DIR:?SOURCE_DIR is required}"
: "${PYTHON_BIN:?PYTHON_BIN is required}"

UI="${SOURCE_DIR}/models-web-app/frontend"
STATS="${SOURCE_DIR}/frontend-stats.json"

mv "${UI}/dist/default/stats.json" "${STATS}"
test ! -e "${UI}/dist/default/stats.json"
test -s "${STATS}"

export UI STATS SOURCE_DIR
"${PYTHON_BIN}" - <<'EOF'
import json
import os
import re
import sys
from pathlib import Path

ui = os.environ["UI"]
source = Path(os.environ["SOURCE_DIR"])
errors = []
inventory = {}


def package_root(path):
    path = path.split("!")[-1].split("?")[0]
    i = path.rfind("node_modules/")
    if i < 0:
        return None
    parts = path[i + len("node_modules/"):].split("/")
    name = "/".join(parts[:2]) if parts[0].startswith("@") else parts[0]
    root = path[: i + len("node_modules/")] + name
    if not os.path.isabs(root):
        root = os.path.join(ui, root)
    return root


def add(root, kind):
    with open(os.path.join(root, "package.json"), encoding="utf-8") as f:
        pkg = json.load(f)
    key = (pkg["name"], pkg["version"])
    rel = os.path.relpath(os.path.realpath(root), os.path.realpath(ui))
    if not rel.startswith("node_modules/"):
        errors.append(f"{key} resolves outside node_modules: {rel}")
    previous = inventory.get(key)
    if previous and previous[1] != rel:
        errors.append(f"{key} ships from two directories: {previous[1]} and {rel}")
    if not previous or previous[0] != "bundled":
        inventory[key] = (kind, rel)


def walk(modules):
    for m in modules or []:
        yield m
        yield from walk(m.get("modules"))


with open(os.environ["STATS"], encoding="utf-8") as f:
    stats = json.load(f)
if not stats.get("chunks"):
    errors.append("stats.json has no chunks")
emitted = set()
for chunk in stats.get("chunks", []):
    emitted.update(chunk.get("files", []))
    emitted.update(chunk.get("auxiliaryFiles", []))
    for m in walk(chunk.get("modules")):
        root = package_root(m.get("nameForCondition") or m.get("identifier") or "")
        if root:
            add(root, "bundled")
for asset in stats.get("assets", []):
    root = package_root(asset.get("info", {}).get("sourceFilename") or "")
    if root and asset["name"] in emitted:
        add(root, "asset")

with open(os.path.join(ui, "angular.json"), encoding="utf-8") as f:
    angular = json.load(f)
for project in angular["projects"].values():
    for asset in project["architect"]["build"]["options"].get("assets", []):
        if isinstance(asset, dict) and asset["input"].startswith("node_modules/"):
            add(package_root(asset["input"].rstrip("/") + "/"), "asset")

# The replacement step checks all three Monaco assets for the same banner
# and rejects any other sanitizer copies. Use the actual served AMD version.
editor = Path(ui) / "dist/default/assets/monaco-editor/min/vs/editor/editor.main.js"
[sanitizer] = re.findall(rb"@license DOMPurify ([\d.]+) \|", editor.read_bytes())
metadata = json.loads((source / "dompurify/package.json").read_text())
if metadata["name"] != "dompurify" or metadata["version"].encode() != sanitizer:
    errors.append("Monaco's served sanitizer differs from the DOMPurify npm archive")
if any(name == "dompurify" for name, _ in inventory):
    errors.append("unexpected additional DOMPurify dependency from webpack")
inventory[("dompurify", sanitizer.decode())] = ("vendored", "dompurify")

# The in-tree common library is first-party, covered by the source SPDX.
inventory = {k: v for k, v in inventory.items() if k[0] != "kubeflow"}
names = {name for name, _ in inventory}

for name in ("@angular/core", "rxjs", "zone.js", "date-fns", "lodash-es", "js-yaml",
             "monaco-editor", "ace-builds", "material-icons"):
    if name not in names:
        errors.append(f"{name} missing from the shipped frontend inventory")
for name in ("@kubernetes/client-node", "request", "tough-cookie", "form-data",
             "jsonpath-plus", "openid-client", "@angular/cli"):
    if name in names:
        errors.append(f"{name} is in the shipped frontend inventory")

with open(os.path.join(ui, "dist/default/3rdpartylicenses.txt"), encoding="utf-8") as f:
    lines = f.read().split("\n")
headings = {l for i, l in enumerate(lines) if l and (i == 0 or lines[i - 1] == "")}
for (name, version), (kind, _) in sorted(inventory.items()):
    if kind == "bundled" and name not in headings:
        errors.append(f"bundled {name} {version} is not in 3rdpartylicenses.txt")

with open(os.path.join(os.environ["SOURCE_DIR"], "frontend-inventory.txt"), "w", encoding="utf-8") as out:
    for (name, version), (kind, rel) in sorted(inventory.items()):
        out.write(f"{name} {version} {kind} {rel}\n")
        print(name, version, kind, rel)

for e in errors:
    print(e, file=sys.stderr)
sys.exit(1 if errors else 0)
EOF

test -s "${SOURCE_DIR}/frontend-inventory.txt"
