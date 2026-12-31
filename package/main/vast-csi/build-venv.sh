#!/bin/bash
# Build the vast-csi venv at its final path and stage it into the package
# root. Shared by the debian-13 and alpine-3.24 leaves.
# ${...} is not expanded here, so the definition must export:
#   SOURCE_DIR      - holds vast-csi/ (patched checkout), sdists/, notices/,
#                     the locks, the inventory files and the check scripts
#   TARGET_DIR      - package root
#   BUILD_DIR       - scratch directory
#   PYTHON_BIN      - interpreter path (/usr/bin/python3.12)
#   PKG             - package name (vast-csi-<major>)
#   VERSION, SEMVER_VERSION, COMMIT_SHA - the vast-csi tag
#   GRPCIO_VERSION  - grpcio version the inventory was derived for
#   GRPC_ROUTE      - system or vendored (re2 and abseil-cpp for grpcio)
#   NATIVES         - distributions built from their sdists
#   RUST_TARGET     - rust target triple of this platform
#   CARGO_HOME      - cargo home holding the fetched crates
set -eux -o pipefail

: "${SOURCE_DIR:?}" "${TARGET_DIR:?}" "${BUILD_DIR:?}" "${PYTHON_BIN:?}" "${PKG:?}"
: "${VERSION:?}" "${SEMVER_VERSION:?}" "${COMMIT_SHA:?}" "${GRPCIO_VERSION:?}"
: "${GRPC_ROUTE:?}" "${NATIVES:?}" "${RUST_TARGET:?}" "${CARGO_HOME:?}"

APP=/usr/lib/vast-csi
SRC="${SOURCE_DIR}/vast-csi"
PY_MINOR=$("${PYTHON_BIN}" -c 'import sys; print("%d.%d" % sys.version_info[:2])')
SITE="${APP}/lib/python${PY_MINOR}/site-packages"
LOCK="${SOURCE_DIR}/requirements-lock.txt"
BUILD_LOCK="${SOURCE_DIR}/build-requirements.lock"
BUILD_PY="${BUILD_DIR}/build-venv/bin/python"
DOC="${TARGET_DIR}/usr/share/doc/${PKG}"
LIC="${TARGET_DIR}/usr/share/licenses/${PKG}"
export UV_PYTHON_DOWNLOADS=never UV_LINK_MODE=copy UV_NO_MANAGED_PYTHON=1 PYTHONDONTWRITEBYTECODE=1
case "${GRPC_ROUTE}" in
system) system_re2_absl=1 ;;
vendored) system_re2_absl=0 ;;
*) exit 1 ;;
esac
test ! -e "${APP}"
mkdir -p "${BUILD_DIR}/src" "${BUILD_DIR}/natives" "${BUILD_DIR}/crate-sboms" "${BUILD_DIR}/crate-licenses"

# --- locks ----------------------------------------------------------------

grep -qxF "# upstream: vast-data/vast-csi v${VERSION}" "${LOCK}"
grep -qxF "# upstream: vast-data/vast-csi v${VERSION}" "${BUILD_LOCK}"
grep -q "^grpcio==${GRPCIO_VERSION} " "${LOCK}"

# Every locked name==version must be the tag's poetry.lock entry, with hashes
# poetry.lock records, unless patch/python-bumps.json moved it; every other
# poetry.lock entry must be one this package deliberately leaves out.
"${PYTHON_BIN}" - "${LOCK}" "${SRC}/poetry.lock" "${SOURCE_DIR}/patch/python-bumps.json" << 'EOF'
import json
import os
import re
import sys
import tomllib

EXCLUDED = {
    "coolname", "coverage", "iniconfig", "pluggy", "pytest", "pytest-cov", "python-dotenv", "tomli",
    "backports-tarfile", "colorama", "exceptiongroup", "pywin32", "typing-extensions",
    "grpcio-tools", "jaraco-context", "setuptools", "wheel",
}


def norm(name):
    return re.sub(r"[-_.]+", "-", name).lower()


lock_path, poetry_path, bumps_path = sys.argv[1:4]
bumps = {}
if os.path.exists(bumps_path):
    with open(bumps_path) as f:
        bumps = {norm(b["package"]): b["version"] for b in json.load(f)}
with open(poetry_path, "rb") as f:
    poetry = {norm(p["name"]): p for p in tomllib.load(f)["package"]}
with open(lock_path) as f:
    text = f.read()
entries = re.findall(r"^[A-Za-z0-9]", text, re.M)
locked = {}
for m in re.finditer(r"^([A-Za-z0-9][A-Za-z0-9._-]*)==(\S+) \\\n((?:    --hash=sha256:[0-9a-f]{64}(?: \\)?\n)+)", text, re.M):
    locked[norm(m.group(1))] = (m.group(2), set(re.findall(r"sha256:([0-9a-f]{64})", m.group(3))))
problems = []
if len(entries) != len(locked):
    problems.append("%d lock entries, %d parsed" % (len(entries), len(locked)))
for name, (version, hashes) in sorted(locked.items()):
    if name in EXCLUDED:
        problems.append("%s is locked but excluded" % name)
    if name in bumps:
        if version != bumps[name]:
            problems.append("%s is locked at %s, python-bumps.json says %s" % (name, version, bumps[name]))
        continue
    p = poetry.get(name)
    if p is None:
        problems.append("%s is not in poetry.lock" % name)
    elif p["version"] != version:
        problems.append("%s is locked at %s, poetry.lock has %s" % (name, version, p["version"]))
    elif not hashes <= {f["hash"].split(":", 1)[1] for f in p["files"]}:
        problems.append("%s carries hashes poetry.lock does not record" % name)
for name in sorted(set(poetry) - set(locked) - EXCLUDED):
    problems.append("poetry.lock has %s, which is neither locked nor excluded" % name)
if problems:
    sys.exit("lock drift against the tag:\n" + "\n".join(problems))
print("lock: %d distributions match poetry.lock" % len(locked))
EOF

# --- build backends -------------------------------------------------------

uv venv "${BUILD_DIR}/build-venv" --python "${PYTHON_BIN}"
uv pip install --python "${BUILD_PY}" --require-hashes --no-deps --only-binary :all: -r "${BUILD_LOCK}"
"${BUILD_PY}" -c 'import Cython, cffi, maturin, pycparser, setuptools, wheel'

# --- sdists ---------------------------------------------------------------

for name in ${NATIVES}; do
  set -- "${SOURCE_DIR}/sdists/${name}"-*.tar.gz
  test "$#" -eq 1
  test -f "$1"
  version=$(sed -n "s/^${name}==\([^ ]*\) .*/\1/p" "${LOCK}")
  test -n "${version}"
  test "$(basename "$1")" = "${name}-${version}.tar.gz"
  sum=$(sha256sum "$1" | cut -d' ' -f1)
  sed -n "/^${name}==/,/^[a-z]/p" "${LOCK}" | grep "sha256:${sum}" > /dev/null
  mkdir -p "${BUILD_DIR}/src/${name}"
  tar -xzf "$1" -C "${BUILD_DIR}/src/${name}" --strip-components=1
  grep -qx "Version: ${version}" "${BUILD_DIR}/src/${name}/PKG-INFO"
done

# --- cryptography's crates ------------------------------------------------

crypto="${BUILD_DIR}/src/cryptography"
cargo fetch --locked --manifest-path "${crypto}/Cargo.toml"
cargo tree --locked --offline -e normal,no-proc-macro --target "${RUST_TARGET}" \
  --manifest-path "${crypto}/Cargo.toml" --prefix none --format '{p} {l}' \
  | sed -e 's/ (\*)$//' -e 's#/# OR #g' | grep -v -e ' (' -e '^$' | sort -u > "${BUILD_DIR}/crates-linked.txt"
grep -v '^#' "${SOURCE_DIR}/rust-crates-cryptography.txt" \
  | sed 's/^\([^ ]*\) \([^ ]*\) /\1 v\2 /' | sort -u > "${BUILD_DIR}/crates-expected.txt"
diff "${BUILD_DIR}/crates-expected.txt" "${BUILD_DIR}/crates-linked.txt"

while read -r name version _; do
  case "${name}" in '#'* | '') continue ;; esac
  set -- "${CARGO_HOME}"/registry/src/*/"${name}-${version}"
  test "$#" -eq 1
  test -d "$1"
  dest="${BUILD_DIR}/crate-licenses/${name}-${version}"
  install -d "${dest}"
  find "$1" -maxdepth 1 -type f \( -iname 'LICENSE*' -o -iname 'COPYING*' -o -iname 'NOTICE*' \) \
    -exec install -m 0644 {} "${dest}/" \;
  test -n "$(ls -A "${dest}")"
done < "${SOURCE_DIR}/rust-crates-cryptography.txt"

"${PYTHON_BIN}" - "${SOURCE_DIR}/rust-crates-cryptography.txt" "${BUILD_DIR}/crate-sboms/cryptography.cdx.json" << 'EOF'
import json
import sys

components = []
with open(sys.argv[1]) as f:
    for line in f:
        if not line.strip() or line.startswith("#"):
            continue
        name, version, expr = line.split(None, 2)
        components.append({"type": "library", "name": name, "version": version,
                           "purl": "pkg:cargo/%s@%s" % (name, version),
                           "licenses": [{"expression": expr.strip()}]})
bom = {"bomFormat": "CycloneDX", "specVersion": "1.5", "version": 1,
       "metadata": {"component": {"type": "library", "name": "cryptography-rust"}},
       "components": components}
with open(sys.argv[2], "w") as f:
    json.dump(bom, f, indent=1, sort_keys=True)
    f.write("\n")
EOF

# --- natives --------------------------------------------------------------

(
  export PATH="${BUILD_DIR}/build-venv/bin:${PATH}" CARGO_NET_OFFLINE=true UV_NO_CACHE=1
  export CFLAGS="-ffile-prefix-map=${BUILD_DIR}=." CXXFLAGS="-ffile-prefix-map=${BUILD_DIR}=."
  export RUSTFLAGS="--remap-path-prefix=${BUILD_DIR}=. --remap-path-prefix=${CARGO_HOME}=/cargo"
  export GRPC_SYSTEM_RE2_ABSL="${system_re2_absl}"
  bash "${SOURCE_DIR}/build-natives.sh" "${BUILD_PY}" "${BUILD_DIR}/src" "${BUILD_DIR}/natives" ${NATIVES}
)
: > "${BUILD_DIR}/natives.txt"
for name in ${NATIVES}; do
  sed -n "s/^\(${name}==[^ ]*\) .*/\1/p" "${LOCK}" >> "${BUILD_DIR}/natives.txt"
done
test "$(wc -l < "${BUILD_DIR}/natives.txt")" -eq "$(find "${BUILD_DIR}/natives" -name '*.whl' | wc -l)"

# --- venv -----------------------------------------------------------------

"${PYTHON_BIN}" - "${LOCK}" "${BUILD_DIR}/wheels.txt" ${NATIVES} << 'EOF'
import sys

src, out, *natives = sys.argv[1:]
keep, blocks = False, []
with open(src) as f:
    for line in f:
        if line.startswith("#"):
            continue
        if line[:1].isalnum():
            keep = line.split("==")[0] not in natives
        if keep:
            blocks.append(line)
with open(out, "w") as f:
    f.writelines(blocks)
EOF

uv venv "${APP}" --python "${PYTHON_BIN}"
uv pip install --python "${APP}/bin/python" --require-hashes --no-deps --only-binary :all: -r "${BUILD_DIR}/wheels.txt"
UV_NO_CACHE=1 uv pip install --python "${APP}/bin/python" --no-deps --no-index \
  --find-links "${BUILD_DIR}/natives" -r "${BUILD_DIR}/natives.txt"
test "$(uv pip list --python "${APP}/bin/python" --format freeze | wc -l)" -eq "$(grep -c '^[a-z]' "${LOCK}")"
uv pip check --python "${APP}/bin/python"

grep -qF 'open(os.path.join(os.path.dirname(__file__), "version.info"))' "${SRC}/vast_csi/configuration.py"
grep -qF 'open(os.path.join(os.path.dirname(__file__), "k8s_supported.txt"))' "${SRC}/vast_csi/__main__.py"
cp -a "${SRC}/vast_csi" "${SITE}/vast_csi"
test ! -e "${SITE}/vast_csi/version.info"
printf 'csi.vastdata.com v%s %s dhi\n' "${SEMVER_VERSION}" "${COMMIT_SHA}" > "${SITE}/vast_csi/version.info"
install -m 0644 "${SRC}/k8s_supported.txt" "${SITE}/vast_csi/k8s_supported.txt"

# --- trim -----------------------------------------------------------------

rm "${APP}/.gitignore" "${APP}/CACHEDIR.TAG"
if [ -e "${APP}/.lock" ]; then rm "${APP}/.lock"; fi
find "${APP}/bin" -maxdepth 1 -type f \( -name 'activate*' -o -name 'deactivate*' -o -name '*.bat' \) -print -delete
test -z "$(find "${APP}/bin" \( -name 'activate*' -o -name 'pip*' -o -name '*.bat' \))"
for gone in grpc_tools setuptools pkg_resources _distutils_hack wheel jaraco pip pytest _pytest coverage coolname dotenv; do
  if ls -d "${SITE}/${gone}" "${SITE}/${gone}"-*.dist-info > /dev/null 2>&1; then
    echo "the venv ships ${gone}" >&2
    exit 1
  fi
done
find "${SITE}" -name direct_url.json -path '*.dist-info/*' > "${BUILD_DIR}/direct-urls.txt"
while read -r f; do
  rm "${f}"
  sed -i '/direct_url\.json,/d' "$(dirname "${f}")/RECORD"
done < "${BUILD_DIR}/direct-urls.txt"
test -z "$(find "${SITE}" -name direct_url.json)"
for cdx in $(find "${SITE}" -path '*.dist-info/sboms/*.cyclonedx.json'); do
  dist=$(dirname "$(dirname "${cdx}")")
  rm "${cdx}"
  rmdir "${dist}/sboms"
  sed -i '/\/sboms\/[^,]*\.cyclonedx\.json,/d' "${dist}/RECORD"
done
# keyctl's GUI imports PySide6, which upstream's lock does not carry.
grep -q '^from PySide6' "${SITE}/keyctl/gui/main.py"
if grep -i '^pyside6==' "${LOCK}"; then
  exit 1
fi
rm -r "${APP}/bin/keyctlgui" "${SITE}/keyctl/gui"
sed -i -e '/^\.\.\/\.\.\/\.\.\/bin\/keyctlgui,/d' -e '/^keyctl\/gui\//d' "${SITE}"/keyctl-*.dist-info/RECORD
if grep -E '(bin/keyctlgui|keyctl/gui/),' "${SITE}"/keyctl-*.dist-info/RECORD; then
  exit 1
fi
find "${APP}" -type f -name '*.so*' -exec strip --strip-debug {} +

# --- checks ---------------------------------------------------------------

"${APP}/bin/python" -B "${SOURCE_DIR}/check-natives.py" "${SITE}"
"${APP}/bin/python" -B "${SOURCE_DIR}/check-inventory.py" trees "${SOURCE_DIR}/bundled-inventory.yaml" \
  "${BUILD_DIR}/src" "${GRPC_ROUTE}"
# keyctl runs `which keyctl` at import. Debian's which is an alternative that
# only debianutils' postinst creates, so the build root may lack it.
info_path="${PATH}"
if ! command -v which > /dev/null; then
  test -x /usr/bin/which.debianutils
  mkdir -p "${BUILD_DIR}/which"
  ln -s /usr/bin/which.debianutils "${BUILD_DIR}/which/which"
  info_path="${BUILD_DIR}/which:${PATH}"
fi
command -v keyctl
env PATH="${info_path}" "${APP}/bin/python" -B - << 'EOF'
import ssl

import cryptography
import dogpile.cache
import grpc
import IPython
import keyctl
import plumbum
import psutil
import requests
import structlog
import yaml
from cryptography.hazmat.backends.openssl.backend import backend
from google.protobuf.internal import api_implementation

assert api_implementation.Type() == "upb", api_implementation.Type()
assert yaml.__with_libyaml__, "pyyaml built without libyaml"
assert backend.openssl_version_text().split()[1] == ssl.OPENSSL_VERSION.split()[1], (
    backend.openssl_version_text(), ssl.OPENSSL_VERSION)
print("imports:", grpc.__version__, cryptography.__version__, backend.openssl_version_text())
EOF

work=$(mktemp -d)
(cd "${work}" && env PATH="${info_path}" "${APP}/bin/python" -B -m vast_csi info --output json) > "${BUILD_DIR}/info.json"
"${PYTHON_BIN}" - "${BUILD_DIR}/info.json" "${SEMVER_VERSION}" "${COMMIT_SHA}" "${SRC}/k8s_supported.txt" << 'EOF'
import json
import sys

info = json.load(open(sys.argv[1]))
want = {"name": "csi.vastdata.com", "version": "v" + sys.argv[2], "commit": sys.argv[3],
        "supported_k8s_versions": open(sys.argv[4]).read().split()}
assert info == want, (info, want)
print("info:", info)
EOF
rmdir "${work}"

find "${APP}" -depth -type d -name __pycache__ -exec rm -r {} +
test "$(readlink -f "${APP}/bin/python")" = "$(readlink -f "${PYTHON_BIN}")"
grep -qx "home = $(dirname "${PYTHON_BIN}")" "${APP}/pyvenv.cfg"
if grep -rlaF -e "${BUILD_DIR}/" "${APP}"; then
  echo "${BUILD_DIR} leaked into the venv" >&2
  exit 1
fi
# SOURCE_DIR is a short generic path (/src) that third-party data files
# contain, so it is looked for only where an install would record it.
for leak in "${SOURCE_DIR}" "${TARGET_DIR}"; do
  abs="(^|[^A-Za-z0-9_./-]|file://)${leak}/"
  if grep -laE -e "${abs}" "${APP}"/bin/* "${APP}/pyvenv.cfg" "${SITE}/vast_csi/version.info"; then
    echo "${leak} leaked into a venv script" >&2
    exit 1
  fi
  if grep -rlE --include='*.pth' --include=RECORD --include=direct_url.json -e "${abs}" "${APP}"; then
    echo "${leak} leaked into venv metadata" >&2
    exit 1
  fi
done

for so in $(find "${SITE}" -name '*.so'); do
  readelf -d "${so}" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p'
done | sort -u > "${BUILD_DIR}/needed.txt"
while read -r soname; do
  set -- /lib/"${soname}" /usr/lib/"${soname}" /lib/*-linux-*/"${soname}" /usr/lib/*-linux-*/"${soname}"
  lib=""
  for candidate in "$@"; do
    if [ -e "${candidate}" ]; then lib="${candidate}"; break; fi
  done
  test -n "${lib}"
  if command -v dpkg > /dev/null; then
    owner=$(dpkg -S "${lib}" 2> /dev/null || dpkg -S "$(readlink -f "${lib}")")
  else
    owner=$(apk info --who-owns "$(readlink -f "${lib}")")
  fi
  echo "needed: ${soname} ${owner}"
done < "${BUILD_DIR}/needed.txt"

# --- stage ----------------------------------------------------------------

mkdir -p "${TARGET_DIR}/usr/lib"
cp -a "${APP}" "${TARGET_DIR}${APP}"
install -D -m 0644 "${SRC}/LICENSE" "${DOC}/LICENSE"
install -D -m 0644 "${SRC}/NOTICE.txt" "${DOC}/NOTICE.txt"
(cd "${SOURCE_DIR}/notices" && find . -type f | sed 's|^\./||') | while read -r f; do
  install -D -m 0644 "${SOURCE_DIR}/notices/${f}" "${LIC}/${f}"
done
cp -a "${BUILD_DIR}/crate-licenses" "${LIC}/cargo"
