# Permit only the exact graph-only changes caused by tidying after the OTLP exporter bump.
def allowed:
    {
        "cloud.google.com/go/compute/metadata": ["v0.9.0", "v0.3.0"],
        "github.com/golang/protobuf": ["v1.5.4", "v1.5.0"],
        "golang.org/x/net": ["v0.65.0", "v0.43.0"]
    };

def graph:
    if any(.[]; .Main == true) then
        map(select(.Main != true) | {key: .Path, value: ((.Replace // .).Version // "")}) | from_entries
    else error("missing main module in Go graph snapshot")
    end;

# Go SemVer: compare numeric identifiers by length and then lexically, ignore build
# metadata, and sort numeric prerelease identifiers before alphanumeric identifiers.
def numeric: [length, .];
def precedence:
    (capture("^v(?<major>[0-9]+)\\.(?<minor>[0-9]+)\\.(?<patch>[0-9]+)(?:-(?<pre>[0-9A-Za-z.-]+))?(?:\\+[0-9A-Za-z.-]+)?$")
     // error("invalid Go module version: \(.)"))
    | [(.major | numeric), (.minor | numeric), (.patch | numeric),
       (if .pre == null then [1]
        else [0, (.pre | split(".") | map(if test("^[0-9]+$") then [0, numeric] else [1, .] end))]
        end)];

($before | graph) as $old
| ($after | graph) as $new
| allowed as $allowed
| [
    $old | to_entries[]
    | .key as $module
    | .value as $from
    | $new[$module] as $to
    | select($to != null and $from != $to)
    | select(($from | precedence) > ($to | precedence))
    | select($allowed[$module] != [$from, $to])
    | "\($module): \($from) -> \($to)"
] as $unexpected
| if ($unexpected | length) > 0 then error("unexpected Go module downgrade after tidy: \($unexpected | join(", "))")
  else $allowed | keys[]
  end
