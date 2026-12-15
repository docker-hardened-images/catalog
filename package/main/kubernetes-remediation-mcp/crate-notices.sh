#!/bin/bash
# Write the license and notice texts of every crate the Rust extensions build
# from, and copy each tree's Cargo.lock for the cargo SBOM, so the notices and
# the SBOM come from the same trees. Usage:
#   crate-notices.sh <notices file> <lock dir> <name>=<cargo tree>...
# CARGO_HOME must be the one the builds used: the crate sources are read from
# its registry/src, where cargo extracted them. cargo metadata also fetches
# the crates only other targets use, so the step needs the network; --locked
# and the lock's checksums still pin every crate.
#
# The set is cargo's resolve for the build host's target triple. It includes
# build-script and proc-macro crates, so it covers more than is linked; it
# leaves out crates only other targets use (windows-*, wasm, ...).
set -eux -o pipefail

out=$1
locks=$2
shift 2
test "$#" -gt 0
: "${CARGO_HOME:?CARGO_HOME is required}"
host=$(rustc -vV | sed -n 's/^host: //p')
test -n "$host"

work=$(mktemp -d)
: > "$work/crates.txt"
for spec in "$@"; do
  name=${spec%%=*}
  tree=${spec#*=}
  test -f "$tree/Cargo.toml"
  test -f "$tree/Cargo.lock"
  mkdir -p "$locks/$name"
  cp "$tree/Cargo.lock" "$locks/$name/Cargo.lock"
  cargo metadata --locked --format-version 1 --filter-platform "$host" \
    --manifest-path "$tree/Cargo.toml" > "$work/$name.json"
  jq -r '
    (.resolve.nodes | map(.id)) as $ids
    | .packages[]
    | select(.source != null and (.source | startswith("registry+")))
    | select(.id as $id | $ids | index($id))
    | [.name, .version, (.license // "NONE"), (.license_file // ""), .source,
       (.manifest_path | sub("/Cargo.toml$"; ""))]
    | join("|")' "$work/$name.json" >> "$work/crates.txt"
done
sort -u "$work/crates.txt" > "$work/set.txt"
count=$(wc -l < "$work/set.txt")
test "$count" -gt 0
test "$(cut -d'|' -f1,2 "$work/set.txt" | sort -u | wc -l)" -eq "$count"

: > "$out"
while IFS='|' read -r name version license license_file source dir; do
  test -d "$dir"
  find "$dir" -maxdepth 1 -type f \( -iname 'LICENSE*' -o -iname 'LICENCE*' -o -iname 'COPYING*' \
    -o -iname 'COPYRIGHT*' -o -iname 'NOTICE*' -o -iname 'UNLICENSE*' \) | sort > "$work/files.txt"
  if [ -n "$license_file" ]; then
    test -f "$dir/$license_file"
    if ! grep -qxF "$dir/$license_file" "$work/files.txt"; then
      echo "$dir/$license_file" >> "$work/files.txt"
    fi
  fi
  if [ ! -s "$work/files.txt" ]; then
    echo "crate $name $version ships no license file in $dir" >&2
    exit 1
  fi
  {
    echo "================================================================================"
    echo "Crate: $name $version"
    echo "License: $license"
    echo "Source: $source"
    while read -r f; do
      echo
      echo "---- ${f#"$dir"/} ----"
      echo
      cat "$f"
    done < "$work/files.txt"
    echo
  } >> "$out"
done < "$work/set.txt"

test "$(grep -c '^Crate: ' "$out")" -eq "$count"
echo "wrote notices for $count crates"
