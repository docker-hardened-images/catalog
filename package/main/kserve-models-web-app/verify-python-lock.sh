#!/bin/bash
# Re-resolve the venv's two upstream inputs (the patched common backend
# setup.py and backend/requirements.txt) against requirements-lock.txt and
# fail on any difference. Constraining by the lock means a new requirement or
# transitive shows up as an extra line, a dropped one as a missing line, and a
# specifier the lock cannot satisfy as a resolver error.
# ${...} is not expanded here, so the definition must export:
#   SOURCE_DIR  - work dir with the checkout, lock and build constraints
set -eux -o pipefail

: "${SOURCE_DIR:?SOURCE_DIR is required}"

APP="${SOURCE_DIR}/models-web-app"
LOCK="${SOURCE_DIR}/requirements-lock.txt"
WORK="${SOURCE_DIR}/verify-python-lock"
mkdir -p "${WORK}"

grep -qF '"kubernetes[google-auth] == 35.0.0"' "${APP}/common/backend/setup.py"

export UV_PYTHON_DOWNLOADS=never
cd "${APP}"
uv pip compile --universal --python-version 3.12 --no-header --no-annotate \
  --build-constraints "${SOURCE_DIR}/build-constraints.txt" \
  --constraint "${LOCK}" \
  common/backend/setup.py backend/requirements.txt -o "${WORK}/resolved.txt"

pins() {
  grep -E '^[a-z0-9]' "$1" | sed 's/ *\\$//' | sort
}
pins "${LOCK}" > "${WORK}/lock-pins.txt"
pins "${WORK}/resolved.txt" > "${WORK}/resolved-pins.txt"
test -s "${WORK}/lock-pins.txt"
if ! diff -u "${WORK}/lock-pins.txt" "${WORK}/resolved-pins.txt"; then
  echo "requirements-lock.txt no longer matches the upstream requirements; regenerate it (see its header)" >&2
  exit 1
fi
