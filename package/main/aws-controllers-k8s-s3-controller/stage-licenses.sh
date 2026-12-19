#!/bin/bash
# License tree of the ack-s3-controller binary, reconciled against what was compiled into it.
#
#   stage-licenses.sh BUILDINFO PACKAGES MAP NOTICES SOURCE DEST OUT
#
#   BUILDINFO  `go version -m` of the shipped binary.
#   PACKAGES   `go list -deps -f "$PACKAGE_FORMAT"` of MAIN_PACKAGE, run with the binary's GOOS, GOARCH and GOFIPS140.
#   MAP        license-map.tsv (format in its header).
#   NOTICES    directory holding the pinned Go LICENSE and PATENTS.
#   SOURCE     upstream checkout; its LICENSE, NOTICE and ATTRIBUTION.md go to the tree root.
#   DEST       license tree to create.
#   OUT        receives deps.tsv (path, version and map expression of every dep) for the SBOM check.
#
# Environment: MAIN_MODULE, MAIN_PACKAGE, VERSION, COMMIT_SHA, GO_VERSION (go<version>), FIPS (true or false),
# GO_FIPS140_VERSION, PACKAGE_LICENSE, GOROOT and GOMODCACHE.
#
# The script fails on a dep missing from either inventory, a module or legal file the map does not list, a map row or
# file that no longer applies, a file-header grant that no module text covers, and a license identifier set that
# differs from PACKAGE_LICENSE.
#
# PACKAGE_FORMAT, the go list template PACKAGES is produced with:
#   {{.Standard}}|{{if .Module}}{{.Module.Path}}|{{.Module.Version}}|{{.Module.Main}}|{{.Module.Dir}}{{else}}|||{{end}}|{{.Dir}}|{{join .GoFiles " "}}|{{join .SFiles " "}}
set -euo pipefail
export LC_ALL=C

die() {
	echo "stage-licenses: $*" >&2
	exit 1
}

[ "$#" -eq 7 ] || die "usage: stage-licenses.sh BUILDINFO PACKAGES MAP NOTICES SOURCE DEST OUT"
BUILDINFO=$1
PACKAGES=$2
MAP=$3
NOTICES=$4
SOURCE=$5
DEST=$6
OUT=$7
for v in MAIN_MODULE MAIN_PACKAGE VERSION COMMIT_SHA GO_VERSION FIPS GO_FIPS140_VERSION PACKAGE_LICENSE GOROOT GOMODCACHE; do
	[ -n "${!v:-}" ] || die "$v is not set"
done
case $FIPS in
true | false) ;;
*) die "FIPS must be true or false, not $FIPS" ;;
esac
for f in "$BUILDINFO" "$PACKAGES" "$MAP" "$NOTICES/LICENSE" "$NOTICES/PATENTS" "$SOURCE/LICENSE"; do
	[ -s "$f" ] || die "$f is missing or empty"
done
[ ! -e "$DEST" ] || die "$DEST already exists"
mkdir -p "$OUT"
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT

# Every file name that is a license, notice or patent grant. Go and assembly sources never are.
find_legal() {
	find "$@" -type f \( -iname 'licen[cs]e*' -o -iname 'copying*' -o -iname 'notice*' -o -iname 'patents*' \) \
		! -name '*.go' ! -name '*.s'
}

# The license identifiers a text grants, one per line. A copyleft text fails.
detect_ids() {
	tr -s '[:space:]' ' ' < "$1" > "$work/norm.txt"
	if grep -qiE 'GNU (Lesser |Library |Affero )?General Public|Mozilla Public License' "$work/norm.txt"; then
		die "copyleft text in $1"
	fi
	if grep -qF 'Apache License' "$work/norm.txt" && grep -qF 'Version 2.0' "$work/norm.txt"; then
		echo Apache-2.0
	fi
	if grep -qF 'Permission is hereby granted, free of charge' "$work/norm.txt"; then
		echo MIT
	fi
	if grep -qF 'Permission to use, copy, modify, and/or distribute' "$work/norm.txt"; then
		echo ISC
	fi
	if grep -qF 'Redistribution and use' "$work/norm.txt"; then
		if grep -qF 'endorse or promote' "$work/norm.txt"; then
			echo BSD-3-Clause
		else
			echo BSD-2-Clause
		fi
	fi
}

# check_text FILE DECLARED_IDS... checks that FILE grants every declared identifier and appends what it grants to
# $work/detected.txt.
check_text() {
	local file=$1 id
	shift
	detect_ids "$file" > "$work/ids.txt"
	for id in "$@"; do
		grep -qxF "$id" "$work/ids.txt" || die "$file does not carry the $id text its map row declares"
	done
	cat "$work/ids.txt" >> "$work/detected.txt"
}

# 1. Build info of the shipped binary.
gov=$(sed -n '1s/^.*: //p' "$BUILDINFO")
[ "$gov" = "$GO_VERSION" ] || die "binary built with $gov, want $GO_VERSION"
awk -F'\t' 'NR > 1 && ($1 != "" || $2 !~ /^(path|mod|dep|build|=>)$/) { print; bad = 1 } END { exit bad }' "$BUILDINFO" \
	|| die "unexpected build info rows"
if awk -F'\t' '$2 == "=>" { found = 1 } END { exit !found }' "$BUILDINFO"; then
	die "replaced modules need their own license mapping"
fi
[ "$(awk -F'\t' '$2 == "path" { print $3 }' "$BUILDINFO")" = "$MAIN_PACKAGE" ] || die "path row is not $MAIN_PACKAGE"
[ "$(awk -F'\t' '$2 == "mod"' "$BUILDINFO" | wc -l)" -eq 1 ] || die "want exactly one mod row"
[ "$(awk -F'\t' '$2 == "mod" { print $3 }' "$BUILDINFO")" = "$MAIN_MODULE" ] || die "mod row is not $MAIN_MODULE"
modver=$(awk -F'\t' '$2 == "mod" { print $4 }' "$BUILDINFO")
case $modver in
"(devel)" | "v$VERSION" | "v$VERSION+dirty") ;;
*) die "main module version $modver is not (devel), v$VERSION or v$VERSION+dirty" ;;
esac
rev=$(awk -F'\t' '$2 == "build" && index($3, "vcs.revision=") == 1 { print substr($3, 14) }' "$BUILDINFO")
[ -z "$rev" ] || [ "$rev" = "$COMMIT_SHA" ] || die "vcs.revision $rev is not $COMMIT_SHA"
gofips=$(awk -F'\t' '$2 == "build" && index($3, "GOFIPS140=") == 1 { print substr($3, 11) }' "$BUILDINFO")
if [ "$FIPS" = true ]; then
	[ "$gofips" = "$GO_FIPS140_VERSION" ] || die "GOFIPS140 is '$gofips', want $GO_FIPS140_VERSION"
else
	[ -z "$gofips" ] || die "GOFIPS140=$gofips on a non-FIPS build"
fi
awk -F'\t' '$2 == "dep" { print $3 " " $4 }' "$BUILDINFO" | sort > "$work/dbin.txt"
[ -s "$work/dbin.txt" ] || die "no dep rows"
if awk -v m="$MAIN_MODULE" '$1 == m { found = 1 } END { exit !found }' "$work/dbin.txt"; then
	die "the main module is a dep row"
fi

# 2. Compiled packages, by class.
fipsdir=$GOMODCACHE/golang.org/fips140@$GO_FIPS140_VERSION
: > "$work/third.txt"
: > "$work/fipspkgs.txt"
nstd=0
while IFS='|' read -r std mpath mver mmain mdir dir gofiles sfiles extra; do
	[ -z "${extra:-}" ] || die "malformed package row for $dir"
	[ -n "$dir" ] || die "package row without a directory"
	if [ "$std" = true ]; then
		[ -z "$mpath" ] || die "standard package $dir has module $mpath"
		case $dir/ in
		"$GOROOT"/src/*) nstd=$((nstd + 1)) ;;
		"$fipsdir"/*) echo "$dir" >> "$work/fipspkgs.txt" ;;
		*) die "standard package $dir is neither under $GOROOT/src nor under $fipsdir" ;;
		esac
		continue
	fi
	[ "$std" = false ] || die "bad Standard field '$std' for $dir"
	[ -n "$mpath" ] || die "non-standard package $dir has no module"
	if [ "$mmain" = true ]; then
		[ "$mpath" = "$MAIN_MODULE" ] || die "main module $mpath is not $MAIN_MODULE"
		continue
	fi
	[ -n "$mver" ] && [ -n "$mdir" ] || die "module $mpath of $dir has no version or directory"
	case $dir in
	"$mdir") rel=. ;;
	"$mdir"/*) rel=${dir#"$mdir"/} ;;
	*) die "$dir is not under its module directory $mdir" ;;
	esac
	printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$mpath" "$mver" "$mdir" "$rel" "$gofiles" "$sfiles" >> "$work/third.txt"
done < "$PACKAGES"
[ "$nstd" -gt 0 ] || die "no standard library packages"
if [ "$FIPS" = true ]; then
	[ -s "$work/fipspkgs.txt" ] || die "no package compiled from $fipsdir"
else
	[ ! -s "$work/fipspkgs.txt" ] || die "non-FIPS build compiles packages from $fipsdir"
fi

# 3. The two inventories of third-party modules must agree.
cut -f1,2 "$work/third.txt" | tr '\t' ' ' | sort -u > "$work/dlist.txt"
if ! cmp -s "$work/dbin.txt" "$work/dlist.txt"; then
	diff "$work/dbin.txt" "$work/dlist.txt" >&2 || true
	die "go version -m deps (<) and go list modules (>) differ"
fi

# 4. Each dep against its map row.
awk -F'\t' '/^#/ || NF == 0 { next } NF != 6 { print "line " NR ": " NF " fields"; bad = 1 } END { exit bad }' "$MAP" \
	|| die "map rows need 6 tab-separated fields"
awk -F'\t' '!/^#/ && NF { print $1 }' "$MAP" | sort > "$work/maprows.txt"
[ -z "$(uniq -d "$work/maprows.txt")" ] || die "duplicate map rows: $(uniq -d "$work/maprows.txt" | tr '\n' ' ')"
awk '{ print $1 }' "$work/dbin.txt" | sort > "$work/deppaths.txt"
unmapped=$(comm -23 "$work/deppaths.txt" "$work/maprows.txt" | tr '\n' ' ')
[ -z "$unmapped" ] || die "modules with no license-map row: $unmapped"
stale=$(comm -13 "$work/deppaths.txt" "$work/maprows.txt" | tr '\n' ' ')
[ -z "$stale" ] || die "license-map rows for modules not compiled in: $stale"

# list_entries FIELD splits a comma-separated map field into one entry per line; "-" is empty.
list_entries() {
	[ "$1" = - ] || printf '%s\n' "$1" | tr ',' '\n'
}

# A directory applies to a compiled package when it is that package's directory or one of its ancestors.
applies() {
	local d=$1
	[ "$d" = . ] && return 0
	awk -v d="$d" '$0 == d || index($0, d "/") == 1 { found = 1 } END { exit !found }' "$work/pkgdirs.txt"
}

: > "$work/allids.txt"
: > "$OUT/deps.tsv"
while read -r mpath mver; do
	row=$(awk -F'\t' -v m="$mpath" '$1 == m' "$MAP")
	IFS=$'\t' read -r _ expr root nested headers excluded <<< "$row"
	mdir=$(awk -F'\t' -v m="$mpath" '$1 == m { print $3; exit }' "$work/third.txt")
	out=$DEST/modules/$mpath@$mver
	awk -F'\t' -v m="$mpath" '$1 == m { print $4 }' "$work/third.txt" | sort -u > "$work/pkgdirs.txt"
	: > "$work/declared.txt"
	: > "$work/detected.txt"

	# Root legal files: exactly the listed ones.
	: > "$work/listed.txt"
	while IFS= read -r e; do
		f=${e%%=*}
		ids=
		[ "$f" = "$e" ] || ids=${e#*=}
		echo "$f" >> "$work/listed.txt"
		[ -f "$mdir/$f" ] || die "$mpath@$mver: listed root file $f is missing"
		case $f in
		[Ll][Ii][Cc][Ee][Nn][CcSs][Ee]* | [Cc][Oo][Pp][Yy][Ii][Nn][Gg]*)
			[ -n "$ids" ] || die "$mpath@$mver: license file $f declares no identifier"
			;;
		esac
		read -r -a idlist <<< "$ids"
		check_text "$mdir/$f" "${idlist[@]}"
		[ -z "$ids" ] || printf '%s\n' "${idlist[@]}" >> "$work/declared.txt"
		install -D -m 0644 "$mdir/$f" "$out/$f"
	done < <(list_entries "$root")
	find_legal "$mdir" -mindepth 1 -maxdepth 1 | sed "s#^$mdir/##" | sort > "$work/actual.txt"
	sort -o "$work/listed.txt" "$work/listed.txt"
	if ! cmp -s "$work/listed.txt" "$work/actual.txt"; then
		die "$mpath@$mver: root legal files are '$(tr '\n' ' ' < "$work/actual.txt")', the map lists '$(tr '\n' ' ' < "$work/listed.txt")'"
	fi
	grep -qiE '^(licen[cs]e|copying)' "$work/actual.txt" || die "$mpath@$mver has no root license file"

	# Nested legal files: listed when a compiled package sits at or under them, excluded otherwise.
	: > "$work/applicable.txt"
	: > "$work/notapplicable.txt"
	find_legal "$mdir" -mindepth 2 ! -path '*/testdata/*' ! -path "$mdir/.github/*" | sed "s#^$mdir/##" | sort |
		while IFS= read -r f; do
			if applies "$(dirname "$f")"; then
				echo "$f" >> "$work/applicable.txt"
			else
				echo "$f" >> "$work/notapplicable.txt"
			fi
		done
	: > "$work/listed.txt"
	while IFS= read -r e; do
		f=${e%%=*}
		ids=
		[ "$f" = "$e" ] || ids=${e#*=}
		echo "$f" >> "$work/listed.txt"
		[ -f "$mdir/$f" ] || die "$mpath@$mver: listed nested file $f is missing"
		case $(basename "$f") in
		[Ll][Ii][Cc][Ee][Nn][CcSs][Ee]* | [Cc][Oo][Pp][Yy][Ii][Nn][Gg]*)
			[ -n "$ids" ] || die "$mpath@$mver: license file $f declares no identifier"
			;;
		esac
		read -r -a idlist <<< "$ids"
		check_text "$mdir/$f" "${idlist[@]}"
		[ -z "$ids" ] || printf '%s\n' "${idlist[@]}" >> "$work/declared.txt"
		install -D -m 0644 "$mdir/$f" "$out/$f"
	done < <(list_entries "$nested")
	sort -o "$work/listed.txt" "$work/listed.txt"
	if ! cmp -s "$work/listed.txt" "$work/applicable.txt"; then
		die "$mpath@$mver: nested legal files that apply are '$(tr '\n' ' ' < "$work/applicable.txt")', the map lists '$(tr '\n' ' ' < "$work/listed.txt")'"
	fi
	list_entries "$excluded" | sort > "$work/listed.txt"
	if ! cmp -s "$work/listed.txt" "$work/notapplicable.txt"; then
		die "$mpath@$mver: nested legal files outside compiled packages are '$(tr '\n' ' ' < "$work/notapplicable.txt")', the map excludes '$(tr '\n' ' ' < "$work/listed.txt")'"
	fi

	# File headers that grant a license no applicable module text carries.
	: > "$work/flagged.txt"
	# The grants each legal file of the module carries, by directory. A package is covered by the files in its
	# directory and its ancestors.
	: > "$work/legalflags.txt"
	find_legal "$mdir" | sed "s#^$mdir/##" | sort | while IFS= read -r f; do
		tr -s '[:space:]' ' ' < "$mdir/$f" > "$work/norm.txt"
		has=
		grep -qF 'Redistribution and use' "$work/norm.txt" && has="$has bsd"
		grep -qF 'Permission is hereby granted' "$work/norm.txt" && has="$has mit"
		grep -qF 'Permission to use, copy' "$work/norm.txt" && has="$has isc"
		printf '%s\t%s\n' "$(dirname "$f")" "$has" >> "$work/legalflags.txt"
	done
	while IFS=$'\t' read -r rel gofiles sfiles; do
		need=$(awk -F'\t' -v rel="$rel" '
			$1 == "." || $1 == rel || index(rel, $1 "/") == 1 { has = has " " $2 }
			END {
				if (has !~ /bsd/) printf " bsd"
				if (has !~ /mit/) printf " mit"
				if (has !~ /isc/) printf " isc"
			}' "$work/legalflags.txt")
		pdir=$mdir
		[ "$rel" = . ] || pdir=$mdir/$rel
		# One pass per package: each file's header ends at its package clause, or at the first assembly directive.
		awk -v dir="$pdir" -v rel="$rel" -v files="$gofiles $sfiles" -v need="$need" '
			BEGIN {
				n = split(files, f, " ")
				for (i = 1; i <= n; i++) {
					path = dir "/" f[i]
					stop = f[i] ~ /\.s$/ ? "^(TEXT|GLOBL|DATA|#include)" : "^package "
					why = ""
					while ((r = getline line < path) > 0) {
						if (line ~ stop) break
						l = tolower(line)
						if (l ~ /gnu (lesser |library |affero )?general public|mozilla public license/) why = why " copyleft"
						if (need ~ /bsd/ && l ~ /bsd-style|redistribution and use/) why = why " bsd"
						if (need ~ /mit/ && l ~ /mit[- ]style|mit license|permission is hereby granted/) why = why " mit"
						if (need ~ /isc/ && l ~ /isc license|permission to use, copy/) why = why " isc"
						if (line ~ /SPDX-License-Identifier/) why = why " spdx"
					}
					if (r < 0) { print "MISSING " path; exit 1 }
					close(path)
					if (why != "") print (rel == "." ? "" : rel "/") f[i] "\t" why
				}
			}' > "$work/hdrflags.txt" || die "cannot read $(sed -n 's/^MISSING //p' "$work/hdrflags.txt")"
		if grep -q 'copyleft' "$work/hdrflags.txt"; then
			die "$mpath@$mver: copyleft grant in the header of $(grep copyleft "$work/hdrflags.txt" | cut -f1 | tr '\n' ' ')"
		fi
		cut -f1 "$work/hdrflags.txt" >> "$work/flagged.txt"
	done < <(awk -F'\t' -v m="$mpath" '$1 == m { print $4 "\t" $5 "\t" $6 }' "$work/third.txt" | sort -u)
	sort -o "$work/flagged.txt" "$work/flagged.txt"
	: > "$work/listed.txt"
	while IFS= read -r e; do
		f=${e%%=*}
		rest=${e#*=}
		ids=${rest%%=*}
		phrase=${rest#*=}
		[ -n "$f" ] && [ -n "$ids" ] && [ -n "$phrase" ] && [ "$phrase" != "$rest" ] \
			|| die "$mpath: header entry '$e' is not path=identifiers=phrase"
		echo "$f" >> "$work/listed.txt"
		[ -f "$mdir/$f" ] || die "$mpath@$mver: header grant file $f is missing"
		stop='^package '
		case $f in *.s) stop='^(TEXT|GLOBL|DATA|#include)' ;; esac
		awk -v stop="$stop" '$0 ~ stop { exit } { print }' "$mdir/$f" > "$work/hdr.txt"
		grep -qF "$phrase" "$work/hdr.txt" || die "$mpath@$mver: header of $f no longer says '$phrase'"
		read -r -a idlist <<< "$ids"
		printf '%s\n' "${idlist[@]}" >> "$work/declared.txt"
		printf '%s\n' "${idlist[@]}" >> "$work/detected.txt"
		install -D -m 0644 "$work/hdr.txt" "$out/$f.LICENSE"
	done < <(list_entries "$headers")
	sort -o "$work/listed.txt" "$work/listed.txt"
	if ! cmp -s "$work/listed.txt" "$work/flagged.txt"; then
		die "$mpath@$mver: compiled files whose header grants a license no module text carries are '$(tr '\n' ' ' < "$work/flagged.txt")', the map lists '$(tr '\n' ' ' < "$work/listed.txt")'"
	fi

	# The row expression is the conjunction of what its files declare, and covers every text found.
	sort -u -o "$work/declared.txt" "$work/declared.txt"
	sort -u -o "$work/detected.txt" "$work/detected.txt"
	want=$(awk 'NR > 1 { printf " AND " } { printf "%s", $0 }' "$work/declared.txt")
	[ "$expr" = "$want" ] || die "$mpath: map expression '$expr', its files declare '$want'"
	extra=$(comm -13 "$work/declared.txt" "$work/detected.txt" | tr '\n' ' ')
	[ -z "$extra" ] || die "$mpath@$mver: texts grant $extra, which the map row does not declare"
	cat "$work/declared.txt" >> "$work/allids.txt"
	printf '%s\t%s\t%s\n' "$mpath" "$mver" "$expr" >> "$OUT/deps.tsv"
done < "$work/dbin.txt"

# 5. Go standard library, and the FIPS snapshot when the binary uses one.
cmp "$NOTICES/LICENSE" "$GOROOT/src/vendor/golang.org/x/net/LICENSE" || die "pinned Go LICENSE differs from the toolchain's"
cmp "$NOTICES/PATENTS" "$GOROOT/src/vendor/golang.org/x/net/PATENTS" || die "pinned Go PATENTS differs from the toolchain's"
: > "$work/detected.txt"
check_text "$NOTICES/LICENSE" BSD-3-Clause
grep -qF 'Additional IP Rights Grant (Patents)' "$NOTICES/PATENTS" || die "the pinned PATENTS is not the Go patent grant"
install -D -m 0644 "$NOTICES/LICENSE" "$DEST/go/LICENSE"
install -D -m 0644 "$NOTICES/PATENTS" "$DEST/go/PATENTS"
echo BSD-3-Clause >> "$work/allids.txt"
if [ "$FIPS" = true ]; then
	zip=$GOROOT/lib/fips140/$gofips.zip
	[ -f "$zip" ] || die "$zip is missing"
	unzip -p "$zip" "golang.org/fips140@$gofips/LICENSE" > "$work/fips-LICENSE"
	cmp "$work/fips-LICENSE" "$NOTICES/LICENSE" || die "the FIPS snapshot LICENSE differs from the Go LICENSE"
	install -D -m 0644 "$work/fips-LICENSE" "$DEST/go/fips140@$gofips/LICENSE"
	echo BSD-3-Clause >> "$work/allids.txt"
fi

# Upstream attribution, at the tree root.
: > "$work/detected.txt"
check_text "$SOURCE/LICENSE" Apache-2.0
for f in LICENSE NOTICE ATTRIBUTION.md; do
	[ -s "$SOURCE/$f" ] || die "upstream $f is missing"
	install -D -m 0644 "$SOURCE/$f" "$DEST/$f"
done
echo Apache-2.0 >> "$work/allids.txt"

# 6. The package license is exactly the identifiers found.
sort -u -o "$work/allids.txt" "$work/allids.txt"
printf '%s\n' "$PACKAGE_LICENSE" | awk '{ n = split($0, a, / AND /); for (i = 1; i <= n; i++) print a[i] }' | sort -u > "$work/pkgids.txt"
if grep -qvE '^[A-Za-z0-9.-]+$' "$work/pkgids.txt"; then
	die "PACKAGE_LICENSE '$PACKAGE_LICENSE' is not a conjunction of identifiers"
fi
if ! cmp -s "$work/allids.txt" "$work/pkgids.txt"; then
	die "package license '$PACKAGE_LICENSE', the payload grants '$(tr '\n' ' ' < "$work/allids.txt")'"
fi
sort -o "$OUT/deps.tsv" "$OUT/deps.tsv"
[ "$(wc -l < "$OUT/deps.tsv")" -eq "$(wc -l < "$work/dbin.txt")" ] || die "deps.tsv is incomplete"
echo "stage-licenses: $(wc -l < "$OUT/deps.tsv") modules reconciled; FIPS snapshot: ${gofips:-none}"
