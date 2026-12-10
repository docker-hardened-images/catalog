#!/bin/bash
# Writes one SPDX document with a package per library that the LibreOffice
# tree has compiled in (see bundled.txt). Fails when a library's tarball is
# missing from download.lst, when its version cannot be read, or when its
# evidence is missing from the installed tree.
#
# Usage: sbom-bundled.sh <download.lst> <bundled.txt> <tree> <output.json>
set -eu -o pipefail

lst="$1"
table="$2"
tree="$3"
out="$4"

value() {
	local v
	v=$(grep -E "^$1 := " "${lst}" | head -n1 | sed -E 's/^[A-Z0-9_]+ := //')
	test -n "${v}"
	# Resolve $(NAME) references, for example LIBXML_VERSION_MICRO.
	while [[ "${v}" =~ \$\(([A-Z0-9_]+)\) ]]; do
		v="${v//\$\(${BASH_REMATCH[1]}\)/$(value "${BASH_REMATCH[1]}")}"
	done
	printf '%s' "${v}"
}

packages=""
relationships=""
while IFS= read -r line; do
	case "${line}" in '#'* | '') continue ;; esac
	name=$(cut -d'|' -f1 <<<"${line}")
	var=$(cut -d'|' -f2 <<<"${line}")
	re=$(cut -d'|' -f3 <<<"${line}")
	purl=$(cut -d'|' -f4 <<<"${line}")
	license=$(cut -d'|' -f5 <<<"${line}")
	file=$(cut -d'|' -f6 <<<"${line}")
	evidence=$(cut -d'|' -f7- <<<"${line}")

	tarball=$(value "${var}")
	version=$(grep -oE "${re}" <<<"${tarball}" | sed -E "s/${re}/\\1/")
	if [ -z "${version}" ]; then
		echo "${name}: no version in ${var}=${tarball}" >&2
		exit 1
	fi
	test -f "${tree}/${file}" || {
		echo "${name}: ${file} is not in the tree" >&2
		exit 1
	}
	if [ "${evidence}" != "-" ]; then
		pattern="${evidence//@V@/${version//./\\.}}"
		strings -n 4 "${tree}/${file}" | grep -E "${pattern}" >/dev/null || {
			echo "${name} ${version}: '${pattern}' not found in ${file}" >&2
			exit 1
		}
	fi
	echo "${name} ${version} ${purl}${version}" >&2

	id="SPDXRef-${name//[^A-Za-z0-9.-]/-}"
	packages="${packages}${packages:+,}{\"name\":\"${name}\",\"SPDXID\":\"${id}\",\"versionInfo\":\"${version}\",\"downloadLocation\":\"NOASSERTION\",\"filesAnalyzed\":false,\"licenseConcluded\":\"NOASSERTION\",\"licenseDeclared\":\"${license}\",\"externalRefs\":[{\"referenceCategory\":\"PACKAGE-MANAGER\",\"referenceType\":\"purl\",\"referenceLocator\":\"${purl}${version}\"}]}"
	relationships="${relationships}${relationships:+,}{\"spdxElementId\":\"SPDXRef-DOCUMENT\",\"relatedSpdxElement\":\"${id}\",\"relationshipType\":\"DESCRIBES\"}"
done <"${table}"

install -d "$(dirname "${out}")"
printf '{"spdxVersion":"SPDX-2.3","dataLicense":"CC0-1.0","SPDXID":"SPDXRef-DOCUMENT","name":"SPDX document for the libraries bundled in LibreOffice","documentNamespace":"https://dhi.docker.com/spdx/libreoffice-bundled","creationInfo":{"creators":["Organization: Docker, Inc.","Tool: dhi/build"],"created":"1970-01-01T00:00:00Z"},"packages":[%s],"relationships":[%s]}\n' \
	"${packages}" "${relationships}" >"${out}"
