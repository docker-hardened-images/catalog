#!/bin/bash
# Third-party license inventory for the Go binary this package ships.
#
#   license-inventory.sh collect STAGE DATA PACKAGE BINARY
#     Run in the module root after the build. Records every dependency module@version that `go version -m` reports
#     for BINARY and copies that module's license, notice and patents files out of vendor/ into
#     STAGE/third_party/<module>@<version>/. `go mod vendor` copies those files from the module root and from every
#     directory between it and a vendored package, so a grant that covers only a subtree (yaml.v3's NOTICE,
#     goyaml.v2's LICENSE.libyaml) is found next to the packages `go list -deps PACKAGE` links and keeps its path
#     relative to the module root. A module replaced by another module uses the replacement's version; vendor/ keeps
#     it under the replaced path.
#
#   license-inventory.sh check STAGE DATA OUT SOURCE
#     Classifies every collected grant file with trivy's embedded offline license classifier and fails unless every
#     module has a license file, every license found is in DATA/license-allowlist.txt, and the classifier agrees with
#     the module's row in DATA/licenses.tsv. Writes OUT/third_party/ and OUT/THIRD_PARTY_LICENSES.tsv, then checks that
#     the inventory rows equal the collected module set in both directions. SOURCE names where the source is.
#
#   license-inventory.sh verify STAGE OUT
#     Run in the module root after check. Fails unless every file under OUT/third_party/ is byte-identical to the
#     vendored file it was copied from.
#
# DATA/licenses.tsv:           module, SPDX expression covering every grant file collected for the module. A
#                              module@version row wins over the path row for a version whose license files differ.
# DATA/license-allowlist.txt:  one SPDX identifier per line.
# DATA/license-exceptions.tsv: module, file relative to the module root, SPDX expression; module is a path or a
#                              module@version. The expression is the reviewed license of that file and replaces the
#                              classifier for it. Each row needs reviewer sign-off.
set -euo pipefail
export LC_ALL=C

die() {
	echo "license-inventory: $*" >&2
	exit 1
}

# Prints "path<TAB>version<TAB>vendor-path" for each dependency of a binary, after applying its replacement.
binary_deps() {
	go version -m "$1" | awk -F'\t' '
		function flush() { if (path != "") print path "\t" ver "\t" orig; path = "" }
		$2 == "dep" { flush(); path = $3; ver = $4; orig = $3; next }
		$2 == "=>" { if ($4 == "" || $3 ~ /^\.\.?\//) { print "local replacement: " orig > "/dev/stderr"; exit 1 }
			path = $3; ver = $4; next }
		{ flush() }
		END { flush() }'
}

# The module directory of a path under third_party/: everything up to the first component that holds the version.
module_dir() {
	sed -E 's|^([^@]*@[^/]*)/.*$|\1|'
}

# Package directories also hold source, so a file such as kube-openapi's validation/spec/license.go is not a grant.
is_meta() {
	case "${1,,}" in
	*.go | *.s | *.c | *.h | *.proto) return 1 ;;
	licen[cs]e* | copying* | notice* | patents* | unlicense*) return 0 ;;
	esac
	return 1
}

is_grant() {
	case "${1,,}" in
	licen[cs]e* | copying* | unlicense*) return 0 ;;
	esac
	return 1
}

collect() {
	[ $# -eq 4 ] || die "usage: collect STAGE DATA PACKAGE BINARY"
	local stage=$1 data=$2 pkg=$3 bin=$4
	[ -f "$data/license-exceptions.tsv" ] || die "$data/license-exceptions.tsv is missing"
	[ -x "$bin" ] || die "$bin is not an executable"
	[ -f vendor/modules.txt ] || die "$(pwd)/vendor/modules.txt is missing; run collect in the vendored module root"
	mkdir -p "$stage/third_party"
	touch "$stage/modules.tsv"

	local name
	name=$(basename "$bin")
	binary_deps "$bin" > "$stage/deps.tmp" || die "$bin: cannot read its dependencies"
	test -s "$stage/deps.tmp" || die "$bin: go version -m lists no dependencies"
	go list -deps -f '{{with .Module}}{{if not .Main}}{{.Path}}{{"\t"}}{{$.Dir}}{{end}}{{end}}' "$pkg" \
		> "$stage/pkgdirs.tmp" || die "go list -deps $pkg failed"

	local path ver orig dest root dir f rel found
	while IFS=$'\t' read -r path ver orig; do
		[ -n "$path" ] && [ -n "$ver" ] || die "$bin: unparsable dependency line"
		printf '%s\t%s\t%s\t%s\n' "$path" "$ver" "$name" "$orig" >> "$stage/modules.tsv"
		dest=$stage/third_party/$path@$ver
		[ -d "$dest" ] && continue
		mkdir -p "$dest"
		root=$(pwd)/vendor/$orig
		test -d "$root" || die "$path@$ver: $root is not vendored"
		found=0
		while IFS= read -r dir; do
			found=1
			case "$dir/" in
			"$root"/*) ;;
			*) die "$orig: package directory $dir is outside $root" ;;
			esac
			while :; do
				for f in "$dir"/* "$dir"/.[!.]*; do
					[ -f "$f" ] || continue
					is_meta "$(basename "$f")" || continue
					rel=${f#"$root"/}
					[ -e "$dest/$rel" ] && continue
					install -D -m 0644 "$f" "$dest/$rel"
				done
				[ "$dir" = "$root" ] && break
				dir=$(dirname "$dir")
			done
		done < <(awk -F'\t' -v m="$orig" '$1 == m { print $2 }' "$stage/pkgdirs.tmp" | sort -u)
		[ "$found" -eq 1 ] || die "$path@$ver: go list -deps $pkg links no package from it"
	done < "$stage/deps.tmp"
	rm "$stage/deps.tmp" "$stage/pkgdirs.tmp"
}

check() {
	[ $# -eq 4 ] || die "usage: check STAGE DATA OUT SOURCE"
	local stage=$1 data=$2 out=$3 source=$4
	local allow=$data/license-allowlist.txt pins=$data/licenses.tsv exceptions=$data/license-exceptions.tsv
	local f
	for f in "$stage/modules.tsv" "$allow" "$pins"; do
		[ -s "$f" ] || die "$f is missing or empty"
	done
	[ -f "$exceptions" ] || die "$exceptions is missing"

	sort -u "$stage/modules.tsv" > "$stage/modules.sorted"
	cut -f1,2 "$stage/modules.sorted" | sort -u > "$stage/expected.tsv"

	# trivy classifies a file only when its name looks like a license file, so each grant file is classified as
	# classify/<module>@<version>/<file>/LICENSE. NOTICE and PATENTS files are shipped but are not grants. A file
	# with a license-exceptions.tsv row is not classified; the row's identifiers stand in for it.
	local rel mdir file excepted
	rm -rf "$stage/classify"
	mkdir -p "$stage/classify" "$stage/trivy-cache"
	: > "$stage/excepted.tsv"
	(cd "$stage/third_party" && find . -type f | sed 's|^\./||') | while read -r rel; do
		mdir=$(printf '%s' "$rel" | module_dir)
		file=${rel#"$mdir"/}
		excepted=$(awk -F'\t' -v p="${mdir%@*}" -v d="$mdir" -v f="$file" \
			'($1 == p || $1 == d) && $2 == f { print $3; exit }' "$exceptions")
		if [ -n "$excepted" ]; then
			printf '%s\n' $excepted | tr -d '()' | grep -vxE 'AND|OR|WITH|' |
				awk -v d="$mdir" '{ print d "\t" $0 }' >> "$stage/excepted.tsv"
			continue
		fi
		is_grant "$(basename "$rel")" || continue
		mkdir -p "$stage/classify/$rel"
		cp "$stage/third_party/$rel" "$stage/classify/$rel/LICENSE"
	done
	trivy fs --scanners license --license-full --offline-scan --skip-db-update --skip-java-db-update \
		--skip-check-update --skip-version-check --cache-dir "$stage/trivy-cache" --format json \
		--output "$stage/trivy.json" "$stage/classify" || die "trivy fs failed"
	[ -s "$stage/trivy.json" ] || die "trivy wrote no report"
	jq -r '.Results[]? | .Licenses[]? | [(.FilePath | capture("^(?<d>[^@]*@[^/]*)/").d), .Name] | @tsv' \
		"$stage/trivy.json" > "$stage/classified.tsv"
	cat "$stage/excepted.tsv" >> "$stage/classified.tsv"
	test -s "$stage/classified.tsv" || die "the classifier found no license in any module"

	local failures=$stage/failures.txt rows=$stage/rows.tsv
	: > "$failures"
	: > "$rows"
	local path ver dir files ids id got pinned want bins
	while IFS=$'\t' read -r path ver; do
		dir=$path@$ver
		files=$(cd "$stage/third_party/$dir" && find . -type f | sed 's|^\./||' | sort | paste -sd, -)
		if [ -z "$files" ]; then
			echo "$dir: no license file in any vendored directory of a linked package" >> "$failures"
			continue
		fi
		ids=$(awk -F'\t' -v d="$dir" '$1 == d { print $2 }' "$stage/classified.tsv" | sort -u)
		if [ -z "$ids" ]; then
			echo "$dir: the classifier found no license in $files" >> "$failures"
			continue
		fi
		for id in $ids; do
			grep -qxF "$id" "$allow" || echo "$dir: $id is not in license-allowlist.txt" >> "$failures"
		done
		got=$(printf '%s\n' $ids | paste -sd' ' - | sed 's/ / AND /g')
		pinned=$(awk -F'\t' -v d="$dir" '$1 == d { print $2; exit }' "$pins")
		if [ -z "$pinned" ]; then
			pinned=$(awk -F'\t' -v p="$path" '$1 == p { print $2; exit }' "$pins")
		fi
		if [ -z "$pinned" ]; then
			printf '%s: not in licenses.tsv; the classifier found:\n%s\t%s\n' "$dir" "$path" "$got" >> "$failures"
			continue
		fi
		want=$(printf '%s\n' $pinned | tr -d '()' | grep -vxE 'AND|OR|WITH|' | sort -u)
		if [ "$want" != "$ids" ]; then
			echo "$dir: licenses.tsv says '$pinned', the classifier found '$got'" >> "$failures"
			continue
		fi
		bins=$(awk -F'\t' -v p="$path" -v v="$ver" '$1 == p && $2 == v { print $3 }' "$stage/modules.sorted" |
			sort -u | paste -sd, -)
		printf '%s\t%s\t%s\t%s\t%s\n' "$path" "$ver" "$bins" "$pinned" "$files" >> "$rows"
	done < "$stage/expected.tsv"

	local pinned_path
	awk -F'\t' '!/^#/ && NF { sub(/@.*/, "", $1); print $1 }' "$pins" | sort -u | while read -r pinned_path; do
		cut -f1 "$stage/expected.tsv" | grep -qxF "$pinned_path" ||
			echo "license-inventory: warning: $pinned_path is in licenses.tsv but not compiled into this build" >&2
	done

	if [ -s "$failures" ]; then
		cat "$failures" >&2
		die "$(wc -l < "$failures") license problem(s); see above"
	fi

	mkdir -p "$out"
	local tsv=$out/THIRD_PARTY_LICENSES.tsv
	{
		echo "# Third-party Go modules compiled into: $(cut -f3 "$stage/modules.sorted" | sort -u | paste -sd' ' -)"
		echo "# Each module's license, notice and patents files are in third_party/<module>@<version>/, at their"
		echo "# path relative to the module root."
		echo "# Source: $source"
		printf 'module\tversion\tbinaries\tlicense\tfiles\n'
		cat "$rows"
	} > "$tsv"
	cp -R "$stage/third_party" "$out/third_party"

	awk -F'\t' '!/^#/ { print $1 "\t" $2 }' "$tsv" | tail -n +2 | sort -u > "$stage/inventory.tsv"
	diff "$stage/expected.tsv" "$stage/inventory.tsv" || die "THIRD_PARTY_LICENSES.tsv does not match the compiled modules"
	local dirs
	dirs=$(cd "$out/third_party" && find . -mindepth 1 -type f | sed 's|^\./||' | module_dir | sort -u | wc -l)
	[ "$dirs" -eq "$(wc -l < "$stage/expected.tsv")" ] || die "third_party/ does not hold one directory per module"
}

verify() {
	[ $# -eq 2 ] || die "usage: verify STAGE OUT"
	local stage=$1 out=$2
	[ -s "$stage/modules.tsv" ] || die "$stage/modules.tsv is missing or empty"
	[ -d "$out/third_party" ] || die "$out/third_party is missing"
	local path ver orig rel checked=0
	while IFS=$'\t' read -r path ver orig; do
		while IFS= read -r rel; do
			cmp "$out/third_party/$path@$ver/$rel" "$(pwd)/vendor/$orig/$rel" ||
				die "$path@$ver/$rel differs from vendor/$orig/$rel"
			checked=$((checked + 1))
		done < <(cd "$out/third_party/$path@$ver" && find . -type f | sed 's|^\./||')
	done < <(cut -f1,2,4 "$stage/modules.tsv" | sort -u)
	[ "$checked" -gt 0 ] || die "no file under $out/third_party was checked"
	echo "license-inventory: $checked file(s) under $out/third_party match vendor/"
}

[ $# -ge 1 ] || die "usage: license-inventory.sh collect|check|verify ..."
cmd=$1
shift
case $cmd in
collect) collect "$@" ;;
check) check "$@" ;;
verify) verify "$@" ;;
*) die "unknown command: $cmd" ;;
esac
