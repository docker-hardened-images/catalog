"""Check the compiled extensions in the vast-csi venv.

Usage: check-natives.py SITE_PACKAGES

Every shared object must belong, by its distribution's RECORD, to one of the
distributions listed in OWNERS, and no *.libs directory (where auditwheel puts
a wheel's bundled copies of system libraries) may hold a file. The
charset-normalizer wheels ship an empty charset_normalizer.libs/. The rebuilt extensions must link the
system libraries named in NEEDS and define none of the symbols in FORBIDDEN,
which would mean a bundled copy was compiled in instead.
"""

import csv
import glob
import os
import re
import subprocess
import sys

OWNERS = {"charset_normalizer", "cffi", "cryptography", "grpcio", "protobuf", "psutil", "pyyaml"}

# module path relative to site-packages (without the ABI suffix) -> sonames
NEEDS = {
    "grpc/_cython/cygrpc": ["libssl.so.3", "libcrypto.so.3", "libz.so.1", "libcares.so.2"],
    "cryptography/hazmat/bindings/_rust": ["libssl.so.3", "libcrypto.so.3"],
    "_cffi_backend": ["libffi.so.8"],
    "yaml/_yaml": ["libyaml-0.so.2"],
    "google/_upb/_message": [],
}

# defined dynamic symbols that would mean a vendored copy was compiled in
FORBIDDEN = {
    "grpc/_cython/cygrpc": r"^(SSL_|EVP_|OPENSSL_|BORINGSSL|CRYPTO_|inflate|deflate|ares_)",
    "cryptography/hazmat/bindings/_rust": r"^(SSL_|EVP_|OPENSSL_|CRYPTO_)",
    "_cffi_backend": r"^ffi_",
    "yaml/_yaml": r"^yaml_",
}


def norm(name):
    return re.sub(r"[-_.]+", "_", name).lower()


def run(*argv):
    return subprocess.run(argv, check=True, capture_output=True, text=True).stdout


def owners(site):
    owned = {}
    for record in glob.glob(os.path.join(site, "*.dist-info", "RECORD")):
        dist = norm(os.path.basename(os.path.dirname(record))[: -len(".dist-info")].rsplit("-", 1)[0])
        with open(record, newline="") as f:
            for row in csv.reader(f):
                if row:
                    owned[os.path.normpath(os.path.join(site, row[0]))] = dist
    return owned


def main():
    site = sys.argv[1]
    problems = []
    owned = owners(site)

    for d in glob.glob(os.path.join(site, "*.libs")) + glob.glob(os.path.join(site, "*", ".libs")):
        bundled = [os.path.join(p, n) for p, _, names in os.walk(d) for n in names]
        if bundled:
            problems.append("%s carries bundled libraries: %s" % (d, bundled))

    objects = []
    for dirpath, _, files in os.walk(site):
        for name in files:
            if re.search(r"\.so(\.|$)", name):
                objects.append(os.path.join(dirpath, name))
    for so in sorted(objects):
        dist = owned.get(os.path.normpath(so))
        if dist not in OWNERS:
            problems.append("%s belongs to %s, which is not a reviewed native distribution" % (so, dist))

    for module, sonames in NEEDS.items():
        matches = glob.glob(os.path.join(site, module + ".*so"))
        if len(matches) != 1:
            problems.append("%s: expected one shared object, found %s" % (module, matches))
            continue
        so = matches[0]
        needed = re.findall(r"\(NEEDED\).*\[(.+)\]", run("readelf", "-d", so))
        for soname in sonames:
            if soname not in needed:
                problems.append("%s does not link %s (NEEDED %s)" % (so, soname, needed))
        if re.search(r"\((RPATH|RUNPATH)\)", run("readelf", "-d", so)):
            problems.append("%s carries a run path" % so)
        pattern = FORBIDDEN.get(module)
        if pattern:
            defined = [line.split()[-1] for line in run("nm", "-D", "--defined-only", so).splitlines() if line.strip()]
            bad = sorted({s for s in defined if re.match(pattern, s)})
            if bad:
                problems.append("%s defines %d bundled symbols, e.g. %s" % (so, len(bad), bad[:5]))
        print("check-natives: %s NEEDED %s" % (os.path.relpath(so, site), " ".join(needed)))

    if problems:
        sys.exit("\n".join(problems))
    print("check-natives: %d shared objects, all owned by reviewed distributions" % len(objects))


if __name__ == "__main__":
    main()
