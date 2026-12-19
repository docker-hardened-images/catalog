#!/bin/bash
# Writes the license tree of one built binary into
# ${DEST_ROOT}/usr/share/licenses/aws-controllers-k8s-route53resolver-controller/:
#   LICENSE, NOTICE, ATTRIBUTION.md          upstream's, unchanged
#   modules/<module>@<version>/              root license, notice and patents files of each linked module
#   THIRD-PARTY-NOTICES.txt                  nested grant files, header-only grants, and root texts
#                                            ATTRIBUTION.md does not carry verbatim
#   go/LICENSE, go/PATENTS                   Go standard library and Go Cryptographic Module
#   SPDX-LICENSE-EXPRESSION                  the ids of every shipped grant, joined with AND
# and fails the build when a linked component's grant cannot be met by the
# texts found, or when the derived expression differs from LICENSE_EXPRESSION.
# Everything is derived from the binary's build info, the linked packages
# (go list -deps) and the module cache. The only frozen lists are the two
# EXPECTED_* lists below.
#
# Environment:
#   BIN                  binary to inventory
#   DEST_ROOT            staging root the license tree is written under
#   SRC_DIR              route53resolver-controller checkout
#   LICENSE_SRC_DIR      pinned Go license texts from contents.files (go/LICENSE, go/PATENTS)
#   LICENSE_EXPRESSION   the expression the package declares
#   GO_LICENSE_SHA256, GO_PATENTS_SHA256
set -euo pipefail
trap 'echo "license inventory: line ${LINENO}: ${BASH_COMMAND} exited $?" >&2' ERR

: "${BIN:?}" "${DEST_ROOT:?}" "${SRC_DIR:?}" "${LICENSE_SRC_DIR:?}" "${LICENSE_EXPRESSION:?}"
: "${GO_LICENSE_SHA256:?}" "${GO_PATENTS_SHA256:?}"

MAIN_MODULE="github.com/aws-controllers-k8s/route53resolver-controller"
DEST="${DEST_ROOT}/usr/share/licenses/aws-controllers-k8s-route53resolver-controller"
NOTICES="${DEST}/THIRD-PARTY-NOTICES.txt"
ATTRIBUTION="${SRC_DIR}/ATTRIBUTION.md"
WORK="$(mktemp -d)"

# Texts THIRD-PARTY-NOTICES.txt must hold at v1.13.0, as "<module> <label> <text the section must hold>".
# A label is the file's path inside the module; a Go-LICENSE label covers Go
# Authors files copied from the Go standard library.
EXPECTED_SUPPLEMENTS="
go.yaml.in/yaml/v2 LICENSE.libyaml Permission is hereby granted, free of charge
github.com/aws/aws-sdk-go-v2 NOTICE.txt Copyright 2014-2015 Stripe, Inc.
github.com/aws/aws-sdk-go-v2 internal/sync/singleflight/LICENSE Copyright (c) 2009 The Go Authors.
github.com/aws/smithy-go internal/sync/singleflight/LICENSE Copyright (c) 2009 The Go Authors.
github.com/aws/smithy-go Go-LICENSE Copyright 2009 The Go Authors.
github.com/evanphx/json-patch/v5 Go-LICENSE Copyright 2009 The Go Authors.
github.com/prometheus/client_golang prometheus/internal/almost_equal.go Copyright (c) 2015 Björn Rabenstein
github.com/prometheus/client_golang internal/github.com/golang/gddo/LICENSE Copyright (c) 2013 The Go Authors.
k8s.io/apimachinery third_party/forked/golang/LICENSE Copyright (c) 2009 The Go Authors.
k8s.io/apimachinery third_party/forked/golang/PATENTS Additional IP Rights Grant (Patents)
k8s.io/utils internal/third_party/forked/golang/LICENSE Copyright (c) 2012 The Go Authors.
k8s.io/utils internal/third_party/forked/golang/PATENTS Additional IP Rights Grant (Patents)
k8s.io/kube-openapi pkg/internal/third_party/go-json-experiment/json/LICENSE Copyright (c) 2020 The Go Authors.
k8s.io/kube-openapi pkg/validation/spec/LICENSE Apache License
"
# Modules licensed per directory, as "<module> <ids its license files must classify to>".
EXPECTED_GRANTS="
sigs.k8s.io/json Apache-2.0 BSD-3-Clause
"

failures=0
fail() {
  echo "license inventory: FAIL: $*" >&2
  failures=$((failures + 1))
}

sha256_is() {
  [ "$(sha256sum "$1" | cut -d' ' -f1)" = "$2" ]
}

flatten() {
  tr -s '[:space:]' ' ' < "$1" | sed 's/^ //; s/ $//'
}

# Sets FILES to the license and notice file names in directory $1.
declare -A LICENSE_FILES_CACHE
license_files_in() {
  if [ -z "${LICENSE_FILES_CACHE[$1]+set}" ]; then
    LICENSE_FILES_CACHE[$1]="$(find "$1" -maxdepth 1 -type f \( -iname 'LICEN[CS]E*' -o -iname 'COPYING*' \
      -o -iname 'COPYRIGHT*' -o -iname 'NOTICE*' -o -iname 'PATENTS*' -o -iname 'UNLICENSE*' \) -printf '%f\n' \
      | { grep -viE '\.(go|s|c|h|py|sh|js|json|ya?ml|toml)$' || true; } | LC_ALL=C sort)"
  fi
  FILES="${LICENSE_FILES_CACHE[$1]}"
}

is_notice_name() {
  case "${1,,}" in
    notice* | patents*) return 0 ;;
  esac
  return 1
}

# Sets IDS to the license ids a grant text matches, space separated; empty
# when the text matches no known signature.
declare -A CLASSIFY_CACHE
classify() {
  if [ -n "${CLASSIFY_CACHE[$1]+set}" ]; then
    IDS="${CLASSIFY_CACHE[$1]}"
    return
  fi
  local text ids=""
  text="$(sed -E 's#^[[:space:]]*(//|[>#*])+[[:space:]]?##' "$1" | tr -s '[:space:]' ' ')"
  has() { printf '%s' "${text}" | grep -qiF -- "$1"; }
  has_cs() { printf '%s' "${text}" | grep -qF -- "$1"; }

  if has_cs "GNU GENERAL PUBLIC LICENSE" || has_cs "GNU LESSER GENERAL PUBLIC LICENSE" \
    || has_cs "GNU AFFERO GENERAL PUBLIC LICENSE" || has "Server Side Public License"; then
    ids="${ids} COPYLEFT"
  fi
  if printf '%s' "${text}" | grep -qE 'SPDX-License-Identifier:[^`]*\b(A?GPL|LGPL|SSPL)-'; then
    ids="${ids} COPYLEFT"
  fi
  if has "Apache License" && { has "Version 2.0" || has "Apache License 2.0" || has "Apache-2.0"; }; then
    ids="${ids} Apache-2.0"
  fi
  if has "Permission is hereby granted, free of charge, to any person obtaining a copy"; then ids="${ids} MIT"; fi
  if has "Redistribution and use in source and binary forms, with or without modification, are permitted"; then
    if has "Neither the name" || has "names of its contributors may be used" || has "name of the copyright holder nor"; then
      ids="${ids} BSD-3-Clause"
    else
      ids="${ids} BSD-2-Clause"
    fi
  fi
  if has "Permission to use, copy, modify, and/or distribute this software for any purpose" \
    || has "Permission to use, copy, modify, and distribute this software for any purpose with or without fee"; then
    ids="${ids} ISC"
  fi
  if has "Mozilla Public License"; then ids="${ids} MPL-2.0"; fi
  if has "Additional IP Rights Grant (Patents)"; then ids="${ids} Go-PATENTS"; fi
  CLASSIFY_CACHE[$1]="${ids# }"
  IDS="${ids# }"
}

# Adds the SPDX ids in $1 to the package expression.
record_ids() {
  local id
  for id in $1; do
    case "${id}" in
      COPYLEFT | Go-PATENTS) ;;
      *) printf '%s\n' "${id}" >> "${WORK}/expression-ids" ;;
    esac
  done
}

# True when the license ids in $2 meet the header grant $1.
grant_met() {
  case "$1" in
    BSD) case " $2 " in *" BSD-2-Clause "* | *" BSD-3-Clause "*) return 0 ;; esac ;;
    SEE-LICENSE) [ -n "$2" ] && return 0 ;;
    *) case " $2 " in *" $1 "*) return 0 ;; esac ;;
  esac
  return 1
}

in_attribution() {
  local needle
  needle="$(flatten "$1")"
  [ -n "${needle}" ] && printf '%s' "${ATTRIBUTION_FLAT}" | grep -qF -- "${needle}"
}

append_text() {
  local component="$1" file="$2" label="$3"
  {
    printf '==== %s (%s) ====\n\n' "${component}" "${label}"
    cat "${file}"
    printf '\n\n'
  } >> "${NOTICES}"
  printf '%s\t%s\n' "${component}" "${file}" >> "${WORK}/appended"
}

test -x "${BIN}"
test -s "${ATTRIBUTION}"
ATTRIBUTION_FLAT="$(flatten "${ATTRIBUTION}")"
install -d -m 0755 "${DEST}/go" "${DEST}/modules"
: > "${NOTICES}"
: > "${WORK}/appended"
: > "${WORK}/expression-ids"

# The product's own grant and notices.
for f in LICENSE NOTICE ATTRIBUTION.md; do
  test -s "${SRC_DIR}/${f}"
  install -m 0644 "${SRC_DIR}/${f}" "${DEST}/${f}"
done
classify "${SRC_DIR}/LICENSE"
[ "${IDS}" = "Apache-2.0" ] || fail "${MAIN_MODULE} LICENSE classifies to '${IDS}', want Apache-2.0"
record_ids "${IDS}"
grep -q 'Amazon' "${SRC_DIR}/NOTICE" || fail "${MAIN_MODULE} NOTICE does not name Amazon"

# Go standard library and Go Cryptographic Module.
sha256_is "${LICENSE_SRC_DIR}/go/LICENSE" "${GO_LICENSE_SHA256}" || fail "go/LICENSE does not match GO_LICENSE_SHA256"
sha256_is "${LICENSE_SRC_DIR}/go/PATENTS" "${GO_PATENTS_SHA256}" || fail "go/PATENTS does not match GO_PATENTS_SHA256"
install -m 0644 "${LICENSE_SRC_DIR}/go/LICENSE" "${DEST}/go/LICENSE"
install -m 0644 "${LICENSE_SRC_DIR}/go/PATENTS" "${DEST}/go/PATENTS"
classify "${LICENSE_SRC_DIR}/go/LICENSE"
[ "${IDS}" = "BSD-3-Clause" ] || fail "go/LICENSE classifies to '${IDS}', want BSD-3-Clause"
record_ids "${IDS}"
GOROOT_VENDOR="$(go env GOROOT)/src/vendor"
vendored=0
while IFS= read -r f; do
  vendored=$((vendored + 1))
  if ! cmp -s "${f}" "${LICENSE_SRC_DIR}/go/$(basename "${f}")"; then
    append_text "Go standard library vendored ${f#"${GOROOT_VENDOR}/"}" "${f}" "$(basename "${f}")"
    is_notice_name "${f##*/}" || { classify "${f}"; record_ids "${IDS}"; }
  fi
done < <(find "${GOROOT_VENDOR}" -type f \( -name LICENSE -o -name PATENTS \) | LC_ALL=C sort)
[ "${vendored}" -gt 0 ] || fail "no LICENSE under ${GOROOT_VENDOR}"

# The modules the linker linked, from the binary.
go version -m "${BIN}" > "${WORK}/buildinfo"
awk -F'\t' '
  $2 == "dep" { if (cur != "") print cur; cur = $3 " " $4 }
  $2 == "=>"  { if ($4 == "") { print "LOCAL-REPLACE " $3; cur = ""; next } cur = $3 " " $4 }
  END { if (cur != "") print cur }
' "${WORK}/buildinfo" | LC_ALL=C sort -u > "${WORK}/modules"
test -s "${WORK}/modules"
if grep -q '^LOCAL-REPLACE ' "${WORK}/modules"; then
  fail "local replace directives have no module source to take a license from: $(grep '^LOCAL-REPLACE ' "${WORK}/modules" | tr '\n' ' ')"
fi

# The linked packages, for per-directory license files and per-file headers.
(
  cd "${SRC_DIR}"
  GOFLAGS=-mod=readonly GOPROXY=off go list -deps \
    -f '{{if .Module}}{{.Module.Path}}{{"\t"}}{{.Module.Version}}{{"\t"}}{{.Module.Dir}}{{"\t"}}{{.Dir}}{{"\t"}}{{join .GoFiles " "}}{{end}}' \
    ./cmd/controller
) | awk -F'\t' -v main="${MAIN_MODULE}" '$1 != main' > "${WORK}/packages"
awk -F'\t' '{print $1, $2}' "${WORK}/packages" | LC_ALL=C sort -u > "${WORK}/listed-modules"
if ! cmp -s "${WORK}/modules" "${WORK}/listed-modules"; then
  fail "build info and go list -deps disagree on the linked modules: $(LC_ALL=C comm -3 "${WORK}/modules" "${WORK}/listed-modules" | tr '\n' ' ')"
fi
echo "license inventory: $(wc -l < "${WORK}/modules") modules, $(wc -l < "${WORK}/packages") packages linked into ${BIN}"

# Root license, notice and patents files of each module, under modules/<module>@<version>/.
while IFS=$'\t' read -r mod ver moddir; do
  license_files_in "${moddir}"
  if ! printf '%s\n' "${FILES}" | grep -qiE '^(LICEN[CS]E|COPYING|UNLICENSE)'; then
    fail "${mod}@${ver}: no root license file"
    continue
  fi
  for f in ${FILES}; do
    install -D -m 0644 "${moddir}/${f}" "${DEST}/modules/${mod}@${ver}/${f}"
  done
done < <(awk -F'\t' '{print $1 "\t" $2 "\t" $3}' "${WORK}/packages" | LC_ALL=C sort -u)
shipped="$(find "${DEST}/modules" -mindepth 1 -type d -name '*@*' | wc -l)"
[ "${shipped}" -eq "$(wc -l < "${WORK}/modules")" ] || fail "modules/ holds ${shipped} module directories, the binary links $(wc -l < "${WORK}/modules")"

# License files from each package directory up to its module root all govern
# the package; nested ones cover code forked from elsewhere.
: > "${WORK}/grant-files"
: > "${WORK}/gofiles"
declare -A PKG_IDS PKG_MODVER PKG_MODDIR PKG_GOAUTHORS
while IFS=$'\t' read -r mod ver moddir pkgdir gofiles; do
  modver="${mod}@${ver}"
  PKG_MODVER[${pkgdir}]="${modver}"
  PKG_MODDIR[${pkgdir}]="${moddir}"
  dir="${pkgdir}"
  ids=""
  goauthors=0
  while :; do
    license_files_in "${dir}"
    for f in ${FILES}; do
      printf '%s\t%s\t%s\n' "${modver}" "${dir}/${f}" "$([ "${dir}" = "${moddir}" ] && echo root || echo nested)" >> "${WORK}/grant-files"
      is_notice_name "${f}" && continue
      classify "${dir}/${f}"
      ids="${ids} ${IDS}"
      if grep -qE 'Copyright (\(c\) )?[0-9]+ The Go Authors' "${dir}/${f}"; then goauthors=1; fi
    done
    [ "${dir}" != "${moddir}" ] || break
    dir="${dir%/*}"
    case "${dir}/" in "${moddir}/"*) ;; *) fail "${pkgdir} is outside ${moddir}"; break ;; esac
  done
  PKG_IDS[${pkgdir}]="${ids}"
  PKG_GOAUTHORS[${pkgdir}]="${goauthors}"
  for gofile in ${gofiles}; do
    printf '%s\n' "${pkgdir}/${gofile}" >> "${WORK}/gofiles"
  done
done < "${WORK}/packages"

# Per-file headers (the comment lines before the package clause), one awk pass:
# file, the grant the header names, whether it is a Go Authors header, and the
# license id when the header is itself a complete license text.
test -s "${WORK}/gofiles"
xargs -r -d '\n' awk '
  function emit(   h) {
    h = tolower(hdr)
    grant = ""
    if (h ~ /(a?gpl|lgpl|sspl)-|gnu (lesser |affero )?general public license/) grant = "COPYLEFT"
    else if (index(h, "mozilla public license") || index(h, "mpl-2.0")) grant = "MPL-2.0"
    else if (index(h, "apache license, version 2.0") || index(h, "spdx-license-identifier: apache-2.0")) grant = "Apache-2.0"
    else if (index(h, "bsd-style license") || index(h, "spdx-license-identifier: bsd") || index(h, "redistribution and use in source and binary forms")) grant = "BSD"
    else if (index(h, "mit license") || index(h, "spdx-license-identifier: mit") || index(h, "permission is hereby granted, free of charge")) grant = "MIT"
    else if (index(h, "license that can be found in the license file")) grant = "SEE-LICENSE"
    full = ""
    if (index(h, "permission is hereby granted, free of charge, to any person obtaining a copy") && index(h, "the above copyright notice and this permission notice shall be included")) full = "MIT"
    else if (index(h, "redistribution and use in source and binary forms") && index(h, "this software is provided by the copyright holders")) full = "BSD"
    goauthors = (hdr ~ /Copyright [0-9]+ The Go Authors/) ? 1 : 0
    if (grant != "") printf "%s\t%s\t%d\t%s\n", cur, grant, goauthors, full
  }
  FNR == 1 { if (cur != "") emit(); cur = FILENAME; hdr = ""; done = 0 }
  done { next }
  /^package / { done = 1; next }
  { line = $0; sub(/^[ \t]*(\/\/|\/\*|\*\/|\*)+[ \t]?/, "", line); hdr = hdr " " line }
  END { if (cur != "") emit() }
' < "${WORK}/gofiles" > "${WORK}/headers"

: > "${WORK}/header-gaps"
: > "${WORK}/header-grants"
while IFS=$'\t' read -r file grant goauthors full; do
  pkgdir="${file%/*}"
  modver="${PKG_MODVER[${pkgdir}]}"
  rel="${file#"${PKG_MODDIR[${pkgdir}]}/"}"
  case "${grant}" in
    COPYLEFT | MPL-2.0) fail "${modver}: ${rel} header names ${grant}"; continue ;;
  esac
  # A BSD license file of another copyright holder does not carry the Go Authors' notice.
  if [ "${grant}" = BSD ] && [ "${goauthors}" = 1 ] && [ "${PKG_GOAUTHORS[${pkgdir}]}" = 0 ]; then
    printf '%s\t%s\n' "${modver}" "${rel}" >> "${WORK}/header-gaps"
    continue
  fi
  grant_met "${grant}" "${PKG_IDS[${pkgdir}]}" && continue
  if [ -n "${full}" ]; then
    printf '%s\t%s\t%s\n' "${modver}" "${file}" "${rel}" >> "${WORK}/header-grants"
  elif [ "${grant}" = BSD ] && [ "${goauthors}" = 1 ]; then
    printf '%s\t%s\n' "${modver}" "${rel}" >> "${WORK}/header-gaps"
  else
    fail "${modver}: ${rel} header names ${grant}, which no license file of the package grants (${PKG_IDS[${pkgdir}]# })"
  fi
done < "${WORK}/headers"

# Grant and notice files, in module order. Nested files always go into
# THIRD-PARTY-NOTICES.txt, since modules/ ships only root files; root files go
# in when ATTRIBUTION.md does not carry them verbatim.
LC_ALL=C sort -u "${WORK}/grant-files" > "${WORK}/grants"
while IFS=$'\t' read -r modver file where; do
  rel="${file#*"@${modver##*@}"/}"
  classify "${file}"
  case " ${IDS} " in *" COPYLEFT "*) fail "${modver}/${rel}: copyleft text" ;; esac
  if ! is_notice_name "${file##*/}"; then
    [ -n "${IDS}" ] || fail "${modver}/${rel}: unclassified license text"
    case " ${IDS} " in *" MPL-2.0 "*) fail "${modver}/${rel}: MPL-2.0 needs a source-availability statement and a README entry" ;; esac
    record_ids "${IDS}"
  fi
  if [ "${where}" = nested ] || ! in_attribution "${file}"; then
    append_text "${modver}" "${file}" "${rel}"
  fi
done < "${WORK}/grants"

# A header that is a complete license text, in a package whose license files do
# not grant it: the header is the grant, shipped as written.
while IFS=$'\t' read -r modver file rel; do
  text="${WORK}/header-$(printf '%s' "${rel}" | tr '/' '_')"
  sed '/^package /,$d' "${file}" | sed -E 's#^[[:space:]]*(//|/\*|\*/|\*)+[[:space:]]?##' > "${text}"
  classify "${text}"
  [ -n "${IDS}" ] || fail "${modver}/${rel}: unclassified header grant"
  record_ids "${IDS}"
  append_text "${modver}" "${text}" "${rel}"
done < "${WORK}/header-grants"

# Go Authors files copied from the Go standard library into a module whose
# license files do not include the Go license: their grant is the Go LICENSE.
while IFS= read -r modver; do
  files="$(awk -F'\t' -v m="${modver}" '$1 == m {print $2}' "${WORK}/header-gaps" | LC_ALL=C sort -u | tr '\n' ' ')"
  echo "license inventory: ${modver}: Go Authors files under the Go LICENSE: ${files}"
  append_text "${modver}" "${LICENSE_SRC_DIR}/go/LICENSE" "Go-LICENSE, for files copied from the Go standard library: ${files% }"
done < <(cut -f1 "${WORK}/header-gaps" | LC_ALL=C sort -u)

# Every appended text must be in the output, and the gaps known at this release must be filled.
NOTICES_FLAT="$(flatten "${NOTICES}")"
while IFS=$'\t' read -r component file; do
  printf '%s' "${NOTICES_FLAT}" | grep -qF -- "$(flatten "${file}")" || fail "${component}: ${file} missing from THIRD-PARTY-NOTICES.txt"
done < "${WORK}/appended"
while read -r mod label text; do
  [ -n "${mod}" ] || continue
  modver="$(awk -v m="${mod}" '$1 == m {print $1 "@" $2}' "${WORK}/modules")"
  [ -n "${modver}" ] || { fail "expected supplement ${mod} is not linked"; continue; }
  awk -v h="==== ${modver} (${label}" 'index($0, h) == 1 {p = 1; next} /^==== / {p = 0} p' "${NOTICES}" > "${WORK}/section"
  grep -qF -- "${text}" "${WORK}/section" || fail "${modver} ${label}: expected text '${text}' not in THIRD-PARTY-NOTICES.txt"
done <<< "${EXPECTED_SUPPLEMENTS}"
while read -r mod want; do
  [ -n "${mod}" ] || continue
  got=" "
  while IFS= read -r f; do
    is_notice_name "${f##*/}" && continue
    classify "${f}"
    got="${got}${IDS} "
  done < <(awk -F'\t' -v m="${mod}@" 'index($1, m) == 1 {print $2}' "${WORK}/grants")
  for id in ${want}; do
    case "${got}" in *" ${id} "*) ;; *) fail "${mod}: license files classify to${got}missing ${id}" ;; esac
  done
done <<< "${EXPECTED_GRANTS}"

expression="$(LC_ALL=C sort -u "${WORK}/expression-ids" | paste -sd' ' | sed 's/ / AND /g')"
printf '%s\n' "${expression}" > "${DEST}/SPDX-LICENSE-EXPRESSION"
if [ "${expression}" != "${LICENSE_EXPRESSION}" ]; then
  fail "the shipped grants give '${expression}', the package declares '${LICENSE_EXPRESSION}'"
fi

rm -rf "${WORK}"
if [ "${failures}" -gt 0 ]; then
  echo "license inventory: ${failures} failure(s)" >&2
  exit 1
fi
echo "license inventory: OK, ${expression}, $(grep -c '^==== ' "${NOTICES}") texts in ${NOTICES}"
