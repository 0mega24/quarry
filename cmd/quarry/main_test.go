package main

import (
	"errors"
	"io"
	"strings"
	"testing"

	"github.com/0mega24/bedrock/tool"
)

// The usage of the commands that quarry adds to the core's (the core's own are tested in bedrock).
// These cases never reach the Proxmox API.
func TestAdoptArguments(t *testing.T) {
	tests := []struct {
		name  string
		args  []string
		usage bool
		out   string
	}{
		{"adopt without a guest", nil, true, "adopt takes NODE/VMID and an optional NAME"},
		{"adopt with a bad guest", []string{"pve-1"}, false, `"pve-1" is not NODE/VMID`},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			cmd := adoptCmd(io.Discard, io.Discard)
			cmd.SetArgs(tt.args)
			cmd.SetOut(io.Discard)
			cmd.SetErr(io.Discard)
			err := cmd.Execute()
			if err == nil || !strings.Contains(err.Error(), tt.out) {
				t.Fatalf("adopt %q error = %v, want %q", tt.args, err, tt.out)
			}
			if got := errors.As(err, &tool.UsageError{}); got != tt.usage {
				t.Errorf("adopt %q is a usage error = %v, want %v", tt.args, got, tt.usage)
			}
		})
	}
}

func TestMoveTakesNoArguments(t *testing.T) {
	cmd := moveCmd(io.Discard, io.Discard)
	cmd.SetArgs([]string{"x"})
	cmd.SetOut(io.Discard)
	cmd.SetErr(io.Discard)
	if err := cmd.Execute(); !errors.As(err, &tool.UsageError{}) {
		t.Errorf("move x error = %v, want a usage error", err)
	}
}
