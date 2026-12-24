#!/bin/bash
# Build the visualization server venv at the path it has once the deb is
# installed, and copy the KFP application files into it.
# ${...} is not expanded here, so the definition must export:
#   SOURCE_DIR    - work dir with the KFP checkout, the lock and build constraints
#   TARGET_DIR    - package root
#   PYTHON_BIN    - interpreter path, /usr/bin/python3.11
#   PACKAGE_NAME  - kubeflow-pipelines-visualization-server-<minor>
#   LINE          - KFP minor line (2.17 or 2.18); selects the lock and bumps
set -eux -o pipefail

: "${SOURCE_DIR:?SOURCE_DIR is required}"
: "${TARGET_DIR:?TARGET_DIR is required}"
: "${PYTHON_BIN:?PYTHON_BIN is required}"
: "${PACKAGE_NAME:?PACKAGE_NAME is required}"
: "${LINE:?LINE is required}"

VIS="${SOURCE_DIR}/kubeflow-pipelines/backend/src/apiserver/visualization"
LOCK="${SOURCE_DIR}/requirements-lock-${LINE}.txt"
BUMPS="${SOURCE_DIR}/patch/python-bumps-${LINE}.json"
APP="${TARGET_DIR}/usr/lib/${PACKAGE_NAME}"

test -f "${VIS}/server.py"
test -f "${LOCK}"
test -f "${BUMPS}"

# The lock must hold exactly upstream's pins for this tag, except the
# packages python-bumps raised. A new KFP patch tag that re-pins anything
# fails here until the lock is regenerated.
"${PYTHON_BIN}" - "${LOCK}" "${VIS}/requirements.txt" "${BUMPS}" <<'EOF'
import json, re, sys

pin = re.compile(r"^([A-Za-z0-9][A-Za-z0-9._-]*)(\[[^\]]*\])?==([^\s;\\]+)")

def pins(path):
    out = {}
    for line in open(path):
        m = pin.match(line)
        if m:
            out[re.sub(r"[-_.]+", "-", m.group(1)).lower()] = m.group(3)
    return out

lock, upstream = pins(sys.argv[1]), pins(sys.argv[2])
entries = json.load(open(sys.argv[3]))
bumps = {re.sub(r"[-_.]+", "-", b["package"]).lower(): b["version"] for b in entries}
# "additive": true marks a pin upstream's requirements.txt does not carry
# (python/bump re-emits it from the build constraints). The test helper
# applies the same rule to the committed lock.
additive = {re.sub(r"[-_.]+", "-", b["package"]).lower() for b in entries if b.get("additive") is True}
bad = []
for name in sorted(set(lock) | set(upstream)):
    want = bumps.get(name, upstream.get(name))
    if lock.get(name) != want:
        bad.append(f"{name}: lock={lock.get(name)} upstream={upstream.get(name)} bump={bumps.get(name)}")
for name in sorted(bumps):
    if name in additive:
        if name in upstream:
            bad.append(f"{name}: marked additive but upstream pins it; drop the marker")
        if lock.get(name) != bumps[name]:
            bad.append(f"{name}: additive bump {bumps[name]} is not pinned in the regenerated lock (lock={lock.get(name)})")
    elif name not in lock:
        bad.append(f"{name}: bumped but not in the regenerated lock; misspelled or stale bump")
if bad or not upstream:
    print("lock drifted from upstream requirements.txt:", *bad, sep="\n  ", file=sys.stderr)
    sys.exit(1)
print(f"lock matches upstream: {len(upstream)} pins, {len(bumps)} bumped")
EOF

# No UV_COMPILE_BYTECODE: every __pycache__ is deleted below.
export UV_PYTHON_DOWNLOADS=never UV_NO_CACHE=1

# grpcio links HSP OpenSSL, zlib and c-ares instead of its vendored
# BoringSSL, zlib and c-ares.
export GRPC_PYTHON_BUILD_SYSTEM_OPENSSL=1 GRPC_PYTHON_BUILD_SYSTEM_ZLIB=1 GRPC_PYTHON_BUILD_SYSTEM_CARES=1
GRPC_PYTHON_BUILD_EXT_COMPILER_JOBS="$(nproc)"
export GRPC_PYTHON_BUILD_EXT_COMPILER_JOBS
# HSP python's sysconfig CFLAGS carry -fno-delete-null-pointer-checks, and
# with it GCC refuses to fold the function-pointer == nullptr test in
# grpcio's vendored abseil 20250512 (hash_policy_traits.h:159 "is not a
# constant expression"; GCC PR 71962, abseil-cpp issue 1634). This variable
# replaces grpcio 1.74.0's own Linux defaults (setup.py), so they are
# repeated; recheck them on a grpcio bump (check-bundled.py fails on one
# until the inventory is re-derived). The last flag wins over sysconfig's,
# for grpcio only.
export GRPC_PYTHON_CFLAGS="-std=c++17 -fvisibility=hidden -fno-wrapv -fno-exceptions -fdelete-null-pointer-checks"
# pyzmq links HSP libzmq, found through pkg-config. ZMQ_PREFIX=/usr would
# search only /usr/lib and miss the multiarch directory. PYZMQ_NO_BUNDLE fails
# the build instead of downloading and bundling libzmq when it is not found.
# No RPATH: libzmq is in the default search path.
export PYZMQ_NO_BUNDLE=1 PYZMQ_LIBZMQ_RPATH=0

mkdir -p "$(dirname "${APP}")"
uv venv "${APP}" --python "${PYTHON_BIN}"

# Lock only, no resolver. Every wheel and sdist is hash-checked, and the sdist
# build backends come from the hashed build constraints.
uv pip install --python "${APP}/bin/python" \
  --no-deps --require-hashes \
  --no-binary grpcio --no-binary pyzmq \
  --build-constraints "${SOURCE_DIR}/build-constraints.txt" \
  -r "${LOCK}"
uv pip check --python "${APP}/bin/python"

SITE="${APP}/lib/python3.11/site-packages"

cygrpc=$(echo "${SITE}"/grpc/_cython/cygrpc.cpython-311-*.so)
test -f "${cygrpc}"
needed=$(readelf -d "${cygrpc}" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p')
for lib in libssl.so.3 libcrypto.so.3 libz.so.1 libcares.so.2; do
  grep -qxF "${lib}" <<<"${needed}" || { echo "cygrpc does not link ${lib}" >&2; exit 1; }
done
if strings -a "${cygrpc}" | grep -qiF boringssl; then
  echo "cygrpc still contains BoringSSL" >&2
  exit 1
fi

test ! -e "${SITE}/pyzmq.libs"
zmqext=$(echo "${SITE}"/zmq/backend/cython/_zmq.cpython-311-*.so)
test -f "${zmqext}"
readelf -d "${zmqext}" | grep -qF '[libzmq.so.5]' || { echo "pyzmq does not link libzmq.so.5" >&2; exit 1; }
test "$("${APP}/bin/python" -c 'import zmq; print(zmq.zmq_version())')" = "4.3.5"

# uv seeds no pip; upstream's image uninstalls it too.
test ! -e "${SITE}/pip"

# Loader fix for the TensorFlow/gRPC crash (see README, Workaround: RTLD_DEEPBIND).
# TensorFlow's libtensorflow_framework.so.2 statically links BoringSSL and is
# dlopen'd RTLD_GLOBAL, so its SSL_*/EVP_*/CRYPTO_* exports preempt the system
# libssl.so.3 and libcrypto.so.3 that cygrpc imports. RTLD_DEEPBIND makes each
# extension resolve its own DT_NEEDED first. The .pth runs at every interpreter
# start in this venv, so the server and the Jupyter kernels it spawns both get it.
printf '%s\n' 'import os, sys; sys.setdlopenflags(sys.getdlopenflags() | os.RTLD_DEEPBIND)' > "${SITE}/dhi_rtld_deepbind.pth"
"${APP}/bin/python" -c 'import os, sys; assert sys.getdlopenflags() & os.RTLD_DEEPBIND, "RTLD_DEEPBIND not set at startup"'

# Application files. Upstream's Dockerfile copies the whole directory to /src;
# its unit tests, their requirements, the snapshots, the lock helper and
# .gitignore are not used at runtime. requirements.in/.txt are not read either,
# and scanners would report their pins over the installed, bumped versions.
# rm without -f: a file upstream moves or renames fails the build instead of
# shipping silently.
cp -a "${VIS}" "${APP}/src"
rm "${APP}/src/.gitignore" \
  "${APP}/src/requirements.in" \
  "${APP}/src/requirements.txt" \
  "${APP}/src/requirements-test.txt" \
  "${APP}/src/test_exporter.py" \
  "${APP}/src/test_server.py" \
  "${APP}/src/update_requirements.sh"
rm -r "${APP}/src/snapshots"
case "${LINE}" in
  2.17) test ! -e "${APP}/src/test_runtime_image.py" ;;
  *) rm "${APP}/src/test_runtime_image.py" ;;
esac
# .python-version is upstream's pyenv pin (3.11.14 on 2.18.1), read by no
# runtime path; 2.18.0 did not ship it, so 2.18.1 removes it by exact name.
case "${LINE}" in
  2.17) test ! -e "${APP}/src/.python-version" ;;
  *) rm "${APP}/src/.python-version" ;;
esac
shipped=$(cd "${APP}/src" && find . -mindepth 1 | LC_ALL=C sort | tr '\n' ' ')
expected="./README.md ./exporter.py ./server.py ./templates ./templates/basic.tpl ./templates/full.tpl ./types ./types/roc_curve.py ./types/table.py ./types/test.py ./types/tfdv.py ./types/tfma.py "
if [ "${shipped}" != "${expected}" ]; then
  echo "unexpected application files: ${shipped}" >&2
  exit 1
fi

find "${APP}" -type d -name __pycache__ -prune -exec rm -r {} +
if find "${APP}" -name '*.pyc' | grep -q .; then
  echo "*.pyc outside __pycache__" >&2
  exit 1
fi

# activate* set VIRTUAL_ENV to this build's path; nothing runs them.
for f in activate activate.bat activate.csh activate.fish activate.nu activate.ps1 activate.xsh activate_this.py deactivate.bat pydoc.bat; do
  rm "${APP}/bin/${f}"
done
# google-auth-oauthlib's console script imports click, which only its [tool]
# extra installs; upstream's lock has neither, so the launcher cannot start.
rm "${APP}/bin/google-oauthlib-tool"
# gcsfs 0.2.3 (2.17's lock) imports collections.MutableMapping, gone since
# Python 3.10, so its gcsfuse console script cannot start. Later gcsfs ships
# no console script.
case "${LINE}" in
  2.17) rm "${APP}/bin/gcsfuse" ;;
  *) test ! -e "${APP}/bin/gcsfuse" ;;
esac
# uv's venv bookkeeping (.lock is mode 0666); Python never reads these.
rm "${APP}/.gitignore" "${APP}/.lock" "${APP}/CACHEDIR.TAG"
root=$(cd "${APP}" && find . -mindepth 1 -maxdepth 1 | LC_ALL=C sort | tr '\n' ' ')
if [ "${root}" != "./bin ./lib ./lib64 ./pyvenv.cfg ./share ./src " ]; then
  echo "unexpected venv root entries: ${root}" >&2
  exit 1
fi
if find "${APP}" -perm -o+w ! -type l | grep .; then
  echo "world-writable files in the payload" >&2
  exit 1
fi
# direct_url.json records the build's sdist path (grpcio, pyzmq).
for f in "${SITE}"/*.dist-info/direct_url.json; do
  test -e "${f}" || continue
  rm "${f}"
done

# Console scripts start with #!${TARGET_DIR}/usr/lib/.../python. Strip the
# staging prefix so the shebang is the installed path.
for f in "${APP}/bin"/*; do
  [ -f "$f" ] && [ ! -L "$f" ] || continue
  line=$(head -n 1 "$f")
  case "$line" in
    "#!${TARGET_DIR}"*) sed -i "1s|#!${TARGET_DIR}|#!|" "$f" ;;
  esac
done

# Anything still containing the venv or checkout path breaks at runtime. Grep
# the full paths, not ${TARGET_DIR} / ${SOURCE_DIR} alone: those strings show
# up in ordinary text.
# grep exits 1 for no match; anything above 1 is a read error.
rc=0
leaks=$(grep -rlF -e "${APP}" -e "${SOURCE_DIR}/kubeflow-pipelines" -e "${SOURCE_DIR}/.cache" "${APP}") || rc=$?
if [ "${rc}" -gt 1 ]; then
  echo "grep for build-time paths failed (exit ${rc})" >&2
  exit 1
fi
if [ -n "${leaks}" ]; then
  echo "build-time path still present in:" >&2
  echo "${leaks}" >&2
  exit 1
fi
