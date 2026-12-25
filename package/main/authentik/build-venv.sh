#!/bin/bash
# Builds the authentik virtualenv at its final path and stages it with the application tree.
# Expects (exported by the pipeline; melange vars are not expanded in this file):
#   SOURCE_DIR  - the authentik source tree
#   TARGET_DIR  - package root
#   PYTHON_BIN  - interpreter path (/usr/bin/python3.14)
set -eux -o pipefail

: "${SOURCE_DIR:?SOURCE_DIR is required}"
: "${TARGET_DIR:?TARGET_DIR is required}"
: "${PYTHON_BIN:?PYTHON_BIN is required}"

APP=/usr/lib/authentik
VENV="${APP}/.venv"

cd "${SOURCE_DIR}"

export UV_PROJECT_ENVIRONMENT="${VENV}"
export UV_PYTHON="${PYTHON_BIN}"
export UV_PYTHON_DOWNLOADS=never
export UV_COMPILE_BYTECODE=1
export UV_LINK_MODE=copy
export UV_NO_BINARY_PACKAGE="cryptography lxml python-kadmin-rs xmlsec maxminddb"
export MAXMINDDB_USE_SYSTEM_LIBMAXMINDDB=1
export MAXMINDDB_REQUIRE_EXTENSION=1

uv sync --locked --no-install-project --no-dev --no-editable

"${VENV}/bin/python" -IB - "${2:?python bumps manifest required}" <<'PY'
import importlib.metadata
import json
import sys

with open(sys.argv[1]) as manifest:
    for bump in json.load(manifest):
        package, expected = bump["package"], bump["version"]
        installed = importlib.metadata.version(package)
        if installed != expected:
            raise SystemExit(f"{package}: expected {expected}, installed {installed}")
        print(f"{package}=={installed}")
PY

site=$("${VENV}/bin/python" -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])')
# 2026.11 removed django-tenants. On 2026.8 the wheel includes unused
# documentation requirements that scanners mistake for installed packages.
if [[ "${1:?release line required}" == 2026.8 ]]; then
  mapfile -t django_tenants_records < <(find "${site}" -maxdepth 2 -path '*/django_tenants-*.dist-info/RECORD' -type f)
  test "${#django_tenants_records[@]}" -eq 1
  record="${django_tenants_records[0]}"
  test -f "${site}/docs/requirements.txt"
  "${VENV}/bin/python" - "${record}" <<'PY'
import csv
import pathlib
import sys

record = pathlib.Path(sys.argv[1])
with record.open(newline="") as stream:
    rows = list(csv.reader(stream))
matches = [row for row in rows if row and row[0] == "docs/requirements.txt"]
assert len(matches) == 1, matches
with record.open("w", newline="") as stream:
    csv.writer(stream).writerows(row for row in rows if row not in matches)
PY
  rm "${site}/docs/requirements.txt"
  if grep -q '^docs/requirements\.txt,' "${record}"; then
    exit 1
  fi
fi

test -x "${VENV}/bin/gunicorn"
test -x "${VENV}/bin/dumb-init"
(cd / && "${VENV}/bin/python" -c '
import guardian, django_channels_postgres, django_dramatiq_postgres, django_postgres_cache
mods = (guardian, django_channels_postgres, django_dramatiq_postgres, django_postgres_cache)
bad = [m.__file__ for m in mods if not m.__file__.startswith("/usr/lib/authentik/.venv/")]
assert not bad, bad
')
# Extensions built for another libc keep a foreign suffix, and the interpreter silently skips them.
(cd / && "${VENV}/bin/python" -c '
import importlib.machinery, pathlib, sysconfig
own = importlib.machinery.EXTENSION_SUFFIXES[0]
site = pathlib.Path(sysconfig.get_paths()["purelib"])
foreign = [str(p) for p in site.rglob("*.cpython-*.so") if not p.name.endswith(own)]
assert not foreign, foreign
import kadmin.kadmin, lxml.etree, maxminddb.extension, psycopg, psycopg_c.pq, xmlsec
print("extension suffix", own)
')
if grep -rlaE '/home/build|/root/\.cargo|/work/' "${VENV}/bin" "${VENV}"/lib/python*/site-packages/*.pth; then
  exit 1
fi

install -d "${TARGET_DIR}${APP}" "${TARGET_DIR}${APP}/web"
cp -a "${VENV}" "${TARGET_DIR}${APP}/.venv"
cp -a authentik lifecycle schemas locale blueprints manage.py pyproject.toml "${TARGET_DIR}${APP}/"
cp -a web/dist web/authentik "${TARGET_DIR}${APP}/web/"
if [[ "${1}" == 2026.11 ]]; then
  # The launcher imports this module with the packaged Python, not the upstream shebang.
  install -m 0644 lifecycle/ak.py "${TARGET_DIR}${APP}/lifecycle/ak.py"
fi
# Upstream's image build recipes; nothing at runtime reads them.
rm -r "${TARGET_DIR}${APP}/lifecycle/container"
if grep -rlaE '/home/build|/root/\.cargo|/work/' "${TARGET_DIR}${APP}/lifecycle"; then
  exit 1
fi
