#!/bin/bash
# Stage the Jupyter web app under ${TARGET_DIR}/usr/lib/kubeflow-jupyter-web-app,
# shared by the debian-13 and alpine-3.24 leaves. One phase per pipeline step:
#
#   build-jwa.sh inputs     check the pinned inputs before anything is built
#   build-jwa.sh app        copy entrypoint.py and apps/ from the checkout
#   build-jwa.sh npm-prepare snapshot upstream locks and split out the Angular migration
#   build-jwa.sh npm-migrated  check and snapshot the migrated locks
#   build-jwa.sh npm-check  check the final locks against the migration snapshot
#   build-jwa.sh frontend-deps  install both locked npm trees
#   build-jwa.sh frontend   check both patched npm trees, then build the library and frontend
#   build-jwa.sh venv       build the venv at its final path
#   build-jwa.sh unittest   run upstream's backend unit tests, then drop them
#   build-jwa.sh notices    install the license and notice files
#   build-jwa.sh sbom-prep  reinstall the production npm trees for the scan
#   build-jwa.sh sbom-stage check the SBOM documents and copy them in
#
# ${...} is not expanded here, so the definition must export:
#   SOURCE_DIR  - work dir with the checkout (notebooks/), lock, constraints,
#                 font manifest, sdist/ and roboto-LICENSE.txt
#   TARGET_DIR  - package root
#   PYTHON_BIN  - interpreter path, e.g. /usr/bin/python3.12 (venv phase)
#   DOC_DIR     - doc path inside the package, e.g. /usr/share/doc/<package>
set -eux -o pipefail

: "${SOURCE_DIR:?SOURCE_DIR is required}"
: "${TARGET_DIR:?TARGET_DIR is required}"

CRUD="${SOURCE_DIR}/notebooks/components/crud-web-apps"
LIB="${CRUD}/common/frontend/kubeflow-common-lib"
FE="${CRUD}/jupyter/frontend"
ROOT="${TARGET_DIR}/usr/lib/kubeflow-jupyter-web-app"
VENV="${ROOT}/venv"
APP="${ROOT}/src"
STATIC="${APP}/apps/default/static"
LOCK="${SOURCE_DIR}/requirements-lock.txt"
CONSTRAINTS="${SOURCE_DIR}/build-constraints.txt"
SBOM_SRC="${SOURCE_DIR}/sbom-src"
FONTS="${LIB}/projects/kubeflow/src/assets/fonts"

export NG_CLI_ANALYTICS=false
export UV_PYTHON_DOWNLOADS=never
export UV_LINK_MODE=copy

# Comments stripped, so sha256sum --strict accepts the list.
font_manifest() {
  grep -v -e '^#' -e '^$' "${SOURCE_DIR}/roboto-fonts.sha256"
}

# The hashes listed under one package of requirements-lock.txt.
lock_hashes() {
  awk -v pkg="$1" '
    $0 ~ "^" pkg "==" { inblock = 1; next }
    inblock && /^[^ ]/ { inblock = 0 }
    inblock && /--hash=sha256:/ { sub(/.*--hash=sha256:/, ""); sub(/[^0-9a-f].*/, ""); print }
  ' "${LOCK}"
}

lock_version() {
  awk -v pkg="$1" '$0 ~ "^" pkg "==" { sub("^" pkg "==", ""); sub(/[ ;\\].*/, ""); print; exit }' "${LOCK}"
}

# Output is captured before every grep -q in this script: grep -q exits on
# the first hit and SIGPIPEs its producer, which set -o pipefail turns into a
# failed (or, inside if, a silently false) test.
assert_needed() {
  local pattern="$1" lib="$2" so out
  so=$(find "${VENV}/lib" -path "${pattern}" -name '*.so')
  test -n "${so}"
  test "$(printf '%s\n' "${so}" | wc -l)" -eq 1
  out=$(mktemp)
  readelf -d "${so}" > "${out}"
  if ! grep -qF "Shared library: [${lib}]" "${out}"; then
    echo "${so} does not link ${lib}:" >&2
    grep NEEDED "${out}" >&2
    exit 1
  fi
  rm "${out}"
}

phase_inputs() {
  local sdist sum version crate_header crate_lock
  # cryptography is compiled from this exact sdist, and the -rust SBOM scans
  # its Cargo.lock, so it must be the file the lock pins.
  set -- "${SOURCE_DIR}"/sdist/cryptography-*.tar.gz
  test "$#" -eq 1
  test -f "$1"
  sdist="$1"
  version=$(lock_version cryptography)
  test -n "${version}"
  test "$(basename "${sdist}")" = "cryptography-${version}.tar.gz"
  sum=$(sha256sum "${sdist}" | cut -d' ' -f1)
  if ! grep -qx "${sum}" <<< "$(lock_hashes cryptography)"; then
    echo "sdist ${sdist} (${sum}) is not a cryptography==${version} hash in requirements-lock.txt" >&2
    exit 1
  fi

  mkdir -p "${SBOM_SRC}/cryptography"
  tar -xzf "${sdist}" -C "${SBOM_SRC}/cryptography" --strip-components=1
  grep -qx "Version: ${version}" "${SBOM_SRC}/cryptography/PKG-INFO"
  test -f "${SBOM_SRC}/cryptography/Cargo.lock"
  crate_header=$(awk '/^#   cryptography-rust / { print $3 }' "${LOCK}")
  test -n "${crate_header}"
  crate_lock=$(awk '/^name = "cryptography-rust"$/ { getline; gsub(/version = |"/, ""); print }' "${SBOM_SRC}/cryptography/Cargo.lock")
  if [ "${crate_lock}" != "${crate_header}" ]; then
    echo "Cargo.lock pins cryptography-rust ${crate_lock}, requirements-lock.txt header says ${crate_header}" >&2
    exit 1
  fi
  if grep -qx 'name = "openssl-src"' "${SBOM_SRC}/cryptography/Cargo.lock"; then
    echo "cryptography Cargo.lock vendors openssl-src" >&2
    exit 1
  fi

  # The roboto spdx entry and NOTICE describe these exact files.
  font_manifest > "${SOURCE_DIR}/roboto-fonts.list"
  (cd "${FONTS}" && sha256sum --strict -c "${SOURCE_DIR}/roboto-fonts.list")
  diff <(cd "${FONTS}" && ls) <(awk '{ print $2 }' "${SOURCE_DIR}/roboto-fonts.list" | sort)
}

phase_app() {
  local backend="${CRUD}/jupyter/backend"
  test -f "${backend}/entrypoint.py"
  test -d "${backend}/apps/default"
  test ! -e "${backend}/apps/default/static"
  mkdir -p "${APP}"
  cp -a "${backend}/entrypoint.py" "${APP}/"
  cp -a "${backend}/apps" "${APP}/apps"
  if [ -n "$(find "${APP}" -name __pycache__)" ]; then
    echo "checkout carries __pycache__" >&2
    exit 1
  fi
}

phase_npm_locks() {
  local phase="$1" id root bumps snapshot="${SOURCE_DIR}/npm-locks" npm
  mkdir -p "${snapshot}"
  npm=$(command -v npm)
  for id in common-lib frontend; do
    root="${LIB}"
    if [ "${id}" = frontend ]; then root="${FE}"; fi
    bumps="${SOURCE_DIR}/patch/npm-bumps-${id}.json"
    case "${phase}" in
      prepare)
        cp "${root}/package-lock.json" "${snapshot}/${id}-upstream.json"
        jq -e '[.[] | select(.group == "angular-20")] | select(length > 0)' "${bumps}" \
          > "${snapshot}/${id}-migration-bumps.json"
        jq -e '[.[] | select(.group != "angular-20")] | select(length > 0)' "${bumps}" \
          > "${snapshot}/${id}-remaining-bumps.json"
        ;;
      migrated)
        node "${SOURCE_DIR}/check-npm-lock.cjs" "${npm}" \
          "${snapshot}/${id}-upstream.json" "${root}/package-lock.json" angular-20
        cp "${root}/package-lock.json" "${snapshot}/${id}-migrated.json"
        ;;
      check)
        node "${SOURCE_DIR}/check-npm-lock.cjs" "${npm}" \
          "${snapshot}/${id}-migrated.json" "${root}/package-lock.json" strict
        ;;
    esac
  done
}

phase_frontend_deps() {
  local root
  for root in "${LIB}" "${FE}"; do
    cd "${root}"
    npm ci --fund=false --audit=false
    # Angular 20.3.34 is the first release line whose releases fix every
    # advisory the 19.2 line is tracked against (README.md, Angular 20
    # frontend). The floor is checked here and in the shipped SBOM by the tests.
    node -e 'const [a, b, c] = require("@angular/common/package.json").version.split(".").map(Number); if (a !== 20 || b !== 3 || c < 34) { throw new Error("@angular/common " + a + "." + b + "." + c + " is below 20.3.34") }'
  done
}

phase_frontend() {
  local f sum root
  for root in "${LIB}" "${FE}"; do
    cd "${root}"
    cp "${SOURCE_DIR}/xsrf-check.mjs" ./xsrf-check.mjs
    node ./xsrf-check.mjs
    rm ./xsrf-check.mjs
  done

  cd "${LIB}"
  npm run build
  test -f "${LIB}/dist/kubeflow/package.json"

  cd "${FE}"
  test ! -e node_modules/kubeflow
  cp -a "${LIB}/dist/kubeflow" node_modules/kubeflow
  npm run build -- --output-path=./dist/default --configuration=production
  test -s dist/default/index.html

  # @kubernetes/client-node is imported for model types only. Its runtime
  # (serializer, kubeconfig loader) must not reach the bundle.
  if grep -lE 'ObjectSerializer|attributeTypeMap|KubeConfig' dist/default/*.js; then
    echo "@kubernetes/client-node runtime code is in the bundle" >&2
    exit 1
  fi

  # Every Roboto file the build copies must be one of the manifest's fonts.
  diff <(cd dist/default/assets/fonts && ls) <(awk '{ print $2 }' "${SOURCE_DIR}/roboto-fonts.list" | sort)
  (cd dist/default/assets/fonts && sha256sum --strict -c "${SOURCE_DIR}/roboto-fonts.list")
  set -- dist/default/roboto-*.woff2
  test "$#" -eq 21
  for f in "$@"; do
    sum=$(sha256sum "${f}" | cut -d' ' -f1)
    grep -q "^${sum}  " "${SOURCE_DIR}/roboto-fonts.list"
  done

  # Material Icons fonts must be the locked npm package's own files.
  sha256sum node_modules/material-icons/iconfont/* | cut -d' ' -f1 > "${SOURCE_DIR}/material-icons.sums"
  set -- dist/default/material-icons*.woff*
  test "$#" -gt 0
  for f in "$@"; do
    sum=$(sha256sum "${f}" | cut -d' ' -f1)
    grep -qx "${sum}" "${SOURCE_DIR}/material-icons.sums"
  done
  test -s node_modules/material-icons/LICENSE
  cp node_modules/material-icons/LICENSE "${SOURCE_DIR}/material-icons-LICENSE"

  test -d "${APP}/apps/default"
  cp -a dist/default "${STATIC}"
}

phase_venv() {
  : "${PYTHON_BIN:?PYTHON_BIN is required}"
  local site f leaks tests

  # Link the distro libraries instead of the copies the sdists and wheels
  # bundle; the readelf checks below fail if a build falls back.
  export OPENSSL_NO_VENDOR=1 OPENSSL_STATIC=0
  export GEVENTSETUP_EMBED=0
  export PYYAML_FORCE_LIBYAML=1

  uv venv "${VENV}" --python "${PYTHON_BIN}"

  # Lock only, no resolver. --find-links offers the sdist inputs checked;
  # its hash is the lock's, so the build uses those bytes whichever index
  # serves them. greenlet's musllinux wheel carries its own libstdc++ and
  # libgcc_s under greenlet.libs, so it builds from source on both leaves.
  uv pip install --python "${VENV}/bin/python" \
    --no-deps --require-hashes \
    --no-binary cryptography --no-binary gevent --no-binary pyyaml --no-binary cffi \
    --no-binary greenlet \
    --find-links "${SOURCE_DIR}/sdist" \
    --build-constraints "${CONSTRAINTS}" \
    -r "${LOCK}"
  # The common backend is a local directory, so there is no hash to require.
  # Its dist-info is what crud_backend/metrics.py reads for app_info.
  uv pip install --python "${VENV}/bin/python" --no-deps \
    --build-constraints "${CONSTRAINTS}" \
    "${CRUD}/common/backend"
  # Installed Requires-Dist must match the lock (patch missed, or upstream
  # added a dependency).
  uv pip check --python "${VENV}/bin/python"

  site=$(find "${VENV}/lib" -maxdepth 2 -type d -name site-packages)
  test -d "${site}"
  test -f "${site}/kubeflow/kubeflow/crud_backend/__init__.py"

  assert_needed '*/cryptography/hazmat/bindings/_rust*' libssl.so.3
  assert_needed '*/cryptography/hazmat/bindings/_rust*' libcrypto.so.3
  assert_needed '*/site-packages/_cffi_backend*' libffi.so.8
  assert_needed '*/yaml/_yaml*' libyaml-0.so.2
  assert_needed '*/gevent/libev/corecext*' libev.so.4
  assert_needed '*/gevent/libev/_corecffi*' libev.so.4
  assert_needed '*/gevent/libuv/_corecffi*' libuv.so.1
  assert_needed '*/gevent/resolver/cares*' libcares.so.2
  assert_needed '*/greenlet/_greenlet*' libstdc++.so.6
  # auditwheel puts vendored shared libraries in <dist>.libs.
  if [ -n "$(find "${site}" -maxdepth 1 -name '*.libs')" ]; then
    echo "a wheel bundles its own shared libraries:" >&2
    find "${site}" -maxdepth 1 -name '*.libs' >&2
    exit 1
  fi

  # activate* sets VIRTUAL_ENV to the staging path; nothing runs them. The
  # .bat files are their Windows counterparts.
  set -- "${VENV}"/bin/activate* "${VENV}/bin/deactivate.bat" "${VENV}/bin/pydoc.bat"
  test -e "$1"
  rm -- "$@"
  # direct_url.json records the checkout path of the common backend.
  set -- "${site}"/*.dist-info/direct_url.json
  test -e "$1"
  rm -- "$@"
  # Test suites and test-support packages, not imported at runtime.
  test -d "${site}/greenlet/tests"
  test -d "${site}/gevent/tests"
  test -d "${site}/gevent/testing"
  tests=$(find "${site}" -type d \( -name tests -o -name testing \) -prune)
  printf '%s\n' "${tests}" | sed "s|^${site}/||" | sort
  printf '%s\n' "${tests}" | xargs rm -r
  test ! -e "${site}/gevent/testing"

  # Console scripts start with #!${VENV}/bin/python; strip the staging prefix.
  for f in "${VENV}/bin"/*; do
    [ -f "$f" ] && [ ! -L "$f" ] || continue
    read -r line < "$f" || true
    case "$line" in
      "#!${TARGET_DIR}"*) sed -i "1s|#!${TARGET_DIR}|#!|" "$f" ;;
    esac
  done
  test -x "${VENV}/bin/gunicorn"
  test -x "${VENV}/bin/gunicornc"
  grep -qx '#!/usr/lib/kubeflow-jupyter-web-app/venv/bin/python' <<< "$(head -n1 "${VENV}/bin/gunicorn")"
  for f in pip pip3 easy_install wheel; do
    test ! -e "${VENV}/bin/${f}"
  done
  test ! -d "${site}/pip"
  test ! -d "${site}/setuptools"

  # Byte-compile with the installed path recorded and hash-checked pycs, so
  # the files stay valid whatever mtimes the package archive applies. Any
  # pyc already present names the staging path and compileall would keep it.
  echo "pre-existing __pycache__:"
  find "${VENV}" -type d -name __pycache__ -prune -print | sed "s|^${VENV}/||" | sort
  find "${VENV}" -type d -name __pycache__ -prune -exec rm -r {} +
  "${VENV}/bin/python" -m compileall -q -j 0 --invalidation-mode checked-hash \
    -s "${TARGET_DIR}" -p / "${site}"

  # Anything still holding the venv, checkout or work-dir path would break
  # or leak at runtime. Full paths only: ${TARGET_DIR} and ${SOURCE_DIR}
  # alone are short strings (/out, /src) that show up in Cython modules and
  # sourcemaps.
  leaks=$(grep -rlF -e "${VENV}" -e "${SOURCE_DIR}/notebooks" -e "${SOURCE_DIR}/sdist" \
    -e "${SOURCE_DIR}/sbom-src" "${VENV}" "${APP}" || true)
  if [ -n "${leaks}" ]; then
    echo "build-time path still present in:" >&2
    echo "${leaks}" >&2
    exit 1
  fi
  leaks=$(find "${VENV}" \( -path "${VENV}/bin/*" -o -name pyvenv.cfg -o -name '*.pth' -o -name RECORD \) -type f \
    -exec grep -lE '(^|[^a-z_.-])/src/' {} + || true)
  if [ -n "${leaks}" ]; then
    echo "upstream /src path present in:" >&2
    echo "${leaks}" >&2
    exit 1
  fi
}

phase_unittest() {
  local tests kubeconfig
  # Upstream's backend suite (backend Makefile `unittest`) on the staged app
  # and the built venv; the test modules do not ship. crud_backend loads a
  # kubeconfig at import, so the suite gets a stub one.
  tests=$(find "${APP}" -name '*_test.py' | sort)
  test -n "${tests}"
  kubeconfig=$(mktemp)
  printf '%s\n' 'apiVersion: v1' 'kind: Config' 'current-context: stub' \
    'clusters: [{name: stub, cluster: {server: "https://127.0.0.1:6443"}}]' \
    'contexts: [{name: stub, context: {cluster: stub, user: stub}}]' \
    'users: [{name: stub, user: {token: stub}}]' > "${kubeconfig}"
  (cd "${APP}" && KUBECONFIG="${kubeconfig}" PYTHONDONTWRITEBYTECODE=1 \
    "${VENV}/bin/python" -m unittest discover --pattern '*_test.py' -v)
  rm -f -- "${kubeconfig}"
  printf '%s\n' "${tests}" | xargs rm --
  test -z "$(find "${APP}" -name '*_test.py' -o -name __pycache__)"
}

phase_notices() {
  : "${DOC_DIR:?DOC_DIR is required}"
  local doc="${TARGET_DIR}${DOC_DIR}"
  install -d "${doc}/third-party/roboto" "${doc}/third-party/material-icons"
  install -m 0644 "${SOURCE_DIR}/notebooks/LICENSE" "${doc}/LICENSE"
  grep -q 'Apache License' "${doc}/LICENSE"
  install -m 0644 "${SOURCE_DIR}/roboto-LICENSE.txt" "${doc}/third-party/roboto/LICENSE.txt"
  # nameID 0 of every font file, verbatim (roboto-fonts.sha256).
  printf '%s\n' \
    'Roboto 2.137 web fonts, shipped under' \
    '/usr/lib/kubeflow-jupyter-web-app/src/apps/default/static/' \
    '' \
    'Copyright 2011 Google Inc. All Rights Reserved.' \
    > "${doc}/third-party/roboto/NOTICE"
  chmod 0644 "${doc}/third-party/roboto/NOTICE"
  install -m 0644 "${SOURCE_DIR}/material-icons-LICENSE" "${doc}/third-party/material-icons/LICENSE"
}

phase_sbom_prep() {
  local root name
  # Only production dependencies reach the bundle. node_modules alone is
  # scanned: the root package.json files would add the projects themselves
  # (frontend, kubeflow), which are not registry packages.
  for root in "${LIB}" "${FE}"; do
    cd "${root}"
    npm ci --omit=dev --ignore-scripts --fund=false --audit=false
    case "${root}" in
      "${LIB}") name=kubeflow-common-lib ;;
      *) name=jupyter-frontend ;;
    esac
    mkdir -p "${SBOM_SRC}/frontend/${name}"
    mv node_modules "${SBOM_SRC}/frontend/${name}/node_modules"
  done
  test -f "${SBOM_SRC}/frontend/jupyter-frontend/node_modules/monaco-editor/package.json"
  test -f "${SBOM_SRC}/frontend/jupyter-frontend/node_modules/material-icons/package.json"
  test ! -e "${SBOM_SRC}/frontend/jupyter-frontend/node_modules/@angular/cli"
}

# name@version pairs of an SPDX document's packages.
spdx_pairs() {
  jq -r '.packages[] | select(.versionInfo != null) | "\(.name)@\(.versionInfo)"' "$1" | sort -u
}

phase_sbom_stage() {
  local docs=/opt/docker/sbom d doc missing pkg ver
  for d in kubeflow-jupyter-web-app kubeflow-jupyter-web-app-python kubeflow-jupyter-web-app-frontend \
    kubeflow-jupyter-web-app-rust kubeflow-jupyter-web-app-rust-std roboto; do
    test -s "${docs}/${d}/.spdx.${d}.json"
  done

  # Every crate of the scanned Cargo.lock, at its locked version.
  doc="${docs}/kubeflow-jupyter-web-app-rust/.spdx.kubeflow-jupyter-web-app-rust.json"
  missing=$(comm -23 \
    <(awk '/^\[\[package\]\]/ { n = "" } /^name = / { gsub(/name = |"/, ""); n = $0 }
          /^version = / && n != "" { gsub(/version = |"/, ""); print n "@" $0 }' \
        "${SBOM_SRC}/cryptography/Cargo.lock" | sort -u) \
    <(spdx_pairs "${doc}"))
  if [ -n "${missing}" ]; then
    echo "crates missing from the -rust document:" >&2
    echo "${missing}" >&2
    exit 1
  fi
  if grep -q '^openssl-src@' <<< "$(spdx_pairs "${doc}")"; then
    echo "-rust document lists openssl-src" >&2
    exit 1
  fi

  # Every locked distribution, plus the common backend.
  doc="${docs}/kubeflow-jupyter-web-app-python/.spdx.kubeflow-jupyter-web-app-python.json"
  missing=$(comm -23 \
    <({ grep -E '^[a-z0-9]' "${LOCK}" | sed -E 's/[ ;\\].*//; s/==/@/'; echo kubeflow@1.2; } | sort -u) \
    <(jq -r '.packages[] | select(.versionInfo != null)
        | "\(.name | ascii_downcase | gsub("[._]"; "-"))@\(.versionInfo)"' "${doc}" | sort -u))
  if [ -n "${missing}" ]; then
    echo "distributions missing from the -python document:" >&2
    echo "${missing}" >&2
    exit 1
  fi

  # The fonts and editor copied into static/ come from these locked packages.
  doc="${docs}/kubeflow-jupyter-web-app-frontend/.spdx.kubeflow-jupyter-web-app-frontend.json"
  for pkg in material-icons monaco-editor; do
    ver=$(jq -r .version "${SBOM_SRC}/frontend/jupyter-frontend/node_modules/${pkg}/package.json")
    grep -qx "${pkg}@${ver}" <<< "$(spdx_pairs "${doc}")"
  done
  # typescript and @angular/compiler-cli stay: upstream's locks resolve them
  # as production through @angular/localize's peer dependency.
  if grep -qE '^(@angular/cli|@angular-devkit/build-angular)@' <<< "$(spdx_pairs "${doc}")"; then
    echo "-frontend document lists build tooling" >&2
    exit 1
  fi

  mkdir -p "${TARGET_DIR}/opt/docker/sbom"
  for d in kubeflow-jupyter-web-app kubeflow-jupyter-web-app-python kubeflow-jupyter-web-app-frontend \
    kubeflow-jupyter-web-app-rust kubeflow-jupyter-web-app-rust-std roboto; do
    cp -a "${docs}/${d}" "${TARGET_DIR}/opt/docker/sbom/"
  done
}

case "${1:-}" in
  inputs) phase_inputs ;;
  app) phase_app ;;
  npm-prepare) phase_npm_locks prepare ;;
  npm-migrated) phase_npm_locks migrated ;;
  npm-check) phase_npm_locks check ;;
  frontend-deps) phase_frontend_deps ;;
  frontend) phase_frontend ;;
  venv) phase_venv ;;
  unittest) phase_unittest ;;
  notices) phase_notices ;;
  sbom-prep) phase_sbom_prep ;;
  sbom-stage) phase_sbom_stage ;;
  *)
    echo "usage: $0 inputs|app|npm-prepare|npm-migrated|npm-check|frontend-deps|frontend|venv|unittest|notices|sbom-prep|sbom-stage" >&2
    exit 2
    ;;
esac
