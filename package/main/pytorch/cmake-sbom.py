import hashlib
import json
import sys
from pathlib import Path

# These are the executable SHA-256s from the audited PyPI manylinux wheels.
# Whole-file checks also cover libraries whose version has no printable marker.
TOOL_HASHES = {
    "amd64": {
        "cmake": "9d0a91e27ee165de56190197db691883a0fde75a94a9b16295bd677a76607082",
        "cpack": "887594c6e9f92bd4f8fa3eea29ac6381b7e175bbe1a3de31468d2d2d01f75fdf",
        "ctest": "f02fe3a2fb94c3d6fd99b6fa8df9d65c43054d35adf89309f61bbd01f09f7c47",
    },
    "arm64": {
        "cmake": "60dbbb604a9cdcf3f8c9080afe0af7e62e00fd7a438e31af2689f7f9855b9403",
        "cpack": "410e7386f777fd8fac45a8af9b8fe374876c7b0f50574c7b6a5a3c9c5b7561d1",
        "ctest": "fd79359bea7dcf402d796753e33c8528737cd9891107ec2111d6a7fe9aec3360",
    },
}


def main():
    root, version, arch, spdx_dir, *libraries = sys.argv[1:]
    root = Path(root)
    packages = {
        name: json.loads((Path(spdx_dir) / name / f".spdx.{name}.json").read_text())["packages"][0]
        for name in libraries
    }

    def marker(name, prefix=b"\0", suffix=b"\0"):
        return prefix + packages[name]["versionInfo"].encode() + suffix

    for tool, checksum in TOOL_HASHES[arch].items():
        binary = (root / "cmake" / "data" / "bin" / tool).read_bytes()
        markers = {
            "openssl": marker("openssl", b"OpenSSL ", b" "),
            "libarchive": marker("libarchive", b"libarchive "),
            "libcurl": marker("libcurl", b"libcurl/" if arch == "arm64" else b"\0"),
            "bzip2": marker("bzip2", b"", b", 13-Jul-2019\0"),
            "xz": marker("xz", b""),
            "nghttp2": marker("nghttp2", b""),
            "zlib": marker("zlib"),
            "zstd": marker("zstd", b""),
        }
        if tool in {"cpack", "ctest"}:
            markers["expat"] = marker("expat", b"expat_")
        for library, expected in markers.items():
            if expected not in binary:
                raise SystemExit(f"{arch}/{tool}: missing {library} version marker {expected!r}")
        if hashlib.sha256(binary).hexdigest() != checksum:
            raise SystemExit(f"{arch}/{tool}: CMake executable changed; re-audit its bundled libraries")

    # build-pkg catalogs PEP 770 from the packaged payload, not the build-stage SPDX files.
    components = []
    for name, package in packages.items():
        purl = next(ref["referenceLocator"] for ref in package["externalRefs"] if ref["referenceType"] == "purl")
        components.append({
            "bom-ref": purl,
            "type": "library",
            "name": name,
            "version": package["versionInfo"],
            "purl": purl,
            "licenses": [{"license": {"id": package["licenseDeclared"]}}],
        })

    sboms = root / f"cmake-{version}.dist-info" / "sboms"
    sboms.mkdir(exist_ok=True)
    (sboms / "bundled-libraries.cdx.json").write_text(json.dumps({
        "bomFormat": "CycloneDX",
        "specVersion": "1.7",
        "version": 1,
        "components": components,
    }, indent=2) + "\n")


if __name__ == "__main__":
    main()
