"""Record the Rust crates compiled into the venv's maturin extensions.

Usage: rust-crates.py SRC_DIR LOCK_OUT LICENSE_OUT NAME...

Each NAME is an unpacked sdist under SRC_DIR. Its Cargo.lock is cut to the
registry crates that `cargo tree --edges normal,no-proc-macro` lists for the
host target with the features [tool.maturin] builds, and written to
LOCK_OUT/NAME/Cargo.lock for rust-cargo-lock-cataloger. Build scripts, proc
macros and other targets' crates are not linked, so they stay out.

Every recorded crate's license and notice files (LICENSE*, LICENCE*, COPYING*,
NOTICE*, COPYRIGHT*, UNLICENSE) are copied from the crate sources cargo fetched
into $CARGO_HOME to LICENSE_OUT/<crate>-<version>/. A recorded crate without
one fails the build. Run after `cargo fetch --locked`; cargo runs offline.
"""

import os
import shutil
import subprocess
import sys
import tomllib
from pathlib import Path

NOTICE_PREFIXES = ("license", "licence", "copying", "notice", "copyright", "unlicense")


def cargo(manifest, *args):
    return subprocess.run(
        ["cargo", *args, "--manifest-path", str(manifest)], check=True, capture_output=True, text=True
    ).stdout


def crate_dir(registry_src, name, version):
    found = sorted(registry_src.glob("*/%s-%s" % (name, version)))
    if len(found) != 1:
        sys.exit("rust-crates: expected one fetched source for %s %s, found %s" % (name, version, found))
    return found[0]


def main():
    src_dir, lock_out, license_out, *names = sys.argv[1:]
    if not names:
        sys.exit("rust-crates: no sdist names given")
    host = subprocess.run(["rustc", "-vV"], check=True, capture_output=True, text=True).stdout
    target = next(line.split(": ", 1)[1] for line in host.splitlines() if line.startswith("host: "))
    registry_src = Path(os.environ["CARGO_HOME"]) / "registry" / "src"
    total = 0
    for name in names:
        src = Path(src_dir) / name
        maturin = tomllib.loads((src / "pyproject.toml").read_text())["tool"]["maturin"]
        manifest = src / maturin.get("manifest-path", "Cargo.toml")
        features = maturin.get("features", [])
        tree = cargo(
            manifest, "tree", "--locked", "--offline", "--target", target, "--edges", "normal,no-proc-macro",
            "--prefix", "none", "--format", "{p}", *(["--features", ",".join(features)] if features else []),
        )
        linked = {tuple(line.split()[:2]) for line in tree.splitlines() if line.strip() and " (/" not in line}
        workspace = Path(cargo(manifest, "locate-project", "--workspace", "--message-format", "plain").strip()).parent
        lock = tomllib.loads((workspace / "Cargo.lock").read_text())
        pkgs = [p for p in lock["package"] if "source" in p and (p["name"], "v" + p["version"]) in linked]
        if not pkgs:
            sys.exit("rust-crates: cargo tree lists no registry crates for %s on %s" % (name, target))
        if len(pkgs) != len(linked):
            sys.exit("rust-crates: %s: cargo tree lists %s, Cargo.lock has %d of them" % (name, sorted(linked), len(pkgs)))
        text = "version = %d\n" % lock.get("version", 3)
        for p in pkgs:
            text += '\n[[package]]\nname = "%s"\nversion = "%s"\nsource = "%s"\n' % (p["name"], p["version"], p["source"])
            if "checksum" in p:
                text += 'checksum = "%s"\n' % p["checksum"]
            notices = [
                f for f in sorted(crate_dir(registry_src, p["name"], p["version"]).iterdir())
                if f.is_file() and f.name.lower().startswith(NOTICE_PREFIXES)
            ]
            if not notices:
                sys.exit("rust-crates: %s %s (in %s) ships no license file" % (p["name"], p["version"], name))
            dest = Path(license_out) / ("%s-%s" % (p["name"], p["version"]))
            dest.mkdir(parents=True, exist_ok=True)
            for f in notices:
                shutil.copyfile(f, dest / f.name)
                (dest / f.name).chmod(0o644)
        out = Path(lock_out) / name / "Cargo.lock"
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(text)
        print("rust-crates: %s: %d of %d locked packages linked on %s" % (name, len(pkgs), len(lock["package"]), target))
        total += len(pkgs)
    print("rust-crates: ok (%d crates)" % total)


if __name__ == "__main__":
    main()
