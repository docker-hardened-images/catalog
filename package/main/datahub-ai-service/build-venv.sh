#!/bin/bash
# Build the datahub-ai-service venv at the path it has once installed.
# ${...} is not expanded here, so the definition must export:
#   SOURCE_DIR   - work dir with the checkout, the locks and the scripts
#   WORK         - scratch dir: split lock, extracted sdists, cargo home, wheels
#   VENV         - final venv path, /usr/lib/datahub-ai-service
#   PYTHON_BIN   - interpreter, e.g. /usr/bin/python3.11
#   VERSION      - upstream release, stamped into the three in-repo packages
#   ARCH         - uname -m of the build
#   CRAMJAM_FEATURES - cargo feature flags for cramjam (see README.md)
set -eux -o pipefail

: "${SOURCE_DIR:?SOURCE_DIR is required}"
: "${WORK:?WORK is required}"
: "${VENV:?VENV is required}"
: "${PYTHON_BIN:?PYTHON_BIN is required}"
: "${VERSION:?VERSION is required}"
: "${ARCH:?ARCH is required}"
: "${CRAMJAM_FEATURES:?CRAMJAM_FEATURES is required}"

CHECKOUT="${SOURCE_DIR}/datahub"
CONSTRAINTS="${SOURCE_DIR}/build-constraints.txt"

export UV_PYTHON_DOWNLOADS=never
export UV_NO_MANAGED_PYTHON=1
export UV_LINK_MODE=copy
export UV_COMPILE_BYTECODE=1
export UV_NO_CACHE=1
# google-re2 has no pyproject.toml; this hands it pybind11 from the hashed
# build constraints.
export UV_CONFIG_FILE="${SOURCE_DIR}/uv-build.toml"
# cryptography: link the system OpenSSL, never openssl-src.
export OPENSSL_NO_VENDOR=1
# Rust sdists resolve only their own Cargo.lock; crate sources land here and
# the notices step reads their license files.
export CARGO_HOME="${WORK}/cargo-home"
# rustc embeds crate source paths in panic locations; remap them so the .so
# names /cargo/registry/... instead of this build's CARGO_HOME.
export RUSTFLAGS="--remap-path-prefix=${CARGO_HOME}=/cargo"
# PyYAML: fail instead of silently building the pure-Python fallback.
export PYYAML_FORCE_LIBYAML=1
# ijson: build the yajl2_c backend against the system libyajl, not cextern/.
export IJSON_BUILD_YAJL2C=1
unset IJSON_EMBED_YAJL

no_binary=cryptography,cffi,google-re2,pyyaml,ijson,aiohttp,rpds-py,watchfiles
# musl only: locked versions without a musllinux wheel for this architecture.
while read -r name version arch _; do
  case "${name}" in ''|'#'*) continue ;; esac
  [ "${arch}" = "${ARCH}" ] || continue
  grep -qE "^${name}==${version} " "${WORK}/lock/main.txt"
  no_binary="${no_binary},${name}"
done < "${SOURCE_DIR}/musl-sdist-allowlist.txt"

uv venv "${VENV}" --python "${PYTHON_BIN}"
py="${VENV}/bin/python"

MATURIN_PEP517_ARGS=--locked uv pip install --python "${py}" \
  --no-deps --require-hashes --build-constraints "${CONSTRAINTS}" \
  --only-binary :all: --no-binary "${no_binary}" \
  -r "${WORK}/lock/main.txt"

# cramjam and pydantic-core build from their extracted sdists, whose
# Cargo.lock carries the crate bumps (see README.md); cramjam also needs the
# feature set that links the system liblzma, libzstd and libbz2.
local_builds="cramjam pydantic-core"
for dist in ${local_builds}; do
  version=$(sed -n "s/^${dist}==\([^ ]*\) .*/\1/p" "${WORK}/lock/${dist}.txt")
  test -n "${version}"
  args=--locked
  if [ "${dist}" = cramjam ]; then
    args="--locked ${CRAMJAM_FEATURES}"
  fi
  MATURIN_PEP517_ARGS="${args}" ZSTD_SYS_USE_PKG_CONFIG=1 \
    uv build --wheel --python "${py}" --require-hashes --build-constraints "${CONSTRAINTS}" \
    --out-dir "${WORK}/wheels" "${WORK}/crates/${dist}"
  uv pip install --python "${py}" --no-deps --no-index --find-links "${WORK}/wheels" \
    "${dist}==${version}"
  uv pip list --python "${py}" --format freeze | grep -qxF "${dist}==${version}"
done

# The three in-repo packages. Upstream stamps RELEASE_VERSION the same way.
for f in metadata-ingestion/src/datahub/_version.py \
         packages/datahub-core-mcp-tools/src/datahub_core_mcp_tools/_version.py \
         packages/datahub-ai-service/src/datahub_ai_service/_version.py; do
  sed -i "s/^__version__ = .*$/__version__ = \"${VERSION}\"/" "${CHECKOUT}/${f}"
  grep -qxF "__version__ = \"${VERSION}\"" "${CHECKOUT}/${f}"
done
# Upstream's metadata-ingestion/scripts/codegen.sh writes the SDK's generated
# datahub.metadata package from the Avro schemas of the Gradle step, with the
# venv's avrogen.
(cd "${CHECKOUT}/metadata-ingestion" && PATH="${VENV}/bin:${PATH}" bash scripts/codegen.sh)
test -f "${CHECKOUT}/metadata-ingestion/src/datahub/metadata/schema_classes.py"
uv pip install --python "${py}" --no-deps --build-constraints "${CONSTRAINTS}" \
  "${CHECKOUT}/metadata-ingestion" \
  "${CHECKOUT}/packages/datahub-core-mcp-tools" \
  "${CHECKOUT}/packages/datahub-ai-service"

site=$("${py}" -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])')
test -d "${site}"

# acryl-datahub declares pip but never imports it; pip is not installed.
check=$(uv pip check --python "${py}" 2>&1 || true)
printf '%s\n' "${check}"
problems=$(printf '%s\n' "${check}" | grep -E '^ *The package' || true)
test "${problems}" = 'The package `acryl-datahub` requires `pip`, but it'"'"'s not installed'

# Installing a directory records its path; uv's venv bookkeeping and the
# interactive shell helpers have no use in an installed package.
rm "${site}"/acryl_datahub-"${VERSION}".dist-info/direct_url.json \
   "${site}"/datahub_core_mcp_tools-"${VERSION}".dist-info/direct_url.json \
   "${site}"/datahub_ai_service-"${VERSION}".dist-info/direct_url.json
if find "${site}" -maxdepth 2 -path '*.dist-info/direct_url.json' | grep .; then
  echo "direct_url.json left in the venv" >&2
  exit 1
fi
# The source-built extensions keep debug sections that name the build tree.
for dist in $(printf '%s' "${no_binary}" | tr , ' ') ${local_builds}; do
  info=$(find "${site}" -maxdepth 1 -iname "$(printf '%s' "${dist}" | tr - _)-[0-9]*.dist-info")
  test -n "${info}"
  sed -n 's/^\([^,]*\.so\),.*/\1/p' "${info}/RECORD" > "${WORK}/so-${dist}.txt"
  test -s "${WORK}/so-${dist}.txt"
  while read -r so; do
    strip --strip-debug "${site}/${so}"
  done < "${WORK}/so-${dist}.txt"
done
# maturin's dist-info/sboms files list the unpruned Cargo.lock and the local
# build path; the per-dist cargo SBOMs replace them.
for sboms in $(find "${site}" -mindepth 2 -maxdepth 2 -type d -path '*.dist-info/sboms'); do
  info=$(basename "$(dirname "${sboms}")")
  printf 'dropping %s\n' "${info}/sboms"
  rm -r "${sboms}"
  sed -i "\\|^${info}/sboms/|d" "${site}/${info}/RECORD"
done
# mcp's generic CLI needs typer from the mcp[cli] extra, which upstream's lock
# leaves out; the service and datahub-mcp-stdio only use the library.
rm "${VENV}/bin/mcp"
# acryl-datahub's setup.py installs two .pth files into the purelib of the
# interpreter running it, which under build isolation is uv's temporary build
# env, so they land in a nested copy of that path where Python never reads
# them (upstream's image has the same layout).
pths=$(find "${site}" -mindepth 2 -type f -path '*/builds-v0/*' -name 'datahub_*.pth')
test "$(printf '%s\n' "${pths}" | grep -c .)" -eq 2
top=$(printf '%s\n' "${pths}" | head -n 1)
top=${top#"${site}/"}
top=${top%%/*}
test "$(find "${site:?}/${top:?}" -type f | wc -l)" -eq 2
printf 'dropping %s\n' "${site}/${top}"
rm -r "${site:?}/${top:?}"
if find "${VENV}" -path '*builds-v0*' | grep .; then
  echo "uv build env path left in the venv" >&2
  exit 1
fi

# Bring every RECORD back in line with the files on disk: rows for the files
# removed above go, and the stripped extensions get their new hash and size.
"${py}" - "${site}" <<'EOF'
import base64, csv, glob, hashlib, io, os, sys

site = sys.argv[1]
removed = {"direct_url.json", "mcp", "datahub_setproctitle_patch.pth", "datahub_force_pure_python_sqlglot.pth"}
for record in sorted(glob.glob(os.path.join(site, "*.dist-info", "RECORD"))):
    with open(record, newline="", encoding="utf-8") as fh:
        rows = list(csv.reader(fh))
    kept = []
    for row in rows:
        path = os.path.normpath(os.path.join(site, row[0]))
        if not os.path.lexists(path):
            if os.path.basename(path) not in removed:
                sys.exit(f"{record}: {row[0]} is missing")
            print(f"{os.path.basename(os.path.dirname(record))}: dropping {row[0]}")
            continue
        if row[1]:
            with open(path, "rb") as fh:
                data = fh.read()
            digest = "sha256=" + base64.urlsafe_b64encode(hashlib.sha256(data).digest()).rstrip(b"=").decode()
            if digest != row[1]:
                if not row[0].endswith(".so"):
                    sys.exit(f"{record}: {row[0]} changed")
                print(f"{os.path.basename(os.path.dirname(record))}: rehashing {row[0]}")
                row = [row[0], digest, str(len(data))]
        kept.append(row)
    out = io.StringIO()
    csv.writer(out, lineterminator="\n").writerows(kept)
    with open(record, "w", encoding="utf-8") as fh:
        fh.write(out.getvalue())
EOF

rm "${VENV}/.gitignore" "${VENV}/.lock" "${VENV}/CACHEDIR.TAG"
rm "${VENV}"/bin/activate* "${VENV}/bin/deactivate.bat" "${VENV}/bin/pydoc.bat"
