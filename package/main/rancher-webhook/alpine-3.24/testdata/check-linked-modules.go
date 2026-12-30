package main

import (
	"debug/buildinfo"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"runtime/debug"

	"golang.org/x/mod/semver"
)

func readBaseline(r io.Reader) (map[string]debug.Module, error) {
	baseline := make(map[string]debug.Module)
	dec := json.NewDecoder(r)
	for {
		var m debug.Module
		if err := dec.Decode(&m); err != nil {
			if err == io.EOF {
				if len(baseline) == 0 {
					return nil, fmt.Errorf("no versioned modules")
				}
				return baseline, nil
			}
			return nil, err
		}
		if m.Version != "" {
			baseline[m.Path] = m
		}
	}
}

func effective(m *debug.Module) *debug.Module {
	if m.Replace != nil {
		return m.Replace
	}
	return m
}

func checkLinked(baseline map[string]debug.Module, linked []*debug.Module) error {
	if len(linked) == 0 {
		return fmt.Errorf("no Go dependency metadata")
	}
	for _, m := range linked {
		switch m.Path {
		case "github.com/go-viper/mapstructure/v2",
			"go.opentelemetry.io/contrib/instrumentation/google.golang.org/grpc/otelgrpc":
			return fmt.Errorf("unexpected linked module %s %s", m.Path, m.Version)
		}
		previous, ok := baseline[m.Path]
		if !ok {
			continue
		}
		before, after := effective(&previous), effective(m)
		if before.Path != after.Path || !semver.IsValid(before.Version) || !semver.IsValid(after.Version) {
			return fmt.Errorf("cannot compare linked module %s: %s@%s -> %s@%s",
				m.Path, before.Path, before.Version, after.Path, after.Version)
		}
		if semver.Compare(after.Version, before.Version) < 0 {
			return fmt.Errorf("linked module %s downgraded: %s -> %s", m.Path, before.Version, after.Version)
		}
	}
	return nil
}

func run(baselinePath string, binaries []string) error {
	file, err := os.Open(baselinePath)
	if err != nil {
		return err
	}
	defer file.Close()
	baseline, err := readBaseline(file)
	if err != nil {
		return fmt.Errorf("read pre-bump module graph: %w", err)
	}
	for _, path := range binaries {
		info, err := buildinfo.ReadFile(path)
		if err != nil {
			return err
		}
		if err := checkLinked(baseline, info.Deps); err != nil {
			return fmt.Errorf("%s: %w", path, err)
		}
		fmt.Printf("%s: checked %d linked Go modules\n", path, len(info.Deps))
	}
	return nil
}

func main() {
	if len(os.Args) < 3 {
		fmt.Fprintln(os.Stderr, "usage: check-linked-modules <pre-bump graph JSON> <binary>...")
		os.Exit(1)
	}
	if err := run(os.Args[1], os.Args[2:]); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
