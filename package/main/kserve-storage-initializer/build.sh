#!/bin/bash
# Builds the storage initializer's venv at its installed path from upstream's uv.lock.
# ${...} is not expanded here, so the definition exports:
#   SOURCE_DIR            - work dir with kserve/, the hashed requirement files, and hf-transfer and hf-xet as an
#                           archive and unpacked
#   TARGET_DIR            - package root
#   PYTHON_BIN            - interpreter path
#   KERBEROS_REQUIREMENTS - kerberos.txt, or empty on the FIPS leaves
#   CRC32C_PREFIX         - static libcrc32c, Alpine leaves only
set -eux -o pipefail

: "${SOURCE_DIR:?SOURCE_DIR is required}"
: "${TARGET_DIR:?TARGET_DIR is required}"
: "${PYTHON_BIN:?PYTHON_BIN is required}"

PROJECT="${SOURCE_DIR}/kserve/python/storage"
APP=/usr/lib/kserve-storage-initializer/storage-initializer-env
VENV="${TARGET_DIR}${APP}"

export UV_PYTHON_DOWNLOADS=never
export UV_LINK_MODE=copy
export UV_CACHE_DIR="${SOURCE_DIR}/uv-cache"
export CARGO_HOME="${SOURCE_DIR}/cargo-home"
# Without the remap, panic messages name the build directory.
export RUSTFLAGS="--remap-path-prefix=${SOURCE_DIR}=/build"
# openssl-sys links the system OpenSSL instead of compiling its own copy.
export OPENSSL_NO_VENDOR=1
export CFLAGS="-g0"

# hdfs.in and kerberos.in are copies of the last install line of upstream's Dockerfile.
upstream_pins=$(sed -n '/^RUN uv pip install --no-cache \\$/,/[^\\]$/p' \
  "${SOURCE_DIR}/kserve/python/storage-initializer.Dockerfile" | sed '1d; s/[[:space:]\\]//g' | sort)
our_pins=$(cat "${SOURCE_DIR}/hdfs.in" "${SOURCE_DIR}/kerberos.in" | sort)
if [ "${upstream_pins}" != "${our_pins}" ]; then
  echo "hdfs.in and kerberos.in differ from upstream's Dockerfile: ${upstream_pins}" >&2
  exit 1
fi

for name in hf-transfer hf-xet; do
  lock_hash=$(awk -v name="${name}" '$0 == "name = \"" name "\"" { f = 1; next } f && /^sdist = / { print; exit }' \
    "${PROJECT}/uv.lock" | sed -E 's/.*hash = "sha256:([0-9a-f]+)".*/\1/')
  if [ "$(sha256sum "${SOURCE_DIR}/${name}.tar.gz" | cut -d' ' -f1)" != "${lock_hash}" ]; then
    echo "the ${name} sdist is not the one uv.lock names" >&2
    exit 1
  fi
done

source_built=(--no-binary cryptography)
if [ -n "${CRC32C_PREFIX:-}" ]; then
  # google-crc32c has no Alpine wheel. The first variable makes its build fail instead of falling back to pure
  # Python. libcrc32c is C++ and the extension is linked by the C driver, so libstdc++ is named.
  export CRC32C_PURE_PYTHON=0
  export CFLAGS="${CFLAGS} -I${CRC32C_PREFIX}/include"
  export LDFLAGS="-L${CRC32C_PREFIX}/lib -Wl,--no-as-needed -lstdc++ -Wl,--as-needed"
  source_built+=(--no-binary google-crc32c)
fi

requirements=(-r "${SOURCE_DIR}/storage.txt" -r "${SOURCE_DIR}/hdfs.txt")
if [ -n "${KERBEROS_REQUIREMENTS:-}" ]; then
  requirements+=(-r "${SOURCE_DIR}/${KERBEROS_REQUIREMENTS}")
fi

uv venv "${VENV}" --python "${PYTHON_BIN}"
# uv sync takes no hashed build constraints, so the lock is exported and installed with uv pip.
uv export --quiet --project "${PROJECT}" --frozen --no-dev --extra confidential \
  --no-emit-project --no-emit-package hf-transfer --no-emit-package hf-xet --output-file "${SOURCE_DIR}/storage.txt"
install=(uv pip install --python "${VENV}/bin/python" --no-deps
  --require-build-hashes --build-constraints "${SOURCE_DIR}/build-constraints.txt")
MATURIN_PEP517_ARGS="--locked" "${install[@]}" --require-hashes "${source_built[@]}" "${requirements[@]}"
MATURIN_PEP517_ARGS="--locked" "${install[@]}" "${SOURCE_DIR}/hf-transfer"

# The patch drops rustls from hf-xet, so cargo takes its crates out of the lock file. Nothing may be added to it.
xet_lock="${SOURCE_DIR}/hf-xet/hf_xet/Cargo.lock"
cp "${xet_lock}" "${SOURCE_DIR}/hf-xet.lock"
cargo update --workspace --manifest-path "${SOURCE_DIR}/hf-xet/hf_xet/Cargo.toml"
if grep '^checksum' "${xet_lock}" | grep -vxFf "${SOURCE_DIR}/hf-xet.lock"; then
  echo "the crates above are not in hf-xet's own lock file" >&2
  exit 1
fi
MATURIN_PEP517_ARGS="--locked --features native-tls" "${install[@]}" "${SOURCE_DIR}/hf-xet"

"${install[@]}" "${PROJECT}"
uv pip check --python "${VENV}/bin/python"

# The crates linked into each Rust extension. The cargo SBOM is filtered to this list.
host=$(rustc -vV | sed -n 's/^host: //p')
linked_crates() {
  name="$1" dir="$2" manifest="$3"
  shift 3
  install -D -m 0644 "$(dirname "$(cd "${dir}" && cargo locate-project --workspace --message-format plain \
    --manifest-path "${manifest}")")/Cargo.lock" "${SOURCE_DIR}/cargo-sbom/${name}/Cargo.lock"
  cargo tree --locked --offline -e normal,no-proc-macro --prefix none --format '{p}' \
    --target "${host}" --manifest-path "${dir}/${manifest}" "$@" \
    | awk '{ sub(/^v/, "", $2); print $1, $2 }' | sort -u >> "${SOURCE_DIR}/cargo-sbom/crates.txt"
}
mkdir -p "${SOURCE_DIR}/cargo-sbom"
cryptography=$(dirname "$(find "${UV_CACHE_DIR}" -path "*/pypi/cryptography/*/src/PKG-INFO" | head -n 1)")
linked_crates cryptography "${cryptography}" src/rust/Cargo.toml
linked_crates hf-transfer "${SOURCE_DIR}/hf-transfer" Cargo.toml
linked_crates hf-xet "${SOURCE_DIR}/hf-xet" hf_xet/Cargo.toml --features native-tls

# Build leftovers: maturin's SBOMs list every crate of the lock file, and direct_url.json, uv_cache.json,
# activate and .lock name the build directory.
site=$("${VENV}/bin/python" -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])')
for info in "${site}"/{cryptography,hf_transfer,hf_xet,kserve_storage}-*.dist-info; do
  rm -rf "${info}/sboms" "${info}/direct_url.json" "${info}/uv_cache.json"
  sed -i -E '\#^[^/]+\.dist-info/(sboms/|direct_url\.json|uv_cache\.json)#d' "${info}/RECORD"
done
rm "${VENV}"/bin/{activate*,deactivate.bat,pydoc.bat} "${VENV}"/{.gitignore,.lock,CACHEDIR.TAG}
find "${VENV}" -type d -name __pycache__ -prune -exec rm -rf {} +
find "${VENV}/bin" -type f -exec sed -i "1s|^#!${TARGET_DIR}|#!|" {} +

install -d "${TARGET_DIR}/usr/bin"
sed "1c#!${APP}/bin/python3" "${SOURCE_DIR}/kserve/python/storage-initializer/scripts/initializer-entrypoint" \
  > "${TARGET_DIR}/usr/bin/kserve-storage-initializer-entrypoint"
chmod 0755 "${TARGET_DIR}/usr/bin/kserve-storage-initializer-entrypoint"
ln -s "../lib/kserve-storage-initializer/storage-initializer-env/bin/kserve-decrypt" "${TARGET_DIR}/usr/bin/kserve-decrypt"
install -D -m 0644 "${SOURCE_DIR}/kserve/LICENSE" "${TARGET_DIR}/usr/share/licenses/kserve-storage-initializer/LICENSE"

if grep -rlF -e "${UV_CACHE_DIR}" -e "${CARGO_HOME}" -e "${SOURCE_DIR}/kserve" \
  -e "${SOURCE_DIR}/hf-transfer" -e "${SOURCE_DIR}/hf-xet" -e "${VENV}" "${VENV}"; then
  echo "the files above name the build directory" >&2
  exit 1
fi
