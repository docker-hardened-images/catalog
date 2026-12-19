#!/bin/bash
# Check build-constraints.txt against the PEP 517 build requirements of every
# sdist build-venv.sh compiles. uv does not refuse a build dependency that
# --build-constraints leaves out, so this step does: each pinned sdist must be
# the one requirements-lock.txt hashes, its [build-system].requires must be
# named in build-constraints.in, and their resolution must stay inside the
# pins of build-constraints.txt.
# ${...} is not expanded here, so the definition must export:
#   SOURCE_DIR  - work dir with the checkout, sdists, lock and constraints
#   PYTHON_BIN  - interpreter path, e.g. /usr/bin/python3.12
set -eux -o pipefail

: "${SOURCE_DIR:?SOURCE_DIR is required}"
: "${PYTHON_BIN:?PYTHON_BIN is required}"

WORK="${SOURCE_DIR}/verify-build-constraints"
mkdir -p "${WORK}"
export SOURCE_DIR WORK

"${PYTHON_BIN}" - <<'EOF'
import glob
import hashlib
import os
import re
import sys
import tarfile
import tomllib

source = os.environ["SOURCE_DIR"]
work = os.environ["WORK"]
errors = []


def norm(name):
    return re.sub(r"[-_.]+", "-", name).lower()


def locked(path):
    pins, hashes, current = {}, {}, None
    with open(path, encoding="utf-8") as f:
        for line in f:
            m = re.match(r"^([A-Za-z0-9][A-Za-z0-9._-]*)==([^ ;\\]+)", line)
            if m:
                current = norm(m.group(1))
                pins[current] = m.group(2)
                hashes[current] = set()
                continue
            m = re.search(r"--hash=sha256:([0-9a-f]{64})", line)
            if m and current:
                hashes[current].add(m.group(1))
    return pins, hashes


lock_pins, lock_hashes = locked(os.path.join(source, "requirements-lock.txt"))
bc_pins, _ = locked(os.path.join(source, "build-constraints.txt"))
with open(os.path.join(source, "build-constraints.in"), encoding="utf-8") as f:
    bc_in = {
        norm(re.match(r"[A-Za-z0-9._-]+", l.strip()).group(0))
        for l in f if l.strip() and not l.startswith("#")
    }

# setuptools' PEP 517 fallback for a tree without [build-system], which is
# what uv uses for the common backend (setup.py only).
legacy = ["setuptools>=40.8.0"]
requires = {"kubeflow (common/backend)": legacy}
common = os.path.join(source, "models-web-app/common/backend")
if os.path.exists(os.path.join(common, "pyproject.toml")):
    errors.append("common/backend gained a pyproject.toml; read its build requirements here")

sdists = sorted(glob.glob(os.path.join(source, "sdist", "*.tar.gz")))
if not sdists:
    errors.append("no sdists under sdist/")
for path in sdists:
    base = os.path.basename(path)[: -len(".tar.gz")]
    name, version = base.rsplit("-", 1)
    key = norm(name)
    if lock_pins.get(key) != version:
        errors.append(f"{base}: requirements-lock.txt pins {key}=={lock_pins.get(key)}")
    with open(path, "rb") as f:
        digest = hashlib.sha256(f.read()).hexdigest()
    if digest not in lock_hashes.get(key, set()):
        errors.append(f"{base}: sha256 {digest} is not a requirements-lock.txt hash for {key}")
    with tarfile.open(path) as t:
        try:
            member = t.extractfile(f"{base}/pyproject.toml")
        except KeyError:
            member = None
        data = tomllib.load(member) if member else {}
    requires[f"{key} {version}"] = data.get("build-system", {}).get("requires", legacy)

with open(os.path.join(work, "build-requires.in"), "w", encoding="utf-8") as out:
    for owner, reqs in sorted(requires.items()):
        print(f"{owner}: {reqs}")
        for req in reqs:
            out.write(req + "\n")
            name = norm(re.match(r"\s*([A-Za-z0-9._-]+)", req).group(1))
            if name not in bc_in:
                errors.append(f"{owner} build requirement {req!r} is not in build-constraints.in")

for name in ("cffi", "greenlet", "pycparser", "packaging"):
    if bc_pins.get(name) != lock_pins.get(name):
        errors.append(f"build-constraints.txt pins {name}=={bc_pins.get(name)}, the lock pins {lock_pins.get(name)}")

for e in errors:
    print(e, file=sys.stderr)
sys.exit(1 if errors else 0)
EOF

export UV_PYTHON_DOWNLOADS=never
uv pip compile --python-version 3.12 --no-header --no-annotate \
  --constraint "${SOURCE_DIR}/build-constraints.txt" \
  "${WORK}/build-requires.in" -o "${WORK}/resolved.txt"

grep -E '^[a-z0-9]' "${WORK}/resolved.txt" | sed 's/ *\\$//; s/ *;.*$//' | sort > "${WORK}/resolved-pins.txt"
grep -E '^[a-z0-9]' "${SOURCE_DIR}/build-constraints.txt" | sed 's/ *\\$//; s/ *;.*$//' | sort > "${WORK}/constraint-pins.txt"
test -s "${WORK}/resolved-pins.txt"
outside=$(comm -23 "${WORK}/resolved-pins.txt" "${WORK}/constraint-pins.txt")
if [ -n "${outside}" ]; then
  echo "build requirements resolve outside build-constraints.txt:" >&2
  echo "${outside}" >&2
  exit 1
fi
