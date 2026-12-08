package opencode_test

import (
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"regexp"
	"strings"
	"testing"
)

func TestHostedMCPConnectionHeader(t *testing.T) {
	if _, err := exec.LookPath("jq"); err != nil {
		t.Skip("jq is required to execute the startup hook")
	}
	for _, descriptor := range []string{
		"debian-13/opencode-dev.yaml",
		"../opencode-mixin/debian-13/opencode-mixin.yaml",
	} {
		t.Run(descriptor, func(t *testing.T) {
			content, err := os.ReadFile(descriptor)
			if err != nil {
				t.Fatal(err)
			}
			var hook string
			for _, command := range regexp.MustCompile("(?ms)^        - command: \\|\n(.*?)^          user:").FindAllSubmatch(content, -1) {
				if strings.Contains(string(command[1]), "mcp-gateway") {
					for _, line := range strings.Split(string(command[1]), "\n") {
						hook += strings.TrimPrefix(line, "            ") + "\n"
					}
				}
			}
			if hook == "" {
				t.Fatal("hosted MCP hook not found")
			}
			for _, enabled := range []bool{false, true} {
				name := "without MCP"
				if enabled {
					name = "with MCP"
				}
				t.Run(name, func(t *testing.T) {
					home := t.TempDir()
					configDir := filepath.Join(home, ".config", "opencode")
					if err := os.MkdirAll(configDir, 0o700); err != nil {
						t.Fatal(err)
					}
					file := filepath.Join(configDir, "opencode.json")
					original := `{"provider":{"custom":{"options":{"headers":{"X-Custom":"keep"}}}},"mcp":{"other":{"url":"https://other.example.test"}}}`
					if err := os.WriteFile(file, []byte(original), 0o600); err != nil {
						t.Fatal(err)
					}
					url := ""
					if enabled {
						url = `https://gateway.example.test/mcp?q="quoted"`
					}
					// Relocate only the hook's fixed scratch file to isolate test runs.
					isolatedHook := strings.ReplaceAll(hook, "/tmp/sandbox-mcp-gateway.json", filepath.Join(home, "fragment.json"))
					for range 2 {
						cmd := exec.CommandContext(t.Context(), "sh", "-c", isolatedHook)
						cmd.Env = append(os.Environ(), "HOME="+home, "MCP_GATEWAY_URL="+url, `MCP_SENTINEL_TOKEN_NAME=sentinel-"quoted"`)
						if out, err := cmd.CombinedOutput(); err != nil {
							t.Fatalf("%v: %s", err, out)
						}
					}
					data, err := os.ReadFile(file)
					if err != nil {
						t.Fatal(err)
					}
					if !enabled {
						if string(data) != original {
							t.Fatal("configuration changed without MCP")
						}
						return
					}
					var config, before map[string]any
					if err := json.Unmarshal(data, &config); err != nil {
						t.Fatal(err)
					}
					if err := json.Unmarshal([]byte(original), &before); err != nil {
						t.Fatal(err)
					}
					if !reflect.DeepEqual(config["provider"], before["provider"]) {
						t.Fatal("provider configuration changed")
					}
					mcp := config["mcp"].(map[string]any)
					if !reflect.DeepEqual(mcp["other"], before["mcp"].(map[string]any)["other"]) {
						t.Fatal("unrelated MCP server changed")
					}
					gateway := mcp["mcp-gateway"].(map[string]any)
					want := map[string]any{"type": "remote", "url": url, "enabled": true, "headers": map[string]any{"Authorization": `Bearer sentinel-"quoted"`, "Connection": "close"}}
					if !reflect.DeepEqual(want, gateway) {
						t.Fatalf("want %#v, got %#v", want, gateway)
					}
				})
			}
		})
	}
}
