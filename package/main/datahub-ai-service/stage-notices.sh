#!/bin/bash
# Stage the license and notice files the venv's dist-info directories do not
# carry: the monorepo LICENSE and NOTICE, the Python distributions whose wheels
# ship none, the Rust crates linked into the rebuilt extensions for this
# target, and the C libraries compiled in from vendored copies.
# ${...} is not expanded in mounted scripts, so the definition must export:
#   SOURCE_DIR     - source dir with the checkout, lock, inventories and fetched notices
#   WORK           - build work dir (cargo-home, cargo-linked/, crates/)
#   TARGET_DIR     - package root
#   LICENSE_DIR    - license dir below TARGET_DIR (usr/share/licenses/<package>)
#   LLHTTP_VERSION - llhttp version vendored in aiohttp
#   LZ4_VERSION    - lz4 version bundled by lz4-sys
set -eux -o pipefail

: "${SOURCE_DIR:?}" "${WORK:?}" "${TARGET_DIR:?}" "${LICENSE_DIR:?}" "${LLHTTP_VERSION:?}" "${LZ4_VERSION:?}"

dest="${TARGET_DIR}/${LICENSE_DIR}"
install -D -m 0644 "${SOURCE_DIR}/datahub/LICENSE" "${dest}/LICENSE"
install -D -m 0644 "${SOURCE_DIR}/datahub/NOTICE" "${dest}/NOTICE"

# Fetched texts are named after the version the lock pins, so a lock bump
# fails here until the definition fetches the matching texts.
locked() {
  sed -n "s/^$1==\([^ ;]*\).*/\1/p" "${SOURCE_DIR}/requirements-lock.txt"
}
avro=$(locked avro)
fastmcp=$(locked fastmcp-slim)
test -n "$avro" -a -n "$fastmcp"
install -D -m 0644 "${SOURCE_DIR}/notices/avro-${avro}-LICENSE.txt" "${dest}/python/avro-${avro}/LICENSE.txt"
install -D -m 0644 "${SOURCE_DIR}/notices/avro-${avro}-NOTICE.txt" "${dest}/python/avro-${avro}/NOTICE.txt"
install -D -m 0644 "${SOURCE_DIR}/notices/fastmcp-slim-${fastmcp}-LICENSE" "${dest}/python/fastmcp-slim-${fastmcp}/LICENSE"

registry="${WORK}/cargo-home/registry/src"
test -d "$registry"
cat "${WORK}"/cargo-linked/*.txt | cut -d ' ' -f 1,2 | sort -u > "${WORK}/linked-crates.txt"
test -s "${WORK}/linked-crates.txt"
while read -r name version; do
  src=$(find "$registry" -mindepth 2 -maxdepth 2 -type d -name "${name}-${version}" | head -n 1)
  test -n "$src" || { echo "crate ${name} ${version} is not under ${registry}" >&2; exit 1; }
  out="${dest}/cargo/${name}-${version}"
  mkdir -p "$out"
  find "$src" -maxdepth 1 -type f \( -iname 'LICENSE*' -o -iname 'LICENCE*' -o -iname 'COPYING*' -o -iname 'NOTICE*' -o -iname 'UNLICENSE' \) \
    -exec install -m 0644 -t "$out" {} +
  if [ -z "$(ls -A "$out")" ] && [ -f "${SOURCE_DIR}/notices/${name}-${version}-LICENSE" ]; then
    install -m 0644 "${SOURCE_DIR}/notices/${name}-${version}-LICENSE" "${out}/LICENSE"
  fi
  test -n "$(ls -A "$out")" || { echo "crate ${name} ${version} has no license file" >&2; exit 1; }
done < "${WORK}/linked-crates.txt"

llhttp="${WORK}/aiohttp/vendor/llhttp"
grep -q "^  \"version\": \"${LLHTTP_VERSION}\",$" "${llhttp}/package.json"
install -D -m 0644 "${llhttp}/LICENSE" "${dest}/vendored/llhttp-${LLHTTP_VERSION}/LICENSE"

lz4sys=$(sed -n 's/^lz4-sys //p' "${WORK}/linked-crates.txt")
test "${lz4sys#*+lz4-}" = "${LZ4_VERSION}"
lz4=$(find "$registry" -mindepth 2 -maxdepth 2 -type d -name "lz4-sys-${lz4sys}" | head -n 1)/liblz4
header=$(sed -nE 's/^#define LZ4_VERSION_(MAJOR|MINOR|RELEASE) +([0-9]+).*/\2/p' "${lz4}/lib/lz4.h" | paste -sd.)
test "$header" = "${LZ4_VERSION}"
# Only lib/ is compiled in; its files are BSD-2-Clause (liblz4/LICENSE).
install -D -m 0644 "${lz4}/lib/LICENSE" "${dest}/vendored/lz4-${LZ4_VERSION}/LICENSE"
