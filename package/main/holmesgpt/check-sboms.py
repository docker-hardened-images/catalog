"""Check the SBOM fragments staged under opt/docker/sbom.

Usage: check-sboms.py SBOM_DIR VERSION NATIVES CRATE_SBOMS ROW...

Fails unless:
- holmesgpt/ names pkg:pypi/holmesgpt@VERSION and every source-built
  distribution in NATIVES at its locked version, and no hf-xet;
- holmesgpt-crates/ names exactly the pkg:cargo purls of the CycloneDX files
  in CRATE_SBOMS, each with a license;
- each ROW directory exists and names a pkg:github purl.
"""

import json
import re
import sys
from pathlib import Path


def fail(message):
    sys.exit("check-sboms: " + message)


def documents(directory):
    found = sorted(p for p in Path(directory).rglob("*") if p.is_file())
    if not found or not all(p.stat().st_size for p in found):
        fail("%s is missing or has empty files" % directory)
    return [json.loads(p.read_text()) for p in found]


def packages(directory):
    return [pkg for doc in documents(directory) for pkg in doc.get("packages", [])]


def purls(pkg):
    return {ref["referenceLocator"] for ref in pkg.get("externalRefs", []) if ref.get("referenceType") == "purl"}


def main():
    sbom_dir, version, natives, crate_sboms, *rows = sys.argv[1:]
    root = Path(sbom_dir)

    python = set().union(*(purls(p) for p in packages(root / "holmesgpt")))
    want = {"pkg:pypi/holmesgpt@%s" % version}
    for line in Path(natives).read_text().splitlines():
        name, pinned = line.strip().split("==", 1)
        want.add("pkg:pypi/%s@%s" % (name.lower().replace("_", "-"), pinned))
    normalized = {re.sub(r"[-_.]+", "-", p.split("?", 1)[0].lower()) for p in python}
    missing = sorted(p for p in want if re.sub(r"[-_.]+", "-", p.lower()) not in normalized)
    if missing:
        fail("holmesgpt SBOM lacks %s" % missing)
    if any(p.startswith("pkg:pypi/hf-xet@") for p in python):
        fail("holmesgpt SBOM lists hf-xet, which is not shipped")

    expected = set()
    for path in sorted(Path(crate_sboms).glob("*.cdx.json")):
        expected |= {c["purl"] for c in json.loads(path.read_text())["components"]}
    have = {}
    for pkg in packages(root / "holmesgpt-crates"):
        for purl in purls(pkg):
            if purl.startswith("pkg:cargo/"):
                have[purl] = pkg.get("licenseDeclared") or pkg.get("licenseConcluded")
    if set(have) != expected:
        fail("crate SBOM differs: extra %s, missing %s" % (sorted(set(have) - expected)[:5], sorted(expected - set(have))[:5]))
    unlicensed = sorted(p for p, lic in have.items() if not lic or lic == "NOASSERTION")
    if unlicensed:
        fail("crate rows without a license: %s" % unlicensed[:5])

    for row in rows:
        found = set().union(*(purls(p) for p in packages(root / row)))
        if not any(p.startswith("pkg:github/") for p in found):
            fail("%s names no pkg:github purl (%s)" % (row, sorted(found)))
    print("check-sboms: ok (%d python purls, %d crates, %d rows)" % (len(python), len(have), len(rows)))


if __name__ == "__main__":
    main()
