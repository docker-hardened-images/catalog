"""Check the SBOM documents staged under opt/docker/sbom.

Usage: check-sboms.py SBOM_DIR SITE_PACKAGES CRATE_LOCKS PIP_STAGE PIP_VERSION LIBYAML CROARING RSA_VERSION

Fails unless:
  robusta-runner              names every distribution installed in SITE_PACKAGES
                              at its installed version, and not pip or rsa
  robusta-runner-rust-crates  names every crate in the cut CRATE_LOCKS/*/Cargo.lock
  robusta-runner-libyaml      names pkg:dhi/robusta-runner-libyaml@LIBYAML
  robusta-runner-croaring     names pkg:github/roaringbitmap/croaring@CROARING
  robusta-runner-pip          names pip at PIP_VERSION and every vendor.txt entry
                              of PIP_STAGE, and not setuptools
  robusta-runner-rsa          names rsa at RSA_VERSION
"""

import re
import sys
import tomllib
from pathlib import Path
from urllib.parse import unquote

PURL = re.compile(r"pkg:(pypi|cargo|github|dhi)/([^@\"\s]+)@([^\"?#\s]+)")


def norm(name):
    return re.sub(r"[-_.]+", "-", name).lower()


def purls(directory):
    files = sorted(p for p in Path(directory).rglob("*") if p.is_file())
    if not files or not all(p.stat().st_size for p in files):
        sys.exit("check-sboms: %s is missing or has empty files" % directory)
    found = set()
    for p in files:
        for kind, name, version in PURL.findall(p.read_text()):
            found.add((kind, norm(unquote(name)), unquote(version)))
    return found


def require(doc, have, want):
    missing = sorted(want - have)
    if missing:
        sys.exit("check-sboms: %s lacks %s" % (doc, missing))


def main():
    sbom_dir, site, crate_locks, pip_stage, pip_version, libyaml, croaring, rsa_version = sys.argv[1:]
    root = Path(sbom_dir)

    installed = set()
    for meta in Path(site).glob("*.dist-info/METADATA"):
        text = meta.read_text(errors="replace")
        name = re.search(r"^Name: (.+)$", text, re.M).group(1).strip()
        version = re.search(r"^Version: (.+)$", text, re.M).group(1).strip()
        installed.add(("pypi", norm(name), version))
    app = purls(root / "robusta-runner")
    require("robusta-runner", app, installed)
    if any(kind == "pypi" and name == "pip" for kind, name, _ in app):
        sys.exit("check-sboms: robusta-runner names pip, which ships in robusta-runner-0-pip")
    if any(kind == "pypi" and name == "rsa" for kind, name, _ in app):
        sys.exit("check-sboms: robusta-runner names rsa, which ships in robusta-runner-0-rsa")

    crates = set()
    for lock in Path(crate_locks).glob("*/Cargo.lock"):
        for p in tomllib.loads(lock.read_text())["package"]:
            crates.add(("cargo", norm(p["name"]), p["version"]))
    if not crates:
        sys.exit("check-sboms: no cut Cargo.lock under %s" % crate_locks)
    require("robusta-runner-rust-crates", purls(root / "robusta-runner-rust-crates"), crates)

    require("robusta-runner-libyaml", purls(root / "robusta-runner-libyaml"), {("dhi", "robusta-runner-libyaml", libyaml)})
    require(
        "robusta-runner-croaring",
        purls(root / "robusta-runner-croaring"),
        {("github", "roaringbitmap/croaring", croaring)},
    )

    vendor_txt = Path(pip_stage) / "pip" / "_vendor" / "vendor.txt"
    vendored = {("pypi", "pip", pip_version)}
    for line in vendor_txt.read_text().splitlines():
        if "==" in line:
            name, version = line.strip().split("==", 1)
            vendored.add(("pypi", norm(name), version))
    pip_doc = purls(root / "robusta-runner-pip")
    require("robusta-runner-pip", pip_doc, vendored)
    if any(name == "setuptools" for _, name, _ in pip_doc):
        sys.exit("check-sboms: robusta-runner-pip names setuptools")
    require("robusta-runner-rsa", purls(root / "robusta-runner-rsa"), {("pypi", "rsa", rsa_version)})
    print(
        "check-sboms: ok (%d distributions, %d crates, pip with %d vendored)"
        % (len(installed), len(crates), len(vendored) - 1)
    )


if __name__ == "__main__":
    main()
