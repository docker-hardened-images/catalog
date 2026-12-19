#!/bin/bash
# Build the models web app venv at the path it will have once installed. The
# native extensions are compiled here against the distro's libraries instead
# of installing wheels that carry static or vendored copies.
# ${...} is not expanded here, so the definition must export:
#   SOURCE_DIR  - work dir with the checkout, sdists, lock and build constraints
#   TARGET_DIR  - package root
#   PYTHON_BIN  - interpreter path, e.g. /usr/bin/python3.12
set -eux -o pipefail

: "${SOURCE_DIR:?SOURCE_DIR is required}"
: "${TARGET_DIR:?TARGET_DIR is required}"
: "${PYTHON_BIN:?PYTHON_BIN is required}"

BACKEND="${SOURCE_DIR}/models-web-app/common/backend"
VENV="${TARGET_DIR}/usr/lib/kserve-models-web-app/venv"

export UV_PYTHON_DOWNLOADS=never
export UV_LINK_MODE=copy

# cryptography: link the system OpenSSL, and refuse any crate resolution that
# differs from the sdist's Cargo.lock. The crate sources land in CARGO_HOME,
# where the crate linkage and notices steps read them.
export OPENSSL_NO_VENDOR=1
export OPENSSL_STATIC=0
export MATURIN_PEP517_ARGS=--locked
export CARGO_HOME="${SOURCE_DIR}/cargo-home"
# rustc embeds crate source paths in panic locations; without this the .so
# names this build's CARGO_HOME.
export RUSTFLAGS="--remap-path-prefix=${CARGO_HOME}=/cargo"
# PyYAML: fail instead of silently building the pure-Python fallback.
export PYYAML_FORCE_LIBYAML=1
# gevent: link the system libev, libuv and c-ares instead of embedding them.
export GEVENTSETUP_EMBED=0
# The interpreter's sysconfig CFLAGS carry -g, so every C extension would ship
# DWARF naming uv's random build directory. -g0 comes last and wins. With
# --no-cache, uv builds under TMPDIR; a fixed one lets the leak check name it.
export CFLAGS="-g0"
export CXXFLAGS="-g0"
export TMPDIR="${SOURCE_DIR}/uv-tmp"
mkdir -p "${TMPDIR}"

uv venv "${VENV}" --python "${PYTHON_BIN}"

uv pip install --python "${VENV}/bin/python" --no-cache \
  --no-deps --require-hashes \
  --build-constraints "${SOURCE_DIR}/build-constraints.txt" \
  --no-binary cryptography,cffi,pyyaml,gevent,greenlet \
  -r "${SOURCE_DIR}/requirements-lock.txt" 2>&1 | tee "${SOURCE_DIR}/uv-install.log"

# verify build constraints only read the sdists staged under sdist/, so any
# other distribution built from source here has unchecked build requirements.
normalize() {
  awk -F'==' '{ n = tolower($1); gsub(/[-_.]+/, "-", n); print n "==" $2 }'
}
grep -oE '^ *Building [A-Za-z0-9._-]+==[^ ]+' "${SOURCE_DIR}/uv-install.log" \
  | awk '{ print $2 }' | normalize | sort -u > "${SOURCE_DIR}/built-from-sdist.txt"
grep -qx 'cryptography==.*' "${SOURCE_DIR}/built-from-sdist.txt"
for f in "${SOURCE_DIR}"/sdist/*.tar.gz; do
  b="$(basename "$f" .tar.gz)"
  echo "${b%-*}==${b##*-}"
done | normalize | sort -u > "${SOURCE_DIR}/pinned-sdists.txt"
unchecked=$(comm -23 "${SOURCE_DIR}/built-from-sdist.txt" "${SOURCE_DIR}/pinned-sdists.txt")
if [ -n "${unchecked}" ]; then
  echo "built from source without a pinned sdist under sdist/: ${unchecked}" >&2
  exit 1
fi

# The common backend is a directory in the checkout, so there is no hash to
# require. Install it once so uv checks its Requires-Dist against what the
# lock installed.
uv pip install --python "${VENV}/bin/python" --no-cache --no-deps \
  --build-constraints "${SOURCE_DIR}/build-constraints.txt" "${BACKEND}"
uv pip check --python "${VENV}/bin/python"
test -x "${VENV}/bin/gunicorn"

site="$("${VENV}/bin/python" -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])')"
test -d "${site}"

# The installed distribution would be named `kubeflow`, and every metadata
# scanner reports a dist-info as pkg:pypi/<name>@<version>; PyPI's kubeflow is
# kubeflow/sdk, with no 1.2. Keep the installed package as application source
# for stage app, and drop the distribution. The version patch replaced the
# code's only importlib.metadata read with setup.py's version.
backend_version=$(sed -n 's/^ *version="\([^"]*\)",$/\1/p' "${BACKEND}/setup.py")
test -n "${backend_version}"
test -f "${site}/kubeflow/kubeflow/crud_backend/metrics.py"
if grep -rqF importlib "${site}/kubeflow"; then
  echo "the common backend still reads package metadata" >&2
  exit 1
fi
mkdir "${SOURCE_DIR}/common-backend"
cp -a "${site}/kubeflow" "${SOURCE_DIR}/common-backend/kubeflow"
uv pip uninstall --python "${VENV}/bin/python" kubeflow
if find "${site}" -maxdepth 1 -iname 'kubeflow*' | grep .; then
  echo "the kubeflow distribution left files in the venv" >&2
  exit 1
fi
uv pip check --python "${VENV}/bin/python"
"${VENV}/bin/python" -B -c 'import importlib.metadata as m, sys
try:
    m.version("kubeflow")
except m.PackageNotFoundError:
    pass
else:
    sys.exit("a kubeflow distribution is installed")'
# Importing crud_backend loads a kubeconfig, so read the function instead.
"${VENV}/bin/python" -B -c 'import ast, sys
tree = ast.parse(open(sys.argv[1]).read())
fn = next(n for n in tree.body if isinstance(n, ast.FunctionDef) and n.name == "_get_backend_version")
ret = [n for n in fn.body if isinstance(n, ast.Return)]
assert len(ret) == 1 and isinstance(ret[0].value, ast.Constant), ast.dump(fn)
assert ret[0].value.value == sys.argv[2], (ret[0].value.value, sys.argv[2])' \
  "${SOURCE_DIR}/common-backend/kubeflow/kubeflow/crud_backend/metrics.py" "${backend_version}"

# auditwheel's vendored-library directories mean a wheel slipped past
# --no-binary.
libs=$(find "${site}" -maxdepth 1 -type d -name '*.libs')
if [ -n "${libs}" ]; then
  echo "vendored shared libraries in the venv: ${libs}" >&2
  exit 1
fi

# A static copy of a library leaves no *.libs directory, so check that each
# source-built extension NEEDs the distro library it was meant to link.
needs() {
  so=$(find "${site}" -path "$1" | head -n 1)
  if [ -z "${so}" ]; then
    echo "no extension module matches $1" >&2
    exit 1
  fi
  readelf -d "${so}" > "${SOURCE_DIR}/needed.txt"
  if ! grep -qF "Shared library: [$2" "${SOURCE_DIR}/needed.txt"; then
    cat "${SOURCE_DIR}/needed.txt" >&2
    echo "${so} does not NEED $2" >&2
    exit 1
  fi
}
needs '*/cryptography/hazmat/bindings/_rust*.so' libssl.so.3
needs '*/cryptography/hazmat/bindings/_rust*.so' libcrypto.so.3
needs '*/_cffi_backend*.so' libffi.so
needs '*/gevent/libev/corecext*.so' libev.so
needs '*/gevent/libuv/_corecffi*.so' libuv.so
needs '*/gevent/resolver/cares*.so' libcares.so.2
needs '*/yaml/_yaml*.so' libyaml

# greenlet ships compiled test extensions under greenlet/tests.
find "${VENV}" \( -type d -a \( -name __pycache__ -o -name tests -o -name testing \) \) -prune -exec rm -rf {} +

# activate* sets VIRTUAL_ENV to ${TARGET_DIR}/... and .lock is uv's handle on
# the venv. A direct_url.json would record a checkout path.
rm "${VENV}"/bin/activate* "${VENV}"/bin/deactivate.bat "${VENV}"/bin/pydoc.bat
rm "${VENV}/.lock"
if find "${site}" -maxdepth 2 -path '*.dist-info/direct_url.json' | grep .; then
  echo "direct_url.json left in the venv" >&2
  exit 1
fi

# maturin's CycloneDX document lists every Cargo.lock crate, build-only ones
# included, under uv's build directory. The cargo SPDX document in
# /opt/docker/sbom is the inventory of what links.
CRYPTO="${site}/cryptography-$(sed -n 's/^cryptography==\([^ ]*\).*/\1/p' "${SOURCE_DIR}/requirements-lock.txt").dist-info"
test -d "${CRYPTO}"
rm "${CRYPTO}/sboms/cryptography-rust.cyclonedx.json"
rmdir "${CRYPTO}/sboms"
sed -i '\|^cryptography-[^/]*\.dist-info/sboms/|d' "${CRYPTO}/RECORD"
if grep -qF '/sboms/' "${CRYPTO}/RECORD" || find "${site}" -maxdepth 2 -path '*.dist-info/sboms' | grep -q .; then
  echo "embedded dist-info SBOM left in the venv" >&2
  exit 1
fi

# Console scripts start with #!${TARGET_DIR}/usr/lib/.../python. Strip the
# staging prefix so the shebang is the installed venv python.
for f in "${VENV}/bin"/*; do
  [ -f "$f" ] || continue
  [ -L "$f" ] && continue
  read -r line < "$f" || true
  case "$line" in
    "#!${TARGET_DIR}"*) sed -i "1s|#!${TARGET_DIR}|#!|" "$f" ;;
  esac
done
head -n1 "${VENV}/bin/gunicorn" | grep -qxF '#!/usr/lib/kserve-models-web-app/venv/bin/python'

# Anything still naming the staging venv, the checkout or the crate cache
# would point at paths that do not exist once installed.
leaks=$(grep -rlF -e "${VENV}" -e "${SOURCE_DIR}/models-web-app" -e "${CARGO_HOME}" "${VENV}" || true)
if [ -n "${leaks}" ]; then
  echo "build-time path still present in:" >&2
  echo "${leaks}" >&2
  exit 1
fi
tmp_leaks=$(grep -rlF -e "${TMPDIR}" -e "sdists-v" "${VENV}" || true)
if [ -n "${tmp_leaks}" ]; then
  echo "uv build directory still named in:" >&2
  echo "${tmp_leaks}" >&2
  exit 1
fi
