#!/bin/bash
# Shared jupyterhub-k8s-singleuser-sample venv staging for debian.
# Expects (exported by the definition pipeline):
#   SOURCE_DIR  - work dir containing zero-to-jupyterhub-k8s/ checkout
#   TARGET_DIR  - package root
#   PYTHON_BIN  - interpreter path (e.g. /usr/bin/python3.14)
set -eux -o pipefail

: "${SOURCE_DIR:?SOURCE_DIR is required}"
: "${TARGET_DIR:?TARGET_DIR is required}"
: "${PYTHON_BIN:?PYTHON_BIN is required}"

SAMPLE_DIR="${SOURCE_DIR}/zero-to-jupyterhub-k8s/images/singleuser-sample"
VENV="${TARGET_DIR}/usr/lib/jupyterhub-k8s-singleuser-sample"

mkdir -p "${TARGET_DIR}/usr/lib"

cd "${SAMPLE_DIR}"
VENV_PY="${VENV}/bin/$(basename "${PYTHON_BIN}")"
"${PYTHON_BIN}" -m venv --without-pip "${VENV}"
# Hash-locked bootstrap and shipped distributions (pip, setuptools, wheel, packaging, msgpack). msgpack 1.2.4 satisfies
# the image's msgpack>=1.2.3 (CVE-2026-114613); setuptools 84.2.1 satisfies setuptools>=84.1.0 (GHSA-xmj3-9gf7-h52w,
# CVE-2026-59890). --require-hashes verifies each downloaded artifact against the lock.
"${PYTHON_BIN}" -m pip --python "${VENV_PY}" install --no-cache-dir --require-hashes \
  -r "${SOURCE_DIR}/patch/venv-bootstrap-requirements.txt"

# CRYPTOGRAPHY_SYSTEM_OPENSSL=1 (debian-13 leaf) builds cryptography from source against the system OpenSSL. A manylinux
# wheel bundles its own OpenSSL and bypasses the OpenSSL module the image provides. Same recipe as the image in
# image/jupyterhub-k8s-singleuser-sample/debian-13/.jupyterhub-k8s-singleuser-sample.inc.yaml.
crypto_args=()
if [ "${CRYPTOGRAPHY_SYSTEM_OPENSSL:-0}" = 1 ]; then
  export OPENSSL_NO_VENDOR=1 OPENSSL_STATIC=0
  crypto_args=(--no-binary=cryptography)
fi
"${PYTHON_BIN}" -m pip --python "${VENV_PY}" install --no-cache-dir "${crypto_args[@]}" \
  -r requirements.txt

if [ "${CRYPTOGRAPHY_SYSTEM_OPENSSL:-0}" = 1 ]; then
  so=$(find "${VENV}" -path '*/cryptography/hazmat/bindings/_rust*.so' -print -quit)
  test -n "${so}"
  # Capture readelf to a file first. grep -q exits on the first hit and SIGPIPEs readelf, which pipefail turns into a
  # failed build.
  dynamic=$(mktemp)
  readelf -d "${so}" > "${dynamic}"
  grep -F -q 'Shared library: [libssl.so.3]' "${dynamic}"
  grep -F -q 'Shared library: [libcrypto.so.3]' "${dynamic}"
  rm -f "${dynamic}"
  "${VENV_PY}" -c 'import ssl; from cryptography.hazmat.backends.openssl.backend import backend; assert ssl.OPENSSL_VERSION == backend.openssl_version_text(), (ssl.OPENSSL_VERSION, backend.openssl_version_text())'
fi

"${VENV_PY}" - <<'PY'
from importlib.metadata import version
expected = {"pip": "26.3.1", "setuptools": "84.2.1", "wheel": "0.48.0", "packaging": "26.4", "msgpack": "1.2.4"}
for name, pinned in expected.items():
    installed = version(name)
    assert installed == pinned, f"{name}: installed {installed}, locked {pinned}"
PY

# Keep the SPDX entries in both distro definitions in sync with the installed Yarn bundle.
"${VENV_PY}" - <<'PY'
import json
from importlib.metadata import distribution

builder = distribution("jupyter-builder")
bundle = builder.locate_file("jupyter_builder/yarn.js")
if not bundle.is_file():
    raise SystemExit(f"Missing packaged Yarn bundle: {bundle}")
manifest = builder.read_text("licenses/THIRD_PARTY_LICENSES/yarn.js.third-party-licenses.json")
if manifest is None:
    raise SystemExit("Missing Yarn bundle license manifest")
for name, version, license_id in (
    ("cross-spawn", "7.0.3", "MIT"),
    ("js-yaml", "3.14.1", "MIT"),
    ("tar", "6.1.11", "ISC"),
):
    entries = {
        (pkg["versionInfo"], pkg["licenseId"])
        for pkg in json.loads(manifest)["packages"]
        if pkg["name"] == name
    }
    if entries != {(version, license_id)}:
        raise SystemExit(f"{name}: Yarn bundle records {sorted(entries)}, expected {(version, license_id)}; update its SPDX entry")
PY

find "${VENV}" \( -type d \( -name test -o -name tests -o -name __pycache__ \) -prune -exec rm -rf {} + \)
find "${VENV}" -type f \( -name '*.pyc' -o -name '*.pyo' \) -delete

# nbclassic vendors moment 2.29.4 (CVE-2026-17495); replace it with the 2.31.0 release tarball.
MOMENT_TARBALL="${SOURCE_DIR}/moment-2.31.0.tgz"
test -f "${MOMENT_TARBALL}"

moment_dirs=0
while IFS= read -r -d '' MOMENT_COMPONENT; do
  moment_dirs=$((moment_dirs + 1))
  MOMENT_TMP="$(mktemp -d)"
  "${PYTHON_BIN}" -c "import sys, tarfile; tarfile.open(sys.argv[1], 'r:gz').extractall(sys.argv[2], filter='data')" \
    "${MOMENT_TARBALL}" "${MOMENT_TMP}"
  rm -rf "${MOMENT_COMPONENT}"
  mkdir -p "${MOMENT_COMPONENT}"
  cp -a "${MOMENT_TMP}/package/." "${MOMENT_COMPONENT}/"
  rm -rf "${MOMENT_TMP}"
  grep -q '"version": "2.31.0"' "${MOMENT_COMPONENT}/package.json"
done < <(find "${VENV}" -path '*/components/moment' -type d -print0)
test "${moment_dirs}" -gt 0

# nbclassic vendors underscore 1.13.7 (CVE-2026-27601); replace it with the 1.13.8 release tarball.
UNDERSCORE_TARBALL="${SOURCE_DIR}/underscore-1.13.8.tgz"
test -f "${UNDERSCORE_TARBALL}"

# nbclassic 1.3.3 also inlines underscore-min.js 1.13.7 verbatim into four main.min.js bundles (edit, notebook,
# terminal, tree). Swap that exact block for 1.13.8 before the component swap below replaces the old copy, and
# fail if any 1.13.7 copy survives.
"${PYTHON_BIN}" -I - "${VENV}" "${UNDERSCORE_TARBALL}" <<'PY'
import pathlib, sys, tarfile, tempfile
venv, tarball = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
tmp = pathlib.Path(tempfile.mkdtemp())
with tarfile.open(tarball) as tf:
    tf.extractall(tmp, filter="data")
new_min = (tmp / "package" / "underscore-min.js").read_bytes()
components = sorted(p for p in venv.rglob("components/underscore") if p.is_dir())
assert components, "no components/underscore directory found"
patched = 0
for comp in components:
    old_min = (comp / "underscore-min.js").read_bytes()
    assert b"Underscore.js 1.13.7" in old_min, comp
    for bundle in sorted(comp.parent.parent.glob("*/js/main.min.js")):
        text = bundle.read_bytes()
        if old_min not in text:
            assert b"Underscore.js 1.13.7" not in text, bundle
            continue
        assert text.count(old_min) == 1, bundle
        bundle.write_bytes(text.replace(old_min, new_min))
        bundle.with_name("main.min.js.map").unlink(missing_ok=True)
        patched += 1
        print("patched", bundle)
assert patched == 4, f"expected 4 underscore bundles to patch, got {patched}"
PY

underscore_dirs=0
while IFS= read -r -d '' UNDERSCORE_COMPONENT; do
  underscore_dirs=$((underscore_dirs + 1))
  UNDERSCORE_TMP="$(mktemp -d)"
  "${PYTHON_BIN}" -c "import sys, tarfile; tarfile.open(sys.argv[1], 'r:gz').extractall(sys.argv[2], filter='data')" \
    "${UNDERSCORE_TARBALL}" "${UNDERSCORE_TMP}"
  rm -rf "${UNDERSCORE_COMPONENT}"
  mkdir -p "${UNDERSCORE_COMPONENT}"
  cp -a "${UNDERSCORE_TMP}/package/." "${UNDERSCORE_COMPONENT}/"
  rm -rf "${UNDERSCORE_TMP}"
  grep -q '"version": "1.13.8"' "${UNDERSCORE_COMPONENT}/package.json"
done < <(find "${VENV}" -path '*/components/underscore' -type d -print0)
test "${underscore_dirs}" -gt 0

"${PYTHON_BIN}" -I - "${VENV}" <<'PY'
import pathlib, sys
venv = pathlib.Path(sys.argv[1])
left = [str(p) for p in venv.rglob("*") if p.is_file() and b"Underscore.js 1.13.7" in p.read_bytes()]
assert not left, left
PY

# nbclassic vendors react 16.0.0 and react-dom 16.0.1 (CVE-2018-6341, fixed in 16.4.2); replace both with the matched 16.14.0 release tarballs.
REACT_TARBALL="${SOURCE_DIR}/react-16.14.0.tgz"
test -f "${REACT_TARBALL}"

react_dirs=0
while IFS= read -r -d '' REACT_COMPONENT; do
  react_dirs=$((react_dirs + 1))
  REACT_TMP="$(mktemp -d)"
  "${PYTHON_BIN}" -c "import sys, tarfile; tarfile.open(sys.argv[1], 'r:gz').extractall(sys.argv[2], filter='data')" \
    "${REACT_TARBALL}" "${REACT_TMP}"
  rm -rf "${REACT_COMPONENT}"
  mkdir -p "${REACT_COMPONENT}"
  cp -a "${REACT_TMP}/package/." "${REACT_COMPONENT}/"
  rm -rf "${REACT_TMP}"
  grep -q '"version": "16.14.0"' "${REACT_COMPONENT}/package.json"
done < <(find "${VENV}" -path '*/components/react' -type d -print0)
test "${react_dirs}" -gt 0

REACT_DOM_TARBALL="${SOURCE_DIR}/react-dom-16.14.0.tgz"
test -f "${REACT_DOM_TARBALL}"

react_dom_dirs=0
while IFS= read -r -d '' REACT_DOM_COMPONENT; do
  react_dom_dirs=$((react_dom_dirs + 1))
  REACT_DOM_TMP="$(mktemp -d)"
  "${PYTHON_BIN}" -c "import sys, tarfile; tarfile.open(sys.argv[1], 'r:gz').extractall(sys.argv[2], filter='data')" \
    "${REACT_DOM_TARBALL}" "${REACT_DOM_TMP}"
  rm -rf "${REACT_DOM_COMPONENT}"
  mkdir -p "${REACT_DOM_COMPONENT}"
  cp -a "${REACT_DOM_TMP}/package/." "${REACT_DOM_COMPONENT}/"
  rm -rf "${REACT_DOM_TMP}"
  grep -q '"version": "16.14.0"' "${REACT_DOM_COMPONENT}/package.json"
done < <(find "${VENV}" -path '*/components/react-dom' -type d -print0)
test "${react_dom_dirs}" -gt 0

test -x "${VENV}/bin/jupyter"

for f in "${VENV}/bin"/*; do
  [ -f "$f" ] || continue
  read -r line < "$f" || true
  case "$line" in
    "#!${TARGET_DIR}"*) sed -i "1s|#!${TARGET_DIR}|#!|" "$f" ;;
  esac
done

# activate, activate.csh and activate.fish export VIRTUAL_ENV and prepend $VIRTUAL_ENV/bin to PATH using the build-time
# path under TARGET_DIR. Point them at the installed path, and fail if the build-time path survives.
INSTALLED_VENV="${VENV#"${TARGET_DIR}"}"
activate_count=0
for f in "${VENV}"/bin/[Aa]ctivate*; do
  [ -f "$f" ] || continue
  activate_count=$((activate_count + 1))
  sed -i "s|${VENV}|${INSTALLED_VENV}|g" "$f"
  if grep -q -F "${VENV}" "$f"; then
    echo "build-time venv path survives in $f" >&2
    exit 1
  fi
done
test "${activate_count}" -gt 0

# Wheels ship files such as pexpect/FSM.py as 0644, so pip leaves them non-executable. The image contract sets mode
# 0755 on the whole venv (image/jupyterhub-k8s-singleuser-sample outputs), and direct execution of those files works
# on the published image. Match it, then fail if any regular file is left without the full 0755 mode.
find "${VENV}" -type f -exec chmod 0755 {} +
test -z "$(find "${VENV}" -type f ! -perm -0755 -print -quit)"
