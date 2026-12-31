// Checks the selected module graph around Pyroscope 2.5.1's grpc-gateway upgrade.
package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"os"

	"golang.org/x/mod/semver"
)

// Exact selected-version transitions observed when updating grpc-gateway
// from v2.32.0 to v2.34.0 at Pyroscope v2.5.1.
var allowed = map[string][2]string{
	"github.com/go-openapi/analysis":         {"v1.0.0", "v0.24.2"},
	"github.com/go-openapi/errors":           {"v0.22.9", "v0.22.7"},
	"github.com/go-openapi/loads":            {"v0.25.3", "v0.23.2"},
	"github.com/go-openapi/spec":             {"v1.0.1", "v0.22.3"},
	"github.com/go-openapi/strfmt":           {"v0.27.3", "v0.26.1"},
	"github.com/go-openapi/swag":             {"v0.29.2", "v0.25.4"},
	"github.com/go-openapi/swag/cmdutils":    {"v0.29.2", "v0.25.4"},
	"github.com/go-openapi/swag/conv":        {"v0.29.2", "v0.25.4"},
	"github.com/go-openapi/swag/fileutils":   {"v0.29.2", "v0.25.4"},
	"github.com/go-openapi/swag/jsonutils":   {"v0.29.2", "v0.25.4"},
	"github.com/go-openapi/swag/loading":     {"v0.29.2", "v0.25.4"},
	"github.com/go-openapi/swag/mangling":    {"v0.29.2", "v0.25.4"},
	"github.com/go-openapi/swag/netutils":    {"v0.29.2", "v0.25.4"},
	"github.com/go-openapi/swag/stringutils": {"v0.29.2", "v0.25.4"},
	"github.com/go-openapi/swag/typeutils":   {"v0.29.2", "v0.25.4"},
	"github.com/go-openapi/swag/yamlutils":   {"v0.29.2", "v0.25.4"},
	"github.com/go-openapi/validate":         {"v1.0.0", "v0.25.1"},
}

type module struct {
	Path    string
	Version string
	Replace *module
}

func (m module) effectiveVersion() string {
	if m.Replace != nil {
		return m.Replace.Version
	}
	return m.Version
}

func readGraph(path string) ([]module, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()

	var graph []module
	dec := json.NewDecoder(f)
	for {
		var m module
		if err := dec.Decode(&m); errors.Is(err, io.EOF) {
			return graph, nil
		} else if err != nil {
			return nil, fmt.Errorf("%s: %w", path, err)
		}
		graph = append(graph, m)
	}
}

func main() {
	log.SetFlags(0)
	if len(os.Args) != 3 {
		log.Fatal("usage: check-gateway-downgrades <before.json> <after.json>")
	}
	before, err := readGraph(os.Args[1])
	if err != nil {
		log.Fatal(err)
	}
	after, err := readGraph(os.Args[2])
	if err != nil {
		log.Fatal(err)
	}
	if len(before) == 0 || len(after) == 0 {
		log.Fatal("grpc-gateway downgrade check: empty module graph")
	}

	previous := make(map[string]module, len(before))
	for _, m := range before {
		previous[m.Path] = m
	}
	for _, m := range after {
		old := previous[m.Path]
		from, to := old.effectiveVersion(), m.effectiveVersion()
		if from == "" || to == "" || from == to {
			continue
		}
		if !semver.IsValid(from) || !semver.IsValid(to) {
			log.Fatalf("grpc-gateway downgrade check: invalid version for %s: %q -> %q", m.Path, from, to)
		}
		if semver.Compare(from, to) <= 0 {
			continue
		}
		if old.Replace != nil || m.Replace != nil || allowed[m.Path] != [2]string{from, to} {
			log.Fatalf("grpc-gateway upgrade unexpectedly downgraded %s from %s to %s", m.Path, from, to)
		}
		fmt.Printf("Allowed grpc-gateway downgrade: %s %s -> %s\n", m.Path, from, to)
	}
}
