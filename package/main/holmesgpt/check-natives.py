"""Check the native extensions in the holmesgpt venv.

Run with the venv's interpreter:

  check-natives.py NATIVES LIBRDKAFKA_VERSION [--rdkafka-runpath DIR] [--grpc-system-re2-absl]

NATIVES is the natives.txt that split-lock.py wrote (name==version per line):
the distributions built from their sdists. The check fails unless:

- every .so in the venv belongs to one of those distributions, so no compiled
  code came from a published wheel, and each of them installed at least one
  (google-crc32c and clickhouse-sqlalchemy build pure Python and install none);
- each extension NEEDS the system library it was built against, and defines
  none of that library's symbols itself;
- no extension defines or embeds a TLS stack other than system OpenSSL;
- no auditwheel *.libs directory or GCC runtime copy exists;
- the modules import and work against the system libraries.
"""

import argparse
import re
import ssl
import subprocess
import sys
import sysconfig
from importlib.metadata import distributions
from pathlib import Path

PURE = {"google-crc32c", "clickhouse-sqlalchemy"}
# glob under site-packages -> (NEEDED sonames, symbols that must not be defined locally)
LINKS = {
    "_cffi_backend.*.so": (["libffi.so.8"], ["ffi_call", "ffi_prep_cif"]),
    "confluent_kafka/cimpl.*.so": (["librdkafka.so.1"], ["rd_kafka_new"]),
    "cryptography/hazmat/bindings/_rust.abi3.so": (["libssl.so.3", "libcrypto.so.3"], []),
    "grpc/_cython/cygrpc.*.so": (
        ["libssl.so.3", "libcrypto.so.3", "libz.so.1", "libcares.so.2"],
        ["inflate", "deflate", "ares_init_options"],
    ),
    "jq.*.so": (["libjq.so.1"], ["jq_init", "jv_parse", "onig_new"]),
    "lz4/block/_block.*.so": (["liblz4.so.1"], ["LZ4_compress_default"]),
    "lz4/frame/_frame.*.so": (["liblz4.so.1"], ["LZ4F_compressFrame"]),
    "tokenizers/tokenizers.abi3.so": (["libonig.so.5"], ["onig_new", "onig_search", "onig_search_with_param"]),
    "yaml/_yaml.*.so": (["libyaml-0.so.2"], ["yaml_parser_initialize"]),
    "zstandard/backend_c.*.so": (["libzstd.so.1"], ["ZSTD_compress", "ZSTD_decompress"]),
    "zstd.*.so": (["libzstd.so.1"], ["ZSTD_compress", "ZSTD_decompress"]),
}
# Extensions that must reach OpenSSL through the system library.
IMPORTS_OPENSSL = ["cryptography/hazmat/bindings/_rust.abi3.so", "grpc/_cython/cygrpc.*.so"]
# Defined anywhere, these mean a statically linked TLS or crypto library.
TLS_SYMBOLS = {"SSL_CTX_new", "SSL_new", "EVP_EncryptInit_ex", "RAND_bytes", "aws_lc_0_", "ring_core_0_"}
# Rust crate source paths that rustc embeds in panic locations.
TLS_PATHS = re.compile(rb"/(rustls|aws-lc-rs|aws-lc-sys|aws-lc-fips-sys|ring|boring-sys|openssl-src)-[0-9]+\.")


def fail(message):
    sys.exit("check-natives: " + message)


def run(*cmd):
    return subprocess.run(cmd, check=True, capture_output=True, text=True).stdout


def symbols(path, *flags):
    names = set()
    for line in run("nm", *flags, str(path)).splitlines():
        fields = line.split()
        if len(fields) >= 2:
            names.add((fields[-2], fields[-1].split("@", 1)[0]))
    return names


def defined(path):
    return {name for kind, name in symbols(path, "--defined-only") if kind in "TtDdBbRrWwVv"}


def dynamic(path, tag):
    out = run("readelf", "-d", str(path))
    return [line.split("[", 1)[1].split("]", 1)[0] for line in out.splitlines() if "(%s)" % tag in line]


def one(site, pattern):
    matches = sorted(site.glob(pattern))
    if len(matches) != 1:
        fail("expected one %s, found %s" % (pattern, [str(m) for m in matches]))
    return matches[0]


def check_ownership(site, natives):
    owner = {}
    for dist in distributions():
        name = dist.metadata["Name"].lower().replace("_", "-")
        for f in dist.files or []:
            if str(f).endswith(".so"):
                owner[Path(f.locate()).resolve()] = name
    counts = dict.fromkeys(natives, 0)
    for so in sorted(site.rglob("*.so")):
        name = owner.get(so.resolve())
        if name is None:
            fail("%s is not in any RECORD" % so)
        if name not in natives:
            fail("%s belongs to %s, which was installed from a binary wheel" % (so, name))
        counts[name] += 1
    for name, count in sorted(counts.items()):
        if name in PURE and count:
            fail("%s should build pure Python but installed %d .so files" % (name, count))
        if name not in PURE and not count:
            fail("%s was built from source but installed no .so" % name)


def check_links(site, prefix, re2_absl):
    links = dict(LINKS)
    if re2_absl:
        libs, absent = links["grpc/_cython/cygrpc.*.so"]
        links["grpc/_cython/cygrpc.*.so"] = (libs + ["libre2.so.*", "libabsl_*"], absent)
    for pattern, (libs, absent) in links.items():
        so = one(site, pattern)
        have = dynamic(so, "NEEDED")
        missing = [lib for lib in libs if not any(Path(h).match(lib) for h in have)]
        if missing:
            fail("%s does not link %s (NEEDED: %s)" % (so, missing, have))
        local = sorted(defined(so) & set(absent))
        if local:
            fail("%s defines %s itself instead of using the system library" % (so, local))
    for pattern in IMPORTS_OPENSSL:
        so = one(site, pattern)
        if ("U", "SSL_CTX_new") not in symbols(so, "-D", "--undefined-only") and pattern.startswith("cryptography"):
            fail("%s does not import SSL_CTX_new from the system OpenSSL" % so)
        if not any(n.startswith("EVP_") for k, n in symbols(so, "-D", "--undefined-only")):
            fail("%s imports no EVP_ symbol from the system OpenSSL" % so)
    for so in sorted(prefix.rglob("*.so*")):
        if so.is_symlink() or not so.is_file():
            continue
        names = defined(so)
        tls = sorted(n for n in names if n in TLS_SYMBOLS or n.startswith(("aws_lc_0_", "ring_core_0_")))
        if tls:
            fail("%s defines TLS or crypto symbols %s" % (so, tls[:5]))
        hit = TLS_PATHS.search(so.read_bytes())
        if hit:
            fail("%s embeds Rust TLS crate code (%s)" % (so, hit.group(0).decode()))


def check_layout(site, prefix):
    vendored = sorted(str(p) for p in site.glob("*.libs"))
    if vendored:
        fail("vendored library directories: %s" % vendored)
    runtime = sorted(str(p) for p in prefix.rglob("*") if p.name.startswith(("libgcc_s", "libstdc++")))
    if runtime:
        fail("bundled GCC runtime: %s" % runtime)
    cffi = sorted(str(p) for p in site.glob("zstandard/_cffi*"))
    if cffi:
        fail("zstandard ships its cffi backend: %s" % cffi)


def check_runtime(site, librdkafka_version, runpath):
    cimpl = one(site, "confluent_kafka/cimpl.*.so")
    have = dynamic(cimpl, "RUNPATH")
    if runpath and have != [runpath]:
        fail("%s RUNPATH is %s, want [%s]" % (cimpl, have, runpath))
    if not runpath and have:
        fail("%s has RUNPATH %s; the system librdkafka needs none" % (cimpl, have))

    import ciso8601
    import confluent_kafka
    import google_crc32c
    import greenlet
    import grpc
    import jq
    import lz4.frame
    import mmh3
    import pyroaring
    import tree_sitter
    import tree_sitter_bash
    import yaml
    import zstandard
    import zstd
    from cryptography.hazmat.backends.openssl.backend import backend

    if confluent_kafka.libversion()[0] != librdkafka_version:
        fail("confluent_kafka loads librdkafka %s, want %s" % (confluent_kafka.libversion()[0], librdkafka_version))
    if backend.openssl_version_text() != ssl.OPENSSL_VERSION:
        fail("cryptography uses %s, the system is %s" % (backend.openssl_version_text(), ssl.OPENSSL_VERSION))
    if google_crc32c.implementation != "python":
        fail("google_crc32c.implementation is %s, want python" % google_crc32c.implementation)
    if zstandard.backend != "cext":
        fail("zstandard backend is %s, want cext" % zstandard.backend)
    data = b"holmesgpt " * 1000
    for name, back in [
        ("lz4", lz4.frame.decompress(lz4.frame.compress(data))),
        ("zstandard", zstandard.ZstdDecompressor().decompress(zstandard.ZstdCompressor().compress(data))),
        ("zstd", zstd.decompress(zstd.compress(data))),
    ]:
        if back != data:
            fail("%s round trip changed the data" % name)
    if jq.compile(".a + 1").input_value({"a": 1}).first() != 2:
        fail("jq evaluated .a + 1 wrongly")
    if yaml.load("a: [1, 2]", Loader=yaml.CSafeLoader) != {"a": [1, 2]}:
        fail("yaml CSafeLoader parsed wrongly")
    if ciso8601.parse_datetime("2026-12-04T10:00:00Z").year != 2026:
        fail("ciso8601 parsed wrongly")
    if mmh3.hash("foo") != -156908512:
        fail("mmh3 hash changed")
    if list(pyroaring.BitMap([3, 1, 2])) != [1, 2, 3]:
        fail("pyroaring BitMap is wrong")
    parser = tree_sitter.Parser(tree_sitter.Language(tree_sitter_bash.language()))
    if parser.parse(b"echo hi").root_node.type != "program":
        fail("tree-sitter-bash did not parse a command")
    if greenlet.greenlet(lambda: 7).switch() != 7:
        fail("greenlet switch failed")
    if not grpc.ssl_channel_credentials():
        fail("grpc could not create TLS credentials")
    import pydantic_core
    import tiktoken.core
    import tokenizers

    del pydantic_core, tiktoken, tokenizers


def main():
    args = argparse.ArgumentParser()
    args.add_argument("natives")
    args.add_argument("librdkafka_version")
    args.add_argument("--rdkafka-runpath")
    args.add_argument("--grpc-system-re2-absl", action="store_true")
    opts = args.parse_args()
    natives = {
        line.split("==", 1)[0].strip().lower()
        for line in Path(opts.natives).read_text().splitlines()
        if line.strip()
    }
    site = Path(sysconfig.get_paths()["purelib"])
    prefix = Path(sys.prefix)
    check_ownership(site, natives)
    check_links(site, prefix, opts.grpc_system_re2_absl)
    check_layout(site, prefix)
    check_runtime(site, opts.librdkafka_version, opts.rdkafka_runpath)
    print("check-natives: ok (%d source-built distributions)" % len(natives))


if __name__ == "__main__":
    main()
