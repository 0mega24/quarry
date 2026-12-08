package plan

import (
	"context"
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// fakeTools puts shell scripts for tofu and nix first on PATH. Each call's arguments go to the
// returned log, one line each; then the script's body runs ($2 $3 is the subcommand past -chdir).
func fakeTools(t *testing.T, tofu, nix string) string {
	t.Helper()
	bin := t.TempDir()
	log := filepath.Join(bin, "calls")
	for name, body := range map[string]string{"tofu": tofu, "nix": nix} {
		script := "#!/bin/sh\necho \"" + name + " $*\" >>" + log + "\n" + body + "\n"
		if err := os.WriteFile(filepath.Join(bin, name), []byte(script), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	t.Setenv("PATH", bin+":"+os.Getenv("PATH"))
	return log
}

func calls(t *testing.T, log string) string {
	t.Helper()
	raw, err := os.ReadFile(log)
	if err != nil && !os.IsNotExist(err) {
		t.Fatal(err)
	}
	return string(raw)
}

func TestPlanFillsStateFirst(t *testing.T) {
	w := Work{Dir: t.TempDir(), Stdout: io.Discard, Stderr: io.Discard}
	fill := w.path(fillFile)
	if err := os.WriteFile(fill, []byte(`{"`+ct+`.a": {"cpu": []}}`), 0o644); err != nil {
		t.Fatal(err)
	}
	// An apply that stopped before its fill: the next plan must not drop the fill.
	w.dropPlan()
	if _, err := os.Stat(fill); err != nil {
		t.Fatalf("dropPlan() removed %s: %v", fillFile, err)
	}
	log := fakeTools(t, `case "$2 $3" in "state pull") exit 1 ;; esac`, "exit 1")
	_, err := w.Plan(context.Background(), []string{".#x"})
	if err == nil || !strings.Contains(err.Error(), "tofu state") {
		t.Fatalf("Plan() error = %v, want the fill's tofu state error", err)
	}
	if got := calls(t, log); strings.Contains("\n"+got, "\nnix ") {
		t.Errorf("Plan() went on after the fill failed:\n%s", got)
	}
	if _, err := os.Stat(fill); err != nil {
		t.Errorf("a failed fill removed %s: %v", fillFile, err)
	}
}
