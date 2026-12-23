#!/bin/bash
# Build scrapegraph-mcp into the final FHS venv path used by the package.
# Expects SOURCE_DIR, TARGET_DIR, and UV_PYTHON from the definition pipeline.
set -eux -o pipefail

: "${SOURCE_DIR:?SOURCE_DIR is required}"
: "${TARGET_DIR:?TARGET_DIR is required}"
: "${UV_PYTHON:?UV_PYTHON is required}"

SRC="${SOURCE_DIR}/scrapegraph-mcp"
VENV="${TARGET_DIR}/usr/lib/scrapegraph-mcp"

mkdir -p "${TARGET_DIR}/usr/lib" "${TARGET_DIR}/usr/bin"

cd "${SRC}"

export UV_PROJECT_ENVIRONMENT="${VENV}"
export UV_COMPILE_BYTECODE="${UV_COMPILE_BYTECODE:-1}"

uv sync --locked --no-dev --no-editable

find "${VENV}" \( -type d -a \( -name __pycache__ -o -name test -o -name tests \) \) -prune -exec rm -rf {} + || true
find "${VENV}" \( -type f -a \( -name '*.pyc' -o -name '*.pyo' \) \) -delete || true

# Relative symlink so dpkg --root installs (the buildpkg tests) resolve it under
# the chroot; an absolute /usr/... target breaks -e checks there.
test -e "${VENV}/bin/scrapegraph-mcp"
ln -sf ../lib/scrapegraph-mcp/bin/scrapegraph-mcp "${TARGET_DIR}/usr/bin/scrapegraph-mcp"

# uv may bake the build-time staging path into generated script shebangs;
# normalize them to the final runtime path.
for f in "${VENV}/bin"/*; do
  [ -f "$f" ] || continue
  read -r line < "$f" || true
  case "$line" in
    "#!${TARGET_DIR}"*) sed -i "1s|#!${TARGET_DIR}|#!|" "$f" ;;
  esac
done
