#!/usr/bin/env python3
"""Fail the build when the staged venv disagrees with bundled-inventory.yaml.

Stdlib only: it runs on the build's HSP python, which has no PyYAML.

Checks, for the KFP line and target architecture:
  1. carrier pin: every inventory carrier is installed at exactly that version
  2. ELF coverage: every ELF (by magic) is in a dist-info RECORD, and the
     owning distribution is a carrier with at least one R5 row
  3. grafts: every */*.libs file matches exactly one graft glob, and every
     graft glob matches a file
  4. vendored directories: each _vendor/vendor/vendored/_vendored/externals/
     third_party/thirdparty directory holds a dist-info or is on, above or
     below a row path or an own_code path
  5. asserts: each row's fixed string is in a file matching its glob
  6. negative probes find nothing
  7. every row path exists
  8. toolchain: every .comment banner, toolchain STT_FILE name and the static
     libstdc++ symbol rule map to rows of the ELF's carrier, and every R5
     banner is found in one of its carrier's ELFs
  9. runtime libraries: every DT_NEEDED soname the payload does not provide
     itself is in system_libraries, and the packages they map to are exactly
     the declared Depends
"""

import argparse
import fnmatch
import glob
import json
import mmap
import os
import re
import struct
import sys

VENDORED = re.compile(r"^(_vendor|vendor|vendored|_vendored|externals|third_party|thirdparty)$")


# --- inventory loader -------------------------------------------------------
# A block-style YAML subset: mappings, sequences, scalars (plain, single- or
# double-quoted), "[]", full-line comments. Enough for bundled-inventory.yaml
# as written and as `dhi def fmt` leaves it; anything else is an error.

def _scalar(text, where):
    if text == "[]":
        return []
    if text.startswith('"'):
        try:
            return json.loads(text)
        except ValueError as e:
            raise SystemExit(f"{where}: bad double-quoted scalar: {e}")
    if text.startswith("'"):
        if not text.endswith("'") or len(text) < 2:
            raise SystemExit(f"{where}: unterminated single-quoted scalar")
        return text[1:-1].replace("''", "'")
    if text[:1] in "[{&*!|>%@`":
        raise SystemExit(f"{where}: unsupported YAML: {text}")
    return text


def _split_key(text, where):
    m = re.match(r"^([A-Za-z0-9_.+-]+):(?: (.*))?$", text)
    if not m:
        raise SystemExit(f"{where}: expected 'key: value', got: {text}")
    return m.group(1), (m.group(2) or "").strip()


def load_inventory(path):
    lines = []
    with open(path, encoding="utf-8") as f:
        for no, raw in enumerate(f, 1):
            s = raw.rstrip("\n")
            if not s.strip() or s.lstrip().startswith("#"):
                continue
            if "\t" in s[: len(s) - len(s.lstrip())]:
                raise SystemExit(f"{path}:{no}: tab indentation")
            lines.append((no, len(s) - len(s.lstrip(" ")), s.strip()))
    pos = 0

    def block(indent):
        nonlocal pos
        _, ind, text = lines[pos]
        if ind != indent:
            raise SystemExit(f"{path}:{lines[pos][0]}: bad indentation")
        if text == "-" or text.startswith("- "):
            out = []
            while pos < len(lines) and lines[pos][1] == indent and (lines[pos][2] == "-" or lines[pos][2].startswith("- ")):
                no, _, text = lines[pos]
                rest = text[1:].lstrip()
                if not rest:
                    pos += 1
                    out.append(block(lines[pos][1]))
                elif re.match(r"^[A-Za-z0-9_.-]+:( |$)", rest) and not rest.startswith(('"', "'")):
                    # Mapping starting on the dash line: re-read it as a mapping
                    # indented to the key's column.
                    lines[pos] = (no, indent + (len(text) - len(rest)), rest)
                    out.append(block(lines[pos][1]))
                else:
                    pos += 1
                    out.append(_scalar(rest, f"{path}:{no}"))
            return out
        out = {}
        while pos < len(lines) and lines[pos][1] == indent:
            no, _, text = lines[pos]
            if text.startswith("- "):
                break
            key, rest = _split_key(text, f"{path}:{no}")
            if key in out:
                raise SystemExit(f"{path}:{no}: duplicate key {key}")
            pos += 1
            if rest:
                out[key] = _scalar(rest, f"{path}:{no}")
            elif pos < len(lines) and (lines[pos][1] > indent or (lines[pos][1] == indent and lines[pos][2].startswith("- "))):
                out[key] = block(lines[pos][1])
            else:
                out[key] = None
        return out

    doc = block(0)
    if pos != len(lines):
        raise SystemExit(f"{path}:{lines[pos][0]}: unexpected content")
    return doc


def select_rows(inv, line, arch=None):
    return [r for r in inv["rows"] if line in r["lines"] and (arch is None or arch in r["arches"])]


# --- ELF reader (64-bit little-endian: amd64 and arm64) ---------------------

def is_elf(path):
    try:
        with open(path, "rb") as f:
            return f.read(4) == b"\x7fELF"
    except OSError:
        return False


def elf_info(path, wanted_symbols):
    with open(path, "rb") as f:
        mm = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
    try:
        if mm[4] != 2 or mm[5] != 1:
            raise SystemExit(f"{path}: not a 64-bit little-endian ELF")
        shoff, = struct.unpack_from("<Q", mm, 0x28)
        shentsize, shnum, shstrndx = struct.unpack_from("<HHH", mm, 0x3A)
        secs = [struct.unpack_from("<IIQQQQIIQQ", mm, shoff + i * shentsize) for i in range(shnum)]

        def data(s):
            return mm[s[4]:s[4] + s[5]] if s[1] != 8 else b""

        def cstr(buf, off):
            return buf[off:buf.index(b"\0", off)].decode("utf-8", "replace")

        shstr = data(secs[shstrndx]) if secs else b""
        info = {"comment": set(), "stt_file": set(), "symbols": set(), "needed": [], "soname": None}
        for s in secs:
            name, typ = cstr(shstr, s[0]), s[1]
            if name == ".comment":
                info["comment"] |= {c.decode("utf-8", "replace") for c in data(s).split(b"\0") if c}
            elif typ in (2, 11):  # SHT_SYMTAB, SHT_DYNSYM
                strtab, buf = data(secs[s[6]]), data(s)
                for off in range(0, len(buf), 24):
                    st_name, st_info = struct.unpack_from("<IB", buf, off)
                    if not st_name:
                        continue
                    if st_info & 0xF == 4:  # STT_FILE
                        info["stt_file"].add(cstr(strtab, st_name))
                    elif wanted_symbols:
                        sym = cstr(strtab, st_name)
                        if sym in wanted_symbols:
                            info["symbols"].add(sym)
            elif typ == 6:  # SHT_DYNAMIC
                strtab, buf = data(secs[s[6]]), data(s)
                for off in range(0, len(buf), 16):
                    tag, val = struct.unpack_from("<qQ", buf, off)
                    if tag == 1:
                        info["needed"].append(cstr(strtab, val))
                    elif tag == 14:
                        info["soname"] = cstr(strtab, val)
                    elif tag == 0:
                        break
        return info
    finally:
        mm.close()


# --- payload ----------------------------------------------------------------

def norm(name):
    return re.sub(r"[-_.]+", "-", name).lower()


def installed(site):
    """dist name -> (version, dist-info dir, set of payload paths in RECORD)."""
    out = {}
    for d in sorted(os.listdir(site)):
        if not d.endswith(".dist-info"):
            continue
        meta = {}
        with open(os.path.join(site, d, "METADATA"), encoding="utf-8") as f:
            for line in f:
                if not line.strip():
                    break
                k, _, v = line.partition(":")
                meta.setdefault(k, v.strip())
        files = set()
        with open(os.path.join(site, d, "RECORD"), encoding="utf-8") as f:
            for line in f:
                p = line.rsplit(",", 2)[0]
                files.add(os.path.normpath(os.path.join(site, p)))
        out[norm(meta["Name"])] = (meta["Version"], d, files)
    return out


def satisfied(key, provided):
    for alt in key.split("|"):
        if alt in provided or (alt == "gcc" and any(p.startswith("gcc:") for p in provided)):
            return True
    return False


def file_has(path, needle):
    with open(path, "rb") as f:
        try:
            mm = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
        except ValueError:
            return False
        try:
            return mm.find(needle.encode()) != -1
        finally:
            mm.close()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--inventory", required=True)
    ap.add_argument("--root", required=True, help="venv root (/usr/lib/<package> under the target dir)")
    ap.add_argument("--line", required=True)
    ap.add_argument("--arch", required=True, choices=["amd64", "arm64"])
    ap.add_argument("--depends", required=True, help="comma-separated Depends of the deb")
    args = ap.parse_args()

    inv = load_inventory(args.inventory)
    sites = glob.glob(os.path.join(args.root, "lib", "python3.*", "site-packages"))
    if len(sites) != 1:
        raise SystemExit(f"expected one site-packages under {args.root}, found {sites}")
    site = sites[0]
    rows = select_rows(inv, args.line)
    arows = select_rows(inv, args.line, args.arch)
    if not arows:
        raise SystemExit(f"no inventory rows for line {args.line}")
    errors = []
    err = errors.append
    rel = lambda p: os.path.relpath(p, site)
    sglob = lambda g: sorted(p for p in glob.glob(os.path.join(site, g), recursive=True))

    # (1) carrier pins
    dists = installed(site)
    carriers = sorted({r["carrier"] for r in rows})
    for c in carriers:
        name, ver = c.split("==")
        got = dists.get(norm(name))
        if not got:
            err(f"(1) carrier {c} is not installed")
        elif got[0] != ver:
            err(f"(1) carrier {c} is installed at {got[0]}; re-derive its inventory rows")
    carrier_of = {norm(c.split("==")[0]): c for c in carriers}

    # (2) ELF coverage
    owner = {}
    for name, (_, _, files) in dists.items():
        for p in files:
            owner.setdefault(p, name)
    elfs = []
    for dirpath, dirnames, filenames in os.walk(args.root):
        for fn in filenames:
            p = os.path.join(dirpath, fn)
            if os.path.islink(p) or not is_elf(p):
                continue
            o = owner.get(os.path.normpath(p))
            if o is None:
                err(f"(2) ELF {os.path.relpath(p, args.root)} is in no dist-info RECORD")
            elif o not in carrier_of:
                err(f"(2) ELF {rel(p)} belongs to {o}, which is not an inventory carrier for {args.line}")
            else:
                elfs.append((p, carrier_of[o]))
    for c in sorted({c for _, c in elfs}):
        if not any(r["carrier"] == c and r["rule"] == "R5" for r in arows):
            err(f"(2) {c} ships ELF files but has no R5 row for {args.arch}")

    # (3) grafts
    graft_globs = [(r, g) for r in arows for g in r.get("graft") or []]
    for libs in sglob("*.libs"):
        for fn in sorted(os.listdir(libs)):
            p = rel(os.path.join(libs, fn))
            hits = [r["name"] for r, g in graft_globs if fnmatch.fnmatchcase(p, g)]
            if len(hits) != 1:
                err(f"(3) {p} matches {len(hits)} graft rows {hits}")
    for r, g in graft_globs:
        if not sglob(g):
            err(f"(3) graft glob {g} ({r['carrier']} {r['name']}) matches nothing")

    # (4) vendored directories
    row_paths = [p["path"] for r in rows for p in r.get("paths") or []]
    row_paths += [o["path"] for o in inv.get("own_code") or []]
    for dirpath, dirnames, _ in os.walk(site):
        dirnames[:] = [d for d in dirnames if d != "__pycache__"]
        for d in dirnames:
            if not VENDORED.match(d):
                continue
            full = os.path.join(dirpath, d)
            r = rel(full)
            if glob.glob(os.path.join(full, "**", "*.dist-info"), recursive=True):
                continue
            if any(r == p or r.startswith(p + "/") or p.startswith(r + "/") for p in row_paths):
                continue
            err(f"(4) vendored directory {r} is not covered by an inventory row")

    # (5) asserts, (7) paths
    for r in arows:
        a = r.get("assert")
        if a:
            files = [p for p in sglob(a["glob"]) if os.path.isfile(p)]
            if not files:
                err(f"(5) assert glob {a['glob']} ({r['name']}) matches nothing")
            elif not any(file_has(p, a["string"]) for p in files):
                err(f"(5) {a['string']!r} not found in {a['glob']} ({r['carrier']} {r['name']})")
        for p in r.get("paths") or []:
            if p.get("arch", args.arch) == args.arch and not sglob(p["path"]):
                err(f"(7) {p['path']} ({r['carrier']} {r['name']}) does not exist")

    # (6) negative probes
    for probe in inv["negative_probes"]:
        if probe.get("arch", args.arch) != args.arch or norm(probe["carrier"]) not in carrier_of:
            continue
        files = [p for g in probe["globs"] for p in sglob(g) if os.path.isfile(p)]
        if not files:
            err(f"(6) negative probe globs for {probe['carrier']} match nothing")
        for p in files:
            for s in probe["strings"]:
                if file_has(p, s):
                    err(f"(6) {s!r} found in {rel(p)}: a dependency that was not linked now is")

    # (8) toolchain
    toolchain = [(re.compile(t["banner"]), t["requires"] or []) for t in inv["toolchain"]]
    stt_rules = [(re.compile(t["pattern"]), t["requires"]) for t in inv["stt_files"]]
    sym_rules = inv["symbols"]
    wanted = {s["symbol"] for s in sym_rules}
    provided = {}
    for r in arows:
        provided.setdefault(r["carrier"], set()).update(r.get("provides") or [])
    comments = {}
    needed, sonames = set(), set()
    for p, c in elfs:
        info = elf_info(p, wanted)
        needed.update(info["needed"])
        sonames.add(os.path.basename(p))
        if info["soname"]:
            sonames.add(info["soname"])
        comments.setdefault(c, set()).update(info["comment"])
        reqs = []
        for b in sorted(info["comment"]):
            m = next((req for rx, req in toolchain if rx.search(b)), None)
            if m is None:
                err(f"(8) unknown toolchain banner {b!r} in {rel(p)}")
            else:
                reqs += [(k, f"banner {b!r}") for k in m]
        for n in sorted(info["stt_file"]):
            m = next((req for rx, req in stt_rules if rx.search(n)), None)
            if m:
                reqs += [(k, f"STT_FILE {n}") for k in m]
        for s in sym_rules:
            if s["symbol"] in info["symbols"] and s["unless_needed"] not in info["needed"]:
                reqs += [(k, f"{s['symbol']} without {s['unless_needed']}") for k in s["requires"]]
        for k, why in dict(reqs).items():
            if not satisfied(k, provided.get(c, set())):
                err(f"(8) {rel(p)}: {why} needs a {k} row for {c} on {args.line}/{args.arch}")
    for r in arows:
        b = r.get("banner")
        if b and not any(x.startswith(b) for x in comments.get(r["carrier"], ())):
            err(f"(8) R5 row {r['carrier']} {r['name']}: banner {b!r} is in none of its ELFs")

    # (9) runtime libraries
    system = inv["system_libraries"]
    depends = {d.strip() for d in args.depends.split(",") if d.strip()}
    used = set()
    for so in sorted(needed - sonames):
        pkg = system.get(so)
        if pkg is None:
            err(f"(9) DT_NEEDED {so} is neither in the payload nor in system_libraries")
        else:
            used.add(pkg)
    implied = set(inv["implied_depends"])
    for pkg in sorted(used - depends - implied):
        err(f"(9) the payload needs {pkg}, which is not a declared Depends")
    for pkg in sorted(depends - used - set(inv["direct_depends"])):
        err(f"(9) Depends {pkg} provides nothing the payload links")

    if errors:
        print(f"check-bundled: {len(errors)} problem(s) for {args.line}/{args.arch}:", file=sys.stderr)
        for e in errors:
            print("  " + e, file=sys.stderr)
        sys.exit(1)
    print(f"check-bundled: {args.line}/{args.arch}: {len(carriers)} carriers, {len(arows)} rows, "
          f"{len(elfs)} ELF files, runtime libraries from {sorted(used)}")


if __name__ == "__main__":
    main()
