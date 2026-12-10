#!/bin/bash
# Build the barman-cloud venv at the path it will have once installed. Shared by
# the debian-13 and alpine-3.24 leaves: each leaf builds the same locked set for
# its own libc.
# ${...} is not expanded here, so the definition exports:
#   SOURCE_DIR  - work dir with barman/ (upstream checkout), the lock and the constraints
#   TARGET_DIR  - package root
#   PYTHON_BIN  - interpreter path, e.g. /usr/bin/python3.14
#   LZ4_LIBRARY_VERSION / ZSTD_LIBRARY_VERSION - versions of the C libraries the lz4 and zstandard extensions
#               bundle; they must match the SBOM entries in the definition
#   CRAMJAM_LZ4_VERSION / BZIP2_VERSION - versions of the lz4 and bzip2 copies the cramjam wheel compiles in
#   LZMA_SYS_VERSION - lzma-sys crate version the cramjam wheel must embed (the leaf pins the crate it sources)
#   GCC_RUNTIME_VERSION - alpine leaf only: GCC release of the libgcc_s copy the musllinux cramjam wheel bundles
#   PROTOBUF_UPB_FROM_SOURCE - alpine leaf only: build protobuf from its locked sdist so the upb extension links musl
set -eux -o pipefail

: "${SOURCE_DIR:?SOURCE_DIR is required}"
: "${TARGET_DIR:?TARGET_DIR is required}"
: "${PYTHON_BIN:?PYTHON_BIN is required}"
: "${LZ4_LIBRARY_VERSION:?LZ4_LIBRARY_VERSION is required}"
: "${ZSTD_LIBRARY_VERSION:?ZSTD_LIBRARY_VERSION is required}"
: "${CRAMJAM_LZ4_VERSION:?CRAMJAM_LZ4_VERSION is required}"
: "${BZIP2_VERSION:?BZIP2_VERSION is required}"
: "${LZMA_SYS_VERSION:?LZMA_SYS_VERSION is required}"

SRC="${SOURCE_DIR}/barman"
VENV="${TARGET_DIR}/usr/lib/cloudnative-pg-plugin-barman-cloud-sidecar"
LOCK="${SOURCE_DIR}/requirements-lock.txt"
CONSTRAINTS="${SOURCE_DIR}/build-constraints.txt"

mkdir -p "${TARGET_DIR}/usr/bin" "${TARGET_DIR}/usr/lib"
export UV_PYTHON_DOWNLOADS=never

# google-crc32c's C extension links libcrc32c. Without CRC32C_PURE_PYTHON set to an explicit false value, setup.py
# silently falls back to pure Python when that build fails. Set it so a failed C build is fatal. The Alpine leaf
# builds libcrc32c statically into CRC32C_PREFIX, so the extension needs no shared library at runtime.
export CRC32C_PURE_PYTHON=0
if [ -n "${CRC32C_PREFIX:-}" ]; then
  export CFLAGS="-I${CRC32C_PREFIX}/include ${CFLAGS:-}"
  # libcrc32c is C++: the extension is linked by the C driver, which does not add the C++ runtime. Link it explicitly
  # and keep it as NEEDED (--no-as-needed: it precedes the objects, so as-needed would drop it). The package already
  # depends on libstdc++.
  export LDFLAGS="-L${CRC32C_PREFIX}/lib ${LDFLAGS:-} -Wl,--no-as-needed -lstdc++ -Wl,--as-needed"
fi

uv venv "${VENV}" --python "${PYTHON_BIN}"

# protobuf 7.35.0 has no musllinux wheel. Its universal py3 wheel installs on musl as pure Python, so the upb extension
# would never load. The alpine leaf builds the locked sdist instead, which compiles upb against musl. The sdist hash is
# already in the lock. The debian leaf keeps the manylinux wheel, which bundles upb.
protobuf_args=()
if [ -n "${PROTOBUF_UPB_FROM_SOURCE:-}" ]; then
  protobuf_args=(--no-binary protobuf)
fi

# Locked set, no resolver: every distribution is hash-checked. cryptography, psycopg2 and cffi compile from their locked
# sdists so they link the system OpenSSL, libpq and libffi (cffi finds libffi through pkg-config). The build backends
# they install are hash-checked too (--require-build-hashes).
uv pip install --python "${VENV}/bin/python" --no-cache --no-deps --require-hashes \
  --require-build-hashes \
  --no-binary cryptography --no-binary psycopg2 --no-binary cffi "${protobuf_args[@]}" \
  --build-constraints "${CONSTRAINTS}" -r "${LOCK}"

# barman is a local checkout, so there is no hash to require for the project
# itself. Its build backend (uv_build) is hash-checked, and its dependencies
# are all in the lock, so --no-deps leaves the resolved set unchanged.
uv pip install --python "${VENV}/bin/python" --no-cache --no-deps \
  --require-build-hashes \
  --build-constraints "${CONSTRAINTS}" "${SRC}"

# Installed metadata must agree with the lock.
uv pip check --python "${VENV}/bin/python"

# The package ships six barman extras: cloud (boto3), azure, google, snappy, zstandard and lz4. The other extras
# (aws-snapshots, azure-snapshots, google-snapshots, argcomplete) are not shipped and their dependencies are not locked.
# uv pip check cannot see an upstream release that adds a dependency to one of these extras or tightens a bound: the
# installed set would still agree with the lock. So resolve the six extras against what is installed and fail if the
# resolve needs a package the venv lacks, or a version other than the installed one:
#  - The venv holds what uv installed from the hash-checked lock for this interpreter, so markers are already applied.
#    A package that a marker activates on this platform but the lock does not install here is missing from the venv.
#  - Each installed version is a constraint, so a bound that the installed version violates makes the resolve fail.
#  - The barman checkout is built with the hash-checked build constraints, so the resolve runs no unhashed build backend.
# name==version pins only: the hash and marker columns are dropped. The debian build image has no awk, so this uses
# sed, sort and comm.
extras_req="${SOURCE_DIR}/barman-extras.in"
installed_pins="${SOURCE_DIR}/installed-pins.txt"
extras_resolved="${SOURCE_DIR}/extras-resolved.txt"
resolved_pins="${SOURCE_DIR}/extras-pins.txt"
printf 'barman[cloud,azure,google,snappy,zstandard,lz4] @ file://%s\n' "${SRC}" > "${extras_req}"
uv pip freeze --python "${VENV}/bin/python" | sed -n -E 's/^([A-Za-z0-9_.-]+==[^ ]+).*/\1/p' | sort -u > "${installed_pins}"
test -s "${installed_pins}"
uv pip compile --quiet --no-header --no-annotate --python "${VENV}/bin/python" \
  --require-build-hashes --build-constraints "${CONSTRAINTS}" \
  --constraint "${installed_pins}" "${extras_req}" -o "${extras_resolved}"
test -s "${extras_resolved}"
sed -n -E 's/^([A-Za-z0-9_.-]+==[^ ]+).*/\1/p' "${extras_resolved}" | sort -u > "${resolved_pins}"
test -s "${resolved_pins}"
unlocked=$(comm -13 "${installed_pins}" "${resolved_pins}")
if [ -n "${unlocked}" ]; then
  echo "the shipped barman extras need packages the venv does not have at the locked version:" >&2
  echo "${unlocked}" >&2
  exit 1
fi

# CVE-2026-69247 is fixed from cryptography 50.0.0; the lock must not fall below it.
"${VENV}/bin/python" -c 'import importlib.metadata as m, sys
v = tuple(int(x) for x in m.version("cryptography").split(".")[:2])
sys.exit(0 if v >= (50, 0) else "cryptography below 50.0.0: %s" % m.version("cryptography"))'

# protobuf must load its native upb extension, not the pure-Python fallback. Both leaves fail here rather than shipping a
# slower protobuf. The alpine leaf also checks the extension it built is musl-linked.
"${VENV}/bin/python" -c 'import google._upb._message
from google.protobuf.internal import api_implementation
import sys
sys.exit(0 if api_implementation.Type() == "upb" else "protobuf is using %s, not upb" % api_implementation.Type())'
if [ -n "${PROTOBUF_UPB_FROM_SOURCE:-}" ]; then
  upb_so=$(find "${VENV}" -path '*/google/_upb/_message*.so' -type f)
  test -n "${upb_so}"
  test "$(printf '%s\n' "${upb_so}" | wc -l)" -eq 1
  readelf -d "${upb_so}" | grep -E 'NEEDED.*libc\.musl' >/dev/null
fi

# The C extension must be the one loaded. A pure-Python google-crc32c is correct but several times slower, so it fails
# the build rather than shipping quietly.
crc_so=$(find "${VENV}" -path '*/google_crc32c/_crc32c*.so')
test -n "${crc_so}"
test "$(printf '%s\n' "${crc_so}" | wc -l)" -eq 1
if [ -n "${CRC32C_PREFIX:-}" ]; then
  # Alpine: libcrc32c is linked statically, so the package must not need a shared libcrc32c at runtime.
  if readelf -d "${crc_so}" | grep 'NEEDED.*libcrc32c' >/dev/null; then
    echo "google-crc32c C extension links a shared libcrc32c" >&2
    readelf -d "${crc_so}" >&2
    exit 1
  fi
  # The static libcrc32c is C++, so the extension needs libstdc++ at runtime; the package's depends covers it.
  readelf -d "${crc_so}" | grep -E 'NEEDED.*\[libstdc\+\+\.so\.6\]'
fi
# Import the extension directly first: the package's own fallback swallows the ImportError, so this is what shows why
# the C module does not load.
"${VENV}/bin/python" -c 'import google_crc32c._crc32c'
"${VENV}/bin/python" -c 'import google_crc32c, sys
sys.exit(0 if google_crc32c.implementation == "c" else "google-crc32c fell back to %s" % google_crc32c.implementation)'

if [ -z "${CRC32C_PREFIX:-}" ]; then
  # Debian: google-crc32c's manylinux wheel bundles its own libcrc32c. The wheel's bytes are the pinned ones below, per
  # architecture; the locked wheel is the upstream python-crc32c v1.8.0 build, whose google/crc32c submodule is the
  # commit in WHEEL_CRC32C_COMMIT_SHA. Any other bundled file, or a bundled file that changed, fails the build.
  case "$(uname -m)" in
    x86_64) crc32c_so_sha256=a02723d9c9ab3eef0d2b1337655858da0a2563310227d5fb8a586cb96a5e974a ;;
    aarch64) crc32c_so_sha256=a62c515f0248c87c2c2f19acce395f4700deeeca64016633340dd74ba2404e6b ;;
    *) echo "no pinned google-crc32c libcrc32c for $(uname -m)" >&2; exit 1 ;;
  esac
  bundled=$(find "${VENV}" -path '*/google_crc32c.libs/libcrc32c-*.so*')
  test -n "${bundled}"
  test "$(printf '%s\n' "${bundled}" | wc -l)" -eq 1
  printf '%s  %s\n' "${crc32c_so_sha256}" "${bundled}" | sha256sum -c -
  # The C extension must load that exact file.
  readelf -d "${crc_so}" | grep -F "[$(basename "${bundled}")]" >/dev/null
fi

# lz4 and zstandard compile their own copies of the C libraries into their extensions. The SBOM rows carry
# LZ4_LIBRARY_VERSION and ZSTD_LIBRARY_VERSION, so every copy that ships must report that version: each extension that
# exports LZ4_versionString is loaded and asked for it, and zstandard must be running its C backend, whose ZSTD_VERSION
# is the copy it bundles.
lz4_sos=()
while IFS= read -r so; do
  syms=$(nm -D --defined-only "${so}" || true)
  if grep -q ' LZ4_versionString$' <<< "${syms}"; then
    lz4_sos+=("${so}")
  fi
done < <(find "${VENV}" -name '*.so')
test "${#lz4_sos[@]}" -ge 1
"${VENV}/bin/python" -c 'import ctypes, sys
want = sys.argv[1]
bad = []
for so in sys.argv[2:]:
    f = ctypes.CDLL(so).LZ4_versionString
    f.restype = ctypes.c_char_p
    got = f().decode()
    if got != want:
        bad.append("%s reports %s" % (so, got))
sys.exit(0 if not bad else "bundled lz4 copies must be %s: %s" % (want, "; ".join(bad)))' "${LZ4_LIBRARY_VERSION}" "${lz4_sos[@]}"
"${VENV}/bin/python" -c 'import sys, zstandard
if zstandard.backend != "cext":
    sys.exit("zstandard is running the %s backend, not the bundled C copy" % zstandard.backend)
v = "%d.%d.%d" % zstandard.ZSTD_VERSION
sys.exit(0 if v == sys.argv[1] else "bundled zstd is %s, expected %s" % (v, sys.argv[1]))' "${ZSTD_LIBRARY_VERSION}"
# zstandard also ships a CFFI backend with its own copy of libzstd. callers can select it with the import policy, so it
# gets the same version check, read from the module's ZSTD_VERSION rather than from ELF symbols.
PYTHON_ZSTANDARD_IMPORT_POLICY=cffi "${VENV}/bin/python" -c 'import sys, zstandard
if zstandard.backend != "cffi":
    sys.exit("zstandard is running the %s backend, not the bundled CFFI copy" % zstandard.backend)
v = "%d.%d.%d" % zstandard.ZSTD_VERSION
sys.exit(0 if v == sys.argv[1] else "bundled CFFI zstd is %s, expected %s" % (v, sys.argv[1]))' "${ZSTD_LIBRARY_VERSION}"

# cramjam is installed from its hash-locked wheel. The lz4 and bzip2 copies it compiles in (and its zstd copy) do not
# export version symbols, so the evidence is the wheel's embedded CycloneDX SBOM. The SPDX rows in the definition must
# describe the same versions, so an upstream change fails the build instead of leaving those rows stale. lzma-sys 0.1.20
# vendors liblzma; the wheel must embed the crate version the leaf pins (LZMA_SYS_VERSION), and the XZ release of that
# crate is checked against NEWS in the definition's staging step.
"${VENV}/bin/python" -c 'import json, pathlib, sys
lz4, bz2, zstd, lzma = sys.argv[1:5]
want = {"lz4-sys": "1.11.1+lz4-" + lz4, "bzip2-sys": "0.1.13+" + bz2, "zstd-sys": "2.1.0+zstd." + zstd, "lzma-sys": lzma}
sboms = list(pathlib.Path(sys.prefix).glob("lib/python*/site-packages/cramjam-*.dist-info/sboms/cramjam-python.cyclonedx.json"))
if len(sboms) != 1:
    sys.exit("expected one cramjam SBOM, found %d" % len(sboms))
got = {c["name"]: c.get("version") for c in json.loads(sboms[0].read_text()).get("components", [])}
bad = ["%s is %s, expected %s" % (n, got.get(n), v) for n, v in want.items() if got.get(n) != v]
sys.exit(0 if not bad else "; ".join(bad))' "${CRAMJAM_LZ4_VERSION}" "${BZIP2_VERSION}" "${ZSTD_LIBRARY_VERSION}" "${LZMA_SYS_VERSION}"

# The musllinux cramjam wheel loads its own libbz2 copy from cramjam.libs, and that copy exports BZ2_bzlibVersion. Every
# exported copy must be BZIP2_VERSION. The glibc wheel links bzip2 statically and exports nothing to check; its version
# is the SBOM check above.
bz2_sos=()
while IFS= read -r so; do
  syms=$(nm -D --defined-only "${so}" || true)
  if grep -q ' BZ2_bzlibVersion$' <<< "${syms}"; then
    bz2_sos+=("${so}")
  fi
done < <(find "${VENV}" -name '*.so*' -type f)
# On musllinux the cramjam extension is installed next to a bundled libbz2. If discovery found no copy there, the check
# below would pass with nothing to check, so that case fails here.
if [ -n "$(find "${VENV}" -path '*/site-packages/cramjam/*' -name '*-musl*.so' -print -quit)" ] && [ "${#bz2_sos[@]}" -eq 0 ]; then
  echo "musllinux cramjam is installed but no bundled libbz2 exporting BZ2_bzlibVersion was found" >&2
  exit 1
fi
"${VENV}/bin/python" -c 'import ctypes, sys
want = sys.argv[1]
bad = []
for so in sys.argv[2:]:
    f = ctypes.CDLL(so).BZ2_bzlibVersion
    f.restype = ctypes.c_char_p
    got = f().decode()
    if got.split(",")[0] != want:
        bad.append("%s reports %s" % (so, got))
sys.exit(0 if not bad else "bundled bzip2 copies must be %s: %s" % (want, "; ".join(bad)))' "${BZIP2_VERSION}" "${bz2_sos[@]}"

# The musllinux cramjam wheel loads a libgcc_s copy from cramjam.libs/ instead of the system one. The alpine leaf sets
# GCC_RUNTIME_VERSION: the venv must hold exactly one such copy, and its .comment must name that GCC release, which is
# the release the SBOM row describes. The debian leaf does not set it: its glibc wheel bundles no libgcc_s.
if [ -n "${GCC_RUNTIME_VERSION:-}" ]; then
  gcc_so=$(find "${VENV}" -name 'libgcc_s*.so*' -type f)
  test -n "${gcc_so}"
  test "$(printf '%s\n' "${gcc_so}" | wc -l)" -eq 1
  gcc_comment=$(readelf -p .comment "${gcc_so}")
  grep -qF "GCC: (Alpine ${GCC_RUNTIME_VERSION}) ${GCC_RUNTIME_VERSION}" <<< "${gcc_comment}"
fi

# cffi is built from its locked sdist against the HSP libffi, so _cffi_backend must link the system libffi and must not
# define ffi_prep_cif itself. The locked wheels bundle libffi, which fails both checks.
cffi_so=$(find "${VENV}" -name '_cffi_backend*.so' -type f)
test -n "${cffi_so}"
test "$(printf '%s\n' "${cffi_so}" | wc -l)" -eq 1
readelf -d "${cffi_so}" | grep -E 'NEEDED.*\[libffi\.so\.[0-9]+\]'
cffi_syms=$(nm -D --defined-only "${cffi_so}")
if grep -q ' ffi_prep_cif$' <<< "${cffi_syms}"; then
  echo "_cffi_backend defines ffi_prep_cif: libffi is bundled, not linked" >&2
  exit 1
fi
"${VENV}/bin/python" -c 'import _cffi_backend'

# The cryptography wheels statically bundle their own OpenSSL, which would bypass the system (FIPS) OpenSSL in a later
# image. Fail the build unless the source build links the system libraries.
so=$(find "${VENV}" -path '*/cryptography/hazmat/bindings/_rust*.so')
test -n "${so}"
test "$(printf '%s\n' "${so}" | wc -l)" -eq 1
readelf -d "${so}" | grep -E 'NEEDED.*\[libssl\.so\.3\]'
readelf -d "${so}" | grep -E 'NEEDED.*\[libcrypto\.so\.3\]'

find "${VENV}" \( -type d -a \( -name __pycache__ -o -name test -o -name tests \) \) -prune -exec rm -rf {} +

# PATH expects /usr/bin/<cli>; the real files are inside the venv. Relative links
# so they still resolve after the apk/deb is installed (an absolute target would
# still point at this build's ${TARGET_DIR}). Fail if uv never created a script.
for cli in barman \
  barman-cloud-backup barman-cloud-backup-delete barman-cloud-backup-keep barman-cloud-backup-list \
  barman-cloud-backup-show barman-cloud-check-wal-archive barman-cloud-restore barman-cloud-wal-archive \
  barman-cloud-wal-restore barman-wal-archive barman-wal-restore; do
  test -e "${VENV}/bin/${cli}"
  ln -sf "../lib/cloudnative-pg-plugin-barman-cloud-sidecar/bin/${cli}" "${TARGET_DIR}/usr/bin/${cli}"
done

# Drop files that embed this build's directory, and shell helpers nobody runs:
# activate* sets VIRTUAL_ENV to ${TARGET_DIR}/..., direct_url.json records ${SRC}.
rm -f "${VENV}"/bin/activate* "${VENV}"/bin/deactivate.bat "${VENV}"/bin/pydoc.bat
rm -f "${VENV}"/lib/python*/site-packages/*.dist-info/direct_url.json

# Console scripts start with #!${TARGET_DIR}/usr/lib/.../python. Strip the
# staging prefix so the shebang is #!/usr/lib/cloudnative-pg-plugin-barman-cloud-sidecar/bin/python.
for f in "${VENV}/bin"/*; do
  [ -f "$f" ] || continue
  read -r line < "$f" || true
  case "$line" in
    "#!${TARGET_DIR}"*) sed -i "1s|#!${TARGET_DIR}|#!|" "$f" ;;
  esac
done

# Anything still containing the venv or checkout path would break at runtime.
leaks=$(grep -rlF -e "${VENV}" -e "${SRC}" "${VENV}" || true)
if [ -n "${leaks}" ]; then
  echo "build-time path still present in:" >&2
  echo "${leaks}" >&2
  exit 1
fi
