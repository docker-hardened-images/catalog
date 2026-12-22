#!/usr/bin/env python3
"""Fail-loud checks on a delivered nessie-gc.jar.

Arguments name the jar, its variant (plain or fips), its libc (glibc or musl),
the Gradle shadow input report (coordinate, file, sha256, path per line), the
relocated Guava jar with its own input report, the rebuilt curator-client jar
with its own input report and versions, the LICENSE/NOTICE texts the jar must
embed, the snappy-java version with the Snappy and bitshuffle versions it
declares, the input coordinates the package's SBOM rows are tied to and, for the
aarch64 musl jar, the Snappy object the build compiled.
"""
import argparse
import collections
import hashlib
import re
import struct
import sys
import warnings
import zipfile

warnings.filterwarnings("ignore", message="Overlapped entries")

FORCED = {
    "dnsjava/dnsjava": "3.7.1",
    "org.apache.hadoop.thirdparty/hadoop-shaded-guava": "1.6.0",
    "org.apache.commons/commons-configuration2": "2.15.1",
}
FORCED_GROUPS = {"org.apache.kerby": "2.1.2", "io.netty": "4.1.142.Final"}
GUAVA_MULTISET = ["33.7.2-jre", "33.8.0-jre", "33.8.0-jre"]
RESOLVER_SERVICES = [
    "META-INF/services/java.net.spi.InetAddressResolverProvider",
    "META-INF/services/sun.net.spi.nameservice.NameServiceDescriptor",
]
PROVIDERS = {
    "org.bouncycastle.jce.provider.BouncyCastleProvider",
    "org.bouncycastle.pqc.jcajce.provider.BouncyCastlePQCProvider",
    "org.wildfly.openssl.OpenSSLProvider",
}
MUSL_EXCLUDED = [
    "org/xerial/snappy/native/Linux/x86_64/libsnappyjava.so",
    "META-INF/native/libnetty_transport_native_epoll_x86_64.so",
    "META-INF/native/libnetty_transport_native_epoll_aarch_64.so",
    "META-INF/native/libio_grpc_netty_shaded_netty_transport_native_epoll_x86_64.so",
    "META-INF/native/libio_grpc_netty_shaded_netty_transport_native_epoll_aarch_64.so",
    "META-INF/native/libio_grpc_netty_shaded_netty_tcnative_linux_x86_64.so",
    "META-INF/native/libio_grpc_netty_shaded_netty_tcnative_linux_aarch_64.so",
    "META-INF/native/libconscrypt_openjdk_jni-linux-x86_64.so",
    "META-INF/native/libconscrypt_openjdk_jni-linux-aarch_64.so",
    "linux-x86_64/libwfssl.so",
    "com/sun/jna/linux-x86-64/libjnidispatch.so",
    "com/sun/jna/linux-aarch64/libjnidispatch.so",
    "native/libagrona-x86_64-linux.so",
    "native/libagrona-aarch64-linux.so",
]
SNAPPY_AARCH64 = "org/xerial/snappy/native/Linux/aarch64/libsnappyjava.so"
SNAPPY_X86_64_MUSL = "org/xerial/snappy/native/Linux/x86_64-musl/libsnappyjava.so"
RELOCATED = "org/apache/iceberg/relocated/com/google/common/"
GUAVA_HELPER = "org/apache/iceberg/GuavaClasses.class"
CURATOR_SHADED = "org/apache/curator/shaded/"
CURATOR_DROPPED = re.compile(r"^(org/apache/curator/shaded/|META-INF/maven/com\.google\.guava/|META-INF/MANIFEST\.MF$)")
GUAVA_METADATA = {"com.google.guava/failureaccess": "1.0.3",
                  "com.google.guava/listenablefuture": "9999.0-empty-to-avoid-conflict-with-guava"}

# Components copied unchanged into the jar: module name -> path prefixes that
# must map back to that module's (or modules') entries.
COPIED = {
    "org.bouncycastle:bcprov-jdk18on": ["org/bouncycastle/"],
    "org.xerial.snappy:snappy-java": ["org/xerial/snappy/"],
    "io.grpc:grpc-netty-shaded": ["META-INF/native/libio_grpc_netty_shaded_",
                                  "META-INF/native/io_grpc_netty_shaded_"],
    "org.conscrypt:conscrypt-openjdk-uber": ["org/conscrypt/", "META-INF/native/libconscrypt_",
                                             "META-INF/native/conscrypt_"],
    "io.netty:netty-transport-native-epoll": ["META-INF/native/libnetty_transport_native_epoll_"],
    "net.java.dev.jna:jna": ["com/sun/jna/"],
    "net.java.dev.jna:jna-platform": ["com/sun/jna/platform/"],
    "org.agrona:agrona": ["org/agrona/", "native/libagrona-"],
    "org.wildfly.openssl:wildfly-openssl": ["org/wildfly/openssl/", "linux-x86_64/", "macosx-x86_64/",
                                            "win-x86_64/"],
}
SKIP_ENTRY = re.compile(r"^(META-INF/(MANIFEST\.MF|maven/.*|[^/]*\.(SF|RSA|DSA|EC)|INDEX\.LIST|LICENSE.*|NOTICE.*"
                        r"|DEPENDENCIES|services/.*|versions/\d+/OSGI-INF/.*|.*\.kotlin_module|io\.netty\.versions\.properties)"
                        r"|module-info\.class|META-INF/versions/\d+/module-info\.class|.*/)$")

errors = []


def fail(msg):
    errors.append(msg)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def type_references(data):
    """Class constants and descriptor types named in a class file's constant pool."""
    count = struct.unpack(">H", data[8:10])[0]
    utf8 = {}
    classes = []
    pos = 10
    i = 1
    while i < count:
        tag = data[pos]
        if tag == 1:
            length = struct.unpack(">H", data[pos + 1:pos + 3])[0]
            utf8[i] = data[pos + 3:pos + 3 + length].decode("utf-8", "replace")
            pos += 3 + length
        elif tag in (7, 8, 16, 19, 20):
            if tag == 7:
                classes.append(struct.unpack(">H", data[pos + 1:pos + 3])[0])
            pos += 3
        elif tag == 15:
            pos += 4
        elif tag in (3, 4, 9, 10, 11, 12, 17, 18):
            pos += 5
        elif tag in (5, 6):
            pos += 9
            i += 1
        else:
            raise ValueError(f"constant pool tag {tag}")
        i += 1
    names = {utf8[c] for c in classes}
    for value in utf8.values():
        names.update(re.findall(r"L([A-Za-z0-9_/$]+);", value))
    return names


def load_report(path):
    rows = []
    with open(path) as f:
        for line in f:
            line = line.rstrip("\n")
            if not line:
                continue
            coord, name, digest, abspath = line.split("\t")
            rows.append((coord, name, digest, abspath))
    return rows


def module_of(coord):
    parts = coord.split(":")
    return parts[0] + ":" + parts[1]


class Jar:
    def __init__(self, path):
        self.zip = zipfile.ZipFile(path)
        self.infos = self.zip.infolist()
        self.by_name = collections.defaultdict(list)
        for info in self.infos:
            self.by_name[info.filename].append(info)

    def names(self):
        return self.by_name.keys()

    def resolved(self, name):
        return self.zip.read(self.by_name[name][-1])

    def all_bytes(self, name):
        return [self.zip.read(i) for i in self.by_name.get(name, [])]


def pom_versions(jar, ga):
    return sorted(
        re.search(rb"^version=(.*)$", data, re.M).group(1).decode().strip()
        for data in jar.all_bytes(f"META-INF/maven/{ga}/pom.properties")
    )


def check_versions(jar):
    for ga, version in FORCED.items():
        found = pom_versions(jar, ga)
        if not found or set(found) != {version}:
            fail(f"{ga}: pom.properties versions {found}, expected {version}")
    netty = set()
    for name in jar.names():
        m = re.match(r"META-INF/maven/([^/]+)/([^/]+)/pom.properties$", name)
        if not m:
            continue
        group, artifact = m.groups()
        if group in FORCED_GROUPS and not artifact.startswith("netty-tcnative"):
            found = pom_versions(jar, f"{group}/{artifact}")
            if set(found) != {FORCED_GROUPS[group]}:
                fail(f"{group}:{artifact}: pom.properties versions {found}, expected {FORCED_GROUPS[group]}")
            if group == "io.netty":
                netty.update(found)
    if netty != {"4.1.142.Final"}:
        fail(f"unshaded io.netty versions {sorted(netty)}")
    guava = pom_versions(jar, "com.google.guava/guava")
    if guava != GUAVA_MULTISET:
        fail(f"guava pom.properties multiset {guava}, expected {GUAVA_MULTISET}")
    for name in jar.names():
        if re.match(r"META-INF/[^/]+\.(SF|RSA|DSA|EC)$", name) or name == "module-info.class":
            fail(f"jar carries {name}")
    for svc in RESOLVER_SERVICES:
        if svc in jar.names():
            fail(f"resolver service registered: {svc}")


def providers(jar):
    lines = set()
    for data in jar.all_bytes("META-INF/services/java.security.Provider"):
        for line in data.decode().splitlines():
            line = line.split("#")[0].strip()
            if line:
                lines.add(line)
    return lines


def has_prefix(jar, prefix):
    return any(n.startswith(prefix) and not n.endswith("/") for n in jar.names())


def check_variant(jar, variant, libc, arch):
    registered = providers(jar) & PROVIDERS
    crypto_prefixes = ["org/bouncycastle/", "org/conscrypt/", "org/wildfly/openssl/"]
    if variant == "plain":
        if registered != PROVIDERS:
            fail(f"plain jar provider lines {sorted(registered)}")
        for p in crypto_prefixes:
            if not has_prefix(jar, p):
                fail(f"plain jar lacks {p}")
    else:
        if registered:
            fail(f"fips jar registers {sorted(registered)}")
        for p in crypto_prefixes:
            if has_prefix(jar, p):
                fail(f"fips jar carries {p}")
        for n in jar.names():
            if re.search(r"(tcnative|conscrypt_openjdk_jni|wfssl)[^/]*\.(so|dll|dylib|jnilib)$", n):
                fail(f"fips jar carries native {n}")
    if libc == "glibc":
        expected = [n for n in MUSL_EXCLUDED]
        if variant == "fips":
            expected = [n for n in expected if not re.search(r"(tcnative|conscrypt|wfssl)", n)]
        for n in expected:
            if n.endswith("epoll_aarch_64.so") and "grpc" not in n:
                continue
            if n not in jar.names():
                fail(f"glibc jar lacks {n}")
    else:
        for n in MUSL_EXCLUDED:
            if n in jar.names():
                fail(f"musl jar carries glibc native {n}")
        if SNAPPY_X86_64_MUSL not in jar.names():
            fail(f"musl jar lacks {SNAPPY_X86_64_MUSL}")
        if arch == "x86_64" and SNAPPY_AARCH64 in jar.names():
            fail(f"x86_64 musl jar carries glibc {SNAPPY_AARCH64}")


def check_copied(jar, rows, variant, libc, arch, snappy_native):
    inputs = {}
    for coord, name, digest, path in rows:
        with open(path, "rb") as f:
            data = f.read()
        if sha(data) != digest:
            fail(f"{name}: input hash differs from report")
        inputs.setdefault(module_of(coord), []).append(zipfile.ZipFile(path))
    excluded = set(MUSL_EXCLUDED) if libc == "musl" else set()
    replaced = {}
    if libc == "musl" and arch == "aarch64":
        replaced[SNAPPY_AARCH64] = snappy_native
    elif libc == "musl":
        excluded.add(SNAPPY_AARCH64)
    for module, prefixes in COPIED.items():
        zips = inputs.get(module)
        if not zips:
            if not any(has_prefix(jar, p) for p in prefixes):
                continue
            fail(f"{module}: content present but no input in report")
            continue
        known = {}
        for z in zips:
            for info in z.infolist():
                if SKIP_ENTRY.match(info.filename):
                    continue
                known[info.filename] = z.read(info)
        for name, data in known.items():
            if name in excluded:
                continue
            if variant == "fips" and re.search(r"netty_tcnative[^/]*\.(so|dll|dylib|jnilib)$", name):
                continue
            if name in replaced:
                continue
            if name not in jar.names():
                fail(f"{module}: {name} missing from jar")
            elif jar.resolved(name) != data:
                fail(f"{module}: {name} differs from input")
        for name in jar.names():
            if name.endswith("/") or SKIP_ENTRY.match(name):
                continue
            if not any(name.startswith(p) for p in prefixes):
                continue
            owners = [m for m, ps in COPIED.items() if any(name.startswith(p) for p in ps)]
            if module != max(owners, key=lambda m: max(len(p) for p in COPIED[m] if name.startswith(p))):
                continue
            if name in replaced:
                continue
            if name not in known:
                fail(f"{module}: jar entry {name} has no input entry")
    for name, path in replaced.items():
        with open(path, "rb") as f:
            want = sha(f.read())
        got = [sha(d) for d in jar.all_bytes(name)]
        if got != [want]:
            fail(f"{name}: expected exactly one entry {want}, found {got}")


def check_snappy_manifest(rows, version, native_versions):
    for coord, name, digest, path in rows:
        if module_of(coord) == "org.xerial.snappy:snappy-java":
            if coord.split(":")[2] != version:
                fail(f"snappy-java input {coord}, expected {version}")
            z = zipfile.ZipFile(path)
            manifest = z.read("META-INF/MANIFEST.MF").decode()
            m = re.search(r"^Implementation-Version: (.*)$", manifest, re.M)
            if not m or m.group(1).strip() != version:
                fail(f"snappy-java Implementation-Version {m and m.group(1)!r}, expected {version}")
            declared = dict(
                line.split("=", 1) for line in z.read("org/xerial/snappy/VERSION").decode().split() if "=" in line)
            for key, want in native_versions.items():
                if declared.get(key) != want:
                    fail(f"snappy-java VERSION {key}={declared.get(key)!r}, expected {want}")
            return
    fail("snappy-java not among shadow inputs")


def check_expected_inputs(rows, expected):
    coords = {r[0] for r in rows}
    for coord in expected:
        if coord not in coords:
            fail(f"shadow inputs lack {coord}")


def check_markers(jar, names, contents):
    for pattern in names:
        if not any(re.fullmatch(pattern, n) for n in jar.names()):
            fail(f"no jar entry matches {pattern}")
    for spec in contents:
        entry, text = spec.split("=", 1)
        if not any(text.encode() in data for data in jar.all_bytes(entry)):
            fail(f"{entry} does not contain {text!r}")


def check_guava(jar, rows, guava_jar, guava_rows):
    coords = sorted(r[0] for r in guava_rows)
    expected = [
        "com.google.guava:failureaccess:1.0.3",
        "com.google.guava:guava:33.8.0-jre",
        "com.google.guava:listenablefuture:9999.0-empty-to-avoid-conflict-with-guava",
    ]
    if coords != expected:
        fail(f"relocation inputs {coords}, expected {expected}")
    for coord, name, digest, path in guava_rows:
        with open(path, "rb") as f:
            if sha(f.read()) != digest:
                fail(f"{name}: relocation input hash differs from report")
    if any(module_of(r[0]) == "org.apache.iceberg:iceberg-bundled-guava" for r in rows):
        fail("org.apache.iceberg:iceberg-bundled-guava is still a shadow input")
    inter = Jar(guava_jar)
    for name in inter.names():
        if name.endswith("/"):
            continue
        if name.startswith("com/google/common/"):
            fail(f"relocation jar keeps {name}")
        if name.endswith("module-info.class"):
            fail(f"relocation jar keeps {name}")
        if name.startswith(("org/slf4j/", "org/checkerframework/")):
            fail(f"relocation jar keeps excluded {name}")
        if name.endswith(".class") and not (name.startswith(RELOCATED) or name == GUAVA_HELPER):
            fail(f"relocation jar has unclassified class {name}")
        if name.startswith("META-INF/maven/") and not re.match(
                r"META-INF/maven/com\.google\.guava/(guava|failureaccess|listenablefuture)/pom\.(xml|properties)$", name):
            fail(f"relocation jar has unexpected metadata {name}")
        if name.endswith(".class"):
            refs = type_references(inter.resolved(name))
            bad = sorted(r for r in refs if r.lstrip("[").startswith("com/google/common/"))
            if bad:
                fail(f"{name} references unrelocated Guava types {bad[:3]}")
    shipped = {n for n in jar.names() if n.startswith(RELOCATED) and not n.endswith("/")} | (
        {GUAVA_HELPER} & set(jar.names()))
    relocated = {n for n in inter.names() if (n.startswith(RELOCATED) or n == GUAVA_HELPER) and not n.endswith("/")}
    if shipped != relocated:
        fail(f"relocated entries differ: {len(shipped - relocated)} extra, {len(relocated - shipped)} missing")
    for name in relocated & shipped:
        if jar.all_bytes(name) != [inter.resolved(name)]:
            fail(f"{name} differs from the relocation jar")
    for name in inter.names():
        if name.startswith(("META-INF/maven/", "META-INF/proguard/")) and not name.endswith("/"):
            if inter.resolved(name) not in jar.all_bytes(name):
                fail(f"{name} from the relocation jar is not in the delivered jar")
    guava_pom = [d for d in jar.all_bytes("META-INF/maven/com.google.guava/guava/pom.properties")]
    unshaded = [r for r in rows if module_of(r[0]) == "com.google.guava:guava"]
    if len(unshaded) != 1:
        fail(f"unshaded guava inputs {unshaded}")
    else:
        up = zipfile.ZipFile(unshaded[0][3]).read("META-INF/maven/com.google.guava/guava/pom.properties")
        ip = inter.resolved("META-INF/maven/com.google.guava/guava/pom.properties")
        if up not in guava_pom or ip not in guava_pom:
            fail("guava 33.8.0-jre pom.properties provenance not proven")


def check_curator(jar, rows, curator_jar, curator_rows, curator_version, guava_version):
    coords = sorted(r[0] for r in curator_rows)
    expected = sorted([
        "com.google.guava:failureaccess:1.0.3",
        f"com.google.guava:guava:{guava_version}",
        f"org.apache.curator:curator-client:{curator_version}",
    ])
    if coords != expected:
        fail(f"curator-client rebuild inputs {coords}, expected {expected}")
        return
    for coord, name, digest, path in curator_rows:
        with open(path, "rb") as f:
            if sha(f.read()) != digest:
                fail(f"{name}: curator-client rebuild input hash differs from report")
    if any(module_of(r[0]) == "org.apache.curator:curator-client" for r in rows):
        fail("org.apache.curator:curator-client is still a shadow input")
    if not any(module_of(r[0]) == "org.projectnessie.nessie:dhi-curator-client" for r in rows):
        fail("the rebuilt curator-client is not a shadow input")
    by_module = {module_of(r[0]): Jar(r[3]) for r in curator_rows}
    upstream = by_module["org.apache.curator:curator-client"]
    rebuilt = Jar(curator_jar)
    own = {n for n in upstream.names() if not n.endswith("/") and not CURATOR_DROPPED.match(n)}
    relocated = {CURATOR_SHADED + n for m in ("com.google.guava:guava", "com.google.guava:failureaccess")
                 for n in by_module[m].names() if n.startswith("com/google/") and not n.endswith("/")}
    for name in rebuilt.names():
        if name.endswith("/") or name == "META-INF/MANIFEST.MF":
            continue
        if name in own:
            if rebuilt.resolved(name) != upstream.resolved(name):
                fail(f"rebuilt curator-client: {name} differs from curator-client {curator_version}")
        elif name not in relocated:
            fail(f"rebuilt curator-client has unexpected entry {name}")
        if name.endswith(".class"):
            bad = sorted(r for r in type_references(rebuilt.resolved(name)) if r.lstrip("[").startswith("com/google/"))
            if bad:
                fail(f"rebuilt curator-client: {name} references unrelocated types {bad[:3]}")
    missing = (own | relocated) - set(rebuilt.names())
    if missing:
        fail(f"rebuilt curator-client lacks {len(missing)} entries, e.g. {sorted(missing)[:3]}")
    shipped = {n for n in jar.names() if n.startswith(CURATOR_SHADED) and not n.endswith("/")}
    if shipped != relocated:
        fail(f"shaded Curator entries differ: {len(shipped - relocated)} extra, {len(relocated - shipped)} missing")
    for name in shipped & relocated:
        if jar.all_bytes(name) != [rebuilt.resolved(name)]:
            fail(f"{name} differs from the rebuilt curator-client")
    if pom_versions(jar, "org.apache.curator/curator-client") != [curator_version]:
        fail(f"curator-client pom.properties versions {pom_versions(jar, 'org.apache.curator/curator-client')}")
    for ga, version in GUAVA_METADATA.items():
        found = pom_versions(jar, ga)
        if not found or set(found) != {version}:
            fail(f"{ga}: pom.properties versions {found}, expected {version}")


def check_texts(jar, license_path, notice_path):
    for entry, path in (("META-INF/resources/LICENSE.txt", license_path), ("META-INF/resources/NOTICE.txt", notice_path)):
        with open(path, "rb") as f:
            want = f.read()
        got = jar.all_bytes(entry)
        if got != [want]:
            fail(f"{entry}: {len(got)} entries, equal to {path}: {got == [want]}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--jar", required=True)
    ap.add_argument("--variant", choices=["plain", "fips"], required=True)
    ap.add_argument("--libc", choices=["glibc", "musl"], required=True)
    ap.add_argument("--arch", choices=["x86_64", "aarch64"], required=True)
    ap.add_argument("--inputs", required=True)
    ap.add_argument("--guava-jar", required=True)
    ap.add_argument("--guava-inputs", required=True)
    ap.add_argument("--curator-jar", required=True)
    ap.add_argument("--curator-inputs", required=True)
    ap.add_argument("--curator-version", required=True)
    ap.add_argument("--curator-guava-version", required=True)
    ap.add_argument("--license", required=True)
    ap.add_argument("--notice", required=True)
    ap.add_argument("--snappy-java-version", required=True)
    ap.add_argument("--snappy-version", required=True)
    ap.add_argument("--bitshuffle-version", required=True)
    ap.add_argument("--expect-input", action="append", default=[])
    ap.add_argument("--expect-name", action="append", default=[])
    ap.add_argument("--expect-content", action="append", default=[])
    ap.add_argument("--snappy-native")
    a = ap.parse_args()
    if a.libc == "musl" and a.arch == "aarch64" and not a.snappy_native:
        ap.error("--snappy-native is required for the aarch64 musl jar")
    jar = Jar(a.jar)
    rows = load_report(a.inputs)
    check_versions(jar)
    check_variant(jar, a.variant, a.libc, a.arch)
    check_snappy_manifest(rows, a.snappy_java_version,
                          {"SNAPPY_VERSION": a.snappy_version, "BITSHUFFLE_VERSION": a.bitshuffle_version})
    check_expected_inputs(rows, a.expect_input)
    check_markers(jar, a.expect_name, a.expect_content)
    check_copied(jar, rows, a.variant, a.libc, a.arch, a.snappy_native)
    check_guava(jar, rows, a.guava_jar, load_report(a.guava_inputs))
    check_curator(jar, rows, a.curator_jar, load_report(a.curator_inputs), a.curator_version,
                  a.curator_guava_version)
    check_texts(jar, a.license, a.notice)
    for e in errors:
        print("FAIL:", e, file=sys.stderr)
    if errors:
        sys.exit(1)
    print(f"ok: {a.jar} ({a.variant}, {a.libc}, {a.arch})")


if __name__ == "__main__":
    main()
