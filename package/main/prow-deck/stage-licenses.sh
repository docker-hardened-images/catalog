#!/bin/bash
# Third-party notices for one Go binary this package ships.
#
#   GO_UPSTREAM_VERSION=X.Y.Z stage-licenses.sh BINARY MAIN_PACKAGE LICENSE_ROOT NAME PRODUCT_LICENSE
#
# Runs in the module's work-dir with the module graph the binary was built
# from (go/hermetic@v1 empties the module cache for each graph, so it runs
# right after that graph's builds). Writes, below LICENSE_ROOT:
#
#   NAME/LICENSE                         the product's own license
#   NAME/MODULES.txt                     path, version, license family, notice files
#   NAME/SOURCES                         where each MPL-2.0 module's source is obtained
#   NAME/LICENSES                        SPDX IDs of the product, the Go standard library
#                                        and every module, one per line
#   third_party/NAME/go/                 Go standard library LICENSE, PATENTS and vendored grants
#   third_party/NAME/<module>@<version>/ notices on every linked package path of the module
#
# Fails unless the module set in the binary's build info (with replacements)
# equals `go list -deps` for MAIN_PACKAGE, every module has a root license,
# and every license file falls in the allowlist.
set -euo pipefail
export LC_ALL=C
trap 'echo "stage-licenses: command failed at line $LINENO" >&2' ERR

die() {
	echo "stage-licenses: $*" >&2
	exit 1
}

[ $# -eq 5 ] || die "usage: stage-licenses.sh BINARY MAIN_PACKAGE LICENSE_ROOT NAME PRODUCT_LICENSE"
binary=$1
main_pkg=$2
lic_root=$3
name=$4
product_license=$5

go_notices=${GO_NOTICES:-/go/src/go-license}
work=$(mktemp -d)
meta=$lic_root/$name
third=$lic_root/third_party/$name

test -x "$binary"
test -s "$product_license"
test -n "${GO_UPSTREAM_VERSION:-}"
test "$(go env GOVERSION)" = "go${GO_UPSTREAM_VERSION}"
grep -q 'Copyright 2009 The Go Authors' "$go_notices/LICENSE"
grep -q 'Additional IP Rights Grant (Patents)' "$go_notices/PATENTS"

notice_files() {
	find "$1" -maxdepth 1 -type f ! -name '*.go' \( -iname 'LICENSE*' -o -iname 'LICENCE*' -o -iname 'COPYING*' \
		-o -iname 'NOTICE*' -o -iname 'PATENTS*' -o -iname 'AUTHORS*' \)
}

root_license() {
	find "$1" -maxdepth 1 -type f ! -name '*.go' \( -iname 'LICENSE*' -o -iname 'LICENCE*' -o -iname 'COPYING*' \) | sort | head -n 1
}

is_license_file() {
	case "$(basename "$1" | tr '[:lower:]' '[:upper:]')" in
	LICENSE* | LICENCE* | COPYING*) return 0 ;;
	*) return 1 ;;
	esac
}

# Allowlist: Apache-2.0, MIT, BSD-2-Clause, BSD-3-Clause, ISC, MPL-2.0.
license_family() {
	if grep -q 'Mozilla Public License' "$1"; then
		echo MPL-2.0
	elif grep -q 'Apache License' "$1"; then
		echo Apache-2.0
	elif grep -q 'Permission is hereby granted, free of charge' "$1"; then
		echo MIT
	elif grep -q 'Permission to use, copy, modify, and/or distribute' "$1"; then
		echo ISC
	elif grep -q 'Redistribution and use' "$1" && grep -qi 'Neither the name' "$1"; then
		echo BSD-3-Clause
	elif grep -q 'Redistribution and use' "$1"; then
		echo BSD-2-Clause
	else
		echo other
	fi
}

# Module cache paths encode each upper-case letter as "!" plus its lower-case form.
escape_path() {
	printf '%s\n' "$1" | awk '{out=""; for (i = 1; i <= length($0); i++) {c = substr($0, i, 1); if (c ~ /[A-Z]/) out = out "!" tolower(c); else out = out c}; print out}'
}

# Build info: one row per dependency, "path version" or "path version => rpath rversion".
go version -m "$binary" | awk -F'\t' '
	function flush() { if (row != "") print row; row = "" }
	$2 == "dep" { flush(); row = $3 " " $4; next }
	$2 == "=>" { row = row " => " $3 (($4 != "") ? " " $4 : ""); next }
	{ flush() }
	END { flush() }' | sort -u > "$work/bin-mods.txt"
test -s "$work/bin-mods.txt"

# Package graph of the same build: package dir, module path, version, module dir.
CGO_ENABLED=0 go list -deps \
	-f '{{with .Module}}{{if not .Main}}{{.Path}} {{.Version}}{{with .Replace}} => {{.Path}}{{with .Version}} {{.}}{{end}}{{end}}{{end}}{{end}}' \
	"$main_pkg" | awk 'NF' | sort -u > "$work/dep-mods.txt"
diff "$work/bin-mods.txt" "$work/dep-mods.txt"

CGO_ENABLED=0 go list -deps \
	-f '{{if .Module}}{{if not .Module.Main}}{{.Dir}} {{.Module.Path}} {{.Module.Version}} {{.Module.Dir}}{{end}}{{end}}' \
	"$main_pkg" | awk 'NF' | sort -u > "$work/dep-pkgs-raw.txt"

# In vendor mode go list reports no module directory; the module root is vendor/<path>.
vendor_root=$(pwd)/vendor
awk -v v="$vendor_root" 'NF == 3 {print $1, $2, $3, v "/" $2; next} {print}' "$work/dep-pkgs-raw.txt" > "$work/dep-pkgs.txt"
awk '{print $2, $3, $4}' "$work/dep-pkgs.txt" | sort -u > "$work/dep-mod-dirs.txt"
test "$(wc -l < "$work/dep-mod-dirs.txt")" -eq "$(wc -l < "$work/bin-mods.txt")"

install -d "$meta" "$third/go"
install -m 0644 "$product_license" "$meta/LICENSE"
install -m 0644 "$go_notices/LICENSE" "$go_notices/PATENTS" "$third/go/"

CGO_ENABLED=0 go list -deps -f '{{if .Standard}}{{.ImportPath}}{{end}}' "$main_pkg" |
	awk -F/ '$1=="vendor" && $2=="golang.org" && $3=="x" {print $4}' | sort -u > "$work/std-vendor.txt"
test -s "$work/std-vendor.txt"
goroot=$(go env GOROOT)
while read -r mod; do
	dest=$third/go/vendor/golang.org/x/$mod
	install -d "$dest"
	install -m 0644 "$goroot/src/vendor/golang.org/x/$mod/LICENSE" "$goroot/src/vendor/golang.org/x/$mod/PATENTS" "$dest/"
done < "$work/std-vendor.txt"

while read -r path version mdir; do
	test -d "$mdir" || die "module directory $mdir of $path $version is missing"
	[ -n "$(root_license "$mdir")" ] || die "no root license for $path $version in $mdir"
done < "$work/dep-mod-dirs.txt"

: > "$work/notices.txt"
while read -r dir path version mdir; do
	case "$dir" in
	"$mdir" | "$mdir"/*) ;;
	*) die "$dir is outside module root $mdir" ;;
	esac
	d=$dir
	while :; do
		notice_files "$d" | awk -v p="$path" -v v="$version" -v m="$mdir" '{print p, v, m, substr($0, length(m) + 2)}' >> "$work/notices.txt"
		[ "$d" = "$mdir" ] && break
		d=$(dirname "$d")
	done
done < "$work/dep-pkgs.txt"
sort -u "$work/notices.txt" > "$work/notices-sorted.txt"

while read -r path version mdir rel; do
	if is_license_file "$mdir/$rel"; then
		family=$(license_family "$mdir/$rel")
		[ "$family" != other ] || die "license outside the allowlist: $path@$version $rel"
	fi
	dest=$third/$path@$version/$(dirname "$rel")
	install -d "$dest"
	install -m 0644 "$mdir/$rel" "$dest/"
done < "$work/notices-sorted.txt"

modules=$meta/MODULES.txt
sources=$meta/SOURCES
: > "$modules"
printf '%s\n' \
	"Modules under the Mozilla Public License 2.0 compiled into $name, all unmodified." \
	'Columns: module path, version, status, module source archive, go.sum hash.' \
	'' > "$sources"
while read -r path version mdir; do
	family=$(license_family "$(root_license "$mdir")")
	files=$(awk -v p="$path" -v v="$version" '$1==p && $2==v {print $4}' "$work/notices-sorted.txt" | paste -sd, -)
	test -n "$files"
	printf '%s\t%s\t%s\t%s\n' "$path" "$version" "$family" "$files" >> "$modules"
	if [ "$family" = MPL-2.0 ]; then
		if grep -qF "$path $version =>" "$work/bin-mods.txt"; then
			die "MPL-2.0 module $path $version is replaced; ship the replacement source"
		fi
		escaped=$(escape_path "$path")
		hash=$(go version -m "$binary" | awk -F'\t' -v p="$path" -v v="$version" '$2=="dep" && $3==p && $4==v {print $5}')
		test -n "$hash"
		printf '%s\t%s\tunmodified\thttps://proxy.golang.org/%s/@v/%s.zip\t%s\n' \
			"$path" "$version" "$escaped" "$version" "$hash" >> "$sources"
	fi
done < "$work/dep-mod-dirs.txt"

test "$(wc -l < "$modules")" -eq "$(wc -l < "$work/bin-mods.txt")"
while read -r path version _; do
	test -d "$third/$path@$version"
done < "$work/bin-mods.txt"

product_family=$(license_family "$product_license")
[ "$product_family" != other ] || die "product license outside the allowlist: $product_license"
{
	echo "$product_family"
	echo BSD-3-Clause
	cut -f3 "$modules"
} | sort -u > "$meta/LICENSES"
rm -r "$work"
