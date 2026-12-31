package libhive

import (
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
)

// predefinedBuildArgs are accepted by docker without a matching ARG instruction.
var predefinedBuildArgs = map[string]bool{
	"HTTP_PROXY": true, "http_proxy": true,
	"HTTPS_PROXY": true, "https_proxy": true,
	"FTP_PROXY": true, "ftp_proxy": true,
	"NO_PROXY": true, "no_proxy": true,
	"ALL_PROXY": true, "all_proxy": true,
}

// CheckSimulatorBuildArgs reports build arguments that no Dockerfile declares. Docker
// ignores such arguments with a warning, so a typo would silently build with defaults.
// Each simulator's own build arguments must be declared by its Dockerfile. The args given
// by --sim.buildarg apply to every simulator in list and must be declared by at least one.
func CheckSimulatorBuildArgs(inv *Inventory, list []SimulatorDesignator, args map[string]string) error {
	declared := make(map[string]bool)
	for _, sim := range list {
		if len(sim.BuildArgs) == 0 && len(args) == 0 {
			continue
		}
		path := filepath.Join(inv.SimulatorDirectory(sim.Simulator), sim.Dockerfile())
		names, err := dockerfileArgs(path)
		if err != nil {
			return fmt.Errorf("simulator %s: %w", sim.Simulator, err)
		}
		for _, key := range sortedKeys(sim.BuildArgs) {
			if !names[key] && !predefinedBuildArgs[key] {
				return fmt.Errorf("simulator %s: %s doesn't declare build arg %q", sim.Simulator, sim.Dockerfile(), key)
			}
		}
		for name := range names {
			declared[name] = true
		}
	}
	if len(list) == 0 {
		return nil
	}
	for _, key := range sortedKeys(args) {
		if !declared[key] && !predefinedBuildArgs[key] {
			return fmt.Errorf("build arg %q is not declared by any selected simulator", key)
		}
	}
	return nil
}

// lineContinuation matches a backslash that joins a Dockerfile line with the next one.
var lineContinuation = regexp.MustCompile(`\\[ \t]*\r?\n`)

// dockerfileArgs returns the names declared by ARG instructions in a Dockerfile.
func dockerfileArgs(path string) (map[string]bool, error) {
	content, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	text := lineContinuation.ReplaceAllString(string(content), " ")
	names := make(map[string]bool)
	for _, line := range strings.Split(text, "\n") {
		fields := strings.Fields(line)
		if len(fields) < 2 || !strings.EqualFold(fields[0], "ARG") {
			continue
		}
		for _, f := range fields[1:] {
			name, _, _ := strings.Cut(f, "=")
			names[name] = true
		}
	}
	return names, nil
}

func sortedKeys(m map[string]string) []string {
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	slices.Sort(keys)
	return keys
}
