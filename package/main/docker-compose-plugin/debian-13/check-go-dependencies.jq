# Go module versions follow SemVer; pseudo-versions are prereleases.
def numeric_key: [length, .];
def version_key:
  (capture("^v(?<major>0|[1-9][0-9]*)[.](?<minor>0|[1-9][0-9]*)[.](?<patch>0|[1-9][0-9]*)(?:-(?<pre>[0-9A-Za-z-]+(?:[.][0-9A-Za-z-]+)*))?(?:[+]incompatible)?$")
   // error("invalid Go module version: \(.)"))
  | [(.major | numeric_key), (.minor | numeric_key), (.patch | numeric_key),
     (if .pre == null then [1]
      else [0, (.pre | split(".") | map(
        if test("^[0-9]+$") then [0, numeric_key] else [1, .] end))]
      end)];

def versions:
  if type != "array" or length == 0 then error("missing Go module inventory")
  else map(select(.Main != true) |
    if .Replace != null then error("cannot verify replacement for \(.Path)")
    else {key: .Path, value: .Version} end) | from_entries
  end;

def allowed_unlinked:
  ["analysis", "jsonpointer", "jsonreference", "loads", "runtime", "spec", "strfmt", "validate",
   "swag", "swag/cmdutils", "swag/conv", "swag/fileutils", "swag/jsonutils", "swag/loading",
   "swag/mangling", "swag/netutils", "swag/stringutils", "swag/typeutils", "swag/yamlutils"]
  | map("github.com/go-openapi/" + .);

($before | versions) as $old
| ($after | versions) as $new
| ($binary[0].Deps | versions) as $linked
| ($pins | split("\n") | map(select(length > 0) | split("@"))) as $floors
| if ($floors | length) == 0 then error("missing Compose dependency pins") else . end
| ($old | to_entries[] | .key as $module
   | select($new[$module] != null and .value != $new[$module])
   | select((.value | version_key) > ($new[$module] | version_key))
   | if (allowed_unlinked | index($module)) != null and ($linked | has($module) | not) then
       "Allowed unlinked downgrade: \($module) \(.value) -> \($new[$module])"
     else error("unexpected downgrade: \($module) \(.value) -> \($new[$module])")
     end),
  ($floors[] | .[0] as $module | .[1] as $minimum
   | ($linked[$module] // error("missing pinned module: \($module)")) as $actual
   | if ($actual | version_key) < ($minimum | version_key) then
       error("linked \($module) at \($actual), below \($minimum)")
     else "Verified pin: \($module) \($actual) >= \($minimum)"
     end)
