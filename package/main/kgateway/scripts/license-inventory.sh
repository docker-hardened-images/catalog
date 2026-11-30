#!/bin/bash
# Writes /usr/share/licenses/${PACKAGE_NAME}/ for the kgateway payload and fails
# the build when a shipped component's grant cannot be met by the files found.
# Everything is derived from the built artifacts (go version -m on the binary,
# cargo metadata on the locked workspace, the SBOM documents); the only frozen
# lists are the MPL-2.0 and missing-license-file allowlists below.
#
# Environment:
#   TARGET_DIR             build target root (contains usr/bin/kgateway)
#   PACKAGE_NAME           kgateway-<line>[-fips]
#   SRC_DIR                kgateway checkout
#   LICENSE_SRC_DIR        pinned license texts from contents.files
#   KGATEWAY_LICENSE_SHA256
#   RUST_MODULE            "true" on lines that ship librust_module.so
#   ENVOY_LICENSE_SHA256, ENVOY_NOTICE_SHA256 (RUST_MODULE only)
set -euo pipefail
trap 'echo "license inventory: line ${LINENO}: ${BASH_COMMAND} exited $?" >&2' ERR

: "${TARGET_DIR:?}" "${PACKAGE_NAME:?}" "${SRC_DIR:?}" "${LICENSE_SRC_DIR:?}" "${KGATEWAY_LICENSE_SHA256:?}" "${RUST_MODULE:?}"

BIN="${TARGET_DIR}/usr/bin/kgateway"
SO="${TARGET_DIR}/usr/lib/kgateway/librust_module.so"
SBOM_DIR="${TARGET_DIR}/opt/docker/sbom"
DEST="${TARGET_DIR}/usr/share/licenses/${PACKAGE_NAME}"
NOTICES="${DEST}/THIRD-PARTY-NOTICES.txt"
WORK="$(mktemp -d)"

# MPL-2.0 is accepted only for these unmodified Go modules; the package ships
# their MPL text and a source-availability statement (MPL-2.0 section 3.2).
MPL_GO_MODULES="github.com/hashicorp/errwrap github.com/hashicorp/go-multierror github.com/hashicorp/golang-lru/v2"
# BSD-3-Clause AND MPL-2.0 per file; accepted when every linked file is BSD-3-Clause.
PER_FILE_GO_MODULES="github.com/cyphar/filepath-securejoin"
# The only unclassifiable license file accepted: documentation, not compiled in.
DOCS_ONLY_FILES="github.com/opencontainers/go-digest/LICENSE.docs"
# Crates whose registry tarball has no license file; the text comes from a
# pinned contents.files entry under ${LICENSE_SRC_DIR}/rust/<crate>@<version>/.
PINNED_FETCH_CRATES="self_cell@1.2.1"
# Rust license expressions must offer one of these in every AND conjunct.
RUST_ACCEPTED_IDS="Apache-2.0 MIT BSD-2-Clause BSD-3-Clause ISC Zlib Unicode-3.0"

failures=0
fail() {
  echo "license inventory: FAIL: $*" >&2
  failures=$((failures + 1))
}

in_list() {
  local needle="$1" item
  shift
  for item in $*; do
    [ "${item}" = "${needle}" ] && return 0
  done
  return 1
}

sha256_is() {
  [ "$(sha256sum "$1" | cut -d' ' -f1)" = "$2" ]
}

license_files_in() {
  find "$1" -maxdepth 1 -type f \( -iname 'LICEN[CS]E*' -o -iname 'COPYING*' -o -iname 'COPYRIGHT*' \
    -o -iname 'NOTICE*' -o -iname 'PATENTS*' -o -iname 'UNLICENSE*' \) -printf '%f\n' \
    | { grep -viE '\.(go|rs|c|h|s|py|sh|js|json|ya?ml|toml)$' || true; } | LC_ALL=C sort
}

is_notice_name() {
  case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" in
    notice*) return 0 ;;
  esac
  return 1
}

# Prints the license ids a text matches, space separated; nothing when the
# text matches no known signature.
classify() {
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
  if has "Mozilla Public License" && { has "Version 2.0" || has "v. 2.0"; }; then ids="${ids} MPL-2.0"; fi
  if has "Additional IP Rights Grant (Patents)"; then ids="${ids} Go-PATENTS"; fi
  if has "Attribution-ShareAlike 4.0 International"; then ids="${ids} CC-BY-SA-4.0"; fi
  if printf '%s' "${text}" | grep -qE 'SPDX-License-Identifier: [`]?BSD-3-Clause AND MPL-2.0'; then
    ids="${ids} BSD-3-Clause MPL-2.0"
  fi
  # Copyright notes that defer to the module's LICENSE, classified on its own.
  if [ -z "${ids}" ] && has "license that can be found in the LICENSE file"; then ids="SEE-LICENSE"; fi
  printf '%s' "${ids# }"
}

append_notice() {
  local component="$1" file="$2"
  {
    printf '==== %s (%s) ====\n\n' "${component}" "$(basename "${file}")"
    cat "${file}"
    printf '\n\n'
  } >> "${NOTICES}"
  printf '%s\t%s\n' "${component}" "${file}" >> "${WORK}/notice-files"
}

install -d -m 0755 "${DEST}"
: > "${NOTICES}"
: > "${WORK}/notice-files"

# kgateway's own license.
if ! sha256_is "${SRC_DIR}/LICENSE" "${KGATEWAY_LICENSE_SHA256}"; then
  fail "${SRC_DIR}/LICENSE does not match KGATEWAY_LICENSE_SHA256"
fi
install -m 0644 "${SRC_DIR}/LICENSE" "${DEST}/LICENSE"

# (a) Go: the modules the linker linked, from the emitted binary.
test -x "${BIN}"
go version -m "${BIN}" > "${WORK}/buildinfo"
awk -F'\t' '
  $2 == "dep" { if (cur != "") print cur; cur = $3 "@" $4 }
  $2 == "=>"  { if ($4 == "") { print "LOCAL-REPLACE " $3; cur = ""; next } cur = $3 "@" $4 }
  END { if (cur != "") print cur }
' "${WORK}/buildinfo" | LC_ALL=C sort -u > "${WORK}/go-modules"
test -s "${WORK}/go-modules"
if grep -q '^LOCAL-REPLACE ' "${WORK}/go-modules"; then
  fail "local replace directives have no module source to take a license from: $(grep '^LOCAL-REPLACE ' "${WORK}/go-modules" | tr '\n' ' ')"
fi
echo "license inventory: $(wc -l < "${WORK}/go-modules") Go modules linked into ${BIN}"

GOMODCACHE="$(go env GOMODCACHE)"
mpl_found=""
while IFS= read -r modver; do
  case "${modver}" in LOCAL-REPLACE*) continue ;; esac
  mod="${modver%@*}"
  ver="${modver##*@}"
  dir="${GOMODCACHE}/$(printf '%s@%s' "${mod}" "${ver}" | sed -E 's/([A-Z])/!\L\1/g')"
  if [ ! -d "${dir}" ]; then
    fail "${modver}: module source not in ${GOMODCACHE}"
    continue
  fi
  files="$(license_files_in "${dir}")"
  if ! printf '%s\n' "${files}" | grep -qiE '^(LICEN[CS]E|COPYING|UNLICENSE)'; then
    fail "${modver}: no root license file"
    continue
  fi
  mod_ids=""
  for f in ${files}; do
    install -D -m 0644 "${dir}/${f}" "${DEST}/go/${modver}/${f}"
    ids="$(classify "${dir}/${f}")"
    if is_notice_name "${f}"; then
      case " ${ids} " in *" COPYLEFT "*) fail "${modver}/${f}: copyleft text" ;; esac
      append_notice "${modver}" "${dir}/${f}"
      continue
    fi
    case " ${ids} " in *" COPYLEFT "*) fail "${modver}/${f}: copyleft text (GPL, LGPL, AGPL or SSPL)" ;; esac
    case " ${ids} " in
      *" CC-BY-SA-4.0 "*)
        in_list "${mod}/${f}" "${DOCS_ONLY_FILES}" || fail "${modver}/${f}: CC-BY-SA-4.0 outside the documentation allowlist"
        continue ;;
    esac
    if [ -z "${ids}" ]; then
      fail "${modver}/${f}: unclassified license text"
      continue
    fi
    if [ "${ids}" = "SEE-LICENSE" ]; then
      [ -f "${dir}/LICENSE" ] && [ "${f}" != "LICENSE" ] || fail "${modver}/${f}: refers to a LICENSE file the module does not have"
      continue
    fi
    mod_ids="${mod_ids} ${ids}"
  done
  case " ${mod_ids} " in
    *" MPL-2.0 "*)
      if in_list "${mod}" "${MPL_GO_MODULES}"; then
        mpl_found="${mpl_found} ${modver}"
      elif in_list "${mod}" "${PER_FILE_GO_MODULES}"; then
        printf '%s\n' "${mod}" >> "${WORK}/per-file-modules"
      else
        fail "${modver}: MPL-2.0 module outside the allowlist (needs a README entry and a plan amendment)"
      fi
      ;;
  esac
done < "${WORK}/go-modules"

# Modules licensed per file: every linked Go file must be BSD-3-Clause only.
if [ -s "${WORK}/per-file-modules" ]; then
  (
    cd "${SRC_DIR}"
    CGO_ENABLED=0 GOFLAGS=-mod=readonly GOPROXY=off go list -deps \
      -f '{{if .Module}}{{.Module.Path}}{{"\t"}}{{.Dir}}{{"\t"}}{{join .GoFiles " "}}{{end}}' ./cmd/kgateway
  ) > "${WORK}/go-list-deps"
  while IFS= read -r mod; do
    linked=0
    while IFS=$'\t' read -r pmod pdir pfiles; do
      [ "${pmod}" = "${mod}" ] || continue
      for gofile in ${pfiles}; do
        linked=$((linked + 1))
        spdx="$(grep -m1 -o 'SPDX-License-Identifier: .*' "${pdir}/${gofile}" | sed 's/^SPDX-License-Identifier: //; s/[[:space:]]*$//' || true)"
        [ "${spdx}" = "BSD-3-Clause" ] || fail "${mod}: linked file ${pdir}/${gofile} is '${spdx:-no SPDX header}', not BSD-3-Clause"
      done
    done < "${WORK}/go-list-deps"
    [ "${linked}" -gt 0 ] || fail "${mod}: no linked files found by go list -deps"
    echo "license inventory: ${mod}: ${linked} linked files, all BSD-3-Clause"
  done < <(sort -u "${WORK}/per-file-modules")
fi

# Go standard library and runtime.
install -D -m 0644 "${LICENSE_SRC_DIR}/go/LICENSE" "${DEST}/go/stdlib/LICENSE"
install -D -m 0644 "${LICENSE_SRC_DIR}/go/PATENTS" "${DEST}/go/stdlib/PATENTS"
GOROOT_VENDOR="$(go env GOROOT)/src/vendor/golang.org/x"
vendored=0
for d in "${GOROOT_VENDOR}"/*/; do
  name="$(basename "${d}")"
  for f in LICENSE PATENTS; do
    if [ -f "${d}${f}" ]; then
      install -D -m 0644 "${d}${f}" "${DEST}/go/stdlib/vendor/golang.org/x/${name}/${f}"
      [ "${f}" = LICENSE ] && vendored=$((vendored + 1))
    fi
  done
done
[ "${vendored}" -gt 0 ] || fail "no LICENSE under ${GOROOT_VENDOR}"

if [ "${RUST_MODULE}" = "true" ]; then
  : "${ENVOY_LICENSE_SHA256:?}" "${ENVOY_NOTICE_SHA256:?}"
  MODULES_DIR="${SRC_DIR}/internal/envoy_modules"
  test -f "${SO}"

  # (b) Rust: normal-kind closure of module-init for this target.
  triple="$(rustc -vV | sed -n 's/^host: //p')"
  (cd "${MODULES_DIR}" && cargo metadata --locked --offline --format-version 1 --filter-platform "${triple}") > "${WORK}/cargo-metadata.json"
  jq -r '
    (.packages[] | select(.name == "module-init" and .source == null) | .id) as $root
    | (.resolve.nodes | map({key: .id, value: [.deps[] | select(any(.dep_kinds[]; .kind == null)) | .pkg]}) | from_entries) as $g
    | {seen: [], todo: [$root]}
    | until(.todo | length == 0;
        .todo[0] as $x
        | if (.seen | index([$x])) then .todo |= .[1:]
          else .seen += [$x] | .todo = (.todo[1:] + $g[$x]) end)
    | .seen[]
  ' "${WORK}/cargo-metadata.json" > "${WORK}/closure-ids"
  jq -r --slurpfile ids <(jq -R . "${WORK}/closure-ids") '
    .packages[] | select(.id as $i | $ids | index($i))
    | [.name, .version, (.source // "-"), (.license // "-"), .manifest_path] | @tsv
  ' "${WORK}/cargo-metadata.json" | LC_ALL=C sort > "${WORK}/closure"
  echo "license inventory: $(wc -l < "${WORK}/closure") crates in the module-init closure for ${triple}"
  : > "${WORK}/closure-crates"
  : > "${WORK}/closure-members"

  while IFS=$'\t' read -r name version source license manifest; do
    crate="${name}@${version}"
    printf '%s\n' "${crate}" >> "${WORK}/closure-crates"
    dir="$(dirname "${manifest}")"
    [ "${license}" != "-" ] || license=""
    case "${source}" in
      -)
        case "${dir}/" in
          "${MODULES_DIR}/"*) ;;
          *) fail "${crate}: path dependency outside internal/envoy_modules (${dir})" ;;
        esac
        printf '%s\n' "${crate}" >> "${WORK}/closure-members"
        continue
        ;;
      registry+*)
        if [ -z "${license}" ]; then
          fail "${crate}: no license expression"
        else
          expr="$(printf '%s' "${license}" | sed 's#/# OR #g')"
          while IFS= read -r conjunct; do
            ok=0
            for id in ${RUST_ACCEPTED_IDS}; do
              printf '%s' "${conjunct}" | grep -qE "(^|[^A-Za-z0-9.+-])${id//./\\.}([^A-Za-z0-9.+-]|$)" && ok=1
            done
            [ "${ok}" = 1 ] || fail "${crate}: '${license}' offers no accepted license in '${conjunct}'"
          done < <(printf '%s\n' "${expr}" | sed 's/ AND /\n/g')
        fi
        files="$(license_files_in "${dir}")"
        if [ -z "${files}" ]; then
          if in_list "${crate}" "${PINNED_FETCH_CRATES}"; then
            files="$(license_files_in "${LICENSE_SRC_DIR}/rust/${crate}")"
            dir="${LICENSE_SRC_DIR}/rust/${crate}"
            [ -n "${files}" ] || fail "${crate}: pinned license text missing from ${dir}"
          else
            fail "${crate}: no license file in ${dir}"
            continue
          fi
        elif in_list "${crate}" "${PINNED_FETCH_CRATES}"; then
          fail "${crate}: now ships a license file; drop it from the pinned-fetch list"
        fi
        for f in ${files}; do
          install -D -m 0644 "${dir}/${f}" "${DEST}/rust/${crate}/${f}"
          is_notice_name "${f}" && append_notice "${crate}" "${dir}/${f}"
        done
        ;;
      git+https://github.com/envoyproxy/envoy*)
        root="${dir%/source/extensions/dynamic_modules/sdk/rust}"
        [ "${root}" != "${dir}" ] || fail "${crate}: unexpected SDK layout ${dir}"
        sha256_is "${root}/LICENSE" "${ENVOY_LICENSE_SHA256}" || fail "${crate}: ${root}/LICENSE does not match ENVOY_LICENSE_SHA256"
        sha256_is "${root}/NOTICE" "${ENVOY_NOTICE_SHA256}" || fail "${crate}: ${root}/NOTICE does not match ENVOY_NOTICE_SHA256"
        case "${license}" in *Apache-2.0*) ;; *) fail "${crate}: license '${license}' is not Apache-2.0" ;; esac
        install -D -m 0644 "${root}/LICENSE" "${DEST}/rust/${crate}/LICENSE"
        install -D -m 0644 "${root}/NOTICE" "${DEST}/rust/${crate}/NOTICE"
        append_notice "${crate} (envoyproxy/envoy)" "${root}/NOTICE"
        ;;
      *)
        fail "${crate}: unexpected source ${source}"
        ;;
    esac
  done < "${WORK}/closure"

  for f in LICENSE-MIT LICENSE-APACHE COPYRIGHT; do
    install -D -m 0644 "${LICENSE_SRC_DIR}/rust/std/${f}" "${DEST}/rust/std/${f}"
  done

  # The module's NEEDED entries must all come from the declared Depends.
  readelf -d "${SO}" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' > "${WORK}/needed"
  echo "license inventory: ${SO} NEEDED: $(tr '\n' ' ' < "${WORK}/needed")"
  while IFS= read -r lib; do
    case "${lib}" in
      libc.so.6 | libm.so.6 | libpthread.so.0 | libdl.so.2 | librt.so.1 | ld-linux-x86-64.so.2 | ld-linux-aarch64.so.1) ;;
      libgcc_s.so.1) ;;
      *) fail "${SO} needs ${lib}, which neither libc6 nor libgcc-s1 provides" ;;
    esac
  done < "${WORK}/needed"
fi

# (c) SBOM reconciliation.
find "${SBOM_DIR}" -name '*.json' -type f > "${WORK}/sbom-files"
test -s "${WORK}/sbom-files"
xargs -d '\n' cat < "${WORK}/sbom-files" \
  | jq -r '.packages[]?.externalRefs[]? | select(.referenceType == "purl") | .referenceLocator' \
  | sed -e 's/?.*$//' -e 's/#.*$//' -e 's/%2[Bb]/+/g' -e 's/%40/@/g' | LC_ALL=C sort -u > "${WORK}/sbom-purls"

# golang PURL namespaces and names are lowercased in the SBOM.
sed -n 's#^pkg:golang/##p' "${WORK}/sbom-purls" | tr '[:upper:]' '[:lower:]' | LC_ALL=C sort -u > "${WORK}/sbom-go"
grep -v '^LOCAL-REPLACE ' "${WORK}/go-modules" | tr '[:upper:]' '[:lower:]' | LC_ALL=C sort -u > "${WORK}/go-modules-lc"
missing_go="$(LC_ALL=C comm -23 "${WORK}/go-modules-lc" "${WORK}/sbom-go")"
[ -z "${missing_go}" ] || fail "Go modules linked but absent from the SBOM: $(printf '%s' "${missing_go}" | tr '\n' ' ')"
extra_go="$(LC_ALL=C comm -13 "${WORK}/go-modules-lc" "${WORK}/sbom-go" | grep -v '^github.com/kgateway-dev/kgateway/v2@' | grep -v '^stdlib@' || true)"
[ -z "${extra_go}" ] || echo "license inventory: golang PURLs in the SBOM but not linked: $(printf '%s' "${extra_go}" | tr '\n' ' ')"

if [ "${RUST_MODULE}" = "true" ]; then
  awk '
    /^\[\[package\]\]/ { name = ""; next }
    /^name = /    { gsub(/"/, "", $3); name = $3; next }
    /^version = / { gsub(/"/, "", $3); if (name != "") print name "@" $3; name = "" }
  ' "${MODULES_DIR}/Cargo.lock" | LC_ALL=C sort -u > "${WORK}/lock"
  sed -n 's#^pkg:cargo/##p' "${WORK}/sbom-purls" | LC_ALL=C sort -u > "${WORK}/sbom-cargo"
  LC_ALL=C sort -u "${WORK}/closure-crates" > "${WORK}/C"
  LC_ALL=C sort -u "${WORK}/closure-members" > "${WORK}/members"
  LC_ALL=C comm -23 "${WORK}/C" "${WORK}/members" > "${WORK}/C-external"
  not_in_sbom="$(LC_ALL=C comm -23 "${WORK}/C-external" "${WORK}/sbom-cargo")"
  [ -z "${not_in_sbom}" ] || fail "shipped crates absent from the SBOM: $(printf '%s' "${not_in_sbom}" | tr '\n' ' ')"
  not_in_lock="$(LC_ALL=C comm -23 "${WORK}/sbom-cargo" "${WORK}/lock")"
  [ -z "${not_in_lock}" ] || fail "SBOM crates absent from Cargo.lock: $(printf '%s' "${not_in_lock}" | tr '\n' ' ')"
  lock_only="$(LC_ALL=C comm -23 "${WORK}/sbom-cargo" "${WORK}/C")"
  echo "license inventory: lock-only, not shipped ($(printf '%s' "${lock_only}" | grep -c . || true)): $(printf '%s' "${lock_only}" | tr '\n' ' ')"
  while IFS= read -r crate; do
    [ -d "${DEST}/rust/${crate}" ] || fail "${crate}: no rust/ directory in the license tree"
  done < "${WORK}/C-external"
fi
while IFS= read -r modver; do
  case "${modver}" in LOCAL-REPLACE*) continue ;; esac
  [ -d "${DEST}/go/${modver}" ] || fail "${modver}: no go/ directory in the license tree"
done < "${WORK}/go-modules"

# (d) MPL-2.0 source availability, then check every notice made it in.
{
  printf '==== MPL-2.0 source availability ====\n\n'
  printf 'The following Go modules are linked unmodified into /usr/bin/kgateway under the Mozilla Public\n'
  printf 'License 2.0. Their license text is under go/<module>@<version>/. The Source Code Form of each\n'
  printf 'is available from the Go module proxy:\n\n'
  for modver in ${mpl_found}; do
    mod="${modver%@*}"
    ver="${modver##*@}"
    printf '  %s %s\n    https://proxy.golang.org/%s/@v/%s.zip\n' "${mod}" "${ver}" \
      "$(printf '%s' "${mod}" | sed -E 's/([A-Z])/!\L\1/g')" "${ver}"
  done
} >> "${NOTICES}"
for mod in ${MPL_GO_MODULES}; do
  printf '%s\n' ${mpl_found} | grep -q "^${mod}@" || echo "license inventory: allowlisted MPL module ${mod} is not linked"
done
while IFS=$'\t' read -r component file; do
  first="$(grep -m1 -v '^[[:space:]]*$' "${file}" || true)"
  [ -n "${first}" ] || continue
  grep -qF -- "${first}" "${NOTICES}" || fail "${component}: NOTICE text missing from THIRD-PARTY-NOTICES.txt"
done < "${WORK}/notice-files"

rm -rf "${WORK}"
if [ "${failures}" -gt 0 ]; then
  echo "license inventory: ${failures} failure(s)" >&2
  exit 1
fi
echo "license inventory: OK, $(find "${DEST}" -type f | wc -l) files under ${DEST}"
