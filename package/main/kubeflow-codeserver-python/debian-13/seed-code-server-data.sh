#!/bin/sh
set -eu

seed=/usr/share/kubeflow-codeserver-python/code-server-data
xdg_data_home=${XDG_DATA_HOME:-"$HOME/.local/share"}
data_dir=$xdg_data_home/code-server
extensions=$data_dir/extensions

if [ -L "$extensions" ] || { [ -e "$extensions" ] && [ ! -d "$extensions" ]; }; then
    exit 0
fi
if [ -d "$extensions" ]; then
    entries=$(ls -Aq -- "$extensions")
    [ -z "$entries" ] || exit 0
fi

mkdir -p -m 0770 -- "$xdg_data_home"
mkdir -p -m 0755 -- "$data_dir"
# Publish the complete tree at once; a failed copy can be retried on startup.
staging=$(mktemp -d -- "$data_dir/.seed.XXXXXXXX")
trap 'rm -rf -- "$staging"' EXIT
cp -a --no-preserve=ownership -- "$seed/extensions" "$staging/extensions"
# A directory rename can replace an empty directory, but not a nonempty one or a symlink.
if error=$(mv --no-copy -fT -- "$staging/extensions" "$extensions" 2>&1); then
    exit 0
else
    status=$?
fi
# Another start may have published the complete seed since our emptiness check.
# Do not mistake a symlink or an unpopulated destination for a successful publish.
if [ ! -L "$extensions" ] && [ -d "$extensions" ] && [ -f "$extensions/extensions.json" ]; then
    exit 0
fi
printf '%s\n' "$error" >&2
exit "$status"
