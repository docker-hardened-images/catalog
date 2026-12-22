#!/bin/bash
set -euo pipefail

archives=$1
semver_version=$2

jq -e --arg version "$semver_version" '
  [.packages | to_entries[] | select(.key | test("(^|/)node_modules/semver$")) | .value.version] == [$version]
' package-lock.json
npm ci
test "$(node -p 'require(require.resolve("semver/package.json", { paths: [require.resolve("@perses-dev/plugin-system/package.json")] })).version')" = "$semver_version"

scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

federation_contract() {
  jq -eS '{
    id, name,
    entry: (.metaData.remoteEntry | {type}),
    exposes: ([.exposes[] | {id, name, path}] | sort_by(.id)),
    shared: ([.shared[] | {id, name, version, requiredVersion}] | sort_by(.id))
  }' "$1"
}

semver_chunks() {
  find "$1" -name '*.js' -exec sh -c 'grep -alF SEMVER_SPEC_VERSION "$@" || test "$?" -eq 1' sh {} +
}

shopt -s nullglob
files=("$archives"/*.tar.gz)
test "${#files[@]}" -eq 30
rebuilt=0
for archive in "${files[@]}"; do
  filename=${archive##*/}
  name=${filename%-*}
  version=${filename#"$name"-}
  version=${version%.tar.gz}
  workspace=${name,,}
  payload="$scratch/$name"
  mkdir "$payload"
  tar -xzf "$archive" -C "$payload"
  manifest="$payload/mf-manifest.json"
  shares=$(jq -er '[.shared[] | select(.name == "@perses-dev/plugin-system")] | length' "$manifest")
  case "$name" in
    HeatMapChart|HistogramChart|StaticListVariable)
      test "$shares" -eq 0
      hits=$(semver_chunks "$payload")
      test -z "$hits"
      continue
      ;;
  esac

  test "$shares" -eq 1
  test "$(jq -er '.version' "$workspace/package.json")" = "$version"
  test "$(jq -eS . "$payload/package.json")" = "$(jq -eS . "$workspace/package.json")"
  hits=$(semver_chunks "$payload")
  old_chunk=$(jq -er '.shared[] | select(.name == "@perses-dev/plugin-system") | .assets.js.sync | select(length == 1) | .[0]' "$manifest")
  test "$hits" = "$payload/$old_chunk"

  npm run build-mf --workspace "$workspace"
  dist="$workspace/dist"
  before=$(federation_contract "$manifest")
  after=$(federation_contract "$dist/mf-manifest.json")
  test "$before" = "$after"
  new_chunk=$(jq -er '.shared[] | select(.name == "@perses-dev/plugin-system") | .assets.js.sync | select(length == 1) | .[0]' "$dist/mf-manifest.json")
  hits=$(semver_chunks "$dist/__mf")
  test "$hits" = "$dist/$new_chunk"
  grep -aqF 'WHITESPACE_CHARACTERS' "$dist/$new_chunk"

  # Replace the complete federation tree and both manifests together. Keep the
  # independently shipped lib, schemas, CUE dependencies, and package metadata.
  rm -r "$payload/__mf"
  cp -a "$dist/__mf" "$dist/mf-manifest.json" "$dist/mf-stats.json" "$payload/"
  (
    cd "$payload"
    tar --sort=name --mtime="@${SOURCE_DATE_EPOCH:?}" --owner=0 --group=0 -cf - -- *
  ) | gzip -n > "$scratch/$filename"
  mv "$scratch/$filename" "$archive"
  printf '%s: rebuilt %s with semver %s\n' "$filename" "$new_chunk" "$semver_version"
  rebuilt=$((rebuilt + 1))
done
test "$rebuilt" -eq 27
