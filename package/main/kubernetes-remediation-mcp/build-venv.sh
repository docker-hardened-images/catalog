#!/bin/bash
# Build the server's venv at the path it has once installed, plus the launcher
# and notices that ship beside it. Both leaves run this script.
# ${...} is not expanded here, so the definition must export:
#   SOURCE_DIR          work dir: checkout, lock, build constraints
#   TARGET_DIR          package root
#   PYTHON_BIN          interpreter path, e.g. /usr/bin/python3.13
#   PACKAGE_NAME        published package name, for usr/share/licenses/<name>
#   PYDANTIC_CORE_TREE  unpacked pydantic-core sdist, after cargo/bump
#   CAIO_TREE           unpacked caio sdist
#   DOCUTILS_VERSION    docutils version rich-rst vendors (also the spdx version)
set -eux -o pipefail

: "${SOURCE_DIR:?SOURCE_DIR is required}"
: "${TARGET_DIR:?TARGET_DIR is required}"
: "${PYTHON_BIN:?PYTHON_BIN is required}"
: "${PACKAGE_NAME:?PACKAGE_NAME is required}"
: "${PYDANTIC_CORE_TREE:?PYDANTIC_CORE_TREE is required}"
: "${CAIO_TREE:?CAIO_TREE is required}"
: "${DOCUTILS_VERSION:?DOCUTILS_VERSION is required}"

REPO="${SOURCE_DIR}/holmes-mcp-integrations"
SRC="${REPO}/servers/kubernetes-remediation"
LIB=/usr/lib/kubernetes-remediation-mcp
VENV="${TARGET_DIR}${LIB}"
# The notices go under /usr/share/licenses, not /usr/share/doc: the DHI Debian
# image install deletes every non-copyright file under /usr/share/doc. Both
# formats use this path, so they ship the same files.
DOC="${TARGET_DIR}/usr/share/licenses/${PACKAGE_NAME}"
LOCK="${SOURCE_DIR}/requirements-lock.txt"
NOPC_LOCK=/tmp/requirements-lock.nopc.txt
PYYAML_LOCK=/tmp/requirements-lock.pyyaml.txt
PY_MINOR=$("${PYTHON_BIN}" -c 'import sys; print("%d.%d" % sys.version_info[:2])')
SITE="${VENV}/lib/python${PY_MINOR}/site-packages"

export UV_PYTHON_DOWNLOADS=never
# cargo refuses any Cargo.lock change: the sdists' locks, and pydantic-core's
# after cargo/bump, are what the cargo SBOM records.
export MATURIN_PEP517_ARGS=--locked
# cryptography links the system OpenSSL instead of building its own.
# OPENSSL_STATIC stays unset: the pkg-config crate treats any value, even 0,
# as a static query, which pulls libcrypto.pc's Libs.private (-lz -lzstd on
# Debian 13).
export OPENSSL_NO_VENDOR=1
# pyyaml and websockets skip their C extension when it fails to build unless
# told it is required.
export PYYAML_FORCE_CYTHON=1
export PYYAML_FORCE_LIBYAML=1
export BUILD_EXTENSION=yes

uv venv "${VENV}" --python "${PYTHON_BIN}"

# python/bump regenerates the lock with --universal, which adds pins guarded
# by non-Linux markers. Only these two are expected; neither installs here.
test "$(sed -n 's/^\([a-z0-9][^=]*\)==.* ; .*/\1/p' "${LOCK}" | sort | tr '\n' ' ')" = "httpx2-jsfetch pywin32 "
grep -qx "httpx2-jsfetch==[^ ]* ; sys_platform == 'emscripten' \\\\" "${LOCK}"
grep -qx "pywin32==[^ ]* ; sys_platform == 'win32' \\\\" "${LOCK}"

# pydantic-core installs from the cargo/bump-ed tree below, and pyyaml on its
# own with the compat header, so their blocks (the pin line and its --hash
# continuation lines) are dropped here, along with the marker-guarded blocks.
grep -q '^pydantic-core==' "${LOCK}"
grep -q '^pyyaml==' "${LOCK}"
awk '/^pydantic-core==/ || /^pyyaml==/ || /^[a-z0-9].* ; / { skip = 1 } skip { if ($0 !~ /\\$/) skip = 0; next } { print }' "${LOCK}" > "${NOPC_LOCK}"
test "$(grep -c '^[a-z0-9]' "${NOPC_LOCK}")" -eq 59
if grep -q -E '^pydantic-core|^pyyaml| ; ' "${NOPC_LOCK}"; then
  echo "pydantic-core, pyyaml or a marker-guarded pin survived the awk" >&2
  exit 1
fi
awk '/^pyyaml==/ { keep = 1 } keep { print; if ($0 !~ /\\$/) keep = 0 }' "${LOCK}" > "${PYYAML_LOCK}"
test "$(grep -c '^[a-z0-9]' "${PYYAML_LOCK}")" -eq 1

# The eight distributions with native code build from their hashed sdists;
# the rest install their py3-none-any wheels. maturin and cython are build
# tools only and never reach the venv.
uv pip install --python "${VENV}/bin/python" --no-cache --no-deps --require-hashes \
  --no-binary caio --no-binary cffi --no-binary cryptography \
  --no-binary rpds-py --no-binary watchfiles --no-binary websockets \
  --only-binary maturin --only-binary cython \
  --build-constraints "${SOURCE_DIR}/build-constraints.txt" --require-build-hashes \
  -r "${NOPC_LOCK}"
# The header supplies the libyaml getter PyYAML expects; see its comment.
grep -q '^yaml_set_max_nest_level(int max);' /usr/include/yaml.h
pyyaml_cflags="${CFLAGS:-}"
if grep -q '^#define LIBYAML_FEATURE_NEST_DEPTH_CONTROL' /usr/include/yaml.h; then
  echo "libyaml provides the nest depth API; pyyaml-libyaml-compat.h is not needed"
else
  pyyaml_cflags="${pyyaml_cflags} -include ${SOURCE_DIR}/pyyaml-libyaml-compat.h"
fi
CFLAGS="${pyyaml_cflags}" \
  uv pip install --python "${VENV}/bin/python" --no-cache --no-deps --require-hashes \
  --no-binary pyyaml --only-binary cython \
  --build-constraints "${SOURCE_DIR}/build-constraints.txt" --require-build-hashes \
  -r "${PYYAML_LOCK}"
# A local tree has no hash to require; the tree is the hashed sdist, checked
# before unpacking, plus the cargo/bump change.
uv pip install --python "${VENV}/bin/python" --no-cache --no-deps \
  --build-constraints "${SOURCE_DIR}/build-constraints.txt" --require-build-hashes \
  "${PYDANTIC_CORE_TREE}"
uv pip check --python "${VENV}/bin/python"

# The venv holds exactly the locked set, nothing more or less.
norm() { awk -F'==' '{ n = tolower($1); gsub(/[._]/, "-", n); print n "==" $2 }' | sort; }
grep -v ' ; ' "${LOCK}" | sed -n 's/^\([a-z0-9][^=]*\)==\([^ ]*\).*/\1==\2/p' | norm > /tmp/locked.txt
uv pip list --python "${VENV}/bin/python" --format freeze | norm > /tmp/installed.txt
test "$(wc -l < /tmp/locked.txt)" -eq 61
diff /tmp/locked.txt /tmp/installed.txt

# rich-rst vendors part of docutils; its version is declared in the SBOM.
grep -qxF "__version__ = '${DOCUTILS_VERSION}'" "${SITE}/rich_rst/_vendor/docutils/__init__.py"

test -f "${SRC}/kubernetes_remediation.py"
install -m 0644 "${SRC}/kubernetes_remediation.py" "${VENV}/kubernetes_remediation.py"
cmp "${SRC}/kubernetes_remediation.py" "${VENV}/kubernetes_remediation.py"

# The PATH command. run_path keeps the script's own __main__ block and argv
# handling, so every upstream flag passes through.
mkdir -p "${TARGET_DIR}/usr/bin"
printf '%s\n' \
  "#!${LIB}/bin/python" \
  "import runpy; runpy.run_path(\"${LIB}/kubernetes_remediation.py\", run_name=\"__main__\")" \
  > /tmp/kubernetes-remediation-mcp
install -m 0755 /tmp/kubernetes-remediation-mcp "${TARGET_DIR}/usr/bin/kubernetes-remediation-mcp"

test -f "${REPO}/LICENSE"
install -D -m 0644 "${REPO}/LICENSE" "${DOC}/LICENSE"
grep -q 'Apache License' "${DOC}/LICENSE"

# caio compiles this file into thread_aio; its BSD-2-Clause notice is not in
# caio's wheel metadata. The notice is the file's first comment block.
threadpool="${CAIO_TREE}/caio/src/threadpool/threadpool.c"
test -f "${threadpool}"
sed -n '1,/\*\//p' "${threadpool}" > /tmp/caio-threadpool.LICENSE
install -D -m 0644 /tmp/caio-threadpool.LICENSE "${DOC}/third-party/caio-threadpool.LICENSE"
grep -q 'Mathias Brossard' "${DOC}/third-party/caio-threadpool.LICENSE"
grep -q 'Redistributions in binary form must reproduce' "${DOC}/third-party/caio-threadpool.LICENSE"

# Every native module loads, and the server module imports, before cleanup.
PYTHONDONTWRITEBYTECODE=1 "${VENV}/bin/python" - "${VENV}/kubernetes_remediation.py" <<'PY'
import importlib, importlib.util, runpy, sys
for m in ("cryptography.hazmat.bindings._rust", "_cffi_backend", "yaml._yaml",
          "pydantic_core._pydantic_core", "rpds", "watchfiles._rust_notify",
          "caio.linux_aio", "caio.thread_aio", "websockets.speedups"):
    importlib.import_module(m)
# linux_uring probes io_uring_setup on import, which seccomp may deny (caio
# then falls back to linux_aio), so it is located, not imported.
assert importlib.util.find_spec("caio.linux_uring").origin.endswith(".so")
import yaml, yaml._yaml
assert yaml.__with_libyaml__, "pyyaml built without libyaml"
# The C loader reads and enforces libyaml's CVE-2026-44842 nesting limit.
assert yaml._yaml._get_max_nest_level() == 1000, yaml._yaml._get_max_nest_level()
yaml._yaml._set_max_nest_level(5)
assert yaml._yaml._get_max_nest_level() == 5
try:
    yaml.load("[" * 10 + "]" * 10, Loader=yaml.CSafeLoader)
except yaml.YAMLError as e:
    assert "nest" in str(e), e
else:
    raise AssertionError("CSafeLoader accepted nesting past the limit")
yaml._yaml._set_max_nest_level(1000)
assert yaml.load("[" * 10 + "]" * 10, Loader=yaml.CSafeLoader) == [[[[[[[[[[]]]]]]]]]]
runpy.run_path(sys.argv[1], run_name="kubernetes_remediation")
PY

rm "${VENV}"/bin/activate* "${VENV}"/bin/deactivate.bat "${VENV}"/bin/pydoc.bat
rm "${VENV}/.lock" "${VENV}/CACHEDIR.TAG" "${VENV}/.gitignore"
# Only pydantic-core, a local-tree install, records a direct_url.json, and it
# names the build tree.
test -f "$(echo "${SITE}"/pydantic_core-*.dist-info)/direct_url.json"
find "${SITE}" -path '*.dist-info/direct_url.json' -delete
find "${VENV}" -type d \( -name __pycache__ -o -name tests \) -prune -exec rm -r {} +
find "${VENV}" -type f -name '*.so' -exec strip --strip-debug {} +

# Console scripts start with #!${TARGET_DIR}/usr/lib/.../python. Strip the
# staging prefix so they run from the installed path.
for f in "${VENV}/bin"/*; do
  [ -f "$f" ] && [ ! -L "$f" ] || continue
  if head -1 "$f" | grep -qF "#!${TARGET_DIR}"; then
    sed -i "1s|#!${TARGET_DIR}|#!|" "$f"
  fi
done
# maturin writes each Rust extension's crate list to dist-info/sboms (PEP
# 770), as upstream's wheels do. The root crate's package id names the build
# directory, as upstream's names its CI checkout, so the leak check skips
# these files. pydantic-core's must record the cargo/bump-ed crates.
"${PYTHON_BIN}" - "${SITE}" <<'PY'
import glob, json, sys
site = sys.argv[1]
for name in ("cryptography", "pydantic_core", "rpds_py", "watchfiles"):
    assert glob.glob(f"{site}/{name}-*.dist-info/sboms/*.cyclonedx.json"), name
(sbom,) = glob.glob(f"{site}/pydantic_core-*.dist-info/sboms/pydantic-core.cyclonedx.json")
versions = {}
for c in json.load(open(sbom))["components"]:
    versions.setdefault(c["name"], set()).add(c.get("version"))
assert versions["url"] == {"2.5.9"}, versions["url"]
assert versions["form_urlencoded"] == {"1.2.3"}, versions["form_urlencoded"]
assert versions["serde_json"] == {"1.0.157"}, versions["serde_json"]
PY
leaks=$(grep -rlF --exclude-dir=sboms -e "${VENV}" -e "${REPO}" -e "${PYDANTIC_CORE_TREE}" "${VENV}" "${TARGET_DIR}/usr/bin" || true)
if [ -n "${leaks}" ]; then
  echo "build-time path still present in:" >&2
  echo "${leaks}" >&2
  exit 1
fi
test -z "$(find "${VENV}" -perm -0002 ! -type l)"

# No auditwheel-bundled library: every native module links the system's.
test -z "$(find "${VENV}" -name '*.libs')"

# Linkage of every shipped native module, for the build log.
find "${VENV}" -type f -name '*.so' | sort > /tmp/native-modules.txt
test -s /tmp/native-modules.txt
while read -r so; do
  echo "== ${so#"${TARGET_DIR}"}"
  readelf -d "$so" | grep NEEDED
done < /tmp/native-modules.txt

# OpenSSL, libffi and libyaml are linked, not compiled in: each module
# imports a symbol that only the shared library defines.
undefined() {
  local so=$1 sym=$2
  readelf --dyn-syms -W "$so" > /tmp/dynsyms.txt
  awk -v s="$sym" '$7 == "UND" && ($8 == s || index($8, s "@") == 1) { found = 1 } END { exit !found }' /tmp/dynsyms.txt || {
    echo "$sym is not an undefined symbol of $so" >&2
    exit 1
  }
}
one() {
  test "$(find "${SITE}/$1" -maxdepth 1 -name "$2" | wc -l)" -eq 1
  find "${SITE}/$1" -maxdepth 1 -name "$2"
}
rust_so=$(one cryptography/hazmat/bindings '_rust*.so')
undefined "$rust_so" OpenSSL_version_num
undefined "$rust_so" EVP_DigestInit_ex
undefined "$(one . '_cffi_backend*.so')" ffi_prep_cif
undefined "$(one yaml '_yaml*.so')" yaml_parser_initialize
