#!/bin/bash
# Print the SPDX expression of the ktls-utils sources compiled into tlshd and
# write the SPDX line of each compiled file that carries one to NOTICE.
#
# Usage: tlshd-license.sh TLSHD_BUILD_DIR NOTICE
#
# The files are read from the automake dependency file of every object built
# (.deps/tlshd-<source>.Po). Files without an SPDX line must carry the
# "Free Software Foundation; version 2" grant (GPL-2.0-only); the two headers
# with an SPDX line must carry exactly the expressions known below. Any other
# file, or a changed SPDX line, fails until this script is re-derived.
set -euo pipefail

dir=$1
notice=$2
cd "${dir}"

netlink='SPDX-License-Identifier: ((GPL-2.0 WITH Linux-syscall-note) OR BSD-3-Clause)'
quic='SPDX-License-Identifier: GPL-2.0+ WITH Linux-syscall-note'

set -- tlshd-*.o
test -f "$1"
files=$(for obj in "$@"; do
	po=".deps/${obj%.o}.Po"
	test -f "${po}"
	sed -e 's/\\$//' "${po}" | tr ' \t' '\n\n' | sed 's/:$//' | grep -E '\.(c|h)$' | grep -v '^/'
done | sort -u)
test -n "${files}"

expr=GPL-2.0-only
extra=""
: > "${notice}"
for f in ${files}; do
	case "${f}" in
	../../config.h) continue ;;
	*/*)
		echo "tlshd-license: unexpected file ${f}" >&2
		exit 1
		;;
	esac
	spdx=$(grep -o -m1 'SPDX-License-Identifier:.*[^ */]' "${f}" || true)
	if [ -z "${spdx}" ]; then
		grep -q 'Free Software Foundation; version 2' "${f}"
		continue
	fi
	case "${f}:${spdx}" in
	"netlink.h:${netlink}") extra="${extra}1" ;;
	"quic.h:${quic}") extra="${extra}2" ;;
	*)
		echo "tlshd-license: ${f} carries an unknown grant: ${spdx}" >&2
		exit 1
		;;
	esac
	echo "src/tlshd/${f}: ${spdx}" >> "${notice}"
done
case "${extra}" in *1*) expr="${expr} AND ((GPL-2.0-only WITH Linux-syscall-note) OR BSD-3-Clause)" ;; esac
case "${extra}" in *2*) expr="${expr} AND (GPL-2.0-or-later WITH Linux-syscall-note)" ;; esac
echo "${expr}"
