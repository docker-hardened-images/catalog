"""Reconcile every ELF object in the robusta-runner-0 venv with how it is recorded.

Run with the venv's interpreter:

  check-natives.py ZSTD_VERSION LIBYAML_BUNDLED CROARING_BUNDLED

ROUTES maps each shared object, relative to site-packages, to one route:

  system    links an HSP library; the listed NEEDED sonames must be present
  crates    Rust extension; its crates are recorded by rust-crates.py
  recorded  compiles in a third-party C library recorded by spdx@v1
  own       compiles only its own distribution's sources

The build fails when an ELF file matches no route or more than one, when a
route matches nothing, when a NEEDED soname is missing, or when any *.libs
directory (auditwheel's vendored copies) holds a file. The bundled version
arguments are checked against the loaded extensions. The full inventory is
printed first so a failure shows every object and its NEEDED entries.
"""

import fnmatch
import os
import subprocess
import sys
import sysconfig
from pathlib import Path

ROUTES = [
    ("_cffi_backend.cpython-311-*.so", "system", ["libffi.so."]),
    ("_ruamel_yaml.cpython-311-*.so", "recorded", []),
    ("charset_normalizer/md.cpython-311-*.so", "own", []),
    ("charset_normalizer/md__mypyc.cpython-311-*.so", "own", []),
    ("cryptography/hazmat/bindings/_rust.abi3.so", "crates", ["libssl.so.3", "libcrypto.so.3"]),
    ("markupsafe/_speedups.cpython-311-*.so", "own", []),
    ("mmh3.cpython-311-*.so", "own", []),
    ("multidict/_multidict.cpython-311-*.so", "own", []),
    ("PIL/_avif.cpython-311-*.so", "system", ["libavif.so."]),
    ("PIL/_imaging.cpython-311-*.so", "system", ["libjpeg.so.", "libopenjp2.so.", "libtiff.so.", "libz.so."]),
    ("PIL/_imagingcms.cpython-311-*.so", "system", ["liblcms2.so."]),
    ("PIL/_imagingft.cpython-311-*.so", "system", ["libfreetype.so."]),
    ("PIL/_imagingmath.cpython-311-*.so", "own", []),
    ("PIL/_imagingmorph.cpython-311-*.so", "own", []),
    ("PIL/_imagingtk.cpython-311-*.so", "own", []),
    ("PIL/_webp.cpython-311-*.so", "system", ["libwebp.so.", "libwebpmux.so.", "libwebpdemux.so."]),
    ("propcache/_helpers_c.cpython-311-*.so", "own", []),
    ("pydantic_core/_pydantic_core.cpython-311-*.so", "crates", []),
    ("pyiceberg/avro/decoder_fast.cpython-311-*.so", "own", []),
    ("pyroaring.cpython-311-*.so", "recorded", []),
    ("regex/_regex.cpython-311-*.so", "own", []),
    ("resvg_py/resvg_py.cpython-311-*.so", "crates", []),
    ("websockets/speedups.cpython-311-*.so", "own", []),
    ("yaml/_yaml.cpython-311-*.so", "system", ["libyaml-0.so.2"]),
    ("yarl/_quoting_c.cpython-311-*.so", "own", []),
    ("zstandard/backend_c.cpython-311-*.so", "system", ["libzstd.so.1"]),
]


def fail(message):
    sys.exit("check-natives: " + message)


def is_elf(path):
    with open(path, "rb") as fh:
        return fh.read(4) == b"\x7fELF"


def needed(path):
    out = subprocess.run(["readelf", "-d", str(path)], check=True, capture_output=True, text=True).stdout
    return sorted(line.split("[", 1)[1].split("]", 1)[0] for line in out.splitlines() if "(NEEDED)" in line)


def main():
    zstd_version, libyaml_bundled, croaring_bundled = sys.argv[1:]
    venv = Path(sys.prefix)
    site = Path(sysconfig.get_paths()["purelib"])

    elves = []
    for root, dirs, files in os.walk(venv):
        dirs[:] = [d for d in dirs if not os.path.islink(os.path.join(root, d))]
        for name in files:
            path = Path(root) / name
            if not path.is_symlink() and is_elf(path):
                elves.append(path)
    for path in sorted(elves):
        print("check-natives: %s NEEDED %s" % (path.relative_to(venv), " ".join(needed(path))))

    matched = {pattern: [] for pattern, _, _ in ROUTES}
    for path in elves:
        try:
            rel = path.relative_to(site).as_posix()
        except ValueError:
            fail("%s is an ELF object outside site-packages" % path)
        hits = [pattern for pattern, _, _ in ROUTES if fnmatch.fnmatchcase(rel, pattern)]
        if len(hits) != 1:
            fail("%s matches %d routes %s; add it to ROUTES with its route" % (rel, len(hits), hits))
        matched[hits[0]].append(path)
    for pattern, route, sonames in ROUTES:
        if not matched[pattern]:
            fail("no ELF object matches %s (%s)" % (pattern, route))
        for path in matched[pattern]:
            have = needed(path)
            missing = [s for s in sonames if not any(n.startswith(s) for n in have)]
            if missing:
                fail("%s (%s) does not link %s; NEEDED %s" % (path.relative_to(site), route, missing, have))

    vendored = sorted(str(p.relative_to(site)) for p in site.glob("*.libs/**/*") if p.is_file())
    if vendored:
        fail("vendored library copies in the venv: %s" % vendored)

    import ssl

    import _ruamel_yaml
    import PIL.features
    import pyroaring
    import yaml
    import zstandard
    from cryptography.hazmat.bindings._rust import openssl as rust_openssl

    if rust_openssl.openssl_version_text() != ssl.OPENSSL_VERSION:
        fail("cryptography loads %r, the interpreter %r" % (rust_openssl.openssl_version_text(), ssl.OPENSSL_VERSION))
    if zstandard.backend != "cext":
        fail("zstandard backend is %s, want cext" % zstandard.backend)
    if ".".join(map(str, zstandard.ZSTD_VERSION)) != zstd_version:
        fail("zstandard reports zstd %s, the system library is %s" % (zstandard.ZSTD_VERSION, zstd_version))
    if list(site.glob("zstandard/_cffi*")):
        fail("zstandard ships its cffi backend, which compiles the bundled zstd")
    if not yaml.__with_libyaml__:
        fail("PyYAML was built without libyaml")
    if _ruamel_yaml.get_version_string() != libyaml_bundled:
        fail("ruamel.yaml.clib compiles libyaml %s, want %s" % (_ruamel_yaml.get_version_string(), libyaml_bundled))
    scanner = Path(_ruamel_yaml.__file__).read_bytes()
    for diagnostic in (b"while increasing flow level", b"while increasing block level", b"exceeded maximum nesting depth"):
        if diagnostic + b"\0" not in scanner:
            fail("ruamel.yaml.clib is missing the LibYAML scanner backport diagnostic %r" % diagnostic)
    if pyroaring.__croaring_version__ != "v" + croaring_bundled:
        fail("pyroaring compiles CRoaring %s, want v%s" % (pyroaring.__croaring_version__, croaring_bundled))
    want_on = ["avif", "freetype2", "jpg", "jpg_2000", "libtiff", "littlecms2", "webp", "zlib"]
    want_off = ["fribidi", "harfbuzz", "libimagequant", "raqm", "xcb"]
    off = [f for f in want_on if not PIL.features.check(f)]
    on = [f for f in want_off if PIL.features.check(f)]
    if off or on:
        fail("Pillow features: missing %s, unexpectedly present %s" % (off, on))
    print("check-natives: ok (%d ELF objects, %d routes)" % (len(elves), len(ROUTES)))


if __name__ == "__main__":
    main()
