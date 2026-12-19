"""Check the staged payload against third-party-inventory.txt, its notices and its SBOM.

inventory: print the python-dist rows of the inventory for a staged venv
           (a maintainer reviews the output and commits it; licenses listed
           in LICENSE_OVERRIDES are the ones whose METADATA is not SPDX).
verify:    fail unless the staged distributions, linked crates and vendored
           C components equal the inventory and the SBOM documents, and every
           notice path the inventory names exists in the package.

Inventory columns: kind name version notices license
  kind     first-party | python-dist | vendored-c (crates live in cargo-inventory/)
  notices  comma-separated paths relative to the package root
  license  SPDX expression for the shipped bytes (may contain spaces)
"""

import argparse
import email.parser
import glob
import json
import os
import re
import sys

COLUMNS = "kind name version notices license"
FIRST_PARTY = {"acryl-datahub", "datahub-core-mcp-tools", "datahub-ai-service"}
NOTICE_RE = re.compile(r"(LICEN[CS]E|COPYING|NOTICE|AUTHORS|UNLICENSE)", re.I)
# A legacy License field is taken as-is only when it is one of these SPDX ids.
SPDX_IDS = {"Apache-2.0", "BSD-2-Clause", "BSD-3-Clause", "ISC", "MIT", "MPL-2.0", "PSF-2.0", "Unlicense"}
# METADATA that is not an SPDX expression, resolved from the shipped license text.
LICENSE_OVERRIDES = {
    "aiosignal": "Apache-2.0",
    "avro": "Apache-2.0",
    "avro-gen3": "Apache-2.0",
    "cached-property": "BSD-3-Clause",
    "click-default-group": "BSD-3-Clause",
    "exceptiongroup": "MIT",
    "expandvars": "MIT",
    "google-re2": "BSD-3-Clause",
    "loguru": "MIT",
    "markdown-it-py": "MIT",
    "mdurl": "MIT",
    "pyperclip": "BSD-3-Clause",
    "python-dateutil": "Apache-2.0 AND BSD-3-Clause",
    "requests-file": "Apache-2.0",
}


def norm(name):
    return re.sub(r"[-_.]+", "-", name).lower()


def staged_dists(site):
    dists = {}
    for meta in glob.glob(os.path.join(site, "*.dist-info", "METADATA")):
        with open(meta, encoding="utf-8") as fh:
            msg = email.parser.Parser().parse(fh, headersonly=True)
        info = os.path.dirname(meta)
        notices = sorted(
            os.path.relpath(os.path.join(dp, f), info)
            for dp, _, files in os.walk(info)
            for f in files
            if NOTICE_RE.match(f) or os.path.relpath(dp, info).startswith("licenses")
        )
        dists[norm(msg["Name"])] = (msg["Version"], msg, info, notices)
    return dists


def metadata_license(name, msg):
    if name in LICENSE_OVERRIDES:
        return LICENSE_OVERRIDES[name]
    expr = msg.get("License-Expression")
    if expr:
        return " ".join(expr.split())
    legacy = (msg.get("License") or "").strip()
    if legacy in SPDX_IDS:
        return legacy
    raise SystemExit(f"{name}: no SPDX license in METADATA; add it to LICENSE_OVERRIDES from its license text")


def cmd_inventory(a):
    site = os.path.join(a.target_dir, a.site)
    rows = []
    for name, (version, msg, info, notices) in sorted(staged_dists(site).items()):
        kind = "first-party" if name in FIRST_PARTY else "python-dist"
        paths = [os.path.join(a.site, os.path.basename(info), n) for n in notices]
        if kind == "first-party":
            lic = "Apache-2.0"
            paths += [f"{a.license_dir}/LICENSE", f"{a.license_dir}/NOTICE"]
        else:
            lic = metadata_license(name, msg)
        extra = os.path.join(a.license_dir, "python", f"{msg['Name']}-{version}")
        if os.path.isdir(os.path.join(a.target_dir, extra)):
            paths += sorted(os.path.join(extra, f) for f in os.listdir(os.path.join(a.target_dir, extra)))
        if not paths:
            raise SystemExit(f"{name} {version} ships no license file and none is staged")
        rows.append((kind, name, version, ",".join(paths), lic))
    print(f"# columns: {COLUMNS}")
    for row in rows:
        print(" ".join(row))


def read_inventory(path):
    rows = []
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if line.startswith("# columns:") and line != f"# columns: {COLUMNS}":
                raise SystemExit(f"{path}: columns {line!r}")
            if not line or line.startswith("#"):
                continue
            parts = line.split(" ", 4)
            if len(parts) != 5:
                raise SystemExit(f"{path}: malformed row {line!r}")
            rows.append(parts)
    return rows


def sbom_purls(directory, kind):
    paths = glob.glob(os.path.join(directory, "**", "*.json"), recursive=True)
    paths += glob.glob(os.path.join(directory, "**", ".*.json"), recursive=True)
    if not paths:
        raise SystemExit(f"no SBOM document under {directory}")
    found = set()
    for path in sorted(set(paths)):
        with open(path, encoding="utf-8") as fh:
            text = fh.read()
        for purl in re.findall(r"pkg:%s/[^\"\s]+" % kind, text):
            found.add(purl.split("?", 1)[0].split("#", 1)[0])
    return found


def purl_set(purls):
    return {(norm(p.split("/", 1)[1].rsplit("@", 1)[0].replace("%2B", "+")), p.rsplit("@", 1)[1].replace("%2B", "+")) for p in purls}


def cmd_verify(a):
    errors = []
    target = a.target_dir
    site = os.path.join(target, a.site)
    inv = read_inventory(a.inventory)

    dists = staged_dists(site)
    staged = {(n, v[0]) for n, v in dists.items()}
    listed = {(r[1], r[2]) for r in inv if r[0] in ("first-party", "python-dist")}
    for n, v in sorted(staged - listed):
        errors.append(f"python {n} {v} ships but is not in the inventory")
    for n, v in sorted(listed - staged):
        errors.append(f"python {n} {v} is in the inventory but does not ship")
    for name in FIRST_PARTY:
        if dists.get(name, (None,))[0] != a.version:
            errors.append(f"{name} is not version {a.version}")

    for kind, name, version, notices, _ in inv:
        if not notices or notices == "-":
            errors.append(f"{kind} {name} {version} names no notice")
            continue
        for path in notices.split(","):
            if not os.path.isfile(os.path.join(target, path)):
                errors.append(f"{kind} {name} {version}: notice {path} is not in the package")

    licenses = os.path.join(target, a.license_dir)
    for f in ("LICENSE", "NOTICE"):
        if not os.path.isfile(os.path.join(licenses, f)):
            errors.append(f"{a.license_dir}/{f} missing")
    python_extra = {d for d in os.listdir(os.path.join(licenses, "python"))}
    named_extra = {p.split("/")[-2] for r in inv for p in r[3].split(",") if f"{a.license_dir}/python/" in p}
    if python_extra != named_extra:
        errors.append(f"staged python/ notices {sorted(python_extra)} differ from the inventory's {sorted(named_extra)}")

    linked = set()
    for path in glob.glob(os.path.join(a.cargo_linked, "*.txt")):
        with open(path, encoding="utf-8") as fh:
            linked |= {tuple(line.split()[:2]) for line in fh if line.strip()}
    if not linked:
        errors.append("no linked crates")
    staged_crates = set(os.listdir(os.path.join(licenses, "cargo")))
    want_crates = {f"{n}-{v}" for n, v in linked}
    if staged_crates != want_crates:
        errors.append(f"cargo notices differ: extra {sorted(staged_crates - want_crates)}, missing {sorted(want_crates - staged_crates)}")
    for d in staged_crates:
        if not os.listdir(os.path.join(licenses, "cargo", d)):
            errors.append(f"cargo/{d} is empty")

    vendored = {(r[1], r[2]) for r in inv if r[0] == "vendored-c"}
    staged_vendored = set(os.listdir(os.path.join(licenses, "vendored")))
    if staged_vendored != {f"{n}-{v}" for n, v in vendored}:
        errors.append(f"vendored notices {sorted(staged_vendored)} differ from the inventory's {sorted(vendored)}")

    sbom = os.path.join(target, "opt/docker/sbom")
    py = purl_set(sbom_purls(os.path.join(sbom, a.prefix), "pypi"))
    if py != staged:
        errors.append(f"python SBOM differs: extra {sorted(py - staged)}, missing {sorted(staged - py)}")
    cargo = set()
    for d in glob.glob(os.path.join(sbom, f"{a.prefix}-cargo-*")):
        cargo |= purl_set(sbom_purls(d, "cargo"))
    if cargo != {(norm(n), v) for n, v in linked}:
        errors.append(f"cargo SBOM differs from the linked set: extra {sorted(cargo - {(norm(n), v) for n, v in linked})}")
    for d in os.listdir(sbom):
        if not d.startswith(f"{a.prefix}-cargo-"):
            stray = sbom_purls(os.path.join(sbom, d), "cargo")
            if stray:
                errors.append(f"{d} holds cargo rows {sorted(stray)[:5]}")
    if f"pkg:github/nodejs/llhttp@{a.llhttp_commit}" not in sbom_purls(os.path.join(sbom, f"{a.prefix}-llhttp"), "github"):
        errors.append("llhttp SBOM lacks its commit")
    if f"pkg:github/lz4/lz4@v{a.lz4_version}" not in sbom_purls(os.path.join(sbom, f"{a.prefix}-lz4"), "github"):
        errors.append("lz4 SBOM lacks its version")

    for e in errors:
        print(e, file=sys.stderr)
    if errors:
        raise SystemExit(f"verify-payload: {len(errors)} problems")
    print(f"verify-payload: {len(staged)} distributions, {len(linked)} crates, {len(vendored)} vendored C components")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--target-dir", required=True)
    p.add_argument("--site", required=True, help="site-packages path relative to the package root")
    p.add_argument("--license-dir", required=True, help="license dir relative to the package root")
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("inventory")
    v = sub.add_parser("verify")
    v.add_argument("--inventory", required=True)
    v.add_argument("--cargo-linked", required=True)
    v.add_argument("--prefix", required=True)
    v.add_argument("--version", required=True)
    v.add_argument("--llhttp-commit", required=True)
    v.add_argument("--lz4-version", required=True)
    a = p.parse_args()
    {"inventory": cmd_inventory, "verify": cmd_verify}[a.cmd](a)


if __name__ == "__main__":
    main()
