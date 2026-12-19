#!/bin/bash
# Derive the crates linked into cryptography's _rust.abi3.so from cargo's
# own view of the build target, and require that set to equal the
# inventory's linked plus local records. Runs after the venv build, so
# CARGO_HOME already holds every crate the build fetched.
# ${...} is not expanded here, so the definition must export:
#   SOURCE_DIR  - work dir with the extracted sdist, cargo-home and inventory
set -eux -o pipefail

: "${SOURCE_DIR:?SOURCE_DIR is required}"

INVENTORY="${SOURCE_DIR}/cryptography-cargo-inventory.txt"
read -r _ crypto_version < <(grep -E '^cryptography [0-9.]+$' "${INVENTORY}")
crate="${SOURCE_DIR}/cryptography-sdist/cryptography-${crypto_version}"
work="${SOURCE_DIR}/cryptography-sdist"

grep -qx "manifest-path = \"src/rust/Cargo.toml\"" "${crate}/pyproject.toml"
if grep -qE '^features *=' "${crate}/pyproject.toml"; then
  echo "cryptography's [tool.maturin] now sets features; pass them to cargo tree" >&2
  exit 1
fi

export CARGO_HOME="${SOURCE_DIR}/cargo-home"
test -d "${CARGO_HOME}/registry"
host=$(rustc -vV | sed -n 's/^host: //p')
test -n "${host}"

cargo tree --locked --offline -e normal,no-proc-macro --prefix none --format '{p}' \
  --target "${host}" --manifest-path "${crate}/src/rust/Cargo.toml" \
  | sed 's/ (\*)$//; s/ (proc-macro)$//; s/ (.*)$//' | awk '{ sub(/^v/, "", $2); print $1, $2 }' \
  | sort -u > "${work}/tree-records.txt"

grep -E '^[a-z0-9_-]+ [0-9][^ ]* (linked|local) ' "${INVENTORY}" \
  | awk '{ print $1, $2 }' | sort > "${work}/shipped-records.txt"

test "$(wc -l < "${work}/tree-records.txt")" -gt 0
if ! diff -u "${work}/shipped-records.txt" "${work}/tree-records.txt"; then
  echo "crates linked for ${host} differ from the inventory's linked and local records" >&2
  exit 1
fi
