#!/usr/bin/env bash
# Lists the functions in the deploy jar's glibc-built natives for this architecture that reach a
# glibc symbol musl does not define, and fails unless that list equals the committed one.
#
#   glibc-symbol-callers.sh DEPLOY_JAR EXPECTED
#
# EXPECTED rows are "<uname -m> <jar entry> <function>"; '#' starts a comment. Every native in the
# jar built for this architecture against glibc is checked. A dependency bump that adds a caller
# fails here until its reachability is reviewed again (see README).
set -euo pipefail

die() {
  echo "glibc-symbol-callers: $*" >&2
  exit 1
}

[ $# -eq 2 ] || die "usage: $0 DEPLOY_JAR EXPECTED"
jar=$1
expected=$2

arch=$(uname -m)
case "${arch}" in
  x86_64) machine=X86-64 ;;
  aarch64) machine=AArch64 ;;
  *) die "no native list for ${arch}" ;;
esac

work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT

unzip -q -o "${jar}" '*.so' -d "${work}/x"
entries=()
while IFS= read -r so; do
  header=$(readelf -h "${so}" 2> /dev/null) || continue
  [[ ${header} == *Machine:*"${machine}"* ]] || continue
  [[ $(nm -D --undefined-only "${so}") == *@GLIBC_* ]] || continue
  entries+=("${so#"${work}/x/"}")
done < <(find "${work}/x" -type f -name '*.so' | LC_ALL=C sort)
[ ${#entries[@]} -gt 0 ] || die "no glibc-built ${machine} native in ${jar}"

musl=$(ls /lib/ld-musl-*.so.1)
nm -D --defined-only "${musl}" | awk '{ print $NF }' | sed 's/@.*//' | LC_ALL=C sort -u > "${work}/musl"
[ -s "${work}/musl" ] || die "no symbols read from ${musl}"

: > "${work}/found"
for entry in "${entries[@]}"; do
  so="${work}/x/${entry}"

  nm -D --undefined-only "${so}" | awk '{ print $NF }' | grep '@GLIBC_' | sed 's/@.*//' |
    LC_ALL=C sort -u | LC_ALL=C comm -23 - "${work}/musl" > "${work}/missing"
  [ -s "${work}/missing" ] || continue

  objdump -d --no-show-raw-insn "${so}" > "${work}/asm"
  # A call or jump through the PLT or the GOT names its target as <symbol@plt> or <symbol@GLIBC_x>.
  awk -v entry="${entry}" -v arch="${arch}" '
    NR == FNR { missing[$1] = 1; next }
    /^[0-9a-f]+ <.*>:$/ { fn = $2; gsub(/[<>:]/, "", fn); next }
    fn ~ /@plt$/ || fn == "" { next }
    {
      while (match($0, /<[^>]+>/)) {
        target = substr($0, RSTART + 1, RLENGTH - 2)
        $0 = substr($0, RSTART + RLENGTH)
        sub(/[@+].*/, "", target)
        if (target in missing) {
          print arch, entry, fn
          used[target] = 1
        }
      }
    }
    END {
      for (s in missing) if (!(s in used)) print "unreferenced", entry, s > "/dev/stderr"
    }
  ' "${work}/missing" "${work}/asm" 2> "${work}/unreferenced" >> "${work}/found"

  # A missing symbol with no caller is reached some other way (data, a function pointer), which
  # this review does not cover.
  if [ -s "${work}/unreferenced" ]; then
    cat "${work}/unreferenced" >&2
    die "glibc-only symbols in ${entry} with no caller found"
  fi
  sed "s|^|${entry}: |" "${work}/missing" >&2
done

LC_ALL=C sort -u "${work}/found" > "${work}/actual"
sed -e 's/#.*//' -e '/^[[:space:]]*$/d' "${expected}" | awk -v arch="${arch}" '$1 == arch' |
  LC_ALL=C sort -u > "${work}/expected"
diff -u "${work}/expected" "${work}/actual" || die "callers of glibc-only symbols changed; review them and update ${expected}"
echo "glibc-symbol-callers: $(wc -l < "${work}/actual") reviewed callers on ${arch}"
