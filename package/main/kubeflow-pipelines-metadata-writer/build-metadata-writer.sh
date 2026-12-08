#!/bin/bash
# Debian kubeflow-pipelines-metadata-writer venv staging.
# Expects (exported by the definition pipeline — melange vars are not
# expanded inside this file):
#   SOURCE_DIR           - work dir containing kubeflow-pipelines/ checkout,
#                          grpcio.tar.gz, build-constraints.txt and sitecustomize.py
#   TARGET_DIR           - package root
#   PYTHON_BIN           - interpreter path (e.g. /usr/bin/python3.11)
#   METADATA_WRITER_DIR  - path to backend/metadata_writer in the checkout
#   GRPCIO_VERSION       - grpcio version that upstream's requirements.txt must pin
#                          and grpcio.tar.gz must hold, and that the definition's
#                          SBOM rows were read from
#   GRPC_ABSEIL_VERSION  - abseil-cpp release vendored in that grpcio
set -eux -o pipefail

: "${SOURCE_DIR:?SOURCE_DIR is required}"
: "${TARGET_DIR:?TARGET_DIR is required}"
: "${PYTHON_BIN:?PYTHON_BIN is required}"
: "${METADATA_WRITER_DIR:?METADATA_WRITER_DIR is required}"
: "${GRPC_ABSEIL_VERSION:?GRPC_ABSEIL_VERSION is required}"

APP="${TARGET_DIR}/usr/lib/kubeflow-pipelines-metadata-writer"

mkdir -p "$(dirname "${APP}")"
rm -rf "${APP}"

cd "${METADATA_WRITER_DIR}"

cp -a src "${APP}"

# Takes upstream's requirements.txt, as the bump step left it, and fails
# unless it pins grpcio at GRPCIO_VERSION, the version of the source archive
# the definition fetched.
if ! grep -qxF "grpcio==${GRPCIO_VERSION}" requirements.txt; then
  echo "requirements.txt does not pin grpcio==${GRPCIO_VERSION}; see GRPCIO_VERSION in README.md" >&2
  exit 1
fi

"${PYTHON_BIN}" -m venv --without-pip "${APP}/.venv"

# Takes the grpcio source archive, which the definition fetched and checked
# against its checksum, and leaves grpcio compiled in the venv; pip refuses a
# build requirement that build-constraints.txt does not list with its hash.
"${PYTHON_BIN}" -m pip --python "${APP}/.venv/bin/python3" install \
  --no-cache-dir --no-deps \
  --build-constraint "${SOURCE_DIR}/build-constraints.txt" \
  "${SOURCE_DIR}/grpcio.tar.gz"

SITE="${APP}/.venv/lib/$(basename "${PYTHON_BIN}")/site-packages"

# Takes upstream's requirements.txt and leaves its other packages in the
# venv; pip finds grpcio installed at the pinned version and keeps it.
"${PYTHON_BIN}" -m pip --python "${APP}/.venv/bin/python3" install \
  --no-cache-dir -r requirements.txt

# Takes grpcio's dist-info and leaves it without direct_url.json, which records
# the build path of the archive, and without the RECORD line that lists it. The
# rm fails when grpcio in the venv is not the build from the local archive at
# GRPCIO_VERSION; after a change of GRPCIO_VERSION, run dhi def track update on
# the leaf.
DIRECT_URL="grpcio-${GRPCIO_VERSION}.dist-info/direct_url.json"
GRPCIO_RECORD="${SITE}/grpcio-${GRPCIO_VERSION}.dist-info/RECORD"
rm "${SITE}/${DIRECT_URL}"
sed -i "\|^${DIRECT_URL},|d" "${GRPCIO_RECORD}"
if grep -qF "direct_url.json" "${GRPCIO_RECORD}"; then
  echo "grpcio RECORD still lists direct_url.json" >&2
  exit 1
fi

CYGRPC="$(find "${SITE}/grpc/_cython" -name 'cygrpc*.so')"

# Takes the cygrpc extension compiled from the grpcio sdist and leaves it
# without debug sections.
strip --strip-debug "${CYGRPC}"

# Takes the startup module and leaves it where the venv interpreter imports it
# before any module that uses OpenSSL.
install -m 0644 "${SOURCE_DIR}/sitecustomize.py" "${SITE}/sitecustomize.py"

# Takes the compiled cygrpc and fails unless the LTS line of its vendored
# abseil-cpp is the one the SBOM row names.
grep -qaF "lts_${GRPC_ABSEIL_VERSION%.*}" "${CYGRPC}"

# Takes the installed ml-metadata and leaves it without the native extension
# and without the RECORD line that lists it; the direct database API and the
# mlmd_types system types need the extension, and the writer uses neither.
EXTENSION=ml_metadata/metadata_store/pywrap/metadata_store_extension.so
RECORD="$(find "${SITE}" -maxdepth 2 -path '*/ml_metadata-*.dist-info/RECORD')"
rm "${SITE}/${EXTENSION}"
sed -i "\|^${EXTENSION},|d" "${RECORD}"
if grep -qF "${EXTENSION}" "${RECORD}"; then
  echo "ml-metadata RECORD still lists ${EXTENSION}" >&2
  exit 1
fi

for f in "${APP}/.venv/bin"/*; do
  [ -f "$f" ] || continue
  read -r line < "$f" || true
  case "$line" in
    "#!${TARGET_DIR}"*) sed -i "1s|#!${TARGET_DIR}|#!|" "$f" ;;
  esac
done

find "${APP}" \
  \( -type d -a \( -name test -o -name tests -o -name __pycache__ \) \) \
  -o \( -type f -a \( -name '*.pyc' -o -name '*.pyo' \) \) \
  -exec rm -rf '{}' + || true

test -f "${APP}/metadata_writer.py"
