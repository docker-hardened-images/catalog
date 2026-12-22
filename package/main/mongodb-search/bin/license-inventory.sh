#!/bin/bash
# Third-party license inventory for the jars inside mongot's deploy jar. Adapted from
# package/main/consul-k8s-control-plane/license-inventory.sh, from Go modules to Maven artifacts.
#
#   license-inventory.sh collect STAGE DATA CLOSURE NOTICES DEPLOY_JAR [NAME@VERSION=DIR...]
#     For every Maven coordinate in CLOSURE/closure.tsv (written by check-bazel-graph.sh closure),
#     copies the license, notice and copying files of its jar under CLOSURE/jars/ into
#     STAGE/third_party/<group>:<artifact>@<version>/. A jar with none takes the texts its
#     license-exceptions.tsv row names. Each NAME@VERSION=DIR is a component compiled from source,
#     whose texts are the license and notice files at the root of DIR. Every native library in
#     DEPLOY_JAR must match one license-natives.tsv row, whose texts are added to the owner.
#
#   license-inventory.sh check STAGE DATA OUT SBOM_DIR
#     Classifies every collected license file with trivy's embedded offline classifier and fails
#     unless every component has a license text, every identifier is in license-allowlist.txt, and
#     the classifier agrees with the component's licenses.tsv expression. Also fails unless every
#     collected coordinate is a Maven component of the SPDX documents under SBOM_DIR and any license
#     the cataloger declares for it is within that expression. Writes OUT/third_party/ and
#     OUT/THIRD_PARTY_LICENSES.tsv.
#
# DATA/licenses.tsv:           component (group:artifact, group:artifact@version, group:*, or NAME),
#                              SPDX expression. A versioned row wins over an exact one, which wins over
#                              group:*.
# DATA/license-allowlist.txt:  one SPDX identifier per line.
# DATA/license-exceptions.tsv: component (matched like licenses.tsv), text sources, reviewer note.
#                              Required for a jar with no license file, and applied whenever present.
#                              Text sources are comma-separated; each is one of the following, and a
#                              reviewed: prefix on notices:/section: marks a text the classifier does
#                              not cover, whose licenses.tsv expression stands in for it:
#                                notices:<component>  the THIRD_PARTY_NOTICES.txt section that lists
#                                                     "* <component>:"; fails if no section lists it
#                                section:<words>      the section whose heading contains <words>, for a
#                                                     component upstream's notices do not list
#                                jar:<path>           a file in the artifact's own jar; its licenses.tsv
#                                                     expression stands in for the classifier
# DATA/license-natives.tsv:    path glob, owner group:artifact, SPDX expression, extra text sources
#                              (comma-separated notices:/section: sources, or -).
set -euo pipefail
export LC_ALL=C

die() {
  echo "license-inventory: $*" >&2
  exit 1
}

license_files='(^|/)[^/]*(LICEN[CS]E|NOTICE|COPYING)[^/]*$'
native_files='\.(so|dll|dylib|jnilib|a)$'

# Prints the THIRD_PARTY_NOTICES.txt section for a notices: or section: source.
notices_section() {
  local notices=$1 source=$2
  awk -v kind="${source%%:*}" -v key="${source#*:}" '
    function flush() { if (found) { printf "%s", buf; done = 1 } buf = ""; found = 0 }
    /^-{20,}[[:space:]]*$/ { flush(); insec = 0; next }
    /^ ?The following software is (dual-)?licensed/ { flush(); insec = 1
      if (kind == "section" && index($0, key)) found = 1 }
    !insec { next }
    kind == "notices" { line = $0; sub(/^[[:space:]]+/, "", line)
      if (index(line, "* " key ":") == 1 || index(line, "* " key " :") == 1) found = 1 }
    { buf = buf $0 "\n" }
    END { flush(); exit done ? 0 : 1 }' "${notices}" || die "THIRD_PARTY_NOTICES.txt has no section for ${source}"
}

# Prints column 2 of the first row of FILE whose key is VERSIONED, else GA, else GROUP_WILDCARD.
exception_for() {
  awk -F'\t' -v ga="$1" -v d="$2" -v g="$3" '!/^#/ && NF {
      if ($1 == d) { vd = $2 } else if ($1 == ga && ra == "") { ra = $2 } else if ($1 == g && rg == "") { rg = $2 } }
    END { print (vd != "" ? vd : (ra != "" ? ra : rg)) }' "$4"
}

# The staged jar of a coordinate; check-bazel-graph.sh closure uses the same layout.
jar_path() {
  local group artifact version classifier
  IFS=: read -r group artifact version classifier <<< "$2"
  printf '%s/jars/%s/%s-%s%s.jar' "$1" "${group}" "${artifact}" "${version}" "${classifier:+-${classifier}}"
}

notices_file() {
  printf 'THIRD_PARTY_NOTICES-%s.txt' "$(printf '%s' "${1#*:}" | tr -c 'A-Za-z0-9.-' '-')"
}

collect() {
  [ $# -ge 5 ] || die "usage: collect STAGE DATA CLOSURE NOTICES DEPLOY_JAR [NAME@VERSION=DIR...]"
  local stage=$1 data=$2 closure=$3 notices=$4 deploy=$5
  shift 5
  local exceptions=${data}/license-exceptions.tsv natives=${data}/license-natives.tsv
  local coord group artifact version classifier ga dir jar entry file source sources list n=0
  [ -s "${closure}/closure.tsv" ] || die "${closure}/closure.tsv is missing or empty"
  mkdir -p "${stage}/third_party"
  : > "${stage}/components.tsv"
  : > "${stage}/reviewed.tsv"

  while read -r coord; do
    IFS=: read -r group artifact version classifier <<< "${coord}"
    ga=${group}:${artifact}
    dir=${ga}@${version}${classifier:+:${classifier}}
    jar=$(jar_path "${closure}" "${coord}")
    [ -s "${jar}" ] || die "${coord}: ${jar} is missing"
    printf '%s\t%s\t%s\t%s\n' "${dir}" "${ga}" "maven" "${ga}@${version}" >> "${stage}/components.tsv"
    mkdir -p "${stage}/third_party/${dir}"

    # The listenablefuture exception covers only Guava's empty placeholder jar.
    if [ "${ga}" = com.google.guava:listenablefuture ] && unzip -Z1 "${jar}" | grep -v '^META-INF/'; then
      die "${dir} is no longer the empty placeholder jar"
    fi

    unzip -Z1 "${jar}" | grep -E -i "${license_files}" | grep -Ev '/$|\.(class|java|properties)$' > "${stage}/entries" || true
    while read -r entry; do
      unzip -p "${jar}" "${entry}" > "${stage}/third_party/${dir}/${entry//\//_}"
    done < "${stage}/entries"

    sources=$(exception_for "${ga}" "${ga}@${version}" "${group}:*" "${exceptions}")
    if [ -z "${sources}" ]; then
      [ -s "${stage}/entries" ] || die "${dir}: no license file in the jar and no license-exceptions.tsv row"
      continue
    fi
    IFS=, read -r -a list <<< "${sources}"
    for source in "${list[@]}"; do
      case "${source}" in
        reviewed:notices:* | reviewed:section:* | notices:* | section:*)
          file=$(notices_file "${source#reviewed:}")
          notices_section "${notices}" "${source#reviewed:}" > "${stage}/third_party/${dir}/${file}"
          ;;
        jar:*)
          entry=${source#jar:}
          file=${entry//\//_}
          unzip -p "${jar}" "${entry}" > "${stage}/third_party/${dir}/${file}" ||
            die "${dir}: license-exceptions.tsv names ${entry}, which is not in the jar"
          ;;
        *) die "${dir}: unknown text source ${source}" ;;
      esac
      case "${source}" in
        reviewed:* | jar:*) printf '%s\t%s\n' "${dir}" "${file}" >> "${stage}/reviewed.tsv" ;;
      esac
    done
    n=$((n + 1))
  done < <(awk -F'\t' '$2 != "-" { print $2 }' "${closure}/closure.tsv" | sort -u)
  echo "collect: $(wc -l < "${stage}/components.tsv") Maven coordinates, ${n} from license-exceptions.tsv"

  local spec name file
  for spec in "$@"; do
    name=${spec%%=*}
    dir=${spec#*=}
    printf '%s\t%s\t%s\t%s\n' "${name}" "${name%@*}" "source" "${name}" >> "${stage}/components.tsv"
    mkdir -p "${stage}/third_party/${name}"
    find "${dir}/" -maxdepth 1 -type f -regextype posix-extended -iregex ".*${license_files}" \
      -exec install -m 0644 {} "${stage}/third_party/${name}/" \;
    [ -n "$(ls -A "${stage}/third_party/${name}")" ] || die "${name}: no license file in ${dir}"
  done

  # Every native library maps to exactly one row, and its owner's jar holds it.
  local glob owner expr texts rowmatch
  unzip -Z1 "${deploy}" | grep -E "${native_files}" | sort > "${stage}/natives"
  [ -s "${stage}/natives" ] || die "no native library in ${deploy}"
  : > "${stage}/native-rows.tsv"
  while read -r entry; do
    rowmatch=$(awk -F'\t' -v e="${entry}" '!/^#/ && NF { g = $1; gsub(/[.+]/, "\\\\&", g); gsub(/\*/, ".*", g)
      if (e ~ ("^" g "$")) print $1 "\t" $2 "\t" $3 "\t" $4 }' "${natives}")
    [ "$(printf '%s' "${rowmatch}" | grep -c .)" -eq 1 ] || die "${entry}: matches no or several license-natives.tsv rows"
    IFS=$'\t' read -r glob owner expr texts <<< "${rowmatch}"
    dir=$(awk -F'\t' -v ga="${owner}" '$2 == ga { print $1 }' "${stage}/components.tsv")
    [ "$(printf '%s' "${dir}" | grep -c .)" -eq 1 ] || die "${entry}: owner ${owner} is not one staged coordinate"
    jar=$(awk -F'\t' -v ga="${owner}" '$2 != "-" { split($2, c, ":"); if (c[1] ":" c[2] == ga) print $2 }' \
      "${closure}/closure.tsv" | head -n 1)
    unzip -Z1 "$(jar_path "${closure}" "${jar}")" > "${stage}/owner-entries"
    grep -qxF "${entry}" "${stage}/owner-entries" || die "${entry}: not in ${owner}'s jar"
    printf '%s\t%s\t%s\t%s\n' "${glob}" "${dir}" "${expr}" "${entry}" >> "${stage}/native-rows.tsv"
  done < "${stage}/natives"
  while IFS=$'\t' read -r glob owner expr texts; do
    case "${glob}" in '#'* | '') continue ;; esac
    awk -F'\t' -v g="${glob}" '$1 == g { f = 1 } END { exit !f }' "${stage}/native-rows.tsv" ||
      die "license-natives.tsv row ${glob} matches no native library"
    dir=$(awk -F'\t' -v g="${glob}" '$1 == g { print $2; exit }' "${stage}/native-rows.tsv")
    [ "${texts}" = "-" ] && continue
    IFS=, read -r -a list <<< "${texts}"
    for source in "${list[@]}"; do
      notices_section "${notices}" "${source}" > "${stage}/third_party/${dir}/$(notices_file "${source}")"
    done
  done < "${natives}"
  echo "collect: $(wc -l < "${stage}/natives") native libraries in ${deploy##*/}"
}

# Normalizes classifier and SPDX names to one form for comparison. The classifier names the
# Unicode, Inc. ConvertUTF grant unicode_org; SPDX has no identifier for it.
normalize() {
  sed -E 's/-(only|or-later)$//; s/^unicode_org$/LicenseRef-Unicode-ConvertUTF/'
}

# Prints the AND terms of an SPDX expression that sit outside parentheses, one per line.
and_terms() {
  awk -v e="$1" 'BEGIN {
    depth = 0; term = ""
    for (i = 1; i <= length(e); i++) {
      c = substr(e, i, 1)
      if (c == "(") depth++
      if (c == ")") depth--
      if (depth == 0 && substr(e, i, 5) == " AND ") { print term; term = ""; i += 4; continue }
      term = term c
    }
    print term
  }'
}

check() {
  [ $# -eq 4 ] || die "usage: check STAGE DATA OUT SBOM_DIR"
  local stage=$1 data=$2 out=$3 sbom_dir=$4
  local allow=${data}/license-allowlist.txt pins=${data}/licenses.tsv natives=${data}/license-natives.tsv
  local f
  for f in "${stage}/components.tsv" "${allow}" "${pins}"; do
    [ -s "${f}" ] || die "${f} is missing or empty"
  done

  # trivy classifies a file only when its name looks like a license file, so each grant file is
  # classified as classify/<component>/<file>/LICENSE. NOTICE files ship but are not grants.
  local rel base
  rm -rf "${stage}/classify"
  mkdir -p "${stage}/classify" "${stage}/trivy-cache"
  (cd "${stage}/third_party" && find . -type f | sed 's|^\./||') | while read -r rel; do
    base=${rel##*/}
    if awk -F'\t' -v d="${rel%%/*}" -v f="${base}" '$1 == d && $2 == f { x = 1 } END { exit !x }' \
      "${stage}/reviewed.tsv"; then
      continue
    fi
    case "${base^^}" in
      THIRD_PARTY_NOTICES-*) ;;
      *NOTICE*) continue ;;
    esac
    mkdir -p "${stage}/classify/${rel}"
    cp "${stage}/third_party/${rel}" "${stage}/classify/${rel}/LICENSE"
  done
  trivy fs --scanners license --license-full --offline-scan --skip-db-update --skip-java-db-update \
    --skip-check-update --skip-version-check --cache-dir "${stage}/trivy-cache" --format json \
    --output "${stage}/trivy.json" "${stage}/classify" || die "trivy fs failed"
  [ -s "${stage}/trivy.json" ] || die "trivy wrote no report"
  jq -r '.Results[]? | .Licenses[]? | select(.Name != "Copyright") |
    [(.FilePath | sub("/[^/]+/LICENSE$"; "")), .Name] | @tsv' "${stage}/trivy.json" > "${stage}/classified.tsv"

  local failures=${stage}/failures.txt rows=${stage}/rows.tsv
  : > "${failures}"
  : > "${rows}"
  local dir ga origin key files ids pinned id term want got expr glob owner entry
  while IFS=$'\t' read -r dir ga origin key; do
    files=$(ls -A "${stage}/third_party/${dir}" | paste -sd, -)
    [ -n "${files}" ] || { echo "${dir}: no license text" >> "${failures}"; continue; }
    pinned=$(exception_for "${ga}" "${key}" "${ga%%:*}:*" "${pins}")
    if [ -z "${pinned}" ]; then
      echo "${dir}: not in licenses.tsv" >> "${failures}"
      continue
    fi
    # Native rows add their license to the owner's expression, once, after a parenthesized OR.
    expr=${pinned}
    while IFS=$'\t' read -r glob owner want entry; do
      [ "${owner}" = "${dir}" ] || continue
      and_terms "${expr}" | grep -qxF "${want}" && continue
      case "${expr}" in
        *" OR "*) expr="(${expr}) AND ${want}" ;;
        *) expr="${expr} AND ${want}" ;;
      esac
    done < <(sort -u -t$'\t' -k1,3 "${stage}/native-rows.tsv")
    for id in $(printf '%s\n' ${expr} | tr -d '()' | grep -vxE 'AND|OR|WITH' | sort -u); do
      grep -qxF "${id}" "${allow}" || echo "${dir}: ${id} is not in license-allowlist.txt" >> "${failures}"
    done
    # An LGPL identifier is acceptable only as one side of an OR whose other side is allowlisted.
    and_terms "${expr}" | while read -r term; do
      case "${term}" in
        *LGPL*) case "${term}" in *" OR "*) ;; *) echo "${dir}: LGPL outside an OR in '${term}'" ;; esac ;;
      esac
    done >> "${failures}"

    ids=$(awk -F'\t' -v d="${dir}" '$1 == d { print $2 }' "${stage}/classified.tsv" | normalize | sort -u)
    if awk -F'\t' -v d="${dir}" '$1 == d { x = 1 } END { exit !x }' "${stage}/reviewed.tsv"; then
      ids=$( (printf '%s\n' ${ids}; printf '%s\n' ${pinned} | tr -d '()' | grep -vxE 'AND|OR|WITH') |
        normalize | sort -u | grep .)
    fi
    if [ -z "${ids}" ]; then
      echo "${dir}: the classifier found no license in ${files}" >> "${failures}"
      continue
    fi
    # Every classified identifier is in the expression, and every AND term is backed by a text.
    want=$(printf '%s\n' ${expr} | tr -d '()' | grep -vxE 'AND|OR|WITH' | normalize | sort -u)
    got=$(printf '%s\n' ${ids} | paste -sd' ' -)
    if [ -n "$(comm -23 <(printf '%s\n' ${ids}) <(printf '%s\n' ${want}))" ]; then
      echo "${dir}: licenses.tsv says '${expr}', the classifier found '${got}'" >> "${failures}"
    fi
    and_terms "${expr}" | tr -d '()' | sort -u | while read -r term; do
      [ -n "$(comm -12 <(printf '%s\n' ${term} | grep -vxE 'AND|OR|WITH' | normalize | sort -u) <(printf '%s\n' ${ids}))" ] ||
        echo "${dir}: no text classified as '${term}' (classifier found '${got}')"
    done >> "${failures}"
    printf '%s\t%s\t%s\t%s\n' "${dir}" "${origin}" "${expr}" "${files}" >> "${rows}"
  done < "${stage}/components.tsv"

  # Every staged coordinate is a Maven component of the SPDX documents, and a license the cataloger
  # read from the jar names only identifiers of the component's expression. The cataloger also
  # reports names guessed from jar manifests and copies shaded into other jars; those are listed.
  [ -d "${sbom_dir}" ] || die "${sbom_dir} is missing"
  find "${sbom_dir}" -name '*.json' -exec jq -r '.packages[]? | . as $p | .externalRefs[]? |
    select(.referenceType == "purl") | .referenceLocator | select(startswith("pkg:maven/")) |
    [., ($p.licenseDeclared // "NOASSERTION")] | @tsv' {} + |
    sed -E 's|^pkg:maven/([^/]+)/([^@]+)@([^?#\t]+)[^\t]*|\1:\2@\3|' | sort -u > "${stage}/sbom.tsv"
  cut -f1 "${stage}/sbom.tsv" | sort -u > "${stage}/sbom.txt"
  awk -F'\t' '$3 == "maven" { print $4 }' "${stage}/components.tsv" | sort -u > "${stage}/maven.txt"
  comm -23 "${stage}/maven.txt" "${stage}/sbom.txt" | sed 's/$/: not a Maven component of the SBOM/' >> "${failures}"
  comm -13 "${stage}/maven.txt" "${stage}/sbom.txt" > "${stage}/sbom-extra.txt"

  local sbom_key sbom_license
  while IFS=$'\t' read -r sbom_key sbom_license; do
    [ "${sbom_license}" = NOASSERTION ] && continue
    dir=$(awk -F'\t' -v k="${sbom_key}" '$3 == "maven" && $4 == k { print $1; exit }' "${stage}/components.tsv")
    [ -n "${dir}" ] || continue
    expr=$(awk -F'\t' -v d="${dir}" '$1 == d { print $3; exit }' "${rows}")
    [ -n "${expr}" ] || continue
    if [ -n "$(comm -23 <(printf '%s\n' ${sbom_license} | tr -d '()' | grep -vxE 'AND|OR|WITH' | normalize | sort -u) \
      <(printf '%s\n' ${expr} | tr -d '()' | grep -vxE 'AND|OR|WITH' | normalize | sort -u))" ]; then
      echo "${dir}: the SBOM says '${sbom_license}', licenses.tsv says '${expr}'" >> "${failures}"
    fi
  done < "${stage}/sbom.tsv"

  if [ -s "${failures}" ]; then
    cat "${failures}" >&2
    die "$(wc -l < "${failures}") license problem(s); see above"
  fi

  mkdir -p "${out}"
  local tsv=${out}/THIRD_PARTY_LICENSES.tsv
  {
    echo "# Third-party components in mongot_community_deploy.jar and the FIPS jars in lib/."
    echo "# Each component's license, notice and copying files are in third_party/<component>/."
    echo "# THIRD_PARTY_NOTICES-<name>.txt is the section of upstream's THIRD_PARTY_NOTICES.txt that covers a jar"
    echo "# with no license file of its own, or a native library bundled in the jar."
    printf 'component\torigin\tlicense\tfiles\n'
    sort "${rows}"
  } > "${tsv}"
  cp -R "${stage}/third_party" "${out}/third_party"

  awk -F'\t' '!/^#/ { print $1 }' "${tsv}" | tail -n +2 | sort -u > "${stage}/inventory.txt"
  cut -f1 "${stage}/components.tsv" | sort -u | diff - "${stage}/inventory.txt" ||
    die "THIRD_PARTY_LICENSES.tsv does not match the staged components"
  echo "check: $(wc -l < "${stage}/inventory.txt") components, $(wc -l < "${stage}/maven.txt") Maven coordinates in the SBOM"
  echo "check: $(wc -l < "${stage}/sbom-extra.txt") further SBOM names from jar manifests and shaded copies:"
  sed 's/^/  /' "${stage}/sbom-extra.txt"
}

[ $# -ge 1 ] || die "usage: license-inventory.sh collect|check ..."
cmd=$1
shift
case ${cmd} in
  collect) collect "$@" ;;
  check) check "$@" ;;
  *) die "unknown command: ${cmd}" ;;
esac
