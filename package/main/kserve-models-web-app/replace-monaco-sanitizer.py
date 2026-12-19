"""Replace Monaco 0.33.0's prebuilt DOMPurify without changing the editor."""

import json
import os
import re
import tarfile
from pathlib import Path

source = Path(os.environ["SOURCE_DIR"])
version = os.environ["DOMPURIFY_VERSION"]
static = source / "models-web-app/frontend/dist/default"
monaco = static / "assets/monaco-editor"
vendor = source / "dompurify"

with tarfile.open(source / "dompurify.tgz", "r:gz") as archive:
    vendor.mkdir()
    for name in ("package.json", "LICENSE", "LICENSE-MPL"):
        (vendor / name).write_bytes(archive.extractfile(f"package/{name}").read())
    esm = archive.extractfile("package/dist/purify.es.mjs").read().decode()

pkg = json.loads((vendor / "package.json").read_text())
banner = f"/*! @license DOMPurify {version} | "
if pkg["name"] != "dompurify" or pkg["version"] != version or not esm.startswith(banner):
    raise ValueError(f"npm archive does not contain DOMPurify {version}")
body, separator, suffix = esm.partition("export { purify_default as default };")
if not separator or suffix.strip() != "//# sourceMappingURL=purify.es.mjs.map":
    raise ValueError("unexpected DOMPurify module export or source map layout")

old_banner = "/*! @license DOMPurify 2.3.1 | "
amd_name = "vs/base/browser/dompurify/dompurify"
notice = f"// DHI: replace Monaco's bundled sanitizer with DOMPurify {version}.\n"
amd = f'\n{notice}define("{amd_name}", function () {{\n{body}return purify_default;\n}})'
for flavor, end, map_path in (
    ("dev", "// export const removeAllHooks = purify.removeAllHooks;\n// ESM-uncomment-end",
     "dev/vs/editor/editor.main.js.map"),
    ("min", f'define("{amd_name}",function(){{return _n}})', "min-maps/vs/editor/editor.main.js.map"),
):
    bundle = monaco / flavor / "vs/editor/editor.main.js"
    text = bundle.read_text(encoding="utf-8")
    prefix, start, old = text.partition(old_banner)
    if not start or text.count(old_banner) != 1 or old.count(end) != 1:
        raise ValueError(f"{bundle}: Monaco's prebuilt sanitizer layout changed")
    old_module, _, rest = old.partition(end)
    if flavor == "dev" and old_module.count(f'define("{amd_name}"') != 1:
        raise ValueError(f"{bundle}: unexpected number of AMD registrations")
    # The minified AMD registration is one element in a comma expression.
    # Its following comma remains in rest.
    replacement = amd + (";\n" if flavor == "dev" else "")
    patched, count = re.subn(r"\n//# sourceMappingURL=[^\n]+(?=\n?$)", "", prefix + replacement + rest)
    if count != 1:
        raise ValueError(f"{bundle}: expected one now-stale source map reference")
    bundle.write_text(patched, encoding="utf-8")
    (monaco / map_path).unlink()

# Monaco's ESM consumers import the named exports, which npm's default-only
# module does not supply. Keep the existing export adapter.
module = monaco / f"esm/{amd_name}.js"
old = module.read_text(encoding="utf-8")
_, export, adapter = old.partition("export default purify;")
if not old.startswith(old_banner) or not export or "export const sanitize = purify.sanitize;" not in adapter:
    raise ValueError(f"{module}: Monaco's ESM sanitizer layout changed")
module.write_text(notice + body + "const purify = purify_default;\n" + export + adapter, encoding="utf-8")

expected = {
    monaco / "dev/vs/editor/editor.main.js",
    monaco / "min/vs/editor/editor.main.js",
    module,
}
found = set()
for path in static.rglob("*"):
    if path.suffix not in (".js", ".mjs", ".map", ".cjs"):
        continue
    data = path.read_bytes()
    banners = re.findall(rb"@license DOMPurify ([\d.]+) \|", data)
    if re.search(rb"""(?:\bversion\s*=\s*|/DOMPurify/blob/)(?:\\?["'])?2\.3\.1\b""", data):
        raise ValueError(f"{path}: still contains the original DOMPurify 2.3.1")
    if banners:
        if banners != [version.encode()]:
            raise ValueError(f"{path}: unexpected embedded DOMPurify versions: {banners}")
        found.add(path)
if found != expected:
    raise ValueError(f"unexpected set of shipped DOMPurify assets: {sorted(found)}")
print(f"Verified the three served Monaco assets contain DOMPurify {version}")
