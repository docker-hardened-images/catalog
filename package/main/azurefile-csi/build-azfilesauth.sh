#!/bin/bash
# azfilesauth staging, shared by the debian-13 and alpine-3.24 leaves.
# Builds libazfilesauth and its two scripts from the pinned AzFilesAuthenticator
# commit, and a Python venv at its final path holding the hashed runtime lock
# plus cffi, cryptography and pyyaml wheels built here from verified sdists.
# Expects (exported by the definition pipeline):
#   SOURCE_DIR            - work dir; holds azfilesauth/, sdists/, the locks and
#                           rust-crates-cryptography.txt
#   TARGET_DIR            - package root
#   PYTHON_BIN            - interpreter path (/usr/bin/python3.13)
#   PKG                   - package name (azurefile-csi-<line>-azfilesauth)
#   AZFILESAUTH_VERSION   - AC_INIT version of the pinned commit
#   CFFI_VERSION, CRYPTOGRAPHY_VERSION, PYYAML_VERSION
#   RUST_TARGET           - rust target triple of this platform
set -eux -o pipefail

: "${SOURCE_DIR:?}" "${TARGET_DIR:?}" "${PYTHON_BIN:?}" "${PKG:?}"
: "${AZFILESAUTH_VERSION:?}" "${CFFI_VERSION:?}" "${CRYPTOGRAPHY_VERSION:?}" "${PYYAML_VERSION:?}"
: "${RUST_TARGET:?}"

PY_MINOR=$("${PYTHON_BIN}" -c 'import sys; print(f"{sys.version_info[0]}.{sys.version_info[1]}")')
APP=/usr/lib/azurefile-csi/azfilesauth
VENV="${TARGET_DIR}${APP}"
SITE="${APP}/lib/python${PY_MINOR}/site-packages"
LIC="${TARGET_DIR}/usr/share/licenses/${PKG}"
SRC="${SOURCE_DIR}/azfilesauth"
WORK=/tmp/azfilesauth-build
BUILD_VENV="${WORK}/build-venv"
WHEELS="${WORK}/wheels"
export CARGO_HOME="${CARGO_HOME:-/root/.cargo}"
export UV_PYTHON_DOWNLOADS=never
export UV_LINK_MODE=copy
mkdir -p "${WORK}/sdists" "${WHEELS}"

# --- libazfilesauth and scripts -------------------------------------------

grep -qF "AC_INIT([azfilesauth],[${AZFILESAUTH_VERSION}]" "${SRC}/configure.ac"
# HTTPS-only request path, no redirects, no negotiated auth, no netrc.
grep -qF 'resource_uri.substr(0, 8) != "https://"' "${SRC}/src/azfilesauth.cpp"
if grep -nE 'CURLOPT_(FOLLOWLOCATION|HTTPAUTH|NETRC)' "${SRC}/src/azfilesauth.cpp"; then
  echo "libazfilesauth sets a curl option outside the HTTPS-only contract" >&2
  exit 1
fi

cd "${SRC}"
mkdir -p m4
autoreconf -fi
./configure \
  --prefix=/usr \
  --libdir=/usr/lib \
  --disable-static \
  PYTHON="${PYTHON_BIN}" \
  PYTHON_SITE_PKG="${SITE}"
make -j"$(nproc)"
make check
# The venv exists first: make install puts the azfilesauth module into its
# site-packages.
uv venv --python "${PYTHON_BIN}" "${VENV}"
make install DESTDIR="${TARGET_DIR}"
grep -qF "#define AZFILESAUTH_VERSION \"${AZFILESAUTH_VERSION}\"" include/azfilesauthversion.h

lib="${TARGET_DIR}/usr/lib/libazfilesauth.so.0.0.0"
test -f "${lib}"
test "$(readlink "${TARGET_DIR}/usr/lib/libazfilesauth.so.0")" = libazfilesauth.so.0.0.0
test "$(readlink "${TARGET_DIR}/usr/lib/libazfilesauth.so")" = libazfilesauth.so.0.0.0
readelf -d "${lib}" > "${WORK}/libazfilesauth-dynamic.txt"
grep -q 'NEEDED.*\[libcurl\.so\.4\]' "${WORK}/libazfilesauth-dynamic.txt"
grep -q 'NEEDED.*\[libkrb5\.so\.3\]' "${WORK}/libazfilesauth-dynamic.txt"
grep -q 'NEEDED.*\[libyaml-0\.so\.2\]' "${WORK}/libazfilesauth-dynamic.txt"
if grep -E 'RPATH|RUNPATH' "${WORK}/libazfilesauth-dynamic.txt"; then
  echo "libazfilesauth carries a run path" >&2
  exit 1
fi

# Kerberos import allowlist: context and ccache handling, principal helpers
# and keyless KRB-CRED decoding only. Any crypto, ticket-request or GSS entry
# point fails the build, and so does any import outside the list.
nm -D --undefined-only "${lib}" | awk '{print $NF}' | sed 's/@.*//' \
  | grep -E '^(krb5_|gss_)' | sort -u > "${WORK}/krb5-imports.txt"
test -s "${WORK}/krb5-imports.txt"
if grep -E '^(krb5_c_|krb5_k_|krb5_get_init_creds|krb5_mk_req|krb5_rd_req|krb5_mk_priv|krb5_rd_priv|krb5_mk_safe|krb5_rd_safe|gss_)' "${WORK}/krb5-imports.txt"; then
  echo "libazfilesauth imports Kerberos cryptography; revisit the FIPS scope" >&2
  exit 1
fi
allowed='^krb5_(init_context|free_context|auth_con_init|auth_con_free|rd_cred|cc_resolve|cc_initialize|cc_store_cred|cc_get_principal|cc_get_name|cc_start_seq_get|cc_next_cred|cc_end_seq_get|cc_remove_cred|cc_close|parse_name|unparse_name|principal_compare|free_principal|free_unparsed_name|free_creds|free_cred_contents|get_error_message|free_error_message)$'
if grep -vE "${allowed}" "${WORK}/krb5-imports.txt"; then
  echo "libazfilesauth imports a Kerberos function outside the reviewed list" >&2
  exit 1
fi

for s in azfilesauthmanager azfilesrefresh; do
  f="${TARGET_DIR}/usr/bin/${s}"
  head -n 1 "${f}" | grep -qx '#!/usr/bin/env python3'
  sed -i "1s|^#!/usr/bin/env python3\$|#!${APP}/bin/python3|" "${f}"
  head -n 1 "${f}" | grep -qx "#!${APP}/bin/python3"
done
grep -qF "sys.path.insert(0, \"${SITE}\")" "${TARGET_DIR}/usr/bin/azfilesrefresh"
test -f "${VENV}/lib/python${PY_MINOR}/site-packages/azfilesauth/azfilesauthmanager.py"
grep -qx 'from .azfilesauthmanager import \*' "${VENV}/lib/python${PY_MINOR}/site-packages/azfilesauth/__init__.py"
test "$(stat -c %a "${TARGET_DIR}/etc/azfilesauth/config.yaml")" = 600

# Build-only artifacts and the systemd unit are not shipped.
rm "${TARGET_DIR}/usr/lib/libazfilesauth.la"
rm "${TARGET_DIR}/usr/include/azfilesauth.h" "${TARGET_DIR}/usr/include/azfilesauthversion.h"
rmdir "${TARGET_DIR}/usr/include"
rm "${TARGET_DIR}/etc/systemd/system/azfilesrefresh.service"
rmdir "${TARGET_DIR}/etc/systemd/system" "${TARGET_DIR}/etc/systemd"

install -D -m 0644 "${SRC}/LICENSE" "${LIC}/AzFilesAuthenticator/LICENSE"
cmp "${SRC}/LICENSE" "${LIC}/AzFilesAuthenticator/LICENSE"
grep -q 'MIT License' "${LIC}/AzFilesAuthenticator/LICENSE"

# --- native wheels ---------------------------------------------------------

lock="${SOURCE_DIR}/requirements-azfilesauth.txt"
grep -q "^#   cffi==${CFFI_VERSION} " "${lock}"
grep -q "^#   cryptography==${CRYPTOGRAPHY_VERSION} " "${lock}"
grep -q "^#   pyyaml==${PYYAML_VERSION} " "${lock}"

uv venv --python "${PYTHON_BIN}" "${BUILD_VENV}"
uv pip install --python "${BUILD_VENV}/bin/python" --require-hashes --no-deps \
  -r "${SOURCE_DIR}/requirements-azfilesauth-build.txt"

for sd in cffi-${CFFI_VERSION} cryptography-${CRYPTOGRAPHY_VERSION} pyyaml-${PYYAML_VERSION}; do
  tar -xzf "${SOURCE_DIR}/sdists/${sd}.tar.gz" -C "${WORK}/sdists"
  test -d "${WORK}/sdists/${sd}"
done
crypto="${WORK}/sdists/cryptography-${CRYPTOGRAPHY_VERSION}"

# Cargo checks every crate against the sdist's Cargo.lock; the wheel build
# below then runs offline and frozen.
cargo fetch --locked --manifest-path "${crypto}/Cargo.toml"
cargo tree --locked --offline -e normal,no-proc-macro --target "${RUST_TARGET}" \
  --manifest-path "${crypto}/Cargo.toml" --prefix none --format '{p}' \
  | sed 's/ (\*)$//' | grep -v -e ' (/' -e '^$' | sort -u > "${WORK}/crates-linked.txt"
grep -v '^#' "${SOURCE_DIR}/rust-crates-cryptography.txt" | awk '{print $1" v"$2}' | sort -u > "${WORK}/crates-expected.txt"
diff "${WORK}/crates-expected.txt" "${WORK}/crates-linked.txt"

while read -r name version _; do
  case "${name}" in '#'*|'') continue ;; esac
  set -- "${CARGO_HOME}"/registry/src/*/"${name}-${version}"
  test "$#" -eq 1
  test -d "$1"
  dest="${LIC}/cargo/${name}-${version}"
  install -d "${dest}"
  find "$1" -maxdepth 1 -type f \( -iname 'LICENSE*' -o -iname 'COPYING*' -o -iname 'NOTICE*' \) \
    -exec install -m 0644 {} "${dest}/" \;
  test -n "$(ls -A "${dest}")"
done < "${SOURCE_DIR}/rust-crates-cryptography.txt"

uv build --wheel --no-build-isolation --python "${BUILD_VENV}/bin/python" \
  --out-dir "${WHEELS}" "${WORK}/sdists/cffi-${CFFI_VERSION}"
# The header supplies the libyaml getter PyYAML expects; see its comment.
grep -q '^yaml_set_max_nest_level(int max);' /usr/include/yaml.h
pyyaml_cflags="${CFLAGS:-}"
if grep -q '^#define LIBYAML_FEATURE_NEST_DEPTH_CONTROL' /usr/include/yaml.h; then
  echo "libyaml provides the nest depth API; pyyaml-libyaml-compat.h is not needed"
else
  pyyaml_cflags="${pyyaml_cflags} -include ${SOURCE_DIR}/pyyaml-libyaml-compat.h"
fi
CFLAGS="${pyyaml_cflags}" PYYAML_FORCE_LIBYAML=1 \
  uv build --wheel --no-build-isolation --python "${BUILD_VENV}/bin/python" \
  --out-dir "${WHEELS}" "${WORK}/sdists/pyyaml-${PYYAML_VERSION}"
OPENSSL_NO_VENDOR=1 OPENSSL_STATIC=0 CARGO_NET_OFFLINE=true MATURIN_PEP517_ARGS=--frozen \
  uv build --wheel --no-build-isolation --python "${BUILD_VENV}/bin/python" \
  --out-dir "${WHEELS}" "${crypto}"
test "$(find "${WHEELS}" -name '*.whl' | wc -l)" -eq 3

# --- runtime venv ----------------------------------------------------------

uv pip install --python "${VENV}/bin/python" --require-hashes --no-deps --only-binary :all: -r "${lock}"
uv pip install --python "${VENV}/bin/python" --no-deps --no-index "${WHEELS}"/*.whl
uv pip check --python "${VENV}/bin/python"
# Upstream's own requirements must be satisfied by what is installed, with no
# index to fall back on.
uv pip install --python "${VENV}/bin/python" --dry-run --offline -r "${SRC}/requirements.txt" 2>&1 \
  | tee "${WORK}/drift.txt"
if grep -E '^(Would install|Would uninstall| \+ | - )' "${WORK}/drift.txt"; then
  echo "requirements-azfilesauth.txt no longer satisfies upstream requirements.txt" >&2
  exit 1
fi
test "$(uv pip list --python "${VENV}/bin/python" --format freeze | wc -l)" -eq 15

"${VENV}/bin/python" - <<EOF
import yaml, cffi, msal, requests
import azure.identity, azure.core
from cryptography.hazmat.bindings._rust import openssl
assert yaml.__with_libyaml__, "pyyaml built without libyaml"
assert cffi.__version__ == "${CFFI_VERSION}"
import cryptography
assert cryptography.__version__ == "${CRYPTOGRAPHY_VERSION}"
assert yaml.__version__ == "${PYYAML_VERSION}"
# The C loader reads and enforces libyaml's CVE-2026-44842 nesting limit.
import yaml._yaml
assert yaml._yaml._get_max_nest_level() == 1000, yaml._yaml._get_max_nest_level()
yaml._yaml._set_max_nest_level(5)
try:
    yaml.load("[" * 10 + "]" * 10, Loader=yaml.CSafeLoader)
except yaml.YAMLError as e:
    assert "nest" in str(e), e
else:
    raise AssertionError("CSafeLoader accepted nesting past the limit")
yaml._yaml._set_max_nest_level(1000)
EOF

purelib="${VENV}/lib/python${PY_MINOR}/site-packages"
so_rust=$(find "${purelib}/cryptography/hazmat/bindings" -name '_rust*.so')
so_cffi=$(find "${purelib}" -maxdepth 1 -name '_cffi_backend*.so')
so_yaml=$(find "${purelib}/yaml" -name '_yaml*.so')
test -n "${so_rust}"
test -n "${so_cffi}"
test -n "${so_yaml}"
readelf -d "${so_rust}" > "${WORK}/rust-dynamic.txt"
grep -q 'NEEDED.*\[libssl\.so\.3\]' "${WORK}/rust-dynamic.txt"
grep -q 'NEEDED.*\[libcrypto\.so\.3\]' "${WORK}/rust-dynamic.txt"
readelf -d "${so_cffi}" > "${WORK}/cffi-dynamic.txt"
grep -q 'NEEDED.*\[libffi\.so\.' "${WORK}/cffi-dynamic.txt"
readelf -d "${so_yaml}" > "${WORK}/yaml-dynamic.txt"
grep -q 'NEEDED.*\[libyaml-0\.so\.2\]' "${WORK}/yaml-dynamic.txt"

# Wheel license files ship unchanged in each dist-info.
dist() {
  local d
  d=$(find "${purelib}" -maxdepth 1 -type d -iname "$1-*.dist-info")
  test "$(printf '%s\n' "${d}" | grep -c .)" -eq 1
  echo "${d}"
}
for f in LICENSE LICENSE.APACHE LICENSE.BSD; do
  cmp "${crypto}/${f}" "$(dist cryptography)/licenses/${f}"
done
cmp "${WORK}/sdists/cffi-${CFFI_VERSION}/LICENSE" "$(dist cffi)/licenses/LICENSE"
cmp "${WORK}/sdists/pyyaml-${PYYAML_VERSION}/LICENSE" "$(dist pyyaml)/licenses/LICENSE"
test -s "$(dist requests)/licenses/NOTICE"
grep -q 'PYTHON SOFTWARE FOUNDATION LICENSE' "$(dist typing_extensions)/licenses/LICENSE"

# Local wheel installs record their build path; nothing else should.
find "${purelib}" -name direct_url.json -path '*.dist-info/*' -exec grep -l "${WHEELS}" {} + > "${WORK}/direct-urls.txt"
test "$(wc -l < "${WORK}/direct-urls.txt")" -eq 3
while read -r f; do
  rm "${f}"
  sed -i '/direct_url\.json/d' "$(dirname "${f}")/RECORD"
done < "${WORK}/direct-urls.txt"
# maturin's CycloneDX document records the build tree; the linked crates are
# declared with spdx@v1 instead.
cdx="$(dist cryptography)/sboms/cryptography-rust.cyclonedx.json"
grep -qF "${WORK}" "${cdx}"
rm "${cdx}"
rmdir "$(dist cryptography)/sboms"
sed -i '/\/sboms\/cryptography-rust\.cyclonedx\.json,/d' "$(dist cryptography)/RECORD"
if grep -q '/sboms/' "$(dist cryptography)/RECORD"; then
  echo "cryptography RECORD still lists an SBOM file" >&2
  exit 1
fi

find "${VENV}" -depth -type d -name __pycache__ -exec rm -r {} +
rm "${VENV}/.lock"

for f in "${VENV}/bin"/* "${VENV}/pyvenv.cfg"; do
  [ -f "$f" ] || continue
  [ -L "$f" ] && continue
  sed -i "s|${VENV}|${APP}|g" "$f"
done
if grep -rlF "${VENV}" "${VENV}" "${TARGET_DIR}/usr/bin"; then
  echo "staging path leaked into the venv" >&2
  exit 1
fi
if grep -rlF --exclude='*.so' "${WORK}" "${VENV}"; then
  echo "build path leaked into the venv" >&2
  exit 1
fi
for so in $(find "${VENV}" -name '*.so'); do
  if readelf -d "${so}" | grep -E 'RPATH|RUNPATH'; then
    echo "${so} carries a run path" >&2
    exit 1
  fi
done
test "$(readlink -f "${VENV}/bin/python3")" = "$(readlink -f "${PYTHON_BIN}")"
grep -qx "home = $(dirname "${PYTHON_BIN}")" "${VENV}/pyvenv.cfg"
