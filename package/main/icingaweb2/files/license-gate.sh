#!/bin/bash
# License inventory gate for package/main/icingaweb2.
#
#   license-gate.sh ROOT INVENTORY LICENSE_EXPRESSION DOC_DIR
#
# ROOT is the staged package root, INVENTORY is files/license-inventory.tsv
# (tree, component, sbom-identity, spdx, declared, notice; paths relative to
# ROOT, @DOC@ stands for DOC_DIR), LICENSE_EXPRESSION is the package license.
# Fails when:
#   a) a notice path is missing or empty;
#   b) the name and declared license of the packages in a staged
#      composer/installed.json differ from the inventory rows of that tree;
#   c) an SPDX-License-Identifier or "| GPLv2" style header under a component
#      tree names a license no inventory row at or below that tree carries;
#   d) the SPDX terms of the inventory differ from those of the expression.
set -euo pipefail

root=$1
inventory=$2
expression=$3
doc=$4

tmp=$(mktemp -d)
grep -v '^#' "$inventory" | sed "s|@DOC@|${doc}|g" > "$tmp/inv.tsv"
test -s "$tmp/inv.tsv"
if awk -F '\t' 'NF != 6' "$tmp/inv.tsv" | grep -q .; then
  echo "inventory rows must have 6 tab-separated columns" >&2
  exit 1
fi

terms() {
  tr ' ()' '\n\n\n' | { grep -v -x -e '' -e AND -e OR -e WITH || true; } | LC_ALL=C sort -u
}

# a) notices; awk keeps the empty declared column that read would collapse
awk -F '\t' '{print $1 "\x1f" $2 "\x1f" $6}' "$tmp/inv.tsv" > "$tmp/notices.txt"
while IFS=$'\x1f' read -r tree component notice; do
  if [ ! -f "$root/$notice" ] || [ ! -s "$root/$notice" ]; then
    echo "missing notice for $component in $tree: $notice" >&2
    exit 1
  fi
done < "$tmp/notices.txt"

# b) composer trees
find "$root" -path '*/composer/installed.json' -type f | LC_ALL=C sort > "$tmp/installed.txt"
test -s "$tmp/installed.txt"
: > "$tmp/composer-trees.txt"
while IFS= read -r json; do
  tree=${json#"$root"/}
  tree=${tree%/composer/installed.json}
  printf '%s\n' "$tree" >> "$tmp/composer-trees.txt"
  php -r '
    $j = json_decode(file_get_contents($argv[1]), true, flags: JSON_THROW_ON_ERROR);
    foreach ($j["packages"] as $p) {
      echo $p["name"], "\t", implode(" OR ", $p["license"] ?? []), PHP_EOL;
    }
  ' "$json" | LC_ALL=C sort > "$tmp/have.txt"
  awk -F '\t' -v t="$tree" '$1 == t && $5 != "-" {print $2 "\t" $5}' "$tmp/inv.tsv" | LC_ALL=C sort > "$tmp/want.txt"
  if ! diff "$tmp/want.txt" "$tmp/have.txt" > "$tmp/diff.txt"; then
    echo "composer packages in $tree differ from the license inventory (< inventory, > installed.json):" >&2
    cat "$tmp/diff.txt" >&2
    exit 1
  fi
done < "$tmp/installed.txt"
awk -F '\t' '$5 != "-" {print $1}' "$tmp/inv.tsv" | LC_ALL=C sort -u > "$tmp/inv-trees.txt"
if LC_ALL=C sort -u "$tmp/composer-trees.txt" | LC_ALL=C comm -23 "$tmp/inv-trees.txt" - | grep .; then
  echo "inventory lists composer packages for a tree without composer/installed.json" >&2
  exit 1
fi

# c) license header census per component tree
awk -F '\t' '$5 == "-" {print $1}' "$tmp/inv.tsv" | LC_ALL=C sort -u > "$tmp/component-trees.txt"
while IFS= read -r tree; do
  test -d "$root/$tree"
  {
    grep -rhoE 'SPDX-License-Identifier: *[A-Za-z0-9.+-]+( (AND|OR|WITH) [A-Za-z0-9.+-]+)*' "$root/$tree" \
      | sed -E 's/^SPDX-License-Identifier: *//; s/\.$//' || true
    grep -rhoE '\| *(AGPLv3|GPLv[23]\+?)( *\*/)? *$' "$root/$tree" \
      | sed -E 's/^\| *//; s/ *(\*\/)? *$//' \
      | sed -e 's/^AGPLv3$/AGPL-3.0-only/' -e 's/^GPLv2+$/GPL-2.0-or-later/' -e 's/^GPLv2$/GPL-2.0-only/' \
        -e 's/^GPLv3+$/GPL-3.0-or-later/' -e 's/^GPLv3$/GPL-3.0-only/' || true
  } | terms > "$tmp/found.txt"
  awk -F '\t' -v t="$tree" '$1 == t || index($1, t "/") == 1 {print $4}' "$tmp/inv.tsv" | terms > "$tmp/allowed.txt"
  if LC_ALL=C comm -23 "$tmp/found.txt" "$tmp/allowed.txt" | grep .; then
    echo "license headers under $tree name licenses missing from its inventory rows" >&2
    exit 1
  fi
done < "$tmp/component-trees.txt"

# d) inventory terms equal the package license terms
cut -f4 "$tmp/inv.tsv" | terms > "$tmp/inv-terms.txt"
printf '%s\n' "$expression" | terms > "$tmp/expr-terms.txt"
if ! diff "$tmp/inv-terms.txt" "$tmp/expr-terms.txt"; then
  echo "license expression terms differ from the inventory terms (< inventory, > expression)" >&2
  exit 1
fi

rm -r "$tmp"
echo "license inventory gate passed"
