#!/bin/bash
set -eux -o pipefail

rm -rf .git

# dnspython 2.9.x needs Python >=3.11. Drop the upstream lock's 3.10 fork;
# the package only ships a venv for Python 3.14.
"${UV_PYTHON:?UV_PYTHON is required}" - <<'PY'
from pathlib import Path

project = Path("pyproject.toml")
text = project.read_text()
old = 'requires-python = ">=3.10"'
assert old in text, "requires-python >=3.10 not found"
project.write_text(text.replace(old, 'requires-python = ">=3.11"', 1))
PY

# Preserve the existing exact upgrades from the upstream lock. Keep these in
# one solve: for example, the FastMCP upgrade introduces opentelemetry-api,
# which is not yet a target in the upstream lock.
# fastmcp 3.4.10: GHSA-7xgj-8392-5q4r, CVE-2025-64340, CVE-2026-27124, CVE-2026-32871.
# starlette 1.6.0: CVE-2026-48710, CVE-2026-48817, CVE-2026-48818, CVE-2026-54282, CVE-2026-54283.
# cryptography 50.0.0: CVE-2026-69247, CVE-2026-69249.
# urllib3 2.8.0: CVE-2026-97689, CVE-2026-97687, CVE-2026-97688, CVE-2025-66418, CVE-2025-66471,
#   CVE-2026-21441, CVE-2026-44431.
# click 8.3.3: CVE-2026-7246.
# requests 2.33.0: CVE-2026-25645.
# idna 3.15: CVE-2026-45409.
# python-dotenv 1.2.2: CVE-2026-28684.
# pygments 2.20.0: CVE-2026-4539.
# anyio 4.14.2: CVE-2026-63374, CVE-2026-64847.
# certifi 2026.10.19: GHSA-6q48-6c7w-9gw2.
# opentelemetry-api 1.45.2: CVE-2026-126360, CVE-2026-114603.
# dnspython 2.9.2: CVE-2026-114605, CVE-2026-128089.
uv lock \
  --upgrade-package "fastmcp==3.4.10" \
  --upgrade-package "starlette==1.6.0" \
  --upgrade-package "cryptography==50.0.0" \
  --upgrade-package "urllib3==2.8.0" \
  --upgrade-package "click==8.3.3" \
  --upgrade-package "requests==2.33.0" \
  --upgrade-package "idna==3.15" \
  --upgrade-package "python-dotenv==1.2.2" \
  --upgrade-package "pygments==2.20.0" \
  --upgrade-package "anyio==4.14.2" \
  --upgrade-package "certifi==2026.10.19" \
  --upgrade-package "opentelemetry-api==1.45.2" \
  --upgrade-package "dnspython==2.9.2"
