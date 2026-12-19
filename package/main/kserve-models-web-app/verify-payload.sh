#!/bin/bash
# Check the staged payload against its notices and SBOM documents. Every
# Python distribution, shipped npm package and linked or local Rust crate
# must have exactly one SBOM row and a license file somewhere in the package,
# and no SBOM document may carry a row for something that does not ship.
# ${...} is not expanded here, so the definition must export:
#   SOURCE_DIR  - work dir with the inventories and the built checkout
#   TARGET_DIR  - package root, with the SBOM documents already staged
#   VERSION     - upstream version
set -eux -o pipefail

: "${SOURCE_DIR:?SOURCE_DIR is required}"
: "${TARGET_DIR:?TARGET_DIR is required}"
: "${VERSION:?VERSION is required}"

export SOURCE_DIR TARGET_DIR VERSION
VENV="${TARGET_DIR}/usr/lib/kserve-models-web-app/venv"

"${VENV}/bin/python" -B - <<'EOF'
import filecmp
import glob
import importlib.metadata
import json
import os
import re
import sys
from urllib.parse import quote

target = os.environ["TARGET_DIR"]
source = os.environ["SOURCE_DIR"]
version = os.environ["VERSION"]
sbom_root = os.path.join(target, "opt/docker/sbom")
licenses = os.path.join(target, "usr/share/licenses/kserve-models-web-app")
src = os.path.join(target, "usr/lib/kserve-models-web-app/src")
static = os.path.join(src, "apps/v1beta1/static")
ui = os.path.join(source, "models-web-app/frontend")
errors = []


def norm(name):
    return re.sub(r"[-_.]+", "-", name).lower()


def rows(prefix, kind, extra=()):
    paths = glob.glob(os.path.join(sbom_root, prefix, "**", "*.json"), recursive=True)
    paths += glob.glob(os.path.join(sbom_root, prefix, "**", ".*.json"), recursive=True)
    if not paths:
        errors.append(f"no SBOM document under {prefix}")
    found = []
    for path in sorted(set(paths)):
        with open(path, encoding="utf-8") as f:
            doc = json.load(f)
        for pkg in doc.get("packages", []):
            for ref in pkg.get("externalRefs", []):
                loc = ref.get("referenceLocator", "")
                if ref.get("referenceType") == "purl" and loc.startswith("pkg:"):
                    found.append(loc if loc in extra else loc.split("?", 1)[0].split("#", 1)[0])
    other = [p for p in found if not p.startswith(f"pkg:{kind}/") and p not in extra]
    if other:
        errors.append(f"{prefix} has rows of another type: {sorted(set(other))}")
    for p in extra:
        if found.count(p) != 1:
            errors.append(f"{prefix} has {found.count(p)} rows for {p}")
    return [p for p in found if p.startswith(f"pkg:{kind}/")]


def compare(prefix, found, expected):
    dupes = sorted({p for p in found if found.count(p) > 1})
    if dupes:
        errors.append(f"{prefix} repeats rows: {dupes}")
    for p in sorted(expected - set(found)):
        errors.append(f"{prefix} has no row for {p}")
    for p in sorted(set(found) - expected):
        errors.append(f"{prefix} has a row for {p}, which does not ship")


# Python: the venv's distributions, each with a license file in its dist-info
# except flask-cors, whose license is staged elsewhere.
dists = list(importlib.metadata.distributions(path=glob.glob(os.path.join(target, "usr/lib/kserve-models-web-app/venv/lib/python3*/site-packages"))))
if not dists:
    errors.append("venv has no distributions")
covered_elsewhere = {}
for dist in dists:
    if norm(dist.metadata["Name"]) == "flask-cors":
        covered_elsewhere["flask-cors"] = os.path.join(licenses, f"python/flask-cors-{dist.version}/LICENSE")
python = rows("kserve-models-web-app-python", "pypi")
compare(
    "kserve-models-web-app-python",
    [f"pkg:pypi/{norm(p.split('/', 1)[1].rsplit('@', 1)[0])}@{p.rsplit('@', 1)[1]}" for p in python],
    {f"pkg:pypi/{norm(d.metadata['Name'])}@{d.version}" for d in dists},
)
# The common backend ships as application source under src/kubeflow and is
# recorded in the app document under the repository's identity; PyPI's
# kubeflow is a different project.
backend = f"pkg:github/kserve/models-web-app@{version}#common/backend"
compare("kserve-models-web-app", rows("kserve-models-web-app", "github", extra=(backend,)),
        {f"pkg:github/kserve/models-web-app@{version}", backend})
for path in glob.glob(os.path.join(sbom_root, "**", ".*.json"), recursive=True):
    with open(path, encoding="utf-8") as f:
        if "pkg:pypi/kubeflow@" in f.read():
            errors.append(f"{path} attributes the common backend to PyPI's kubeflow")
site_dirs = glob.glob(os.path.join(target, "usr/lib/kserve-models-web-app/venv/lib/python3*/site-packages"))
if any(norm(d.metadata["Name"]) == "kubeflow" for d in dists) or glob.glob(os.path.join(site_dirs[0], "kubeflow*")):
    errors.append("the venv carries a kubeflow distribution or package")
metrics_py = os.path.join(src, "kubeflow/kubeflow/crud_backend/metrics.py")
if not os.path.isfile(metrics_py):
    errors.append(f"the common backend is not staged at {metrics_py}")
elif "importlib" in open(metrics_py, encoding="utf-8").read():
    errors.append("the common backend still reads package metadata for its version")
if glob.glob(os.path.join(site_dirs[0], "*.dist-info", "sboms")):
    errors.append("an embedded dist-info SBOM ships in the venv")
for dist in dists:
    name = norm(dist.metadata["Name"])
    notices = [
        f for f in (dist.files or [])
        if ".dist-info" in str(f)
        and re.match(r"(LICEN[CS]E|COPYING|NOTICE)", os.path.basename(str(f)), re.I)
    ]
    if name in covered_elsewhere:
        if notices:
            errors.append(f"{name} now ships its own license file; drop the staged copy")
        if not os.path.isfile(covered_elsewhere[name]):
            errors.append(f"{name} license not staged at {covered_elsewhere[name]}")
    elif not notices:
        errors.append(f"pypi {name} {dist.version} ships no license file")


# Frontend: exactly the inventory. Bundled packages are checked against
# 3rdpartylicenses.txt by derive frontend inventory; the asset packages bring
# their own notices, checked byte for byte here.
def npm_purl(name, ver):
    if name.startswith("@"):
        scope, bare = name.split("/", 1)
        return f"pkg:npm/{quote(scope)}/{bare}@{ver}"
    return f"pkg:npm/{name}@{ver}"


with open(os.path.join(source, "frontend-inventory.txt"), encoding="utf-8") as f:
    inventory = [l.split() for l in f if l.strip()]
compare("kserve-models-web-app-frontend", rows("kserve-models-web-app-frontend", "npm"),
        {npm_purl(n, v) for n, v, _, _ in inventory})
for shipped, original in (
    (os.path.join(static, "assets/monaco-editor/LICENSE"), "node_modules/monaco-editor/LICENSE"),
    (os.path.join(static, "assets/monaco-editor/ThirdPartyNotices.txt"), "node_modules/monaco-editor/ThirdPartyNotices.txt"),
    (os.path.join(licenses, "ace-builds/LICENSE"), "node_modules/ace-builds/LICENSE"),
    (os.path.join(licenses, "material-icons/LICENSE"), "node_modules/material-icons/LICENSE"),
):
    if not os.path.isfile(shipped) or not filecmp.cmp(shipped, os.path.join(ui, original), shallow=False):
        errors.append(f"{shipped} missing or differs from {original}")

for name in ("LICENSE", "LICENSE-MPL"):
    shipped = os.path.join(licenses, "dompurify", name)
    if not os.path.isfile(shipped) or not filecmp.cmp(shipped, os.path.join(source, "dompurify", name), shallow=False):
        errors.append(f"{shipped} missing or differs from the DOMPurify archive")
for path in (
    "dev/vs/editor/editor.main.js",
    "min/vs/editor/editor.main.js",
    "esm/vs/base/browser/dompurify/dompurify.js",
):
    rel = os.path.join("assets/monaco-editor", path)
    if not filecmp.cmp(os.path.join(static, rel), os.path.join(ui, "dist/default", rel), shallow=False):
        errors.append(f"staged {rel} differs from the verified frontend asset")

# Rust: exactly the linked and local crates; linked crates have staged notices,
# local crates are covered by cryptography's dist-info.
with open(os.path.join(source, "cryptography-cargo-inventory.txt"), encoding="utf-8") as f:
    crates = [l.split() for l in f if not l.startswith("#")]
shipped = [c for c in crates if len(c) >= 3 and c[2] in ("linked", "local")]
compare("kserve-models-web-app-cargo", rows("kserve-models-web-app-cargo", "cargo"),
        {f"pkg:cargo/{c[0]}@{c[1]}" for c in shipped})
for name, ver, kind, *_ in shipped:
    if kind == "linked":
        d = os.path.join(licenses, "cargo", f"{name}-{ver}")
        if not os.path.isdir(d) or not os.listdir(d):
            errors.append(f"cargo {name} {ver} has no staged notice")

# Source identity of the upstream checkout.
if f"pkg:github/kserve/models-web-app@{version}" not in rows("kserve-models-web-app", "github"):
    errors.append("source SPDX document lacks pkg:github/kserve/models-web-app")

# Application tree.
for path in ("entrypoint.py", "apps/v1beta1/__init__.py", "apps/common/yaml",
             "apps/v1beta1/static/index.html", "apps/v1beta1/static/3rdpartylicenses.txt"):
    if not os.path.exists(os.path.join(src, path)):
        errors.append(f"src/{path} missing")
for root, dirs, files in os.walk(src):
    for name in files:
        if name == "stats.json" or name.endswith("_test.py"):
            errors.append(f"{os.path.join(root, name)} shipped")
    for name in dirs:
        if name == "__pycache__":
            errors.append(f"{os.path.join(root, name)} shipped")

for e in errors:
    print(e, file=sys.stderr)
sys.exit(1 if errors else 0)
EOF
