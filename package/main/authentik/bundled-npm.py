"""Stages the package.json of every npm package that web/dist bundles.

The web UI ships as esbuild output, not node_modules, so cataloguing node_modules lists every build and test tool.
The source maps and the assets esbuild copies out of node_modules name the packages that actually ship.

Usage: bundled-npm.py <web directory> <output directory>
"""

import json
import os
import pathlib
import re
import shutil
import sys

web = pathlib.Path(sys.argv[1]).resolve()
out = pathlib.Path(sys.argv[2])
dist = web / "dist"


def package_root(parts):
    i = len(parts) - 1 - parts[::-1].index("node_modules")
    width = 2 if parts[i + 1].startswith("@") else 1
    return parts[: i + 1 + width]


def installed(root):
    """The installed copy of the package a source path names.

    Dependencies publish source maps that point into their own build trees (webpack://<library>/node_modules/...,
    node_modules/.aspect_rules_js/...), which do not exist here; those resolve by package name.
    """
    if (root / "package.json").is_file():
        return root
    name = root.parts[-2:] if root.parts[-2].startswith("@") else root.parts[-1:]
    for modules in (web / "node_modules", web / "node_modules" / ".pnpm" / "node_modules"):
        if (modules.joinpath(*name) / "package.json").is_file():
            return modules.joinpath(*name)
    print(f"bundled but not installed: {'/'.join(name)} ({root})")
    return None


named = set()
maps = list(dist.rglob("*.map"))
for source_map in maps:
    data = json.loads(source_map.read_text())
    base = source_map.parent / (data.get("sourceRoot") or "")
    for source in data.get("sources") or []:
        webpack = re.match(r"^webpack://[^/]*/(.*)$", source)
        if webpack:
            path = pathlib.Path(os.path.normpath(web / webpack[1]))
        else:
            # The CSS pipeline records sources as css-process:/absolute/path.
            path = pathlib.Path(os.path.normpath(base / re.sub(r"^[A-Za-z][\w+.-]*:", "", source)))
        if "node_modules" in path.parts:
            named.add(pathlib.Path(*package_root(path.parts)))

for asset in dist.rglob("*"):
    parts = asset.relative_to(dist).parts
    if asset.is_file() and "node_modules" in parts[:-1]:
        root = package_root(parts)
        named.add(web.joinpath(*root[root.index("node_modules") :]))

roots = {root for root in map(installed, named) if root}

staged = set()
for root in sorted(roots):
    manifest = json.loads((root / "package.json").read_text())
    key = f"{manifest['name']}@{manifest['version']}"
    dest = out / key / "node_modules" / manifest["name"] / "package.json"
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(root / "package.json", dest)
    staged.add(key)

if not maps or not staged:
    sys.exit(f"no bundled npm packages found ({len(maps)} source maps under {dist})")
print(f"{len(staged)} bundled npm packages from {len(maps)} source maps")
