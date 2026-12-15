"""Write an SPDX fragment for serde_json and its float formatter in a shipped binary."""

import argparse
import json
import mmap
import re
import tomllib
from pathlib import Path

CRATES_IO = "registry+https://github.com/rust-lang/crates.io-index"
SERDE_PATH = re.compile(rb"/serde_json-([0-9]+\.[0-9]+\.[0-9]+(?:[-+][0-9A-Za-z.+-]+)?)/src/")
LICENSES = {"serde_json": "MIT OR Apache-2.0", "zmij": "MIT"}


def locked_crate(packages, name, version=None, source=None):
    matches = [
        crate
        for crate in packages
        if crate["name"] == name
        and (version is None or crate["version"] == version)
        and (source is None or crate.get("source") == source)
    ]
    if len(matches) != 1 or matches[0].get("source") != CRATES_IO:
        raise ValueError(f"expected a unique crates.io entry for {name} {version or ''}")
    return matches[0]


def shipped_crates(lock, binaries):
    # Rust's remapped source paths survive stripping. Use them to select the
    # compiled serde_json, then follow that entry's own zmij edge: optimized
    # binaries need not retain any file names or symbols from zmij itself.
    versions = set()
    for binary in binaries:
        with binary.open("rb") as file, mmap.mmap(file.fileno(), 0, access=mmap.ACCESS_READ) as data:
            versions.update(match[1].decode("ascii") for match in SERDE_PATH.finditer(data))
    if len(versions) != 1:
        raise ValueError(f"expected one compiled serde_json version in {binaries}, found {sorted(versions)}")

    with lock.open("rb") as file:
        packages = tomllib.load(file)["package"]
    serde = locked_crate(packages, "serde_json", versions.pop())
    edges = [dep.split(maxsplit=2) for dep in serde["dependencies"] if dep.split()[0] == "zmij"]
    if len(edges) != 1:
        raise ValueError(f"expected one resolved zmij dependency of serde_json in {lock}")
    _, *selector = edges[0]
    if len(selector) == 2:
        selector[1] = selector[1].removeprefix("(").removesuffix(")")
    return serde, locked_crate(packages, "zmij", *selector)


def write_sbom(sbom_dir, package, version, arch, crates):
    fragment = f"{package}-serde-json"
    path = sbom_dir / fragment / f".spdx.{fragment}.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    # Scout can merge identical SPDX IDs across co-installed fragments, even when their namespaces differ.
    ids = {name: f"SPDXRef-{fragment}-{name.replace('_', '-')}" for name in LICENSES}
    packages = []
    for crate in crates:
        name, crate_version = crate["name"], crate["version"]
        packages.append({
            "SPDXID": ids[name],
            "name": name,
            "versionInfo": crate_version,
            "downloadLocation": "NOASSERTION",
            "filesAnalyzed": False,
            "licenseConcluded": "NOASSERTION",
            "licenseDeclared": LICENSES[name],
            "externalRefs": [{
                "referenceCategory": "PACKAGE-MANAGER",
                "referenceType": "purl",
                "referenceLocator": f"pkg:cargo/{name}@{crate_version}",
            }],
        })
    document = {
        "spdxVersion": "SPDX-2.3",
        "dataLicense": "CC0-1.0",
        "SPDXID": "SPDXRef-DOCUMENT",
        "name": f"{package} {version} bundled serde_json",
        "documentNamespace": f"https://dhi.docker.com/spdx/{fragment}-{version}-{arch}",
        "creationInfo": {
            "creators": ["Organization: Docker, Inc."],
            "created": "1970-01-01T00:00:00Z",
        },
        "packages": packages,
        "relationships": [
            {"spdxElementId": "SPDXRef-DOCUMENT", "relationshipType": "DESCRIBES", "relatedSpdxElement": ids["serde_json"]},
            {"spdxElementId": ids["serde_json"], "relationshipType": "DEPENDS_ON", "relatedSpdxElement": ids["zmij"]},
        ],
    }
    path.write_text(json.dumps(document, indent=2) + "\n", encoding="utf-8")
    print(f"{package}: " + ", ".join(pkg["externalRefs"][0]["referenceLocator"] for pkg in packages))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("sbom_dir", type=Path)
    parser.add_argument("version")
    parser.add_argument("arch")
    args = parser.parse_args()
    root = args.root
    for package, lock, binaries in (
        ("cargo", Path("src/tools/cargo/Cargo.lock"), [root / "usr/bin/cargo"]),
        (
            "rustc",
            Path("Cargo.lock"),
            [root / "usr/bin/rustdoc", *sorted((root / "usr/lib").glob("librustc_driver-*.so"))],
        ),
    ):
        write_sbom(args.sbom_dir, package, args.version, args.arch, shipped_crates(lock, binaries))


if __name__ == "__main__":
    main()
