#!/bin/bash
# Builds the license tree for the helm-exporter binaries at component and file level.
#
# Usage: third-party-licenses.sh <source dir> <output dir> <grants.tsv> <go license dir> <binary>...
# Environment: PACKAGE_LICENSE (the package license: field), GO_RELEASE, VERSION, and the same GOFLAGS, GOFIPS140 and
# GOPROXY settings as the build, so go list resolves the linked graph the binaries were built from.
#
# It fails when the linked module set differs from any binary's build information, a module has no root license, a
# grant file is neither recognised by its text nor listed in the grants table, a linked .go file header grants a
# license its directory's grant files do not and the table does not list it, a table row matches nothing linked, or
# the SPDX union of every applicable grant differs from PACKAGE_LICENSE.
set -euo pipefail

src=$1
out=$2
grants=$3
golic=$4
shift 4
test "$#" -gt 0
: "${PACKAGE_LICENSE:?}" "${GO_RELEASE:?}" "${VERSION:?}"

work=$(mktemp -d)
test ! -e "$out"
install -d "$out/third_party"
cd "$src"

# key|module dir|package dir|go files, one row per linked non-standard package outside the main module.
go list -deps -f '{{if not .Standard}}{{with .Module}}{{if not .Main}}{{.Path}}@{{with .Replace}}{{.Version}}{{else}}{{.Version}}{{end}}|{{with .Replace}}{{.Dir}}{{else}}{{.Dir}}{{end}}|{{$.Dir}}|{{join $.GoFiles ","}}{{end}}{{end}}{{end}}' . \
  | grep . | LC_ALL=C sort -u > "$work/pkgs"
test -s "$work/pkgs"
cut -d'|' -f1 "$work/pkgs" | LC_ALL=C sort -u > "$work/modules"

bin_deps() {
  go version -m "$1" | awk '
    function emit() { if (p != "") print p "@" v }
    $1 == "dep" { emit(); p = $2; v = $3; next }
    $1 == "=>" { v = $3; next }
    END { emit() }' | LC_ALL=C sort -u
}
for bin in "$@"; do
  bin_deps "$bin" > "$work/bin"
  test -s "$work/bin"
  if ! cmp -s "$work/modules" "$work/bin"; then
    echo "go list -deps and go version -m $bin disagree on the linked modules:" >&2
    LC_ALL=C comm -3 "$work/modules" "$work/bin" >&2
    exit 1
  fi
done

# Grant files: every license, notice, patents and authors file from each linked package directory up to its module
# root. Also the linked package directories per module, relative to the module root.
: > "$work/files.raw"
: > "$work/relpkgs.raw"
: > "$work/gofiles.raw"
while IFS='|' read -r key moddir pkgdir gofiles; do
  case "$pkgdir" in
    "$moddir") rel=. ;;
    "$moddir"/*) rel=${pkgdir#"$moddir"/} ;;
    *)
      echo "package dir $pkgdir is outside module dir $moddir" >&2
      exit 1
      ;;
  esac
  printf '%s\t%s\n' "$key" "$rel" >> "$work/relpkgs.raw"
  d=$pkgdir
  while :; do
    find "$d" -maxdepth 1 -type f \( -iname 'licen[cs]e*' -o -iname 'copying*' -o -iname 'notice*' -o -iname 'patents*' -o -iname 'authors*' \) ! -name '*.go' \
      | while IFS= read -r f; do printf '%s\t%s\t%s\n' "$key" "${f#"$moddir"/}" "$f"; done >> "$work/files.raw"
    [ "$d" = "$moddir" ] && break
    d=$(dirname "$d")
  done
  if [ -n "$gofiles" ]; then
    echo "$gofiles" | tr ',' '\n' | while IFS= read -r g; do
      if [ "$rel" = . ]; then relfile=$g; else relfile=$rel/$g; fi
      printf '%s\t%s\t%s\n' "$key" "$relfile" "$pkgdir/$g"
    done >> "$work/gofiles.raw"
  fi
done < "$work/pkgs"
LC_ALL=C sort -u "$work/files.raw" > "$work/files"
LC_ALL=C sort -u "$work/relpkgs.raw" > "$work/relpkgs"
LC_ALL=C sort -u "$work/gofiles.raw" > "$work/gofiles"

# SPDX ids from the text of a license file.
spdx_of() {
  tr -s '[:space:]' ' ' < "$1" > "$work/text"
  {
    if grep -q 'Apache License' "$work/text" && grep -q 'Version 2.0' "$work/text"; then echo Apache-2.0; fi
    if grep -qi 'Permission is hereby granted, free of charge' "$work/text"; then echo MIT; fi
    if grep -qi 'Permission to use, copy, modify, and/or distribute this software for any purpose' "$work/text"; then echo ISC; fi
    if grep -q 'Mozilla Public License' "$work/text" && grep -q 'Version 2.0' "$work/text"; then echo MPL-2.0; fi
    if grep -qi 'Redistribution and use in source and binary forms' "$work/text"; then
      if grep -qiE 'Neither the name|names of its contributors may be used|name of the copyright holder nor' "$work/text"; then
        echo BSD-3-Clause
      else
        echo BSD-2-Clause
      fi
    fi
  } | LC_ALL=C sort -u | paste -sd' ' -
}

has_word() { case " $1 " in *" $2 "*) return 0 ;; esac; return 1; }

# Words of $1 without $2, sorted and unique.
words_without() { printf '%s\n' $1 | awk -v w="$2" 'NF && $0 != w' | LC_ALL=C sort -u | paste -sd' ' -; }

# The grants table without comments, checked for shape.
awk '!/^#/ && NF' "$grants" > "$work/grants"
awk -F'\t' 'NF != 6 || ($3 != "scope" && $3 != "header") { print "malformed grants row " NR ": " $0; bad = 1 } END { exit bad }' "$work/grants" >&2
while IFS=$'\t' read -r key path kind id scope evidence; do
  grep -qxF "$key" "$work/modules" || { echo "grants row for $key: module is not linked at that version" >&2; exit 1; }
done < "$work/grants"

# Classify every license file: its text ids, plus scope rows naming it, minus scope ids no linked package falls under.
: > "$work/fileids"
while IFS=$'\t' read -r key rel abs; do
  base=$(basename "$rel" | tr '[:upper:]' '[:lower:]')
  case "$base" in licen[cs]e* | copying*) ;; *) continue ;; esac
  ids=$(spdx_of "$abs")
  rows=$(awk -F'\t' -v k="$key" -v p="$rel" '$1 == k && $2 == p && $3 == "scope"' "$work/grants")
  if [ -z "$ids" ] && [ -z "$rows" ]; then
    echo "unrecognised license file $key/$rel and no grants row for it" >&2
    exit 1
  fi
  if [ -n "$rows" ]; then
    while IFS=$'\t' read -r _ _ _ id scope _; do
      has_word "$ids" "$id" || ids="$ids $id"
      applies=no
      if [ "$scope" != none ]; then
        while IFS=$'\t' read -r k relpkg; do
          [ "$k" = "$key" ] || continue
          # shellcheck disable=SC2053
          if [[ $relpkg == $scope ]]; then applies=yes; break; fi
        done < "$work/relpkgs"
      fi
      if [ "$applies" = no ]; then
        ids=$(words_without "$ids" "$id")
      fi
    done <<< "$rows"
  fi
  printf '%s\t%s\t%s\n' "$key" "$rel" "$(words_without "$ids" "")" >> "$work/fileids"
done < "$work/files"

# Every module needs a root license file.
while IFS= read -r key; do
  if ! awk -F'\t' -v k="$key" '$1 == k && $2 !~ /\//' "$work/fileids" | grep -q .; then
    echo "no module-root license file for $key" >&2
    exit 1
  fi
done < "$work/modules"

# Header grants: ids stated by a leading comment (full license text, a BSD-style reference or an SPDX identifier) in
# each linked .go file, compared with the ids of the grant files on that file's directory chain.
cut -f3 "$work/gofiles" | xargs awk '
  function flush(   ids, s, n, i, tok) {
    if (cur == "") return
    ids = ""
    if (t ~ /apache license/ && t ~ /version 2\.0/) ids = ids " Apache-2.0"
    if (t ~ /permission is hereby granted, free of charge/) ids = ids " MIT"
    if (t ~ /permission to use, copy, modify, and\/or distribute this software for any purpose/) ids = ids " ISC"
    if (t ~ /mozilla public license/ && t ~ /2\.0/) ids = ids " MPL-2.0"
    if (t ~ /redistribution and use in source and binary forms/ || t ~ /bsd-style license/ || t ~ /under the bsd license/) {
      if (t ~ /neither the name|names of its contributors may be used|name of the copyright holder nor|bsd-style license|under the bsd license/) ids = ids " BSD-3-Clause"
      else ids = ids " BSD-2-Clause"
    }
    s = spdx
    gsub(/[()]/, " ", s)
    n = split(s, tok, " ")
    for (i = 1; i <= n; i++) {
      if (tok[i] == "OR" || tok[i] == "or") { print "SPDX OR expression in " cur ": " spdx > "/dev/stderr"; bad = 1 }
      else if (tok[i] != "AND" && tok[i] != "and" && tok[i] != "WITH" && tok[i] != "") ids = ids " " tok[i]
    }
    if (ids != "") print cur "\t" substr(ids, 2)
  }
  FNR == 1 { flush(); cur = FILENAME; t = ""; spdx = ""; done = 0 }
  done { next }
  /^package / { done = 1; next }
  {
    if (match($0, /SPDX-License-Identifier:[^*]*/)) { spdx = substr($0, RSTART + 24, RLENGTH - 24) }
    line = tolower($0); gsub(/[[:space:]]+/, " ", line); t = t " " line
  }
  END { flush(); exit bad }
' > "$work/headers.raw"
LC_ALL=C sort -u "$work/headers.raw" > "$work/headers"

# key, file, id and path for each header id that no grant file on the file's directory chain carries.
awk -F'\t' '
  function dirof(p,   i) { i = match(p, /\/[^\/]*$/); return i ? substr(p, 1, i - 1) : "." }
  FILENAME == ARGV[1] { ids[$1 SUBSEP dirof($2)] = ids[$1 SUBSEP dirof($2)] " " $3; next }
  FILENAME == ARGV[2] { key[$3] = $1; rel[$3] = $2; next }
  {
    k = key[$1]; f = rel[$1]
    if (k == "") { print "header for unknown file " $1 > "/dev/stderr"; bad = 1; next }
    chain = ""; d = dirof(f)
    while (1) {
      chain = chain " " ids[k SUBSEP d]
      if (d == ".") break
      d = dirof(d)
    }
    n = split($2, want, " ")
    for (i = 1; i <= n; i++) if (index(chain " ", " " want[i] " ") == 0) print k "\t" f "\t" want[i] "\t" $1
  }
  END { exit bad }
' "$work/fileids" "$work/gofiles" "$work/headers" | LC_ALL=C sort -u > "$work/headergrants"

while IFS=$'\t' read -r key relfile id abs; do
  if ! awk -F'\t' -v k="$key" -v p="$relfile" -v i="$id" '$1 == k && $2 == p && $3 == "header" && $4 == i { f = 1 } END { exit !f }' "$work/grants"; then
    echo "$key/$relfile: its header grants $id, which no grant file on its directory chain carries; read it and add a grants row" >&2
    exit 1
  fi
done < "$work/headergrants"

# Stale rows: every scope row names a collected grant file and every header row a header that still states its id.
while IFS=$'\t' read -r key path kind id scope evidence; do
  case "$kind" in
    scope) awk -F'\t' -v k="$key" -v p="$path" '$1 == k && $2 == p { f = 1 } END { exit !f }' "$work/fileids" \
      || { echo "grants row $key $path: no such linked grant file" >&2; exit 1; } ;;
    header) awk -F'\t' -v k="$key" -v p="$path" -v i="$id" '$1 == k && $2 == p && $3 == i { f = 1 } END { exit !f }' "$work/headergrants" \
      || { echo "grants row $key $path: no linked header states $id beyond its directory's grant files" >&2; exit 1; } ;;
  esac
done < "$work/grants"

# Ship the grant files and the header grants.
while IFS=$'\t' read -r key rel abs; do
  install -D -m 0644 "$abs" "$out/third_party/$key/$rel"
done < "$work/files"
while IFS=$'\t' read -r key relfile id abs; do
  dest="$out/third_party/$key/$relfile.NOTICE"
  [ -e "$dest" ] && continue
  install -d "$(dirname "$dest")"
  awk '/^package /{exit} /^\/\/go:build/{next} {print}' "$abs" \
    | sed -e 's#^// \{0,1\}##' -e 's#^/\*##' -e 's#\*/$##' > "$dest"
  grep -qi 'copyright' "$dest"
done < "$work/headergrants"

test "$(go env GOVERSION)" = "go${GO_RELEASE}"
grep -q 'Copyright 2009 The Go Authors' "$golic/LICENSE"
grep -q 'Additional IP Rights Grant (Patents)' "$golic/PATENTS"
install -D -m 0644 "$golic/LICENSE" "$out/third_party/golang@$GO_RELEASE/LICENSE"
install -D -m 0644 "$golic/PATENTS" "$out/third_party/golang@$GO_RELEASE/PATENTS"
install -m 0644 "$src/LICENSE" "$out/LICENSE"
grep -q 'Apache License' "$out/LICENSE"
grep -q 'Version 2.0' "$out/LICENSE"

# Per-module expression, manifest and notices.
notices=$out/THIRD-PARTY-NOTICES.txt
{
  echo "Third-party software linked into /usr/bin/helm-exporter ${VERSION}."
  echo "License and notice files: /usr/share/licenses/sstarcher-helm-exporter/third_party/<module>@<version>/."
  echo "A <file>.NOTICE there holds the license header of a linked source file whose grant differs from its module's."
  echo
} > "$notices"
echo Apache-2.0 > "$work/ids"
: > "$work/manifest"
while IFS= read -r key; do
  ids=$( {
    awk -F'\t' -v k="$key" '$1 == k { print $3 }' "$work/fileids"
    awk -F'\t' -v k="$key" '$1 == k { print $3 }' "$work/headergrants"
  } | tr ' ' '\n' | awk NF | LC_ALL=C sort -u | paste -sd' ' -)
  if [ -z "$ids" ]; then
    echo "no applicable license for $key" >&2
    exit 1
  fi
  echo "$ids" | tr ' ' '\n' >> "$work/ids"
  expr=$(echo "$ids" | sed 's/ / AND /g')
  pkgs=$(awk -F'\t' -v k="$key" '$1 == k { print $2 }' "$work/relpkgs" | paste -sd',' -)
  files=$( {
    awk -F'\t' -v k="$key" '$1 == k { print $2 }' "$work/files"
    awk -F'\t' -v k="$key" '$1 == k { print $2 ".NOTICE" }' "$work/headergrants"
  } | LC_ALL=C sort -u | paste -sd',' -)
  printf '%s\t%s\t%s\t%s\n' "$key" "$expr" "$pkgs" "$files" >> "$work/manifest"

  path=${key%@*}
  ver=${key##*@}
  {
    echo "Module: $path"
    echo "Version: $ver"
    echo "License: $expr"
    echo "Source: https://proxy.golang.org/$path/@v/$ver.zip"
    echo "Files:"
    echo "$files" | tr ',' '\n' | sed 's/^/  /'
    awk -F'\t' -v k="$key" '$1 == k { print "Header grant: " $2 " (" $3 ")" }' "$work/headergrants"
    if has_word "$ids" MPL-2.0; then
      echo "Source Code Form (MPL-2.0 section 3.2(a)): the module zip above at exactly this version. helm-exporter"
      echo "uses the module unmodified."
    fi
    for f in $(echo "$files" | tr ',' '\n'); do
      case "$(basename "$f" | tr '[:upper:]' '[:lower:]')" in
        licen[cs]e* | copying*)
          awk '{
            l = $0; sub(/^[[:space:]\/*#]*/, "", l); split(l, w, " ")
            if (w[1] == "Copyright" && w[2] !~ /^(notice|notices|holders?|owner|and|statement|license|doctrines|law)/ && l !~ /\[yyyy\]|\{yyyy\}|<year>/) print "  " l
          }' "$out/third_party/$key/$f"
          ;;
      esac
    done | awk '!seen[$0]++'
    for f in $(echo "$files" | tr ',' '\n'); do
      case "$(basename "$f" | tr '[:upper:]' '[:lower:]')" in
        notice* | *.notice)
          echo "--- $f"
          cat "$out/third_party/$key/$f"
          ;;
      esac
    done
    echo
  } >> "$notices"
done < "$work/modules"
{
  echo "Module: golang (Go runtime and standard library, including the Go Cryptographic Module on FIPS builds)"
  echo "Version: $GO_RELEASE"
  echo "License: BSD-3-Clause"
  echo "Files:"
  echo "  LICENSE"
  echo "  PATENTS"
} >> "$notices"
echo BSD-3-Clause >> "$work/ids"

got=$(LC_ALL=C sort -u "$work/ids" | paste -sd' ' - | sed 's/ / AND /g')
if [ "$got" != "$PACKAGE_LICENSE" ]; then
  echo "reconciled license expression '$got' differs from the package license '$PACKAGE_LICENSE'" >&2
  exit 1
fi
printf '%s\n' "$got" > "$out/LICENSE.spdx"
install -m 0644 "$work/manifest" "$out/modules.txt"
echo "third-party licenses: $(wc -l < "$work/modules") modules, $(wc -l < "$work/files") grant files, $(wc -l < "$work/headergrants") header grants -> $got"
