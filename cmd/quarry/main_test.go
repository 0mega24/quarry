package main

import (
	"bytes"
	"context"
	"strings"
	"testing"
)

// The command line contract that scripts and the e2e tests rely on. These cases never reach nix or
// tofu.
func TestRunUsage(t *testing.T) {
	tests := []struct {
		name string
		args []string
		want int
		out  string
	}{
		{"no command", nil, exitUsage, "name a command"},
		{"unknown command", []string{"destroy"}, exitUsage, `unknown command "destroy"`},
		{"plan without arguments", []string{"plan"}, exitUsage, "plan needs the nix build arguments"},
		{"apply with an argument", []string{"apply", "x"}, exitUsage, "apply takes no arguments"},
		{"plan help", []string{"plan", "--help"}, exitOK, "quarry plan .#proxmox"},
		{"apply without a plan", []string{"apply"}, exitFailed, "no saved plan with changes"},
		{"adopt without a guest", []string{"adopt"}, exitUsage, "adopt takes NODE/VMID and an optional NAME"},
		{"adopt with a bad guest", []string{"adopt", "pve-1"}, exitFailed, `"pve-1" is not NODE/VMID`},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			t.Setenv("QUARRY_DIR", t.TempDir())
			var out bytes.Buffer
			got := run(context.Background(), tt.args, &out, &out)
			if got != tt.want {
				t.Errorf("run(%q) = %d, want %d; output:\n%s", tt.args, got, tt.want, out.String())
			}
			if !strings.Contains(out.String(), tt.out) {
				t.Errorf("run(%q) output does not contain %q:\n%s", tt.args, tt.out, out.String())
			}
		})
	}
}
