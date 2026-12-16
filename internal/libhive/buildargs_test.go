package libhive

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestCheckSimulatorBuildArgs(t *testing.T) {
	inv := Inventory{BaseDir: t.TempDir()}
	dockerfiles := map[string]string{
		"engine/Dockerfile":     "ARG image=x\nARG tag\nFROM ${image}:${tag}\narg fixtures= \\\n  branch\n",
		"engine/Dockerfile.git": "FROM scratch\nARG branch=main\n",
		"blobs/Dockerfile":      "ARG tag\r\nARG fork=Prague \\ \r\n  stage\r\nFROM scratch\r\n",
	}
	for name, content := range dockerfiles {
		sim, _, _ := strings.Cut(name, "/")
		inv.AddSimulator(sim)
		path := filepath.Join(inv.SimulatorDirectory(sim), filepath.Base(name))
		if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(content), 0600); err != nil {
			t.Fatal(err)
		}
	}
	engine := SimulatorDesignator{Simulator: "engine"}
	blobs := SimulatorDesignator{Simulator: "blobs"}
	tests := []struct {
		name    string
		list    []SimulatorDesignator
		args    map[string]string
		wantErr string
	}{
		{name: "declared", list: []SimulatorDesignator{engine}, args: map[string]string{"tag": "v1", "fixtures": "f", "branch": "b"}},
		{name: "proxy", list: []SimulatorDesignator{engine}, args: map[string]string{"HTTP_PROXY": "p"}},
		{name: "declared by one", list: []SimulatorDesignator{engine, blobs}, args: map[string]string{"fork": "Osaka"}},
		{name: "dev mode", args: map[string]string{"bronch": "x"}},
		{name: "no args", list: []SimulatorDesignator{{Simulator: "blobs", DockerfileExt: "git"}}},
		{name: "own args", list: []SimulatorDesignator{{Simulator: "engine", DockerfileExt: "git", BuildArgs: map[string]string{"branch": "dev"}}}},
		{
			name:    "typo",
			list:    []SimulatorDesignator{engine},
			args:    map[string]string{"bronch": "future-fork"},
			wantErr: `build arg "bronch" is not declared by any selected simulator`,
		},
		{
			name:    "own typo",
			list:    []SimulatorDesignator{{Simulator: "engine", DockerfileExt: "git", BuildArgs: map[string]string{"tag": "v1"}}},
			wantErr: `simulator engine: Dockerfile.git doesn't declare build arg "tag"`,
		},
		{name: "continuation", list: []SimulatorDesignator{blobs}, args: map[string]string{"stage": "x"}},
		{
			name:    "own arg of other simulator",
			list:    []SimulatorDesignator{engine, {Simulator: "blobs", BuildArgs: map[string]string{"fixtures": "f"}}},
			wantErr: `simulator blobs: Dockerfile doesn't declare build arg "fixtures"`,
		},
		{
			name:    "missing dockerfile",
			list:    []SimulatorDesignator{{Simulator: "blobs", DockerfileExt: "git", BuildArgs: map[string]string{"tag": "v1"}}},
			wantErr: "simulator blobs: open",
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			err := CheckSimulatorBuildArgs(&inv, tt.list, tt.args)
			if tt.wantErr == "" {
				if err != nil {
					t.Fatal(err)
				}
				return
			}
			if err == nil || !strings.Contains(err.Error(), tt.wantErr) {
				t.Fatalf("error = %v, want %q", err, tt.wantErr)
			}
		})
	}
}
