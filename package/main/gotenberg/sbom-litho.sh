#!/bin/bash
# Writes the SPDX document for litho, which gotenberg and lok compile in.
# litho is AGPL-3.0-only; its sole copyright holder lets Gotenberg ship it
# under MIT (see README.md).
#
# Usage: sbom-litho.sh <module version, for example v0.0.24> <output.json>
set -eu -o pipefail

version="$1"
out="$2"
[[ "${version}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]

install -d "$(dirname "${out}")"
printf '{"spdxVersion":"SPDX-2.3","dataLicense":"CC0-1.0","SPDXID":"SPDXRef-DOCUMENT","name":"SPDX document for litho %s","documentNamespace":"https://dhi.docker.com/spdx/litho-%s","creationInfo":{"creators":["Organization: Docker, Inc.","Tool: dhi/build"],"created":"1970-01-01T00:00:00Z"},"packages":[{"name":"litho","SPDXID":"SPDXRef-litho","versionInfo":"%s","downloadLocation":"https://github.com/gotenberg/litho","filesAnalyzed":false,"licenseConcluded":"NOASSERTION","licenseDeclared":"AGPL-3.0-only OR MIT","externalRefs":[{"referenceCategory":"PACKAGE-MANAGER","referenceType":"purl","referenceLocator":"pkg:golang/github.com/gotenberg/litho@%s"}]}],"relationships":[{"spdxElementId":"SPDXRef-DOCUMENT","relatedSpdxElement":"SPDXRef-litho","relationshipType":"DESCRIBES"}]}\n' \
	"${version}" "${version}" "${version#v}" "${version#v}" >"${out}"
