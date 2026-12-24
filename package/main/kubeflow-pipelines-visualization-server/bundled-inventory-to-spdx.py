#!/usr/bin/env python3
"""Write the bundled-inventory.yaml rows for one KFP line and architecture as
an SPDX 2.3 JSON document.

Stdlib only. ${VAR} in a row (the R5 rows of the two source builds) is
replaced from the environment, except GCC_VERSION and GLIBC_VERSION, which are
the versions of the gcc-14 and libc6-dev packages the build installed, read
from their control stanzas in /var/lib/dpkg/status.d. An unset or unresolved
variable, or a missing stanza, fails.
"""

import argparse
import importlib.util
import json
import os
import re
import sys

sys.dont_write_bytecode = True
here = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("check_bundled", os.path.join(here, "check-bundled.py"))
check_bundled = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check_bundled)

VAR = re.compile(r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}")
EVIDENCE = re.compile(r"^([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)@([^:\s]+):(\S+)")
# Variables that name an installed package's version, not an environment value.
INSTALLED = {"GCC_VERSION": "gcc-14", "GLIBC_VERSION": "libc6-dev"}
STATUS_DIR = "/var/lib/dpkg/status.d"


def installed_version(package, where):
    path = os.path.join(STATUS_DIR, package)
    try:
        with open(path, encoding="utf-8") as f:
            text = f.read()
    except OSError as e:
        raise SystemExit(f"{where}: cannot read {path}: {e}")
    m = re.search(r"^Version: (\S+)$", text, re.M)
    if not m:
        raise SystemExit(f"{where}: no Version field in {path}")
    return m.group(1)


def substitute(value, where):
    def repl(m):
        name = m.group(1)
        if name in INSTALLED:
            return installed_version(INSTALLED[name], where)
        v = os.environ.get(name)
        if not v:
            raise SystemExit(f"{where}: ${{{name}}} is not set in the environment")
        return v
    out = VAR.sub(repl, value)
    if "${" in out:
        raise SystemExit(f"{where}: unresolved variable in {out!r}")
    return out


def spdx_id(text):
    return re.sub(r"[^A-Za-z0-9.-]+", "-", text).strip("-")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--inventory", required=True)
    ap.add_argument("--line", required=True)
    ap.add_argument("--arch", required=True, choices=["amd64", "arm64"])
    ap.add_argument("--name", required=True, help="document name, also the SBOM directory name")
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    rows = check_bundled.select_rows(check_bundled.load_inventory(args.inventory), args.line, args.arch)
    if not rows:
        raise SystemExit(f"no inventory rows for {args.line}/{args.arch}")

    packages, extracted, seen = [], {}, set()
    for i, r in enumerate(rows, 1):
        where = f"{r['carrier']} {r['name']}"
        name = substitute(r["name"], where)
        version = substitute(r["version"], where)
        purl = substitute(r["purl"], where)
        lic = r["license"]
        evidence = substitute(r["license_evidence"], where)
        sid = f"SPDXRef-Package-{i}-{spdx_id(name)}"
        if sid in seen:
            raise SystemExit(f"{where}: duplicate SPDXID {sid}")
        seen.add(sid)
        packages.append({
            "name": name,
            "SPDXID": sid,
            "versionInfo": version,
            "downloadLocation": "NOASSERTION",
            "filesAnalyzed": False,
            "licenseConcluded": "NOASSERTION",
            "licenseDeclared": lic,
            "copyrightText": "NOASSERTION",
            "comment": f"{r['rule']}, bundled in {r['carrier']}; license evidence: {evidence}",
            "externalRefs": [{
                "referenceCategory": "PACKAGE-MANAGER",
                "referenceType": "purl",
                "referenceLocator": purl,
            }],
        })
        for ref in sorted(set(re.findall(r"LicenseRef-[A-Za-z0-9.-]+", lic))):
            info = extracted.setdefault(ref, {
                "licenseId": ref,
                "name": ref[len("LicenseRef-"):],
                "extractedText": f"See {evidence}",
                "seeAlso": [],
            })
            m = EVIDENCE.match(evidence)
            if m:
                url = f"https://github.com/{m.group(1)}/{m.group(2)}/blob/{m.group(3)}/{m.group(4)}"
                if url not in info["seeAlso"]:
                    info["seeAlso"].append(url)

    doc = {
        "spdxVersion": "SPDX-2.3",
        "dataLicense": "CC0-1.0",
        "SPDXID": "SPDXRef-DOCUMENT",
        "name": args.name,
        "documentNamespace": f"{args.name}-{args.line}-{args.arch}",
        "creationInfo": {
            "creators": ["Organization: Docker, Inc.", "Tool: dhi/build"],
            "created": "1970-01-01T00:00:00Z",
        },
        "packages": packages,
    }
    if extracted:
        doc["hasExtractedLicensingInfos"] = [extracted[k] for k in sorted(extracted)]
    os.makedirs(os.path.dirname(args.out), exist_ok=True)
    with open(args.out, "w", encoding="utf-8") as f:
        json.dump(doc, f, indent=2, ensure_ascii=False)
        f.write("\n")
    print(f"{args.out}: {len(packages)} packages, {len(extracted)} extracted licenses", file=sys.stderr)


if __name__ == "__main__":
    main()
