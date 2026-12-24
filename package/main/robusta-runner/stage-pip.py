"""Trim and check the pip tree that robusta-runner-0-pip ships.

Usage: stage-pip.py STAGE PIP_VERSION LICENSE_OUT

STAGE is the `uv pip install --target` directory holding pip and its
dist-info. The script removes pip's vendored pkg_resources (labelled
setuptools in vendor.txt and bom.cdx.json; pip on Python 3.11 reads metadata
through importlib.metadata) and the distlib Windows launcher executables, then
fails unless:

  - the dist-info names PIP_VERSION and STAGE holds only pip and its dist-info
  - no pkg_resources, setuptools entry or .exe file remains
  - every distribution vendor.txt lists has license files under the dist-info

and copies pip's LICENSE.txt, AUTHORS.txt and per-vendor license files to
LICENSE_OUT.
"""

import json
import re
import shutil
import sys
from pathlib import Path


def fail(message):
    sys.exit("stage-pip: " + message)


def main():
    stage, version, license_out = Path(sys.argv[1]), sys.argv[2], Path(sys.argv[3])
    dist_info = stage / ("pip-%s.dist-info" % version)
    if sorted(p.name for p in stage.iterdir()) != sorted(["pip", dist_info.name]):
        fail("%s holds %s, want pip and %s" % (stage, sorted(p.name for p in stage.iterdir()), dist_info.name))
    metadata = (dist_info / "METADATA").read_text()
    if not re.search(r"^Version: %s$" % re.escape(version), metadata, re.M):
        fail("%s does not name Version: %s" % (dist_info, version))

    vendor = stage / "pip" / "_vendor"
    shutil.rmtree(vendor / "pkg_resources")
    shutil.rmtree(dist_info / "licenses" / "src" / "pip" / "_vendor" / "pkg_resources")
    exes = sorted((vendor / "distlib").glob("*.exe"))
    if not exes:
        fail("no distlib launchers found to remove")
    for exe in exes:
        exe.unlink()

    vendor_txt = vendor / "vendor.txt"
    lines = vendor_txt.read_text().splitlines(True)
    kept = [line for line in lines if not line.strip().startswith("setuptools==")]
    if len(kept) != len(lines) - 1:
        fail("vendor.txt does not list setuptools exactly once")
    vendor_txt.write_text("".join(kept))

    bom_path = vendor / "bom.cdx.json"
    bom = json.loads(bom_path.read_text())

    def is_setuptools(ref):
        return isinstance(ref, str) and ref.startswith("pkg:pypi/setuptools@")

    before = len(bom["components"])
    bom["components"] = [c for c in bom["components"] if c.get("name") != "setuptools"]
    if len(bom["components"]) != before - 1:
        fail("bom.cdx.json does not list setuptools exactly once")
    deps = []
    for dep in bom.get("dependencies") or []:
        if is_setuptools(dep.get("ref")):
            continue
        if isinstance(dep.get("dependsOn"), list):
            dep["dependsOn"] = [d for d in dep["dependsOn"] if not is_setuptools(d)]
        deps.append(dep)
    bom["dependencies"] = deps
    bom_path.write_text(json.dumps(bom, indent=2) + "\n")

    leftovers = [str(p.relative_to(stage)) for p in stage.rglob("*") if p.suffix == ".exe" or "pkg_resources" in p.parts]
    if leftovers:
        fail("still present: %s" % leftovers)
    for path in (vendor_txt, bom_path):
        if "setuptools" in path.read_text():
            fail("%s still names setuptools" % path)

    licenses = dist_info / "licenses"
    vendored = [line.strip().split("==")[0] for line in kept if "==" in line]
    for name in vendored:
        module = name.lower().replace("-", "_")
        found = [p for p in (licenses / "src" / "pip" / "_vendor" / module).rglob("*") if p.is_file()]
        if not found:
            fail("no license file for vendored %s under %s" % (name, licenses))
    shutil.copytree(licenses, license_out, dirs_exist_ok=True)
    for path in license_out.rglob("*"):
        path.chmod(0o755 if path.is_dir() else 0o644)
    print("stage-pip: ok (pip %s, %d vendored distributions, %d launchers removed)" % (version, len(vendored), len(exes)))


if __name__ == "__main__":
    main()
