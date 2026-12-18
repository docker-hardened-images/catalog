#!/bin/bash
# Stages the azfilesauth SBOM documents into the package and checks them
# against the installed venv and the committed crate inventory.
# Expects (exported by the definition pipeline):
#   SBOM_DIR            - package path of the SBOM directory
#   PKG                 - package name (the sbom@v1 prefix)
#   VENV                - staged venv
#   CRATES              - rust-crates-cryptography.txt
#   AZFILESAUTH_COMMIT  - pinned AzFilesAuthenticator commit
set -eux -o pipefail

: "${SBOM_DIR:?}" "${PKG:?}" "${VENV:?}" "${CRATES:?}" "${AZFILESAUTH_COMMIT:?}"

install -d "${SBOM_DIR}"
cp -a "/opt/docker/sbom/${PKG}/." "${SBOM_DIR}/"
cp -a /opt/docker/sbom/azfilesauth "${SBOM_DIR}/"
while read -r name _; do
  case "${name}" in '#'*|'') continue ;; esac
  cp -a "/opt/docker/sbom/cargo-${name}" "${SBOM_DIR}/"
done < "${CRATES}"

find "${SBOM_DIR}" -name '.spdx.*.json' -exec jq -r \
  '.packages[].externalRefs[]? | select(.referenceType == "purl") | .referenceLocator' {} + \
  | sed 's/?.*//' | sort -u > /tmp/sbom-purls.txt

grep -v '^#' "${CRATES}" | awk 'NF {print "pkg:cargo/" $1 "@" $2}' | sort -u > /tmp/crates-expected.txt
grep '^pkg:cargo/' /tmp/sbom-purls.txt | diff /tmp/crates-expected.txt -
test "$(wc -l < /tmp/crates-expected.txt)" -eq 15

uv pip list --python "${VENV}/bin/python" --format freeze \
  | tr 'A-Z_' 'a-z-' | sed 's/==/@/; s|^|pkg:pypi/|' | sort -u > /tmp/pypi-expected.txt
grep '^pkg:pypi/' /tmp/sbom-purls.txt | tr 'A-Z_' 'a-z-' | sort -u | diff /tmp/pypi-expected.txt -
test "$(wc -l < /tmp/pypi-expected.txt)" -eq 15

grep -qx "pkg:github/Azure/AzFilesAuthenticator@${AZFILESAUTH_COMMIT}" /tmp/sbom-purls.txt
