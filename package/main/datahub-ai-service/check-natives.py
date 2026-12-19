"""Build-time checks on the venv's native extensions. Run with the venv python.

needed   every NEEDED entry of every *.so resolves to a system library, and the
         set of packages owning them equals the declared library depends
rebuilt  each source-built extension links the system library it was rebuilt
         for, and carries no copy of what it should link
"""

import argparse
import glob
import os
import re
import shutil
import subprocess
import sys
import sysconfig

ALPINE = shutil.which("dpkg") is None
LIBDIRS = ["/lib", "/usr/lib"] + glob.glob("/lib/*-linux-gnu") + glob.glob("/usr/lib/*-linux-gnu")


def sh(*cmd):
    return subprocess.run(cmd, check=True, capture_output=True, text=True).stdout


def needed(so):
    return re.findall(r"\(NEEDED\)\s+Shared library: \[([^\]]+)\]", sh("readelf", "-d", so))


def shared_objects(root):
    found = []
    for dirpath, _, files in os.walk(root):
        for f in files:
            if re.search(r"\.so(\.[0-9]+)*$", f) and not os.path.islink(os.path.join(dirpath, f)):
                found.append(os.path.join(dirpath, f))
    if not found:
        raise SystemExit(f"no shared objects under {root}")
    return sorted(found)


def resolve(soname):
    for d in LIBDIRS:
        p = os.path.join(d, soname)
        if os.path.exists(p):
            return os.path.realpath(p)
    raise SystemExit(f"NEEDED {soname} does not resolve in {LIBDIRS}")


def apk_owners():
    # The build root has the apk database but no apk binary.
    db = next((p for p in ("/lib/apk/db/installed", "/usr/lib/apk/db/installed") if os.path.exists(p)), None)
    if db is None:
        raise SystemExit("no apk database in the build root")
    owners, pkg, d = {}, None, ""
    with open(db, encoding="utf-8") as fh:
        for line in fh:
            key, _, value = line.rstrip("\n").partition(":")
            if key == "P":
                pkg = value
            elif key == "F":
                d = value
            elif key == "R":
                # A -dev package's libfoo.so link must not claim the library.
                path = os.path.join("/", d, value)
                if not os.path.islink(path):
                    owners[os.path.realpath(path)] = pkg
    return owners


def owner(path):
    if ALPINE:
        if not hasattr(owner, "apk"):
            owner.apk = apk_owners()
        m = re.match(r"(.+)", owner.apk.get(path, ""))
    else:
        candidates = [path]
        if path.startswith("/usr/lib/"):
            candidates.append(path[len("/usr"):])
        out = ""
        for c in candidates:
            proc = subprocess.run(["dpkg", "-S", c], capture_output=True, text=True)
            if proc.returncode == 0:
                out = proc.stdout
                break
        m = re.match(r"^([^:,\s]+)(?::[a-z0-9]+)?: ", out)
    if not m:
        raise SystemExit(f"no package owns {path}")
    return m.group(1)


def cmd_needed(a):
    owners = {}
    for so in shared_objects(a.venv):
        for soname in needed(so):
            owners.setdefault(owner(resolve(soname)), set()).add(soname)
    for pkg in sorted(owners):
        print(f"{pkg}: {' '.join(sorted(owners[pkg]))}")
    got, want = set(owners), set(a.depends)
    if got != want:
        raise SystemExit(f"NEEDED owners {sorted(got)} != declared library depends {sorted(want)}")


def one(site, pattern):
    hits = glob.glob(os.path.join(site, pattern))
    if len(hits) != 1:
        raise SystemExit(f"expected one {pattern} under {site}, found {hits}")
    return hits[0]


def must_need(so, *sonames):
    got = needed(so)
    for want in sonames:
        if not any(re.fullmatch(want, g) for g in got):
            raise SystemExit(f"{so} does not NEED {want}; NEEDED {got}")
    print(f"{os.path.relpath(so, a_site)}: {' '.join(got)}")


def strings(path):
    return sh("strings", "-a", path)


def cmd_rebuilt(a):
    global a_site
    site = a_site = sysconfig.get_paths()["purelib"]
    libs = [d for d in glob.glob(os.path.join(site, "*.libs")) if os.path.isdir(d)]
    if libs:
        raise SystemExit(f"vendored shared library directories: {libs}")

    import ssl

    from cryptography.hazmat.backends.openssl import backend
    so = one(site, "cryptography/hazmat/bindings/_rust.abi3.so")
    must_need(so, r"libssl\.so\.3", r"libcrypto\.so\.3")
    if "OpenSSL 4." in strings(so):
        raise SystemExit(f"{so} carries an OpenSSL 4 version string")
    if backend.openssl_version_text() != ssl.OPENSSL_VERSION:
        raise SystemExit(f"cryptography links {backend.openssl_version_text()}, python {ssl.OPENSSL_VERSION}")

    must_need(one(site, "_cffi_backend.*.so"), r"libffi\.so\.8")
    must_need(one(site, "re2/_re2.*.so"), r"libre2\.so\.[0-9]+")

    import yaml
    if not yaml.__with_libyaml__:
        raise SystemExit("PyYAML built without libyaml")
    must_need(one(site, "yaml/_yaml.*.so"), r"libyaml-0\.so\.2")

    so = one(site, "ijson/backends/_yajl2.*.so")
    must_need(so, r"libyajl\.so\.2")
    defined = [l.split()[-1] for l in sh("nm", "-D", "--defined-only", so).splitlines() if l.split()]
    if [s for s in defined if s.startswith("yajl_")]:
        raise SystemExit(f"{so} defines yajl symbols: it embeds yajl")
    import ijson
    if ijson.backend != "yajl2_c":
        raise SystemExit(f"ijson default backend is {ijson.backend}")

    so = one(site, "cramjam/cramjam.*.so")
    must_need(so, r"liblzma\.so\.5", r"libzstd\.so\.1", r"libbz2\.so\.1(\.0)?")
    text = strings(so)
    if "5.2.5" in text:
        raise SystemExit(f"{so} carries the xz 5.2.5 version string: lzma-sys built its bundled xz")

    import aiohttp.http_parser as hp
    if hp.HttpResponseParser is hp.HttpResponseParserPy:
        raise SystemExit("aiohttp uses the pure-Python HTTP parser")
    one(site, "aiohttp/_http_parser.*.so")


def main():
    p = argparse.ArgumentParser()
    sub = p.add_subparsers(dest="cmd", required=True)
    n = sub.add_parser("needed")
    n.add_argument("--venv", required=True)
    n.add_argument("depends", nargs="+")
    sub.add_parser("rebuilt")
    a = p.parse_args()
    {"needed": cmd_needed, "rebuilt": cmd_rebuilt}[a.cmd](a)


if __name__ == "__main__":
    sys.exit(main())
