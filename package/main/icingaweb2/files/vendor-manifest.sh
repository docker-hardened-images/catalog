#!/bin/bash
# Composer vendor-tree manifest for package/main/icingaweb2.
#
#   vendor-manifest.sh generate VENDOR_DIR COMPOSER_LOCK OUT_DIR
#     writes OUT_DIR/vendor.inventory and OUT_DIR/vendor.sha256sums
#   vendor-manifest.sh check VENDOR_DIR COMPOSER_LOCK MANIFEST_DIR
#     fails unless VENDOR_DIR matches the lock and the committed manifest
#
# vendor.inventory lists every file, symlink and directory under VENDOR_DIR as
# `<type> <path>`, symlinks as `l <path> -> <target>`; vendor.sha256sums holds every regular file of
# the inventory. Composer's generated files are excluded from both and checked
# on their own: autoload.php, composer/ (a fixed file set) and bin/ (exactly the
# proxies of the locked packages' bin entries).
set -euo pipefail

mode=$1
vendor=$(cd "$2" && pwd)
lock=$(realpath "$3")
dir=$(cd "$4" && pwd)

composer_files='ClassLoader.php
InstalledVersions.php
LICENSE
autoload_classmap.php
autoload_namespaces.php
autoload_psr4.php
autoload_real.php
autoload_static.php
installed.json
installed.php
platform_check.php'

check_generated() {
  test -s "$vendor/autoload.php"
  test ! -L "$vendor/autoload.php"

  actual=$(find "$vendor/composer" -mindepth 1 -printf '%y %P\n' | LC_ALL=C sort)
  expected=$(printf '%s\n' "$composer_files" | sed 's/^/f /')
  if [ -e "$vendor/composer/autoload_files.php" ]; then
    expected=$(printf '%s\nf autoload_files.php\n' "$expected")
  fi
  expected=$(printf '%s\n' "$expected" | LC_ALL=C sort)
  if [ "$actual" != "$expected" ]; then
    echo "unexpected files in $vendor/composer:" >&2
    diff <(printf '%s\n' "$expected") <(printf '%s\n' "$actual") >&2 || true
    exit 1
  fi

  bins=$(php -r '
    $lock = json_decode(file_get_contents($argv[1]), true, flags: JSON_THROW_ON_ERROR);
    foreach ($lock["packages"] as $p) {
      foreach ($p["bin"] ?? [] as $b) {
        echo basename($b), PHP_EOL;
      }
    }
  ' "$lock" | LC_ALL=C sort -u)
  if [ -z "$bins" ]; then
    test ! -e "$vendor/bin"
    test ! -L "$vendor/bin"
  else
    actual=$(find "$vendor/bin" -mindepth 1 -printf '%P\n' | LC_ALL=C sort)
    if [ "$actual" != "$bins" ]; then
      echo "$vendor/bin does not hold exactly the locked bin proxies" >&2
      diff <(printf '%s\n' "$bins") <(printf '%s\n' "$actual") >&2 || true
      exit 1
    fi
  fi

  other=$(find "$vendor" -mindepth 1 ! -type f ! -type l ! -type d -print -quit)
  test -z "$other"
}

check_lock_fidelity() {
  php -r '
    $lock = json_decode(file_get_contents($argv[1]), true, flags: JSON_THROW_ON_ERROR);
    $installed = json_decode(file_get_contents($argv[2]), true, flags: JSON_THROW_ON_ERROR);
    $key = fn ($p) => $p["name"] . " " . $p["version"] . " " . ($p["dist"]["reference"] ?? "-");
    $want = array_map($key, $lock["packages"]);
    $have = array_map($key, $installed["packages"]);
    sort($want);
    sort($have);
    if ($want !== $have) {
      fwrite(STDERR, "installed.json differs from the lock\n");
      fwrite(STDERR, "lock only: " . implode(", ", array_diff($want, $have)) . "\n");
      fwrite(STDERR, "installed only: " . implode(", ", array_diff($have, $want)) . "\n");
      exit(1);
    }
    if ($installed["dev"] !== false) {
      fwrite(STDERR, "installed.json records a dev install\n");
      exit(1);
    }
  ' "$lock" "$vendor/composer/installed.json"
}

write_manifest() {
  out=$1
  find "$vendor" -mindepth 1 \( -type l -printf '%y %P -> %l\n' \) -o \( \( -type f -o -type d \) -printf '%y %P\n' \) \
    | LC_ALL=C sort \
    | grep -v -E '^[fld] (autoload\.php|composer|bin)( |/|$)' > "$out/vendor.inventory"
  test -s "$out/vendor.inventory"
  sed -n 's/^f //p' "$out/vendor.inventory" > "$out/files.txt"
  test -s "$out/files.txt"
  (cd "$vendor" && while IFS= read -r f; do sha256sum -- "$f"; done) < "$out/files.txt" > "$out/vendor.sha256sums"
  rm "$out/files.txt"
}

case "$mode" in
  generate)
    check_generated
    check_lock_fidelity
    write_manifest "$dir"
    ;;
  check)
    check_generated
    check_lock_fidelity
    (cd "$vendor" && sha256sum -c --strict --quiet "$dir/vendor.sha256sums")
    tmp=$(mktemp -d)
    write_manifest "$tmp"
    diff "$dir/vendor.inventory" "$tmp/vendor.inventory"
    diff "$dir/vendor.sha256sums" "$tmp/vendor.sha256sums"
    diff <(sed -n 's/^f //p' "$dir/vendor.inventory") \
      <(sed 's/^[0-9a-f]\{64\}  //' "$dir/vendor.sha256sums")
    rm -r "$tmp"
    ;;
  *)
    echo "usage: $0 generate|check VENDOR_DIR COMPOSER_LOCK DIR" >&2
    exit 2
    ;;
esac
