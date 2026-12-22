#!/usr/bin/env python3
"""Write an SPDX document for every shaded input the java-archive cataloger cannot see.

The uber jar keeps Maven metadata only for inputs that ship their own
META-INF/maven/<group>/<artifact>/pom.properties. Every other external module in
the shadow input report (the locked, hash-verified Gradle graph of that jar) gets
one document, in the layout spdx@v1 writes, with the license licensee resolved for
that coordinate. Coordinates whose PURL an existing ${prefix}-* document already
names are skipped, and an unmapped license name fails the run.
"""
import argparse
import csv
import glob
import json
import os
import re
import sys
import zipfile

LICENSE_NAMES = {
    "Apache License, Version 2.0": "Apache-2.0",
    "BSD-2-Clause": "BSD-2-Clause",
    "BSD-3-Clause": "BSD-3-Clause",
    "Bouncy Castle Licence": "MIT",
    "EPL 1.0": "EPL-1.0",
    "Go License": "BSD-3-Clause",
    "LGPL-2.1-or-later": "LGPL-2.1-or-later",
    "MPL 2.0": "MPL-2.0",
}
DEPRECATED_IDS = {"GPL-2.0-with-classpath-exception": "GPL-2.0-only WITH Classpath-exception-2.0"}


def license_expression(artifact, coordinate):
    ids = [DEPRECATED_IDS.get(x["identifier"], x["identifier"]) for x in artifact.get("spdxLicenses", [])]
    for unknown in artifact.get("unknownLicenses", []):
        name = unknown.get("name") or unknown.get("url")
        if name not in LICENSE_NAMES:
            sys.exit(f"FAIL: {coordinate}: no SPDX identifier for license {name!r}")
        ids.append(LICENSE_NAMES[name])
    ids = list(dict.fromkeys(ids))
    if not ids:
        sys.exit(f"FAIL: {coordinate}: licensee reports no license")
    # A POM listing several licenses offers a choice of them.
    return " OR ".join(f"({i})" if " " in i and len(ids) > 1 else i for i in ids)


def document(name, version, purl, license_id):
    return {
        "spdxVersion": "SPDX-2.3",
        "dataLicense": "CC0-1.0",
        "SPDXID": "SPDXRef-DOCUMENT",
        "name": f"SPDX document for {name} {version}",
        "documentNamespace": f"https://dhi.docker.com/spdx/{name}-{version}",
        "creationInfo": {
            "creators": ["Organization: Docker, Inc.", "Tool: dhi/build"],
            "created": "1970-01-01T00:00:00Z",
        },
        "packages": [
            {
                "name": name,
                "SPDXID": f"SPDXRef-{name}",
                "versionInfo": version,
                "downloadLocation": "NOASSERTION",
                "filesAnalyzed": False,
                "licenseConcluded": "NOASSERTION",
                "licenseDeclared": license_id,
                "externalRefs": [
                    {"referenceCategory": "PACKAGE-MANAGER", "referenceType": "purl", "referenceLocator": purl}
                ],
            }
        ],
        "relationships": [
            {
                "spdxElementId": "SPDXRef-DOCUMENT",
                "relatedSpdxElement": f"SPDXRef-{name}",
                "relationshipType": "DESCRIBES",
            }
        ],
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--jar", required=True)
    ap.add_argument("--inputs", required=True, help="shadow input report of that jar")
    ap.add_argument("--licensee", required=True, help="licensee artifacts.json")
    ap.add_argument("--prefix", required=True)
    ap.add_argument("--first-party-group", action="append", default=[])
    ap.add_argument("--out", default="/opt/docker/sbom")
    args = ap.parse_args()

    names = set(zipfile.ZipFile(args.jar).namelist())
    artifacts = {f"{a['groupId']}:{a['artifactId']}:{a['version']}": a for a in json.load(open(args.licensee))}
    existing = set()
    for path in glob.glob(os.path.join(args.out, f"{args.prefix}-*", ".spdx.*.json")):
        for pkg in json.load(open(path)).get("packages", []):
            existing.update(r["referenceLocator"] for r in pkg.get("externalRefs", []))

    written = 0
    for row in csv.reader(open(args.inputs), delimiter="\t"):
        coordinate = row[0]
        parts = coordinate.split(":")
        if len(parts) not in (3, 4):
            sys.exit(f"FAIL: unexpected input coordinate {coordinate!r}")
        group, artifact, version = parts[:3]
        coordinate = ":".join(parts[:3])
        if group in args.first_party_group:
            continue
        if f"META-INF/maven/{group}/{artifact}/pom.properties" in names:
            continue
        purl = f"pkg:maven/{group}/{artifact}@{version}"
        if purl in existing:
            continue
        if coordinate not in artifacts:
            sys.exit(f"FAIL: {coordinate} is a shadow input but not in the licensee report")
        name = f"{args.prefix}-{re.sub(r'[^A-Za-z0-9.-]', '-', group)}-{artifact}"
        directory = os.path.join(args.out, name)
        if os.path.exists(directory):
            sys.exit(f"FAIL: {directory} already exists")
        os.makedirs(directory)
        with open(os.path.join(directory, f".spdx.{name}.json"), "w") as f:
            json.dump(document(name, version, purl, license_expression(artifacts[coordinate], coordinate)), f, indent=2)
        existing.add(purl)
        written += 1
        print(f"{purl}")
    print(f"ok: {written} input documents for {args.jar}")


if __name__ == "__main__":
    main()
