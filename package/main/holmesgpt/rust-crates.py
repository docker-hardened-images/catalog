"""Inventory the Rust crates linked into the extensions rebuilt from sdist.

Usage: rust-crates.py SRC_DIR SBOM_DIR LICENSE_DIR NAME...
       rust-crates.py --fetch SRC_DIR NAME...

--fetch downloads each NAME's locked crates (`cargo fetch --locked`) into the
registry, so the build that follows can run without network.

For each NAME, the crate set is `cargo tree -e normal` for the host target and
the features the build backend enables (maturin's [tool.maturin], or the
"python" feature tiktoken's setup.py selects). Run after the extensions are
built, so every crate is in the local registry and cargo runs offline.

Writes SBOM_DIR/NAME.cdx.json (CycloneDX 1.5, one component per crate with its
license expression) and SBOM_DIR/NAME.lock.json (every name and version in the
workspace Cargo.lock, the set an installed native's own SBOM may name) and copies each crate's license, notice and copyright
files to LICENSE_DIR/<crate>-<version>/. Fails when:

  - a crate's license expression is not satisfiable from ALLOWED;
  - a crate ships no license file;
  - a TLS implementation crate is linked;
  - a crate whose build script compiles or links native code is not in
    NATIVE_BUILD, which records why each one is safe or where its notice goes.
"""

import hashlib
import json
import re
import shutil
import subprocess
import sys
import tomllib
from pathlib import Path

ALLOWED = {
    "Apache-2.0", "MIT", "ISC", "BSD-2-Clause", "BSD-3-Clause", "Zlib", "Unicode-3.0",
    "Unicode-DFS-2016", "MPL-2.0", "CC0-1.0", "OpenSSL", "LLVM-exception", "0BSD",
    "BSL-1.0", "Unlicense",
}
TLS = {"rustls", "ring", "aws-lc-rs", "aws-lc-sys", "aws-lc-fips-sys", "openssl-src", "boring", "boring-sys"}
NOTICE = re.compile(r"^(licen[cs]e|copying|notice|copyright|unlicense)([-._].*)?$", re.I)
# Crates with a build script that compiles or links native code, and why each ships safely.
NATIVE_BUILD = {
    "esaxx-rs": "compiles src/esaxx.cpp; the esaxx and sais notices ship from licenses/",
    "onig_sys": "RUSTONIG_SYSTEM_LIBONIG=1 links the system libonig; check-natives asserts it",
    "openssl-sys": "OPENSSL_NO_VENDOR=1 links the system OpenSSL; build/expando.c is only preprocessed",
}
# The compiled sources behind licenses/esaxx and licenses/sais; a crate bump
# that changes them fails until the notices are re-extracted.
NATIVE_SOURCES_SHA256 = {
    "esaxx-rs": {
        "src/esaxx.cpp": "f4e0d8591fe22022872785cbd6395d22637deef787355af52c5e2b9e67005bba",
        "src/esa.hxx": "56975467f6e84f5523d4a504508f8013004b3b8e5b92e59f2fd47a4cc878b314",
        "src/sais.hxx": "7dae24de57e00ed7ec3046d42dd2bac1e7cc7d3c2e52482e36fff21fde417f2c",
    },
}
NATIVE_HINT = {"cc", "cmake", "pkg-config", "bindgen", "vcpkg"}
NATIVE_SOURCES = {".c", ".cc", ".cpp", ".cxx", ".h", ".hh", ".hpp", ".hxx", ".S", ".s", ".asm"}
TEST_DIR = re.compile(r"(^|/)(tests?|benches|examples)/")


def native_build(pkg, root):
    if not any(t["kind"] == ["custom-build"] for t in pkg["targets"]):
        return False
    if any(d["kind"] == "build" and d["name"] in NATIVE_HINT for d in pkg["dependencies"]):
        return True
    return any(p.suffix in NATIVE_SOURCES and not TEST_DIR.search(str(p.relative_to(root)))
               for p in root.rglob("*") if p.is_file())


def features(src, name):
    if name == "tiktoken":
        return "Cargo.toml", ["python"]
    tool = tomllib.loads((src / "pyproject.toml").read_text()).get("tool", {}).get("maturin", {})
    return tool.get("manifest-path", "Cargo.toml"), tool.get("features", [])


def cargo(*args, cwd):
    run = subprocess.run(["cargo", *args], cwd=cwd, capture_output=True, text=True)
    if run.returncode:
        sys.exit("rust-crates: cargo %s failed:\n%s" % (" ".join(args), run.stderr))
    return run.stdout


def allowed(expr):
    tokens = re.findall(r"\(|\)|[A-Za-z0-9.+-]+", expr.replace("/", " OR "))
    pos = 0

    def parse_or():
        nonlocal pos
        value = parse_and()
        while pos < len(tokens) and tokens[pos] == "OR":
            pos += 1
            value = parse_and() or value
        return value

    def parse_and():
        nonlocal pos
        value = parse_atom()
        while pos < len(tokens) and tokens[pos] == "AND":
            pos += 1
            value = parse_atom() and value
        return value

    def parse_atom():
        nonlocal pos
        token = tokens[pos]
        pos += 1
        if token == "(":
            value = parse_or()
            pos += 1
        else:
            value = token in ALLOWED
        while pos < len(tokens) and tokens[pos] == "WITH":
            value = value and tokens[pos + 1] in ALLOWED
            pos += 2
        return value

    result = parse_or()
    return result and pos == len(tokens)


def fetch(src_dir, names):
    for name in names:
        src = Path(src_dir).resolve() / name
        manifest, _ = features(src, name)
        cargo("fetch", "--locked", "--manifest-path", str(src / manifest), cwd=src)
        print("rust-crates: fetched the locked crates of %s" % name)


def main():
    if sys.argv[1] == "--fetch":
        fetch(sys.argv[2], sys.argv[3:])
        return
    src_dir, sbom_dir, license_dir, *names = sys.argv[1:]
    sbom_dir, license_dir = Path(sbom_dir), Path(license_dir)
    sbom_dir.mkdir(parents=True, exist_ok=True)
    failures = []
    total = 0
    host = re.search(r"^host: (\S+)$", subprocess.run(["rustc", "-vV"], check=True, capture_output=True,
                                                        text=True).stdout, re.M).group(1)
    for name in names:
        src = Path(src_dir) / name
        manifest, feats = features(src, name)
        manifest = src / manifest
        args = ["tree", "--locked", "--offline", "-e", "normal", "--prefix", "none", "-f", "{p}",
                "--manifest-path", str(manifest)]
        crate_feats = [f for f in feats if "/" not in f]
        args += ["--features", ",".join(crate_feats)] if crate_feats else []
        linked = set()
        for line in cargo(*args, cwd=src).splitlines():
            match = re.match(r"^(\S+) v(\S+)", line)
            if match:
                linked.add(match.groups())
        feature_args = ["--features", ",".join(crate_feats)] if crate_feats else []
        meta = json.loads(cargo("metadata", "--locked", "--offline", "--format-version", "1", *feature_args,
                                "--filter-platform", host,
                                "--manifest-path", str(manifest), cwd=src))
        packages = {(p["name"], p["version"]): p for p in meta["packages"]}
        components = []
        own = 0
        for crate, version in sorted(linked):
            pkg = packages[(crate, version)]
            if pkg["source"] is None:
                own += 1
                continue
            if crate in TLS:
                failures.append("%s links TLS crate %s %s" % (name, crate, version))
            root = Path(pkg["manifest_path"]).parent
            if native_build(pkg, root):
                if crate not in NATIVE_BUILD:
                    failures.append("%s: %s %s builds native code and is not in NATIVE_BUILD" % (name, crate, version))
                else:
                    print("rust-crates: %s: %s %s builds native code: %s" % (name, crate, version, NATIVE_BUILD[crate]))
                for rel, want in NATIVE_SOURCES_SHA256.get(crate, {}).items():
                    got = hashlib.sha256((root / rel).read_bytes()).hexdigest()
                    if got != want:
                        failures.append("%s: %s %s %s sha256 %s, expected %s" % (name, crate, version, rel, got, want))
            # Cargo's deprecated "A/B" form means "A OR B", which SPDX spells out.
            expr = re.sub(r"\s*/\s*", " OR ", pkg.get("license") or "")
            if not expr or not allowed(expr):
                failures.append("%s: %s %s license %r is outside the allowlist" % (name, crate, version, expr))
            texts = [p for p in root.iterdir() if p.is_file() and NOTICE.match(p.name)]
            if pkg.get("license_file"):
                texts.append(root / pkg["license_file"])
            if not texts:
                failures.append("%s: %s %s ships no license file" % (name, crate, version))
            dest = license_dir / ("%s-%s" % (crate, version))
            dest.mkdir(parents=True, exist_ok=True)
            for text in texts:
                shutil.copyfile(text, dest / text.name)
            components.append({"type": "library", "name": crate, "version": version,
                               "purl": "pkg:cargo/%s@%s" % (crate, version),
                               "licenses": [{"expression": expr}]})
        total += len(components)
        bom = {"bomFormat": "CycloneDX", "specVersion": "1.5", "version": 1,
               "metadata": {"component": {"type": "library", "name": name}},
               "components": components}
        lock = tomllib.loads((Path(meta["workspace_root"]) / "Cargo.lock").read_text())
        locked = sorted({(pkg["name"], pkg["version"]) for pkg in lock.get("package", [])})
        (sbom_dir / (name + ".lock.json")).write_text(json.dumps([list(p) for p in locked], indent=1) + "\n")
        (sbom_dir / (name + ".cdx.json")).write_text(json.dumps(bom, indent=1, sort_keys=True) + "\n")
        print("rust-crates: %s links %d registry crates and %d of its own" % (name, len(components), own))
    if failures:
        sys.exit("rust-crates:\n  " + "\n  ".join(failures))
    print("rust-crates: ok (%d crate rows)" % total)


if __name__ == "__main__":
    main()
