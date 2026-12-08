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

func TestLock(t *testing.T) {
	w := Work{Dir: t.TempDir()}
	unlock, err := w.lock()
	if err != nil {
		t.Fatal(err)
	}
	if _, err := w.lock(); err == nil {
		t.Error("lock() took a work folder that another run holds")
	}
	unlock()
	unlock, err = w.lock()
	if err != nil {
		t.Errorf("lock() after unlock: %v", err)
	} else {
		unlock()
	}
}

// fillTest runs fillState on a work folder with one fill for container a, a fake tofu that pulls
// state and runs show with the shell code show, and returns the tofu calls and fillState's error.
func fillTest(t *testing.T, state, show string) (string, error) {
	t.Helper()
	w := Work{Dir: t.TempDir(), Stdout: io.Discard, Stderr: io.Discard}
	if err := os.WriteFile(w.path(fillFile), []byte(`{"`+ct+`.a": {"cpu": [{"cores": 1}]}}`), 0o644); err != nil {
		t.Fatal(err)
	}
	pulled := filepath.Join(t.TempDir(), "pulled")
	if err := os.WriteFile(pulled, []byte(state), 0o644); err != nil {
		t.Fatal(err)
	}
	log := fakeTools(t, `case "$2 $3" in
	"state pull") cat `+pulled+` ;;
	"show -json") `+show+` ;;
	esac`, "exit 1")
	err := w.fillState(context.Background())
	if _, serr := os.Stat(w.path(fillFile)); (err == nil) != os.IsNotExist(serr) {
		t.Errorf("fillState() error %v, but %s exists: %v", err, fillFile, serr == nil)
	}
	return calls(t, log), err
}

const stateWithA = `{"version": 4, "serial": 3, "lineage": "l", "resources": [
  {"mode": "managed", "type": "` + ct + `", "name": "a", "instances": [{"attributes": {"cpu": []}}]}]}`

func TestFillStatePushesOnlyAChange(t *testing.T) {
	got, err := fillTest(t, `{"version": 4, "serial": 3, "lineage": "l", "resources": []}`, "")
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(got, "state push") {
		t.Errorf("fillState() pushed a state it did not change:\n%s", got)
	}
	got, err = fillTest(t, stateWithA, "")
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(got, "state push filled.tfstate") {
		t.Errorf("fillState() did not push the fill:\n%s", got)
	}
}

func TestFillStatePutsBackAStateThatDoesNotRead(t *testing.T) {
	got, err := fillTest(t, stateWithA, "exit 1")
	if err == nil {
		t.Fatal("fillState() accepted a state that tofu show cannot read")
	}
	if !strings.HasSuffix(strings.TrimSpace(got), "state push -force pulled.tfstate") {
		t.Errorf("fillState() did not push the pulled state back:\n%s", got)
	}
}
