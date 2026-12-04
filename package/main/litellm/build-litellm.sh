#!/bin/bash
# Shared litellm venv + runtime staging for the debian package leaf.
# Expects (exported by the definition pipeline — melange vars are not
# expanded inside this file):
#   SOURCE_DIR  - work dir containing litellm-src/ and npm-patches/
#   TARGET_DIR  - package root
#   PYTHON_BIN  - interpreter path (e.g. /usr/bin/python3.13)
set -eux -o pipefail

: "${SOURCE_DIR:?SOURCE_DIR is required}"
: "${TARGET_DIR:?TARGET_DIR is required}"
: "${PYTHON_BIN:?PYTHON_BIN is required}"
: "${FASTAPI_VERSION:?FASTAPI_VERSION is required}"

SRC="${SOURCE_DIR}/litellm-src"
VENV="${TARGET_DIR}/usr/lib/litellm"
APP="${TARGET_DIR}/usr/share/litellm"

mkdir -p "${TARGET_DIR}/usr/lib" "${TARGET_DIR}/usr/bin" "${APP}"

cd "${SRC}"

BUILD_VENV=$(mktemp -d)
"${PYTHON_BIN}" -m venv "${BUILD_VENV}"
# shellcheck disable=SC1091
source "${BUILD_VENV}/bin/activate"
pip install --no-cache-dir build
rm -rf dist/*
python -m build
deactivate
rm -rf "${BUILD_VENV}"

"${PYTHON_BIN}" -m venv "${VENV}"
# shellcheck disable=SC1091
source "${VENV}/bin/activate"

# cryptography builds from source so it links the system OpenSSL instead of its vendored copy.
export PIP_NO_BINARY=cryptography

WHEEL_FILES=(dist/litellm-*.whl)
if [ ${#WHEEL_FILES[@]} -gt 1 ]; then
  echo "Error: Multiple wheel files found:"
  printf '  %s\n' "${WHEEL_FILES[@]}"
  exit 1
elif [ ${#WHEEL_FILES[@]} -eq 0 ] || [ ! -f "${WHEEL_FILES[0]}" ]; then
  echo "Error: No wheel files found in dist/"
  exit 1
fi
WHEEL_FILE="${WHEEL_FILES[0]}"
pip install --no-cache-dir "${WHEEL_FILE}[proxy,extra_proxy,proxy-runtime]" 'redis==5.3.1' 'prisma==0.11.0'

# psycopg-binary vendors its own libpq and OpenSSL, which cannot load the system FIPS
# provider, so every SCRAM-authenticated connection fails under -fips. Build psycopg-c
# against the system libpq instead and drop the vendored copy.
psycopg_version="$(pip show psycopg | sed -n 's/^Version: //p')"
test -n "${psycopg_version}"
pip uninstall -y psycopg-binary
pip install --no-cache-dir --no-binary=psycopg-c "psycopg-c==${psycopg_version}"
SITE_PACKAGES=$(echo "${VENV}/lib"/python*/site-packages)
test ! -e "${SITE_PACKAGES}/psycopg_binary"
test ! -e "${SITE_PACKAGES}/psycopg_binary.libs"
"${VENV}/bin/python3" -c "import psycopg; assert psycopg.pq.__impl__ == 'c', psycopg.pq.__impl__"

pip uninstall jwt -y || true
pip uninstall PyJWT -y || true
pip install --no-cache-dir PyJWT==2.9.0

pip install --no-cache-dir --force-reinstall 'starlette>=1.3.1'
pip install --no-cache-dir --upgrade 'aiohttp>=3.12.14'
pip install --no-cache-dir --upgrade 'cryptography>=46.0.5'
pip install --no-cache-dir --upgrade 'mcp>=2.2.0,<3'
pip install --no-cache-dir --upgrade 'fastapi-sso>=0.19.0'
pip install --no-cache-dir --force-reinstall "fastapi==${FASTAPI_VERSION}"
pip install --no-cache-dir --upgrade 'urllib3==2.8.0'
pip install --no-cache-dir --upgrade 'certifi>=2026.10.23'
pip install --no-cache-dir --upgrade 'pynacl>=1.6.2'
pip install --no-cache-dir --upgrade 'nodejs-wheel-binaries>=24.17.0'
pip install --no-cache-dir --upgrade 'python-multipart>=0.0.22'
pip install --no-cache-dir --upgrade 'orjson>=3.11.5'
pip install --no-cache-dir --upgrade 'pillow>=12.1.1'
pip install --no-cache-dir --upgrade 'python-dotenv>=1.2.2'
pip install --no-cache-dir --upgrade 'pypdf>=6.21.2'
pip install --no-cache-dir --upgrade 'pydantic-settings>=2.14.2'
# opentelemetry-instrumentation-fastapi 0.66b1 pins semantic-conventions 0.66b1, which pins
# opentelemetry-api==1.45.1 exactly, so the API cannot move without the instrumentation family.
pip install --no-cache-dir --upgrade \
  'opentelemetry-api==1.45.2' \
  'opentelemetry-sdk==1.45.2' \
  'opentelemetry-exporter-otlp==1.45.2' \
  'opentelemetry-instrumentation-fastapi==0.66b2'
pip install --no-cache-dir --upgrade 'setuptools==84.1.0'
pip install --no-cache-dir --upgrade 'msgpack==1.2.4'

apply_npm_patch() {
  local search_path="$1"
  local tarball="$2"
  local optional="${3:-0}"

  echo "Patching $search_path..."

  local tmp_dir
  tmp_dir=$(mktemp -d)
  tar -xzf "${SOURCE_DIR}/npm-patches/$tarball" -C "$tmp_dir"

  local replaced=0
  while IFS= read -r -d '' pkg_dir; do
    echo "  Replacing $pkg_dir"
    rm -rf "$pkg_dir"
    cp -r "$tmp_dir/package" "$pkg_dir"
    replaced=$((replaced + 1))
  done < <(find "$VENV/lib" -type d -path "*/nodejs_wheel/lib/node_modules/npm/node_modules/$search_path" -print0)

  rm -rf "$tmp_dir"

  if [ "$replaced" -eq 0 ]; then
    if [ "$optional" -eq 1 ]; then
      echo "  ! skipped $search_path (not present in nodejs_wheel tree)"
      return 0
    fi
    echo "Error: no nodejs_wheel paths matched for $search_path"
    exit 1
  fi
  echo "  ✓ $search_path patched successfully ($replaced path(s))"
}

apply_npm_patch "diff" "diff-8.0.3.tgz"
apply_npm_patch "tar" "tar-7.5.21.tgz"
apply_npm_patch "minimatch" "minimatch-11.0.8.tgz"
# minimatch 11.x depends on @isaacs/nonrecursive-glob-match; the tarball copy does not
# include node_modules, so install that dependency beside the patched minimatch tree.
install_npm_tarball_into() {
  local dest_dir="$1"
  local tarball="$2"
  local tmp_dir
  tmp_dir=$(mktemp -d)
  tar -xzf "${SOURCE_DIR}/npm-patches/$tarball" -C "$tmp_dir"
  mkdir -p "$(dirname "$dest_dir")"
  rm -rf "$dest_dir"
  cp -r "$tmp_dir/package" "$dest_dir"
  rm -rf "$tmp_dir"
}
while IFS= read -r -d '' mm_dir; do
  install_npm_tarball_into "$mm_dir/node_modules/@isaacs/nonrecursive-glob-match" "isaacs-nonrecursive-glob-match-1.1.0.tgz"
done < <(find "$VENV/lib" -type d -path '*/nodejs_wheel/lib/node_modules/npm/node_modules/minimatch' -print0)
apply_npm_patch "glob" "glob-14.0.2.tgz"
# glob 14 depends on path-scurry ^3. nodejs_wheel still ships 2.0.2 at the
# npm root, so install 3.0.0 where glob resolves it.
glob_patched=0
while IFS= read -r -d '' glob_dir; do
  install_npm_tarball_into "$glob_dir/node_modules/path-scurry" "path-scurry-3.0.0.tgz"
  glob_patched=$((glob_patched + 1))
done < <(find "$VENV/lib" -type d -path '*/nodejs_wheel/lib/node_modules/npm/node_modules/glob' -print0)
if [ "$glob_patched" -eq 0 ]; then
  echo "Error: no nodejs_wheel glob paths to install path-scurry into"
  exit 1
fi
apply_npm_patch "@isaacs/brace-expansion" "isaacs-brace-expansion-5.0.1.tgz" 1
apply_npm_patch "brace-expansion" "brace-expansion-5.0.12.tgz"
apply_npm_patch "ip-address" "ip-address-10.7.4.tgz"
apply_npm_patch "postcss-selector-parser" "postcss-selector-parser-7.1.6.tgz"
apply_npm_patch "tinyglobby/node_modules/picomatch" "picomatch-4.0.4.tgz"
apply_npm_patch "undici" "undici-6.29.1.tgz"
apply_npm_patch "@sigstore/core" "sigstore-core-3.2.1.tgz"
apply_npm_patch "@sigstore/verify" "sigstore-verify-3.1.1.tgz"
apply_npm_patch "sigstore" "sigstore-4.1.1.tgz"

pip install --no-cache-dir semantic_router --no-deps

# pip vendors urllib3 for its own HTTP stack; Scout indexes that tree as
# pkg:pypi/urllib3 even when site-packages already has the fixed wheel.
# Replace the vendor copy with the pinned runtime wheel so pip keeps
# working for consuming images and the SBOM does not retain a duplicate.
sp=$(echo "${VENV}/lib"/python*/site-packages)
URLLIB3_VER=$("${VENV}/bin/python" -c 'import urllib3; print(urllib3.__version__)')
rm -rf "$sp/pip/_vendor/urllib3"
cp -a "$sp/urllib3" "$sp/pip/_vendor/urllib3"
sed -i "s/^urllib3==.*/urllib3==${URLLIB3_VER}/" "$sp/pip/_vendor/vendor.txt"
CERTIFI_VER=$("${VENV}/bin/python" -c 'import certifi; print(certifi.__version__)')
rm -rf "$sp/pip/_vendor/certifi"
cp -a "$sp/certifi" "$sp/pip/_vendor/certifi"
sed -i "s/^certifi==.*/certifi==${CERTIFI_VER}/" "$sp/pip/_vendor/vendor.txt"
SETUPTOOLS_VER=$("${VENV}/bin/python" -c 'import setuptools; print(setuptools.__version__)')
rm -rf "$sp/pip/_vendor/setuptools" "$sp/pip/_vendor/pkg_resources"
cp -a "$sp/setuptools" "$sp/pip/_vendor/setuptools"
if [ -d "$sp/pkg_resources" ]; then
  cp -a "$sp/pkg_resources" "$sp/pip/_vendor/pkg_resources"
fi
sed -i "s/^setuptools==.*/setuptools==${SETUPTOOLS_VER}/" "$sp/pip/_vendor/vendor.txt"
if [ -f "$sp/pip/_vendor/bom.cdx.json" ]; then
  sed -i -E 's/pkg:pypi\/setuptools@[0-9.]+/pkg:pypi\/setuptools@'"${SETUPTOOLS_VER}"'/g' "$sp/pip/_vendor/bom.cdx.json"
  "${VENV}/bin/python" - "$sp/pip/_vendor/bom.cdx.json" "${URLLIB3_VER}" <<'PY'
import json, sys
path, ver = sys.argv[1], sys.argv[2]
with open(path) as f:
    bom = json.load(f)
found = False
want = f"pkg:pypi/urllib3@{ver}"
for comp in bom.get("components", []):
    if comp.get("name") != "urllib3":
        continue
    found = True
    comp["version"] = ver
    comp["purl"] = want
    comp["bom-ref"] = want
if not found:
    raise SystemExit("urllib3 component missing from pip vendor bom")
with open(path, "w") as f:
    json.dump(bom, f, indent=2)
    f.write("\n")
PY
  "${VENV}/bin/python" - "$sp/pip/_vendor/bom.cdx.json" "${CERTIFI_VER}" <<'PY'
import json, sys
path, ver = sys.argv[1], sys.argv[2]
with open(path) as f:
    bom = json.load(f)
found = False
want = f"pkg:pypi/certifi@{ver}"
for comp in bom.get("components", []):
    if comp.get("name") != "certifi":
        continue
    found = True
    comp["version"] = ver
    comp["purl"] = want
    comp["bom-ref"] = want
if not found:
    raise SystemExit("certifi component missing from pip vendor bom")
with open(path, "w") as f:
    json.dump(bom, f, indent=2)
    f.write("\n")
PY
  "${VENV}/bin/python" - "$sp/pip/_vendor/bom.cdx.json" "${SETUPTOOLS_VER}" <<'PY'
import json, sys
path, ver = sys.argv[1], sys.argv[2]
with open(path) as f:
    bom = json.load(f)
found = False
want = f"pkg:pypi/setuptools@{ver}"
for comp in bom.get("components", []):
    if comp.get("name") != "setuptools":
        continue
    found = True
    comp["version"] = ver
    comp["purl"] = want
    comp["bom-ref"] = want
if not found:
    raise SystemExit("setuptools component missing from pip vendor bom")
with open(path, "w") as f:
    json.dump(bom, f, indent=2)
    f.write("\n")
PY
fi
"${VENV}/bin/pip" --version

mkdir -p "${APP}/docker"
ENTRYPOINT="${SRC}/litellm/deploy/docker/docker-entrypoint.sh"
SCHEMA="${SRC}/litellm/schema.prisma"
test -f "${ENTRYPOINT}"
test -f "${SCHEMA}"
# Upstream consolidated both legacy scripts into one entrypoint and moved it.
# Keep the published image paths while carrying the current upstream behavior.
cp "${ENTRYPOINT}" "${APP}/docker/entrypoint.sh"
cp "${ENTRYPOINT}" "${APP}/docker/prod_entrypoint.sh"
cp "${SCHEMA}" "${APP}/schema.prisma"
chmod +x "${APP}/docker/entrypoint.sh" "${APP}/docker/prod_entrypoint.sh"

# The generated Prisma client bakes absolute paths for the schema and the query engines.
# They must name the runtime location (/usr/share/litellm), not the build staging root
# (${TARGET_DIR}), or the proxy cannot find its engines (catalog issue #513). Move the app
# directory to the runtime path for generation, then move it back, so the paths baked
# are real directories rather than links the generator could resolve away.
PRISMA_RUNTIME_APP=/usr/share/litellm
test ! -e "${PRISMA_RUNTIME_APP}"
mv "${APP}" "${PRISMA_RUNTIME_APP}"
export PRISMA_HOME_DIR="${PRISMA_RUNTIME_APP}"
python3 -m prisma generate --schema "${PRISMA_RUNTIME_APP}/schema.prisma"
mv "${PRISMA_RUNTIME_APP}" "${APP}"
test -f "${APP}/schema.prisma"

# Offline `prisma migrate deploy` runs the CLI from a stable path under the cache, not the
# versioned hash directory the engine download created.
prisma_binaries="${APP}/.cache/prisma-python/binaries"
mapfile -t prisma_node_modules < <(find "${prisma_binaries}" -mindepth 3 -maxdepth 3 -type d -name node_modules)
test "${#prisma_node_modules[@]}" -eq 1
test -x "${prisma_node_modules[0]}/.bin/prisma"
ln -sfn "$(realpath --relative-to="${prisma_binaries}" "${prisma_node_modules[0]}")" "${prisma_binaries}/node_modules"
test -x "${prisma_binaries}/node_modules/.bin/prisma"

find "${VENV}" \( -type d -a \( -name test -o -name tests \) \) -prune -exec rm -rf {} + || true

# Precompile the venv and keep __pycache__. The runtime user cannot write under the
# root-owned venv, so bytecode is never cached at runtime and every cold start would
# compile LiteLLM's source on import. checked-hash keeps each pyc valid regardless of
# file mtimes, and -s strips the staging root so code objects name the runtime paths.
"${VENV}/bin/python" -m compileall -q -f -s "${TARGET_DIR}" --invalidation-mode checked-hash "${VENV}/lib"
proxy_pyc="$(find "${VENV}/lib/python"*/site-packages/litellm/proxy/__pycache__ -name 'proxy_server.cpython-*.pyc' -print -quit)"
test -n "${proxy_pyc}"

for f in "${VENV}/bin"/*; do
  [ -f "$f" ] || continue
  read -r line < "$f" || true
  case "$line" in
    "#!${TARGET_DIR}"*) sed -i "1s|#!${TARGET_DIR}|#!|" "$f" ;;
  esac
done

test -e "${VENV}/bin/litellm"
ln -sf ../lib/litellm/bin/litellm "${TARGET_DIR}/usr/bin/litellm"

# nodejs-wheel-binaries pins the node it was built with (24.19.0 on PyPI, which has no
# newer stable release), so its binary carries node CVEs that pip cannot fix. Replace
# it with the tracked dhi.io nodejs-24 package; the wheel keeps supplying npm's tree.
# The deb depends on nodejs-24, so /usr/bin/node exists at runtime.
node_bin="${SITE_PACKAGES}/nodejs_wheel/bin/node"
test -f "${node_bin}"
test -x /usr/bin/node
ln -sfn /usr/bin/node "${node_bin}"
test "$(readlink -f "${node_bin}")" = "$(readlink -f /usr/bin/node)"

# The proxy runs prisma's migrations with this node; expose it on the venv PATH.
# Linked after the shebang rewrite above, which reads the first line of each bin entry.
ln -sfn /usr/bin/node "${VENV}/bin/node"
test -x "${VENV}/bin/node"

cat > "${TARGET_DIR}/usr/bin/supervisord" << 'EOF'
#!/bin/bash
echo "The 'supervisor' package is not installed in the DHI litellm image, and is not supported by default."
exit 1
EOF
chmod +x "${TARGET_DIR}/usr/bin/supervisord"

mkdir -p /opt/docker/sbom/litellm
chmod -R 0777 /opt/docker/sbom
