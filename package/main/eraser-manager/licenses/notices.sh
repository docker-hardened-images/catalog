#!/usr/bin/env bash
# Stages the license material for every Go module linked into eraser-manager and checks it against the committed
# inventory. Every gap fails the build.
#
# Usage:
#   notices.sh rows <source-dir>
#     Prints the notice rows for the link set of main.go: module, effective version, path relative to the module
#     root, and kind (grant, NOTICE or PATENTS). Use it to refresh licenses/<line>.tsv after a bump.
#   notices.sh stage <source-dir> <runtime-binary> <dev-binary> <inventory.tsv> <go-license-dir> <out-dir>
#     Copies every notice file, the product LICENSE and the Go LICENSE and PATENTS into <out-dir>, and fails unless
#     the go list link set, the build info of both binaries and the inventory name the same modules, and the
#     collected files equal the inventory rows.
set -euo pipefail

export LC_ALL=C

notice_re='^(licen[cs]e|copying|notice|patents)'

kind_of() {
  case $(printf '%s' "$1" | tr '[:upper:]' '[:lower:]') in
    notice*) echo NOTICE ;;
    patents*) echo PATENTS ;;
    *) echo grant ;;
  esac
}

# One line per linked non-main package: module path, effective version, effective module dir, package dir.
link_rows() {
  (cd "$1" && go list -deps -f '{{if not .Standard}}{{with .Module}}{{if not .Main}}{{.Path}}|{{with .Replace}}{{.Version}}{{else}}{{.Version}}{{end}}|{{with .Replace}}{{.Dir}}{{else}}{{.Dir}}{{end}}|{{$.Dir}}{{end}}{{end}}{{end}}' .) \
    | grep . | sort -u
}

# Walks from each package dir up to its module root and prints module@version, relative path, kind and source file.
walk() {
  while IFS='|' read -r mod ver moddir pkgdir; do
    case "$pkgdir" in
      "$moddir" | "$moddir"/*) ;;
      *)
        echo "notices: package dir $pkgdir is outside module dir $moddir" >&2
        exit 1
        ;;
    esac
    d=$pkgdir
    while :; do
      for f in "$d"/*; do
        [ -f "$f" ] || continue
        base=${f##*/}
        case "$base" in *.go) continue ;; esac
        if printf '%s' "$base" | grep -Eqi "$notice_re"; then
          printf '%s@%s\t%s\t%s\t%s\n' "$mod" "$ver" "${f#"$moddir"/}" "$(kind_of "$base")" "$f"
        fi
      done
      [ "$d" = "$moddir" ] && break
      d=${d%/*}
    done
  done | sort -u
}

# Build info view of a binary: module path @ effective version, a replacement's version winning.
bin_modules() {
  go version -m "$1" | awk '
    function emit() { if (p != "") print p "@" v; p = "" }
    $1 == "dep" { emit(); p = $2; v = $3; next }
    $1 == "=>" { v = $3; next }
    END { emit() }' | sort -u
}

same_set() {
  if ! diff -u "$2" "$3" >&2; then
    echo "notices: $1" >&2
    exit 1
  fi
}

cmd=${1:-}
case "$cmd" in
  rows)
    src=$2
    link_rows "$src" | walk | awk -F'\t' '{split($1, m, "@"); print m[1] "\t" m[2] "\t" $2 "\t" $3}'
    ;;
  stage)
    src=$2
    runtime=$3
    devbin=$4
    inventory=$5
    golicense=$6
    out=$7
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT

    test -s "$inventory"
    test -s "$golicense/go-LICENSE"
    test -s "$golicense/go-PATENTS"
    grep -q 'Copyright 2009 The Go Authors' "$golicense/go-LICENSE"
    grep -q 'Additional IP Rights Grant (Patents)' "$golicense/go-PATENTS"
    grep -q 'Apache License' "$src/LICENSE"

    link_rows "$src" > "$work/link"
    test -s "$work/link"
    cut -d'|' -f1,2 "$work/link" | tr '|' '@' | sort -u > "$work/modules.txt"
    walk < "$work/link" > "$work/files"
    test -s "$work/files"

    bin_modules "$runtime" > "$work/runtime.txt"
    bin_modules "$devbin" > "$work/dev.txt"
    awk -F'\t' 'NR > 1 {print $1 "@" $2}' "$inventory" | sort -u > "$work/inventory-modules.txt"
    same_set "go list link set differs from go version -m of $runtime" "$work/modules.txt" "$work/runtime.txt"
    same_set "go list link set differs from go version -m of $devbin" "$work/modules.txt" "$work/dev.txt"
    same_set "link set differs from the modules in $inventory" "$work/modules.txt" "$work/inventory-modules.txt"

    cut -f1-3 "$work/files" | sort -u > "$work/rows-built"
    awk -F'\t' 'NR > 1 {print $1 "@" $2 "\t" $3 "\t" $5}' "$inventory" | sort -u > "$work/rows-inventory"
    same_set "collected notice files differ from the rows in $inventory" "$work/rows-inventory" "$work/rows-built"

    awk -F'\t' 'NR > 1 && $4 == "" {print; bad = 1} END {exit bad}' "$inventory" >&2 || {
      echo "notices: inventory rows without an SPDX identifier" >&2
      exit 1
    }

    while IFS= read -r m; do
      if ! awk -F'\t' -v m="$m" '$1 == m && $2 !~ /\// && $3 == "grant" {found = 1} END {exit !found}' "$work/files"; then
        echo "notices: no license grant at the module root of $m" >&2
        exit 1
      fi
    done < "$work/modules.txt"

    rm -rf "$out"
    install -d "$out/modules" "$out/go"
    while IFS=$'\t' read -r key rel _ abs; do
      install -D -m 0644 "$abs" "$out/modules/$key/$rel"
    done < "$work/files"
    install -m 0644 "$src/LICENSE" "$out/LICENSE"
    install -m 0644 "$golicense/go-LICENSE" "$out/go/LICENSE"
    install -m 0644 "$golicense/go-PATENTS" "$out/go/PATENTS"
    install -m 0644 "$work/modules.txt" "$out/modules.txt"
    install -m 0644 "$inventory" "$out/inventory.tsv"

    grep -rlE 'GNU (Lesser |Library )?General Public License|Mozilla Public License' "$out/modules" > "$work/copyleft" || true
    while IFS= read -r f; do
      rel=${f#"$out/modules/"}
      key=$(printf '%s\n' "$rel" | awk -F/ '{for (i = 1; i <= NF; i++) {k = k (i > 1 ? "/" : "") $i; if ($i ~ /@/) {print k; exit}}}')
      path=${rel#"$key"/}
      if ! awk -F'\t' -v m="$key" -v p="$path" 'NR > 1 && $1 "@" $2 == m && $3 == p && $4 ~ /GPL|MPL/ {found = 1} END {exit !found}' "$inventory"; then
        echo "notices: copyleft text in $f without an inventory row that names it" >&2
        exit 1
      fi
    done < "$work/copyleft"

    test "$(find "$out/modules" -type f | wc -l)" -eq "$(wc -l < "$work/rows-built")"
    echo "notices: $(wc -l < "$work/modules.txt") modules, $(wc -l < "$work/rows-built") notice files"
    ;;
  *)
    echo "usage: notices.sh rows <source-dir> | stage <source-dir> <runtime> <dev> <inventory> <go-license-dir> <out>" >&2
    exit 2
    ;;
esac
