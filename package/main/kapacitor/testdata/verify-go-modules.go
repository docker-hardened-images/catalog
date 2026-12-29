// Verify the Prometheus bump against the graph after Kapacitor's strict pins.
package main

import (
	"encoding/json"
	"errors"
	"io"
	"log"
	"os"
	"slices"
	"strings"

	"golang.org/x/mod/semver"
)

type selection struct {
	Path    string
	Version string
	Main    bool
	Replace *selection
}

func loadGraph(path string) map[string]selection {
	f, err := os.Open(path)
	if err != nil {
		log.Fatal(err)
	}
	defer f.Close()
	d := json.NewDecoder(f)
	graph := make(map[string]selection)
	for {
		var m selection
		if err := d.Decode(&m); errors.Is(err, io.EOF) {
			return graph
		} else if err != nil {
			log.Fatal(err)
		}
		if !m.Main {
			if m.Replace != nil {
				graph[m.Path] = *m.Replace
			} else {
				graph[m.Path] = m
			}
		}
	}
}

func older(module, selected, minimum string) bool {
	if !semver.IsValid(selected) || !semver.IsValid(minimum) {
		log.Fatalf("%s: cannot compare Go module versions %q and %q", module, selected, minimum)
	}
	return semver.Compare(selected, minimum) < 0
}

func main() {
	log.SetFlags(0)
	if len(os.Args) < 5 {
		log.Fatal("usage: verify-go-modules BEFORE AFTER VENDOR_MODULES MODULE@MINIMUM ...")
	}
	before, after := loadGraph(os.Args[1]), loadGraph(os.Args[2])
	manifest, err := os.ReadFile(os.Args[3])
	if err != nil {
		log.Fatal(err)
	}
	vendored := make(map[string]bool)
	for line := range strings.SplitSeq(string(manifest), "\n") {
		if path, ok := strings.CutPrefix(line, "# "); ok {
			fields := strings.Fields(path)
			if len(fields) != 0 {
				vendored[fields[0]] = true
			}
		}
	}
	if len(before) == 0 || len(after) == 0 || len(vendored) == 0 {
		log.Fatal("empty module graph or vendor manifest")
	}

	// Each exception applies only to the observed version pair and only
	// when go mod vendor did not include that module.
	allowed := map[string][2]string{
		"github.com/go-kit/kit":                              {"v0.12.0", "v0.9.0"},
		"github.com/google/gofuzz":                           {"v1.2.0", "v1.0.0"},
		"github.com/konsorten/go-windows-terminal-sequences": {"v1.0.3", "v1.0.1"},
		"github.com/montanaflynn/stats":                      {"v0.7.1", "v0.7.0"},
	}
	paths := make([]string, 0, len(before))
	for path := range before {
		paths = append(paths, path)
	}
	slices.Sort(paths)
	for _, path := range paths {
		old := before[path]
		current, present := after[path]
		if !present {
			if vendored[path] {
				log.Fatalf("%s disappeared from the graph but is still in vendor/modules.txt", path)
			}
			continue
		}
		if old.Path != current.Path {
			log.Fatalf("%s: selected source changed from %s to %s", path, old.Path, current.Path)
		}
		if current.Version == old.Version || !older(path, current.Version, old.Version) {
			continue
		}
		if !vendored[path] && current.Path == path && allowed[path] == [2]string{old.Version, current.Version} {
			log.Printf("Allowed non-vendored downgrade: %s %s -> %s", path, old.Version, current.Version)
			continue
		}
		log.Fatalf("%s downgraded from %s to %s", path, old.Version, current.Version)
	}
	for _, pin := range os.Args[4:] {
		path, minimum, ok := strings.Cut(pin, "@")
		if !ok {
			log.Fatalf("invalid module pin: %s", pin)
		}
		current, present := after[path]
		if !present || current.Path != path || older(path, current.Version, minimum) {
			log.Fatalf("%s does not resolve to at least %s from the pinned module", path, minimum)
		}
	}
	log.Println("Kapacitor Go module downgrade check passed")
}
